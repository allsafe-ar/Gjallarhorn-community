"use strict";
/**
 * Proveedor Anthropic con el SDK oficial (`@anthropic-ai/sdk`): uso de herramientas nativo, respuesta en vivo y
 * caché de prompt.
 *
 * 🔑 El turno del asistente se devuelve al modelo TAL CUAL vino (`crudo.content`): con razonamiento activo, los
 * bloques de pensamiento tienen que volver sin tocar junto a las llamadas a herramientas, o la API rechaza el pedido.
 * Por eso el formato neutro guarda el crudo de cada proveedor y este adaptador lo prefiere cuando es suyo.
 *
 * ⚠️ El SDK se carga recién al crear el proveedor: un sistema configurado solo con un modelo local no lo necesita.
 */

let SDK = null;
function cargarSDK() {
  if (!SDK) {
    const m = require("@anthropic-ai/sdk");
    SDK = m.default || m.Anthropic || m;
  }
  return SDK;
}

/** Formato neutro -> mensajes de la API. Une turnos seguidos del mismo rol (resultados + texto del usuario). */
function aAnthropic(mensajes) {
  const out = [];
  const empujar = (role, bloques) => {
    const ult = out[out.length - 1];
    if (ult && ult.role === role) ult.content.push(...bloques);
    else out.push({ role, content: [...bloques] });
  };
  for (const m of mensajes) {
    if (m.rol === "usuario") empujar("user", [{ type: "text", text: String(m.contenido ?? "") }]);
    else if (m.rol === "herramienta") {
      empujar("user", (m.resultados || []).map((r) => ({
        type: "tool_result", tool_use_id: r.id, content: String(r.contenido ?? ""), ...(r.error ? { is_error: true } : {}),
      })));
    } else if (m.rol === "asistente") {
      if (m.crudo?.proveedor === "anthropic" && Array.isArray(m.crudo.content)) empujar("assistant", m.crudo.content);
      else {
        // Turno que vino de otro proveedor (se cambió de proveedor a mitad de una sesión): se rearma sin razonamiento.
        const bloques = [];
        if (m.texto) bloques.push({ type: "text", text: m.texto });
        for (const l of m.llamadas || []) bloques.push({ type: "tool_use", id: l.id, name: l.nombre, input: l.entrada || {} });
        if (bloques.length) empujar("assistant", bloques);
      }
    }
  }
  return out;
}

function crear({ clave, modelo = "claude-opus-5-5", esfuerzo = "medium", maxTokens = 16000, cliente } = {}) {
  if (!cliente && !clave) throw new Error("Falta la clave de API de Anthropic (ANTHROPIC_API_KEY en el .env)");
  const api = cliente || new (cargarSDK())({ apiKey: clave });

  return {
    nombre: "anthropic",
    modelo,
    externo: true,
    async chat({ system, mensajes, herramientas, alEvento, senal }) {
      const params = {
        model: modelo,
        max_tokens: maxTokens,
        system: [{ type: "text", text: system }],
        messages: aAnthropic(mensajes),
        thinking: { type: "adaptive" },
        // Caché automática sobre el último bloque: sistema y herramientas no cambian entre pasos del mismo turno.
        cache_control: { type: "ephemeral" },
      };
      if (herramientas.length) params.tools = herramientas.map((h) => ({ name: h.nombre, description: h.descripcion, input_schema: h.parametros }));
      if (esfuerzo) params.output_config = { effort: esfuerzo };

      const stream = api.messages.stream(params, senal ? { signal: senal } : undefined);
      if (alEvento) stream.on("text", (delta) => alEvento({ tipo: "texto", delta }));
      const m = await stream.finalMessage();

      const texto = m.content.filter((b) => b.type === "text").map((b) => b.text).join("");
      const llamadas = m.content.filter((b) => b.type === "tool_use").map((b) => ({ id: b.id, nombre: b.name, entrada: b.input || {} }));
      return {
        texto,
        llamadas,
        parada: m.stop_reason,                 // end_turn | tool_use | max_tokens | refusal | pause_turn
        uso: {
          entrada: m.usage?.input_tokens || 0,
          salida: m.usage?.output_tokens || 0,
          cacheLeida: m.usage?.cache_read_input_tokens || 0,
          cacheEscrita: m.usage?.cache_creation_input_tokens || 0,
        },
        crudo: { proveedor: "anthropic", content: m.content },
      };
    },
    async modelos() {
      const ids = [];
      for await (const m of api.models.list()) ids.push(m.id);
      return ids.sort();
    },
  };
}

module.exports = { crear, aAnthropic };
