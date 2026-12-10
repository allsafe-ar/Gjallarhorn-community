"use strict";
/**
 * Catálogo de herramientas de un sistema. Cada herramienta es UNA ruta de la API del propio sistema:
 *
 *   { nombre, modulo, riesgo: "lectura" | "escritura" | "destructiva", descripcion,
 *     metodo, ruta: "/api/analyses/:clientId", parametros: <JSON Schema de objeto>,
 *     extraer?(datos, entrada) -> lo que ve el modelo (puede ser async), cuerpo?(resto) -> cuerpo del pedido,
 *     renombrar?: { clientId: "cliente" }   nombre que ve el modelo -> nombre que espera la ruta
 *     soloModelo?: ["desde"]                 parámetros del extractor que no viajan a la API
 *     ejecutar?(api, entrada) -> resultado   herramienta compuesta: api.pedir(metodo, ruta, cuerpo) con la sesión de la
 *                                           persona; para errores para el modelo, lanzar { estado, message }
 *     resumir?(entrada) -> texto             cómo se describe en la tarjeta de aprobación ("Crear la acción ...")
 *     destino?(entrada, resultado) -> { tipo, id, pestana?, clientId?, detalle? }
 *                                           dónde quedó el cambio, para que el panel lleve la pantalla hasta ahí
 *     aviso?: texto                          efecto FUERA del sistema (un equipo o servicio real del cliente): la
 *                                           tarjeta lo muestra destacado antes de aprobar
 *     permite?(usuario) -> bool }
 *
 * Acción de pantalla: { nombre, modulo, riesgo: "lectura", pantalla: true, descripcion, parametros }. Sin ruta: el
 * panel la recibe como evento y el adaptador del sistema la ejecuta en el navegador con lo que la pantalla ya tiene.
 *
 * 🔑 El catálogo NO es el control de acceso: eso lo hace la API con la sesión del usuario. Filtrar por rol acá
 * solo evita ofrecerle al modelo lo que el usuario igual no puede hacer.
 */

const RIESGOS = new Set(["lectura", "escritura", "destructiva"]);

/**
 * 🔴 **El asistente no administra** (Emiliano, 04/12/2026). Hace el trabajo de un perfil operativo; cuentas, usuarios,
 * roles, licencias, configuración, credenciales y registro de auditoría quedan fuera aunque quien lo use sea
 * administrador. Si no, una persona podría usarlo para elevar lo que hace. Esta lista bloquea en todos los sistemas;
 * cada uno además prueba sus rutas con control de administrador (en Skuld, pruebas/asistente-paridad.test.js).
 */
const RUTAS_PROHIBIDAS = /^\/api\/(auth|users?|usuarios|perfil|licencias?|settings|configuracion|config|logs|registro|sesiones|invitaciones|higiene|credenciales-api|tokens?|smtp|2fa|totp|asistente)(\/|$)/i;
/**
 * Excepciones a RUTAS_PROHIBIDAS: rutas bajo un prefijo de administración que NO administran. Lista fija y revisada
 * acá, en el módulo común, nunca una marca que pueda poner cada catálogo (sería una puerta para saltear la regla).
 */
const EXCEPCIONES_PROHIBIDAS = new Map([
  // Gjallarhorn: el desplegable "Asignar a" de un caso. Usuario, nombre y rol de la propia organización, sin correo,
  // permisos ni estado de la cuenta (casos.js); sin ella el asistente no puede asignar un caso.
  ["GET /api/users/assignable", "personas a las que se puede asignar un caso"],
  // Kvasir: /api/sesiones son las CLASES EN VIVO de una comisión, no las sesiones de una cuenta.
  ["PUT /api/sesiones/:id", "cambiar una clase en vivo de una comisión"],
  ["DELETE /api/sesiones/:id", "eliminar una clase en vivo de una comisión"],
  ["POST /api/sesiones/:id/avisar", "avisar por correo una clase en vivo a los inscriptos"],
]);
/**
 * Una ruta prohibida se reconoce siempre sobre su forma /api/...: un sistema con la API bajo otro prefijo (Heimdall:
 * /heimdall/api) no esquiva la regla por eso.
 */
const normalizar = (ruta, prefijo = "/api") => (prefijo !== "/api" && String(ruta).startsWith(`${prefijo}/`) ? `/api${String(ruta).slice(prefijo.length)}` : String(ruta));
const prohibida = (metodo, ruta, prefijo = "/api") => { const r = normalizar(ruta, prefijo); return RUTAS_PROHIBIDAS.test(r) && !EXCEPCIONES_PROHIBIDAS.has(`${metodo} ${r}`); };
const METODOS = new Set(["GET", "POST", "PUT", "PATCH", "DELETE"]);

