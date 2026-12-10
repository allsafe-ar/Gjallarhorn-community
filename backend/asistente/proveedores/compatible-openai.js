"use strict";
/**
 * Proveedor compatible con OpenAI (`/chat/completions` con `tools`): OpenAI, DeepSeek, xAI (Grok), Gemini y los
 * locales (Ollama, llama.cpp, vLLM). Sin SDK: es un solo endpoint y cada servidor lo implementa un poco distinto;
 * esas diferencias viven en los presets de proveedores/index.js, no acá.
 *
 * 🔑 **El turno del asistente vuelve tal cual vino** (`crudo.message`), igual que con Anthropic. Gemini manda una
 * firma de su razonamiento dentro de cada llamada a herramienta (`extra_content`) y rechaza el paso siguiente si no
 * vuelve. Lo único que se saca es `reasoning_content` (DeepSeek y otros), salvo que el preset diga que se devuelve.
 *
 * ⚠️ Sin respuesta en vivo a propósito: los servidores no coinciden en cómo transmiten las llamadas a herramientas, y
 * en pruebas la velocidad no importa. El texto se entrega entero al final.
 */

const PARADAS = { stop: "end_turn", tool_calls: "tool_use", function_call: "tool_use", length: "max_tokens", content_filter: "refusal" };

function aOpenAI(system, mensajes, { devolverRazonamiento = false } = {}) {
  const out = [{ role: "system", content: system }];
  for (const m of mensajes) {
    if (m.rol === "usuario") out.push({ role: "user", content: String(m.contenido ?? "") });
    else if (m.rol === "asistente") {
      if (m.crudo?.proveedor === "compatible-openai" && m.crudo.message) {
        const msg = { ...m.crudo.message, role: "assistant" };
        if (!devolverRazonamiento) delete msg.reasoning_content;
        for (const k of Object.keys(msg)) if (msg[k] === undefined) delete msg[k];
        out.push(msg);
        continue;
      }
      const msg = { role: "assistant", content: m.texto || null };
      if (m.llamadas?.length) {
        msg.tool_calls = m.llamadas.map((l) => ({
          id: l.id, type: "function", function: { name: l.nombre, arguments: JSON.stringify(l.entrada || {}) },
        }));
      }
      out.push(msg);
    } else if (m.rol === "herramienta") {
      for (const r of m.resultados || []) out.push({ role: "tool", tool_call_id: r.id, content: String(r.contenido ?? "") });
    }
  }
  return out;
}

function leerArgumentos(txt) {
  if (txt && typeof txt === "object") return txt;     // algunos servidores ya lo mandan como objeto
  try { const v = JSON.parse(txt || "{}"); return v && typeof v === "object" ? v : {}; }
  catch { return { __invalido: String(txt).slice(0, 500) }; }
}

/** Esfuerzo de Anthropic -> el de OpenAI. "max" no existe allá: va al más alto que hay. */
const ESFUERZOS = { low: "low", medium: "medium", high: "high", max: "high" };

/**
 * Uso en el formato neutro, con la misma convención que Anthropic: `entrada` son los tokens SIN caché. OpenAI y Grok
 * cuentan los de caché DENTRO de prompt_tokens (prompt_tokens_details.cached_tokens) y DeepSeek los separa en
 * prompt_cache_hit_tokens; sin restarlos, el banco cobraría dos veces lo leído de caché.
 */
function usoNeutro(u = {}) {
  const total = u.prompt_tokens || 0;
  const cache = Math.min(total, u.prompt_tokens_details?.cached_tokens ?? u.prompt_cache_hit_tokens ?? 0);
  return { entrada: total - cache, salida: u.completion_tokens || 0, cacheLeida: cache, cacheEscrita: 0 };
}

