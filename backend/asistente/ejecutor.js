"use strict";
/**
 * Ejecuta una herramienta = un pedido HTTP a la API del propio sistema, por loopback, con el token del usuario.
 *
 * 🔑 **Esto es lo que garantiza "solo el sistema y solo su instancia".** El asistente no tiene acceso a la base,
 * a la terminal ni a internet: todo lo que hace pasa por el mismo `auth` que un clic en la pantalla, que relee
 * rol, cliente y cartera, aplica sesión única, mural y licencia, y deja el rastro de siempre.
 *
 * ⚠️ El host es fijo (127.0.0.1) y la ruta sale del catálogo, nunca del modelo: el modelo solo pone valores, que
 * van codificados. Si la URL armada no coincide con la ruta esperada (por ejemplo un valor ".."), no se pide.
 */

class ErrorHerramienta extends Error {}

const MAX_CARACTERES = 24000;

function recortar(valor, max = MAX_CARACTERES) {
  const txt = typeof valor === "string" ? valor : JSON.stringify(valor ?? null);
  if (txt.length <= max) return txt;
  return `${txt.slice(0, max)}\n[recortado: se muestran ${max} de ${txt.length} caracteres; pedí un filtro o un elemento puntual]`;
}

function armarPedido(h, entradaModelo) {
  // `renombrar` traduce el nombre que ve el modelo al que espera la ruta (todas las herramientas dicen `clientId`;
  // el inventario lo recibe como `?cliente=`).
  const entrada = { ...entradaModelo };
  for (const [de, a] of Object.entries(h.renombrar || {})) if (de in entrada) { entrada[a] = entrada[de]; delete entrada[de]; }
  // `soloModelo`: parámetros que usa el extractor (paginar, filtrar) y no viajan a la API.
  for (const k of h.soloModelo || []) delete entrada[k];
  const usados = new Set();
  const ruta = h.ruta.replace(/:([A-Za-z_]\w*)/g, (_, k) => {
    usados.add(k);
    const v = entrada[k];
    if (v === undefined || v === null || v === "") throw new ErrorHerramienta(`Falta el parámetro ${k}`);
    const s = String(v);
    if (s === "." || s === ".." || /[\/\\]/.test(s)) throw new ErrorHerramienta(`Valor inválido para ${k}`);
    return encodeURIComponent(s);
  });
  const resto = Object.fromEntries(Object.entries(entrada).filter(([k]) => !usados.has(k)));
  let consulta = "";
  let cuerpo;
  if (h.metodo === "GET" || h.metodo === "DELETE") {
    const qs = new URLSearchParams();
    for (const [k, v] of Object.entries(resto)) if (v !== undefined && v !== null && typeof v !== "object") qs.set(k, String(v));
    consulta = qs.toString() ? `?${qs}` : "";
  } else {
    cuerpo = h.cuerpo ? h.cuerpo(resto, entrada) : resto;
  }
  return { ruta, consulta, cuerpo };
}

/**
 * @param cabeceraCliente  cabecera con la que el sistema recibe la organización en la que "entró" el staff
 *                         (Skuld: X-Client-Context; Gjallarhorn: X-Org-Context). Mal puesta, el staff ve la vista
 *                         global en vez de la organización: por eso la declara cada sistema.
 */
