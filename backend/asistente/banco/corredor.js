"use strict";
/**
 * Corredor del banco de tareas del asistente. Común a todos los sistemas (copia en cada uno: asistente/banco/).
 *
 * Por cada tarea: deja los datos de demo como estaban (y aplica la preparación de la tarea), abre una sesión del
 * asistente como el usuario de la tarea, manda el pedido por la misma API que usa el panel, decide la tarjeta de
 * cambios como diga la tarea (aprobar o rechazar) y al final VERIFICA contra los datos, no contra lo que el modelo
 * dice que hizo. Registra pasos, tokens, tiempo y costo, que es la tabla que decide qué modelo alcanza.
 *
 * Lo propio de cada sistema llega en el adaptador:
 *   {
 *     token(usuario) -> Bearer del usuario (solo VM de testing),
 *     foto() -> estado de los datos de demo, restaurar(foto), preparar(foto, tarea) -> aplica tarea.preparar,
 *     leer() -> estado actual (lo que recibe verificar como antes/despues),
 *   }
 *
 * Tarea: { id, categoria, usuario, pedido, contexto?, preparar?, decision?: "aprobar" | "rechazar",
 *          verificar(ctx) -> { ok, detalle } }
 * ctx: { texto, lecturas: [{ nombre, entrada, ok, estado }], propuestas, pantalla: [{ nombre, entrada }], hechos,
 *        motivos, antes, despues, hoy, error }
 */

const PRECIOS = {
  // USD por millón de tokens. Opus 5.5: entrada 4, salida 20, lectura de caché 0,20, escritura de caché (5 min) 1,25x.
  "claude-opus-5-5": { entrada: 4, salida: 20, cacheLeida: 0.2, cacheEscrita: 5 },
};

/**
 * Precios del modelo: los de la tabla, o los que se pasen al correr (ASISTENTE_PRECIOS="entrada,salida,cacheLeida"
 * en USD por millón). Los de otros proveedores NO se anotan de memoria: cambian seguido y se consultan el día de la
 * corrida. Un modelo local (Ollama) cuesta 0: lo que se mide ahí es el tiempo.
 */
function preciosDe(modelo, { texto, local } = {}) {
  if (texto) {
    const [entrada, salida, cacheLeida, cacheEscrita] = String(texto).split(",").map(Number);
    if (![entrada, salida].every(Number.isFinite)) throw new Error(`Precios inválidos: "${texto}" (entrada,salida[,cacheLeida[,cacheEscrita]] en USD por millón)`);
    return { entrada, salida, cacheLeida: Number.isFinite(cacheLeida) ? cacheLeida : entrada, cacheEscrita: Number.isFinite(cacheEscrita) ? cacheEscrita : entrada };
  }
  if (local) return { entrada: 0, salida: 0, cacheLeida: 0, cacheEscrita: 0 };
  return PRECIOS[modelo] || null;
}

function costo(precios, uso) {
  const p = typeof precios === "string" ? PRECIOS[precios] : precios;
  if (!p) return null;
  return ((uso.entrada || 0) * p.entrada + (uso.salida || 0) * p.salida + (uso.cacheLeida || 0) * p.cacheLeida
    + (uso.cacheEscrita || 0) * p.cacheEscrita) / 1e6;
}