/** @param o.prefijo dónde vive la API del sistema (por defecto /api; Heimdall: /heimdall/api) */
function crearCatalogo(definiciones, { prefijo = "/api" } = {}) {
  if (!/^\/[a-z0-9/-]*api$/.test(prefijo)) throw new Error(`Prefijo de API inválido: ${prefijo}`);
  const mapa = new Map();
  for (const h of definiciones) {
    if (!/^[a-z][a-z0-9_]{1,63}$/.test(h.nombre || "")) throw new Error(`Herramienta con nombre inválido: ${h.nombre}`);
    if (mapa.has(h.nombre)) throw new Error(`Herramienta repetida: ${h.nombre}`);
    if (!RIESGOS.has(h.riesgo)) throw new Error(`${h.nombre}: riesgo inválido (${h.riesgo})`);
    if (h.pantalla) {
      // Acción de pantalla: no llama a la API, le pide al navegador que use una función que ya tiene (por ejemplo el
      // botón de exportar PDF de una sección). Solo puede ser lectura: no cambia datos.
      if (h.riesgo !== "lectura" || h.metodo || h.ruta || h.ejecutar) throw new Error(`${h.nombre}: una acción de pantalla es solo lectura y no tiene ruta`);
    } else {
      if (!METODOS.has(h.metodo)) throw new Error(`${h.nombre}: método inválido (${h.metodo})`);
      if (!String(h.ruta || "").startsWith(`${prefijo}/`)) throw new Error(`${h.nombre}: la ruta tiene que ser de la API del sistema`);
      if (prohibida(h.metodo, h.ruta, prefijo)) throw new Error(`${h.nombre}: ${h.ruta} es administración o seguridad de cuentas, fuera del asistente`);
    }
    if (h.administracion) throw new Error(`${h.nombre}: marcada como administración, fuera del asistente`);
    if (!h.pantalla && h.metodo === "GET" && h.riesgo !== "lectura") throw new Error(`${h.nombre}: un GET no puede ser escritura`);
    if (!h.pantalla && h.metodo !== "GET" && h.riesgo === "lectura") throw new Error(`${h.nombre}: un ${h.metodo} no puede declararse lectura`);
    if (h.aviso !== undefined && (typeof h.aviso !== "string" || h.aviso.length < 10 || h.aviso.length > 240)) throw new Error(`${h.nombre}: el aviso es un texto de 10 a 240 caracteres`);
    if (h.aviso && h.riesgo === "lectura") throw new Error(`${h.nombre}: el aviso es de las escrituras (va en la tarjeta de aprobación)`);
    if (!h.descripcion || h.descripcion.length < 20) throw new Error(`${h.nombre}: falta una descripción útil`);
    // OpenAI rechaza el pedido entero si una función describe más de 1024 caracteres: el detalle va en los parámetros.
    if (h.descripcion.length > 1024) throw new Error(`${h.nombre}: la descripción pasa de 1024 caracteres (${h.descripcion.length}); el detalle va en la descripción de cada parámetro`);
    const p = h.parametros || { type: "object", properties: {} };
    if (p.type !== "object") throw new Error(`${h.nombre}: los parámetros tienen que ser un objeto`);
    mapa.set(h.nombre, { modulo: "general", ...h, parametros: { additionalProperties: false, ...p } });
  }

  return {
    todas: () => [...mapa.values()],
    buscar: (nombre) => mapa.get(nombre) || null,
    /** Las que se le ofrecen a este usuario. `puedeEscribir(usuario)` lo decide el adaptador del sistema. */
    paraUsuario(usuario, { puedeEscribir }) {
      return [...mapa.values()].filter((h) =>
        (h.riesgo === "lectura" || puedeEscribir(usuario)) && (!h.permite || h.permite(usuario)));
    },
  };
}

/**
 * Validación de la entrada contra el esquema. Cubre lo que usan los catálogos (tipos, obligatorios, enum,
 * límites de texto y de número, objetos y listas anidados); no es un validador de JSON Schema completo.
 * Devuelve null si está bien, o el texto del problema para devolvérselo al modelo.
 */
function validar(esquema, valor, ruta = "entrada") {
  if (!esquema) return null;
  const tipoDe = (v) => (Array.isArray(v) ? "array" : v === null ? "null" : typeof v);
  const cumple = (tt) => (tt === "integer" ? Number.isInteger(valor) : tt === "number" ? typeof valor === "number" && Number.isFinite(valor) : tipoDe(valor) === tt);
  // `type` puede ser una lista (["string", "integer"]): alcanza con que cumpla uno.
  const tipos = esquema.type === undefined ? [] : [].concat(esquema.type);
  if (tipos.length && !tipos.some(cumple)) return `${ruta} tiene que ser ${tipos.join(" o ")}`;
  const t = tipos.length === 1 ? tipos[0] : tipoDe(valor);
  if (esquema.enum && !esquema.enum.includes(valor)) return `${ruta} tiene que ser uno de: ${esquema.enum.join(", ")}`;
  if (typeof valor === "string") {
    if (esquema.maxLength && valor.length > esquema.maxLength) return `${ruta} supera ${esquema.maxLength} caracteres`;
    if (esquema.minLength && valor.length < esquema.minLength) return `${ruta} es demasiado corto`;
    if (esquema.pattern && !new RegExp(esquema.pattern).test(valor)) return `${ruta} no tiene el formato esperado${esquema.description ? ` (${esquema.description})` : ""}`;
  }
  if (typeof valor === "number") {
    if (esquema.minimum != null && valor < esquema.minimum) return `${ruta} tiene que ser al menos ${esquema.minimum}`;
    if (esquema.maximum != null && valor > esquema.maximum) return `${ruta} tiene que ser como máximo ${esquema.maximum}`;
  }
  if (t === "object") {
    const props = esquema.properties || {};
    for (const k of esquema.required || []) if (valor[k] === undefined || valor[k] === null || valor[k] === "") return `falta ${ruta === "entrada" ? k : `${ruta}.${k}`}`;
    for (const [k, v] of Object.entries(valor)) {
      if (!props[k]) { if (esquema.additionalProperties === false) return `parámetro desconocido: ${k}`; continue; }
      const e = validar(props[k], v, ruta === "entrada" ? k : `${ruta}.${k}`);
      if (e) return e;
    }
  }
  if (t === "array" && esquema.items) {
    if (esquema.maxItems && valor.length > esquema.maxItems) return `${ruta} tiene más de ${esquema.maxItems} elementos`;
    for (let i = 0; i < valor.length; i++) { const e = validar(esquema.items, valor[i], `${ruta}[${i}]`); if (e) return e; }
  }
  return null;
}

module.exports = { crearCatalogo, validar, RUTAS_PROHIBIDAS, EXCEPCIONES_PROHIBIDAS, prohibida, normalizar };