const esLocal = (url) => /^https?:\/\/(localhost|127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/i.test(url);

/**
 * @param o.url, o.clave, o.modelo
 * @param o.parametroTokens  "max_tokens" (por defecto) | "max_completion_tokens" (modelos de razonamiento de OpenAI)
 * @param o.temperatura      número, o null para no mandarla (los de razonamiento solo aceptan la de fábrica)
 * @param o.devolverRazonamiento  devolver `reasoning_content` en el historial
 * @param o.parametroEsfuerzo  nombre del parámetro de esfuerzo de razonamiento (OpenAI: "reasoning_effort"), o null
 * @param o.esfuerzo           low | medium | high (el mismo ASISTENTE_ESFUERZO que usa Anthropic)
 */
function crear({ url, clave, modelo, maxTokens = 8000, temperatura = 0.2, parametroTokens = "max_tokens",
                 devolverRazonamiento = false, parametroEsfuerzo = null, esfuerzo, fetchImpl = fetch, externo } = {}) {
  if (!url) throw new Error("Falta la URL del proveedor (ASISTENTE_URL), por ejemplo http://192.168.0.10:11434/v1");
  if (!modelo) throw new Error("Falta el modelo (ASISTENTE_MODELO)");
  const base = url.replace(/\/+$/, "");
  const headers = { "Content-Type": "application/json", ...(clave ? { Authorization: `Bearer ${clave}` } : {}) };

  async function pedir(ruta, opciones) {
    const r = await fetchImpl(`${base}${ruta}`, { headers, ...opciones });
    const txt = await r.text();
    if (!r.ok) {
      const e = new Error(`El proveedor respondió ${r.status}: ${txt.slice(0, 300)}`);
      e.status = r.status;
      throw e;
    }
    try { return JSON.parse(txt); } catch { throw new Error("El proveedor no devolvió JSON"); }
  }

  return {
    nombre: "compatible-openai",
    modelo,
    // Externo = los datos salen de la red del cliente. Por defecto lo es todo lo que no sea una dirección local.
    externo: externo ?? !esLocal(base),

    async chat({ system, mensajes, herramientas, alEvento, senal }) {
      const cuerpo = { model: modelo, messages: aOpenAI(system, mensajes, { devolverRazonamiento }), [parametroTokens]: maxTokens };
      if (temperatura !== null && temperatura !== undefined) cuerpo.temperature = temperatura;
      if (parametroEsfuerzo && ESFUERZOS[esfuerzo]) cuerpo[parametroEsfuerzo] = ESFUERZOS[esfuerzo];
      if (herramientas.length) {
        cuerpo.tools = herramientas.map((h) => ({ type: "function", function: { name: h.nombre, description: h.descripcion, parameters: h.parametros } }));
      }
      const j = await pedir("/chat/completions", { method: "POST", body: JSON.stringify(cuerpo), signal: senal });
      const op = j.choices?.[0] || {};
      const msg = op.message || {};
      const texto = typeof msg.content === "string" ? msg.content : "";
      // Algunos servidores (Gemini, varios locales) no mandan id de llamada: se completa y se guarda en el crudo
      // para que el paso siguiente responda al mismo id.
      const tool_calls = (msg.tool_calls || []).map((t, i) => ({ ...t, id: t.id || `llamada_${Date.now()}_${i}` }));
      const llamadas = tool_calls.map((t) => ({ id: t.id, nombre: t.function?.name, entrada: leerArgumentos(t.function?.arguments) }));
      if (texto && alEvento) alEvento({ tipo: "texto", delta: texto });
      return {
        texto,
        llamadas,
        parada: llamadas.length ? "tool_use" : (PARADAS[op.finish_reason] || "end_turn"),
        uso: usoNeutro(j.usage),
        crudo: { proveedor: "compatible-openai", message: { ...msg, ...(tool_calls.length ? { tool_calls } : {}) } },
      };
    },

    /** Modelos que ofrece el servidor (para elegir en la configuración y para ver si el local está instalado). */
    async modelos() {
      const j = await pedir("/models", { method: "GET" });
      return (j.data || j.models || []).map((m) => m.id || m.name).filter(Boolean).sort();
    },
  };
}

module.exports = { crear, aOpenAI, esLocal, usoNeutro };
