"use strict";
/**
 * Ciclo del agente: pedir al modelo, ejecutar las herramientas que pidió, devolverle los resultados, repetir hasta
 * que conteste sin pedir nada más (o hasta el tope de pasos).
 *
 * Formato neutro de los mensajes (lo que se guarda en la base y entiende cualquier proveedor):
 *   { rol: "usuario",     contenido }
 *   { rol: "asistente",   texto, llamadas: [{ id, nombre, entrada }], crudo }
 *   { rol: "herramienta", resultados: [{ id, contenido, error }] }
 *
 * 🔑 Lecturas: se ejecutan solas. Escrituras y destructivas: NUNCA se ejecutan dentro del ciclo. Quedan como
 * acciones propuestas y el turno termina esperando la aprobación de la persona (se aprueba con otro endpoint).
 * Mientras no exista esa pantalla (día 3 del plan), al modelo se le contesta que todavía no está habilitado.
 */

const { validar } = require("./catalogo");

/**
 * @param o.proveedor     ver proveedores/index.js
 * @param o.herramientas  definiciones ya filtradas para el usuario (catalogo.paraUsuario)
 * @param o.ejecutor      ver ejecutor.js
 * @param o.cred          credenciales del usuario para el ejecutor
 * @param o.system        prompt del sistema
 * @param o.mensajes      historial en formato neutro; se le agregan los mensajes nuevos
 * @param o.contexto      { clientId?, ... } de la pantalla: completa `clientId` si el modelo no lo puso
 * @param o.alEvento      (evento) => void   texto, herramienta, resultado, aprobacion, fin
 * @param o.registrar     { mensaje(m), accion(a) } para la auditoría (async, opcionales)
 * @param o.escrituras    "deshabilitadas" (por ahora) | "proponer"
 */