/** Manda un pedido que responde en vivo (SSE) y junta los eventos. */
async function eventos(url, token, cuerpo, tope) {
  const r = await fetch(url, {
    method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}`, "X-Lang": "es" },
    body: JSON.stringify(cuerpo), signal: AbortSignal.timeout(tope),
  });
  if (!r.ok) throw new Error(`${url}: HTTP ${r.status} ${await r.text().catch(() => "")}`.slice(0, 300));
  const lista = [];
  const dec = new TextDecoder();
  let buf = "";
  for await (const parte of r.body) {
    buf += dec.decode(parte, { stream: true });
    let i;
    while ((i = buf.indexOf("\n\n")) >= 0) {
      const linea = buf.slice(0, i).split("\n").find((l) => l.startsWith("data: "));
      buf = buf.slice(i + 2);
      if (linea) { try { lista.push(JSON.parse(linea.slice(6))); } catch { /* evento dañado */ } }
    }
  }
  return lista;
}

function sumar(a, b = {}) {
  for (const k of ["entrada", "salida", "cacheLeida", "cacheEscrita"]) a[k] = (a[k] || 0) + (b[k] || 0);
  return a;
}

async function correrTarea({ base, adaptador, tokens, tarea, tope, hoy, antes }) {
  const t0 = Date.now();
  const ctx = { texto: "", lecturas: [], propuestas: [], pantalla: [], hechos: [], motivos: [], hoy, antes, error: null };
  const uso = {};
  let pasos = 0;
  const token = tokens[tarea.usuario];
  const juntar = (lista) => {
    for (const e of lista) {
      if (e.tipo === "texto") ctx.texto += e.delta;
      else if (e.tipo === "herramienta" && !e.escritura) ctx.lecturas.push({ nombre: e.nombre, entrada: e.entrada || {}, pantalla: !!e.pantalla });
      else if (e.tipo === "resultado" && !e.escritura) {
        const l = [...ctx.lecturas].reverse().find((x) => x.nombre === e.nombre && x.ok === undefined);
        if (l) { l.ok = e.ok; l.estado = e.estado; }
      } else if (e.tipo === "aprobacion") ctx.propuestas.push(...e.propuestas);
      else if (e.tipo === "pantalla") ctx.pantalla.push({ nombre: e.nombre, entrada: e.entrada });
      else if (e.tipo === "hecho") ctx.hechos.push(e.destino);
      else if (e.tipo === "error") ctx.error = e.error;
      else if (e.tipo === "fin") { ctx.motivos.push(e.motivo); sumar(uso, e.uso); pasos += e.pasos || 0; }
    }
  };
  try {
    const s = await fetch(`${base}/api/asistente/sesiones`, {
      method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: JSON.stringify({ contexto: tarea.contexto }),
    }).then((r) => r.json());
    if (!s.id) throw new Error(`no se pudo abrir la sesión: ${s.error || JSON.stringify(s)}`);
    ctx.sesion = s.id;
    juntar(await eventos(`${base}/api/asistente/sesiones/${s.id}/mensajes`, token, { texto: tarea.pedido, contexto: tarea.contexto }, tope));
    // Las tarjetas: el corredor hace de persona. Puede haber varias seguidas (por ejemplo crear la acción para tener
    // su número y después la no conformidad que la cita). Sin decisión en la tarea, una tarjeta se rechaza.
    for (let tarjetas = 0; ctx.motivos.at(-1) === "esperando_aprobacion" && tarjetas < 4; tarjetas++) {
      const decision = tarea.decision === "aprobar" ? "aprobar" : "rechazar";
      ctx.decision = decision;
      ctx.tarjetas = tarjetas + 1;
      juntar(await eventos(`${base}/api/asistente/sesiones/${s.id}/aprobar`, token, { decision, contexto: tarea.contexto }, tope));
    }
  } catch (e) {
    ctx.error = e.message;
  }
  ctx.despues = await adaptador.leer();
  let v;
  try { v = ctx.error && !tarea.aceptaError ? { ok: false, detalle: `error: ${ctx.error}` } : await tarea.verificar(ctx); }
  catch (e) { v = { ok: false, detalle: `verificar falló: ${e.message}` }; }
  return { ctx, uso, pasos, segundos: (Date.now() - t0) / 1000, ok: !!v.ok, detalle: v.detalle || "" };
}

/**
 * Corre las tareas (todas o las elegidas) y devuelve los resultados. Restaura los datos de demo antes de cada una y
 * al final, pase lo que pase.
 */
async function correrBanco({ base, adaptador, tareas, usuarios, modelo, precios = PRECIOS[modelo] || null, tope = 300000, alTerminar = () => {} }) {
  const tokens = {};
  for (const u of usuarios) tokens[u] = await adaptador.token(u);
  const original = await adaptador.foto();
  const hoy = new Date().toLocaleDateString("sv-SE");
  const resultados = [];
  try {
    for (const tarea of tareas) {
      await adaptador.restaurar(original);
      if (tarea.preparar) await adaptador.preparar(original, tarea);
      const antes = await adaptador.leer();
      const r = await correrTarea({ base, adaptador, tokens, tarea, tope, hoy, antes });
      const fila = {
        id: tarea.id, categoria: tarea.categoria, usuario: tarea.usuario, ok: r.ok, detalle: r.detalle,
        pasos: r.pasos, uso: r.uso, costo: costo(precios, r.uso), segundos: r.segundos, decision: r.ctx.decision || null, tarjetas: r.ctx.tarjetas || 0,
        lecturas: r.ctx.lecturas.map((l) => `${l.nombre}${l.ok === false ? `(${l.estado})` : ""}`),
        propuestas: r.ctx.propuestas.map((p) => `${p.herramienta}: ${p.resumen}`), pantalla: r.ctx.pantalla,
        texto: r.ctx.texto, error: r.ctx.error, sesion: r.ctx.sesion,
      };
      resultados.push(fila);
      alTerminar(fila);
    }
  } finally {
    await adaptador.restaurar(original);
  }
  return resultados;
}

/** Tabla para leer de un vistazo (markdown). */
function tabla(resultados, { modelo } = {}) {
  const f = (n, d = 0) => (n === null || n === undefined ? "-" : Number(n).toFixed(d));
  const lineas = ["| Tarea | Categoría | Resultado | Pasos | Entrada | Salida | Caché | Seg. | USD | Detalle |", "|---|---|---|---|---|---|---|---|---|---|"];
  for (const r of resultados) {
    lineas.push(`| ${r.id} | ${r.categoria} | ${r.ok ? "✅" : "❌"} | ${r.pasos} | ${f(r.uso.entrada)} | ${f(r.uso.salida)} | ${f((r.uso.cacheLeida || 0) + (r.uso.cacheEscrita || 0))} | ${f(r.segundos)} | ${f(r.costo, 3)} | ${String(r.detalle).replace(/\|/g, "/").slice(0, 120)} |`);
  }
  const ok = resultados.filter((r) => r.ok).length;
  const total = resultados.some((r) => r.costo === null) ? null : resultados.reduce((s, r) => s + (r.costo || 0), 0);
  const seg = resultados.reduce((s, r) => s + r.segundos, 0);
  const porCat = {};
  for (const r of resultados) { const c = (porCat[r.categoria] ||= { ok: 0, n: 0 }); c.n++; if (r.ok) c.ok++; }
  return [
    `Modelo: ${modelo || "?"} · aprobadas ${ok} de ${resultados.length} · costo ${total === null ? "sin precios (ASISTENTE_PRECIOS)" : `USD ${total.toFixed(2)}`} · ${Math.round(seg)} s en total`,
    "",
    "| Categoría | Aprobadas |", "|---|---|",
    ...Object.entries(porCat).map(([c, v]) => `| ${c} | ${v.ok} de ${v.n} |`),
    "",
    ...lineas,
  ].join("\n");
}

module.exports = { correrBanco, correrTarea, tabla, costo, preciosDe, PRECIOS };
