"use strict";
/**
 * Proveedor Ollama con su API propia (`/api/chat`), no la compatible con OpenAI.
 *
 * 🔑 **Por qué la propia:** Ollama recorta el contexto EN SILENCIO al tamaño configurado (de fábrica, 4096 tokens o
 * menos), y por el endpoint compatible no se le puede pedir más. Con un documento o un catálogo de herramientas el
 * modelo deja de ver el principio de la conversación y contesta mal sin ningún error. La API propia acepta
 * `options.num_ctx` en cada pedido: el tamaño lo decide el sistema, no la configuración del equipo del modelo.
 * Además se compara lo que Ollama dice que leyó con el tope, y si lo alcanzó se avisa.
 */

const { esLocal } = require("./compatible-openai");

function aOllama(system, mensajes) {
  const out = [{ role: "system", content: system }];
  const nombres = new Map();   // id de llamada -> herramienta (Ollama identifica el resultado por nombre)
  for (const m of mensajes) {
    if (m.rol === "usuario") out.push({ role: "user", content: String(m.contenido ?? "") });
    else if (m.rol === "asistente") {
      const msg = { role: "assistant", content: m.texto || "" };
      if (m.llamadas?.length) {
        msg.tool_calls = m.llamadas.map((l) => { nombres.set(l.id, l.nombre); return { function: { name: l.nombre, arguments: l.entrada || {} } }; });
      }
      out.push(msg);   // el razonamiento (`thinking`) no vuelve
    } else if (m.rol === "herramienta") {
      for (const r of m.resultados || []) out.push({ role: "tool", content: String(r.contenido ?? ""), tool_name: nombres.get(r.id) });
    }
  }
  return out;
}

function crear({ url, modelo, contexto = 32768, maxTokens = 8000, temperatura = 0.2, fetchImpl = fetch } = {}) {
  if (!modelo) throw new Error("Falta el modelo (ASISTENTE_MODELO), por ejemplo qwen3:8b");
  const base = String(url || "http://127.0.0.1:11434").replace(/\/+$/, "").replace(/\/v1$/, "");
  const numCtx = Number(contexto) || 32768;

  async function pedir(ruta, opciones) {
    const r = await fetchImpl(`${base}${ruta}`, { headers: { "Content-Type": "application/json" }, ...opciones });
    const txt = await r.text();
    if (!r.ok) { const e = new Error(`Ollama respondió ${r.status}: ${txt.slice(0, 300)}`); e.status = r.status; throw e; }
    try { return JSON.parse(txt); } catch { throw new Error("Ollama no devolvió JSON"); }
  }

  return {
    nombre: "ollama",
    modelo,
    externo: !esLocal(base),
    contexto: numCtx,

    async chat({ system, mensajes, herramientas, alEvento, senal }) {
      const cuerpo = {
        model: modelo, messages: aOllama(system, mensajes), stream: false,
        options: { num_ctx: numCtx, num_predict: maxTokens, temperature: temperatura },
      };
      if (herramientas.length) {
        cuerpo.tools = herramientas.map((h) => ({ type: "function", function: { name: h.nombre, description: h.descripcion, parameters: h.parametros } }));
      }
      const j = await pedir("/api/chat", { method: "POST", body: JSON.stringify(cuerpo), signal: senal });
      const msg = j.message || {};
      const texto = typeof msg.content === "string" ? msg.content : "";
      const llamadas = (msg.tool_calls || []).map((t, i) => {
        let entrada = t.function?.arguments ?? {};
        if (typeof entrada === "string") { try { entrada = JSON.parse(entrada); } catch { entrada = { __invalido: entrada.slice(0, 500) }; } }
        return { id: `ollama_${Date.now()}_${i}`, nombre: t.function?.name, entrada };
      });
      if (texto && alEvento) alEvento({ tipo: "texto", delta: texto });
      const leidos = j.prompt_eval_count || 0;
      // Si leyó tanto como el tope, casi seguro recortó el principio: mejor avisar que contestar a ciegas.
      if (leidos >= numCtx - 16 && alEvento) alEvento({ tipo: "aviso", texto: `El modelo llegó al tope de contexto (${numCtx} tokens): puede haber perdido parte de la conversación.` });
      return {
        texto, llamadas,
        parada: llamadas.length ? "tool_use" : j.done_reason === "length" ? "max_tokens" : "end_turn",
        uso: { entrada: leidos, salida: j.eval_count || 0, cacheLeida: 0, cacheEscrita: 0, segundos: Math.round((j.total_duration || 0) / 1e9) },
        crudo: { proveedor: "ollama" },
      };
    },

    async modelos() {
      const j = await pedir("/api/tags", { method: "GET" });
      return (j.models || []).map((m) => m.name).sort();
    },
  };
}

module.exports = { crear, aOllama };