async function ejecutarTurno(o) {
  const { proveedor, herramientas, ejecutor, cred, system, mensajes, contexto = {}, senal } = o;
  const alEvento = o.alEvento || (() => {});
  const registrar = o.registrar || {};
  const maxPasos = o.maxPasos || 15;
  const mapa = new Map(herramientas.map((h) => [h.nombre, h]));
  const uso = { entrada: 0, salida: 0, cacheLeida: 0, cacheEscrita: 0 };
  const propuestas = [];
  let texto = "";

  for (let paso = 1; paso <= maxPasos; paso++) {
    if (senal?.aborted) return { motivo: "cortado", texto, uso, pasos: paso - 1, propuestas };
    const r = await proveedor.chat({ system, mensajes, herramientas, alEvento, senal });
    for (const k of Object.keys(uso)) uso[k] += r.uso?.[k] || 0;
    const msj = { rol: "asistente", texto: r.texto || "", llamadas: r.llamadas || [], crudo: r.crudo };
    mensajes.push(msj);
    await registrar.mensaje?.(msj);
    texto = r.texto || texto;

    if (r.parada === "refusal") return { motivo: "rechazo", texto, uso, pasos: paso, propuestas };
    if (r.parada === "max_tokens" && msj.llamadas.length) {
      // Una llamada cortada por el tope de salida puede parecer completa: no se ejecuta.
      return { motivo: "salida_truncada", texto, uso, pasos: paso, propuestas };
    }
    if (!msj.llamadas.length) return { motivo: r.parada === "max_tokens" ? "salida_truncada" : "fin", texto, uso, pasos: paso, propuestas };

    const resultados = [];
    for (const l of msj.llamadas) {
      const h = mapa.get(l.nombre);
      const entrada = { ...(l.entrada || {}) };
      const responder = (contenido, error) => resultados.push({ id: l.id, contenido, error: !!error });

      if (!h) {
        responder(JSON.stringify({ error: `La herramienta ${l.nombre} no existe o no está disponible para tu rol` }), true);
        await registrar.accion?.({ herramienta: l.nombre, entrada, riesgo: "-", estado: "rechazada", resumen: "herramienta no disponible" });
        continue;
      }
      if (entrada.clientId === undefined && h.parametros?.properties?.clientId && contexto.clientId) entrada.clientId = contexto.clientId;
      const problema = entrada.__invalido !== undefined ? "los argumentos no son JSON válido" : validar(h.parametros, entrada);
      if (problema) {
        responder(JSON.stringify({ error: `Parámetros inválidos: ${problema}` }), true);
        await registrar.accion?.({ herramienta: h.nombre, entrada, riesgo: h.riesgo, estado: "fallida", resumen: problema });
        continue;
      }

      if (h.riesgo !== "lectura") {
        if (o.escrituras === "proponer") {
          let resumen = h.nombre;
          try { resumen = h.resumir ? String(h.resumir(entrada)) : `${h.nombre} ${JSON.stringify(entrada).slice(0, 200)}`; } catch { /* queda el nombre */ }
          propuestas.push({ llamadaId: l.id, herramienta: h.nombre, entrada, riesgo: h.riesgo, resumen, ...(h.aviso ? { aviso: h.aviso } : {}) });
          responder(JSON.stringify({ estado: "pendiente_de_aprobacion", nota: "La persona tiene que aprobar este cambio en la pantalla. No lo des por hecho." }), false);
          await registrar.accion?.({ herramienta: h.nombre, metodo: h.metodo, ruta: h.ruta, entrada, riesgo: h.riesgo, estado: "propuesta" });
        } else {
          responder(JSON.stringify({ error: "Las modificaciones desde el asistente todavía no están habilitadas. Explicale al usuario qué cambio harías para que lo haga desde la pantalla." }), true);
          await registrar.accion?.({ herramienta: h.nombre, metodo: h.metodo, ruta: h.ruta, entrada, riesgo: h.riesgo, estado: "rechazada", resumen: "escrituras deshabilitadas" });
        }
        continue;
      }

      if (h.pantalla) {
        // La ejecuta el navegador de la persona con la función que ya tiene la pantalla (por ejemplo exportar un PDF).
        alEvento({ tipo: "herramienta", nombre: h.nombre, modulo: h.modulo, entrada, pantalla: true });
        alEvento({ tipo: "pantalla", nombre: h.nombre, entrada });
        alEvento({ tipo: "resultado", nombre: h.nombre, ok: true, estado: 200 });
        await registrar.accion?.({ herramienta: h.nombre, metodo: null, ruta: "pantalla", entrada, riesgo: h.riesgo, estado: "ejecutada", resumen: "pedido a la pantalla" });
        responder(JSON.stringify({ estado: "enviado_a_la_pantalla", nota: "La pantalla de la persona lo ejecuta con su propia función. Si no encuentra la sección o no tiene datos, se lo avisa ella. No describas el contenido del archivo: no lo leíste." }), false);
        continue;
      }

      alEvento({ tipo: "herramienta", nombre: h.nombre, modulo: h.modulo, entrada });
      let res;
      try { res = await ejecutor.ejecutar(h, entrada, cred, { senal }); }
      catch (e) {
        if (senal?.aborted) return { motivo: "cortado", texto, uso, pasos: paso, propuestas };
        res = { ok: false, estado: 0, contenido: JSON.stringify({ error: "No se pudo consultar el sistema" }), resumen: e.message };
      }
      alEvento({ tipo: "resultado", nombre: h.nombre, ok: res.ok, estado: res.estado });
      await registrar.accion?.({ herramienta: h.nombre, metodo: h.metodo, ruta: h.ruta, entrada, riesgo: h.riesgo,
        estado: res.ok ? "ejecutada" : "fallida", codigo: res.estado, resumen: res.resumen });
      responder(res.contenido, !res.ok);
    }
    const msjRes = { rol: "herramienta", resultados };
    mensajes.push(msjRes);
    await registrar.mensaje?.(msjRes);

    if (propuestas.length) {
      alEvento({ tipo: "aprobacion", propuestas });
      return { motivo: "esperando_aprobacion", texto, uso, pasos: paso, propuestas };
    }
  }
  return { motivo: "tope_pasos", texto, uso, pasos: maxPasos, propuestas };
}

module.exports = { ejecutarTurno };