function crearEjecutor({ puerto, host = "127.0.0.1", maxCaracteres = MAX_CARACTERES, cabeceraCliente = "X-Client-Context", prefijo = "/api", fetchImpl = fetch } = {}) {
  if (!puerto) throw new Error("ejecutor: falta el puerto del sistema");

  /**
   * @param cred { autorizacion: "Bearer ...", clienteContexto?, sesionId, ipOrigen? }
   * @returns { ok, estado, contenido (texto para el modelo), resumen (para la auditoría) }
   */
  /** Un pedido HTTP a la API propia con la sesión de la persona. Lo usan las herramientas compuestas. */
  async function llamar(metodo, ruta, cuerpo, cred, senal) {
    if (!ruta.startsWith(`${prefijo}/`) || /[?#]/.test(ruta) || /(^|\/)\.\.?(\/|$)/.test(ruta)) throw new ErrorHerramienta("Ruta inválida");
    const headers = { Authorization: cred.autorizacion, Accept: "application/json", "X-Asistente-Sesion": String(cred.sesionId || "") };
    if (cred.clienteContexto) headers[cabeceraCliente] = String(cred.clienteContexto);
    if (cred.ipOrigen) headers["X-Forwarded-For"] = String(cred.ipOrigen);
    if (cred.idioma) headers["X-Lang"] = String(cred.idioma);
    if (cuerpo !== undefined) headers["Content-Type"] = "application/json";
    const r = await fetchImpl(`http://${host}:${puerto}${ruta}`, { method: metodo, headers, signal: senal, redirect: "manual",
      body: cuerpo !== undefined ? JSON.stringify(cuerpo) : undefined });
    const txt = await r.text();
    let datos = txt;
    try { datos = JSON.parse(txt); } catch { /* texto plano */ }
    return { ok: r.ok, estado: r.status, datos };
  }

  async function ejecutar(h, entrada, cred, { senal } = {}) {
    // Herramienta compuesta: varios pedidos (por ejemplo leer el análisis, cambiar una parte y guardarlo con su
    // versión). Igual que las simples, solo puede hablar con la API propia y con la sesión de la persona.
    if (h.ejecutar) {
      const api = {
        pedir: (metodo, ruta, cuerpo) => llamar(metodo, ruta, cuerpo, cred, senal),
        enc: (v) => { const s = String(v ?? ""); if (!s || s === "." || s === ".." || /[\/\\]/.test(s)) throw new ErrorHerramienta("Valor inválido"); return encodeURIComponent(s); },
      };
      try {
        const r = await h.ejecutar(api, entrada);
        const contenido = recortar(r, maxCaracteres);
        return { ok: true, estado: 200, contenido, resumen: String(r?.resumen || `${contenido.length} caracteres`).slice(0, 300) };
      } catch (e) {
        if (e instanceof ErrorHerramienta || e.estado) {
          return { ok: false, estado: e.estado || 0, contenido: JSON.stringify({ error: e.message }), resumen: String(e.message).slice(0, 300) };
        }
        throw e;
      }
    }
    let pedido;
    try { pedido = armarPedido(h, entrada); }
    catch (e) {
      if (e instanceof ErrorHerramienta) return { ok: false, estado: 0, contenido: JSON.stringify({ error: e.message }), resumen: e.message };
      throw e;
    }
    const url = `http://${host}:${puerto}${pedido.ruta}${pedido.consulta}`;
    if (new URL(url).pathname !== pedido.ruta) {
      return { ok: false, estado: 0, contenido: JSON.stringify({ error: "Ruta inválida" }), resumen: "ruta inválida" };
    }
    const headers = {
      Authorization: cred.autorizacion,
      Accept: "application/json",
      "X-Asistente-Sesion": String(cred.sesionId || ""),
    };
    if (cred.clienteContexto) headers[cabeceraCliente] = String(cred.clienteContexto);
    // Con `trust proxy` el sistema toma la IP real de acá: el límite de pedidos y la auditoría quedan con la
    // IP de la persona y no con la del propio servidor (todas las sesiones compartirían un mismo cupo).
    if (cred.ipOrigen) headers["X-Forwarded-For"] = String(cred.ipOrigen);
    if (cred.idioma) headers["X-Lang"] = String(cred.idioma);
    if (pedido.cuerpo !== undefined) headers["Content-Type"] = "application/json";

    const r = await fetchImpl(url, {
      method: h.metodo, headers, signal: senal,
      body: pedido.cuerpo !== undefined ? JSON.stringify(pedido.cuerpo) : undefined,
      redirect: "manual",
    });
    const txt = await r.text();
    let datos = txt;
    try { datos = JSON.parse(txt); } catch { /* texto plano */ }

    if (!r.ok) {
      const error = (datos && typeof datos === "object" && datos.error) || String(txt).slice(0, 300) || `HTTP ${r.status}`;
      return { ok: false, estado: r.status, contenido: JSON.stringify({ error, estado: r.status }), resumen: String(error).slice(0, 300) };
    }
    let util;
    try { util = h.extraer ? await h.extraer(datos, entrada) : datos; }
    catch (e) { return { ok: false, estado: r.status, contenido: JSON.stringify({ error: "No se pudo leer la respuesta" }), resumen: `extraer: ${e.message}` }; }
    const contenido = recortar(util, maxCaracteres);
    return { ok: true, estado: r.status, contenido, resumen: `${contenido.length} caracteres` };
  }

  return { ejecutar };
}

module.exports = { crearEjecutor, armarPedido, recortar, ErrorHerramienta };
