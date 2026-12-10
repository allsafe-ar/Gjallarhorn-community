"use strict";
/**
 * Interfaz común de proveedores. Todos exponen:
 *
 *   chat({ system, mensajes, herramientas, alEvento, senal })
 *     -> { texto, llamadas: [{ id, nombre, entrada }], parada, uso: { entrada, salida, cacheLeida, cacheEscrita }, crudo }
 *   modelos() -> [ids]
 *
 * `mensajes` va en formato neutro (ver ciclo.js), así una sesión no depende del proveedor.
 *
 * 🔑 La clave de API sale del entorno (.env) y nunca de la base: la base viaja en respaldos y exportaciones. (El
 * módulo de IA viejo de Gjallarhorn la guardaba en `settings` en texto plano; no se repite.)
 */

const anthropic = require("./anthropic");
const compatible = require("./compatible-openai");
const ollama = require("./ollama");

/**
 * Proveedores con endpoint compatible con OpenAI. Lo distinto de cada uno vive acá.
 *
 * ⚠️ No hay modelo por defecto salvo Anthropic: los nombres cambian seguido y uno viejo falla recién al usarlo.
 * Se elige con ASISTENTE_MODELO; GET /api/asistente/modelos lista los que ofrece el proveedor.
 */
const PRESETS = {
  openai:   { url: "https://api.openai.com/v1", claveEnv: "OPENAI_API_KEY",
              // Los modelos de razonamiento rechazan max_tokens y una temperatura distinta de la de fábrica.
              parametroTokens: "max_completion_tokens", temperatura: null, parametroEsfuerzo: "reasoning_effort",
              // El tope de salida incluye el razonamiento oculto: con 8000 un turno largo se corta.
              maxTokens: 16000 },
  deepseek: { url: "https://api.deepseek.com/v1", claveEnv: "DEEPSEEK_API_KEY" },
  grok:     { url: "https://api.x.ai/v1", claveEnv: "XAI_API_KEY" },
  gemini:   { url: "https://generativelanguage.googleapis.com/v1beta/openai", claveEnv: "GEMINI_API_KEY" },
  // Ollama va por su API propia (proveedores/ollama.js): es la única que deja pedir el tamaño de contexto.
  ollama:   { url: "http://127.0.0.1:11434", claveEnv: null },
  compatible: { url: null, claveEnv: "ASISTENTE_CLAVE" },
};
const ALIAS = { xai: "grok", google: "gemini", local: "ollama", "compatible-openai": "compatible", vllm: "compatible", llamacpp: "compatible" };

/** Configuración desde el entorno. `null` si el asistente no está configurado en esta instalación. */
function configDesdeEntorno(env = process.env) {
  let proveedor = (env.ASISTENTE_PROVEEDOR || (env.ANTHROPIC_API_KEY ? "anthropic" : "")).trim().toLowerCase();
  if (!proveedor) return null;
  proveedor = ALIAS[proveedor] || proveedor;
  const preset = PRESETS[proveedor];
  return {
    proveedor,
    modelo: env.ASISTENTE_MODELO || (proveedor === "anthropic" ? "claude-opus-5-5" : ""),
    url: env.ASISTENTE_URL || preset?.url || "",
    clave: proveedor === "anthropic" ? env.ANTHROPIC_API_KEY
      : (preset?.claveEnv && env[preset.claveEnv]) || env.ASISTENTE_CLAVE || "",
    esfuerzo: env.ASISTENTE_ESFUERZO || "medium",
    maxPasos: Number(env.ASISTENTE_MAX_PASOS) || 15,
    contexto: Number(env.ASISTENTE_CONTEXTO) || 32768,   // solo modelos locales (Ollama): tokens de contexto por pedido
    // Nombre con el que se presenta. Por defecto "Forseti" (dios nórdico de la justicia, en la línea de los nombres
    // de los sistemas de AllSafe); el admin lo cambia.
    nombre: (env.ASISTENTE_NOMBRE || "Forseti").trim().slice(0, 40),
    // Quiénes pueden usarlo (nombres de usuario separados por coma). Vacío = todos. Sirve para un piloto y, en las
    // VMs, para que solo lo use el usuario atado a la organización demo: con un proveedor externo, lo que ve el
    // asistente sale de la red, y las VMs tienen copias de datos reales.
    usuarios: (env.ASISTENTE_USUARIOS || "").split(",").map((u) => u.trim()).filter(Boolean),
  };
}

function crear(cfg) {
  if (!cfg) throw new Error("El asistente no está configurado en esta instalación");
  if (cfg.proveedor === "anthropic") return anthropic.crear(cfg);
  if (cfg.proveedor === "ollama") return ollama.crear({ ...cfg, url: cfg.url || PRESETS.ollama.url });
  const preset = PRESETS[cfg.proveedor];
  if (!preset) throw new Error(`Proveedor desconocido: ${cfg.proveedor} (anthropic, ${Object.keys(PRESETS).join(", ")})`);
  if (preset.claveEnv && preset.claveEnv !== "ASISTENTE_CLAVE" && !cfg.clave) throw new Error(`Falta la clave de API (${preset.claveEnv} en el .env)`);
  const { url: _u, claveEnv: _c, ...opciones } = preset;
  return compatible.crear({ ...opciones, ...cfg, url: cfg.url || preset.url });
}

module.exports = { crear, configDesdeEntorno, PRESETS };
