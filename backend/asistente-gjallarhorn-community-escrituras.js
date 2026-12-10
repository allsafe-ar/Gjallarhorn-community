"use strict";
/**
 * Escrituras del asistente en Gjallarhorn Community. Nunca se ejecutan solas: el asistente las PROPONE y la persona
 * las aprueba o rechaza en la tarjeta del panel. Usan las mismas rutas que la pantalla, con la sesión de quien lo usa.
 *
 * Adaptadas de la edición Pro (gjallarhorn/backend/asistente-gjallarhorn-escrituras.js), quedándose con las rutas que
 * existen en el monolito Community. Community no tiene tareas de caso, guías de respuesta, firewall, CrowdSec, SIEM,
 * Shuffle, Fleet, GLPI ni playbooks: esas acciones no están. Lo que sube un archivo (analizar correo/archivo, detonar
 * en el sandbox) tampoco: el asistente no sube archivos, trabaja sobre lo ya analizado.
 *
 * Trabajo documental del SOC (casos, notas, observables, vínculo con análisis) sin efecto afuera; más la investigación
 * de indicadores y las acciones de Velociraptor, que sí tocan servicios de la organización y llevan `aviso`.
 */

const obj = (properties, required) => ({ type: "object", properties, ...(required ? { required } : {}) });
const ID_CASO = { type: "string", maxLength: 64, description: "Id del caso (lo da casos_listar o caso_detalle)." };
const SEVERIDAD = { type: "string", enum: ["low", "medium", "high", "critical"], description: "Severidad: low, medium, high o critical." };
const ESTADO = { type: "string", enum: ["open", "investigating", "resolved", "closed"],
  description: "Estado: open (abierto), investigating (en investigación), resolved (resuelto) o closed (cerrado)." };
const TLP = { type: "integer", minimum: 0, maximum: 4, description: "TLP: 0 blanco/claro, 1 verde, 2 ámbar, 3 ámbar estricto, 4 rojo." };
const ANALISIS = { type: "string", enum: ["ioc", "file", "email", "sandbox"], description: "Tipo de análisis: ioc, file (archivo), email (correo) o sandbox." };
const definidos = (e, campos) => campos.filter((k) => e[k] !== undefined);
const corto = (s, n = 80) => { const t = String(s ?? "").replace(/\s+/g, " ").trim(); return t.length > n ? `${t.slice(0, n - 1)}…` : t; };
/** Los ids son UUID: en la tarjeta va el comienzo, como en la pantalla. */
const idc = (id) => String(id ?? "").slice(0, 8);
const SOLO_ADMIN = (u) => u.role === "admin";

const E = (h) => ({ modulo: "incidentes", riesgo: "escritura", ...h });

const ESCRITURAS = [
  E({ nombre: "caso_crear", metodo: "POST", ruta: "/api/cases",
    descripcion: "Abre un caso de incidente nuevo: título, descripción, severidad, responsable, etiquetas y TLP. Puede nacer vinculado a un análisis ya hecho (IOC, archivo, correo o sandbox); si ese análisis ya tiene caso, la API lo avisa con el caso existente. Requiere la aprobación de la persona.",
    parametros: obj({
      title: { type: "string", minLength: 3, maxLength: 200, description: "Título del caso." },
      description: { type: "string", maxLength: 8000, description: "Descripción: qué pasó, alcance y evidencia (markdown)." },
      severity: SEVERIDAD,
      assigned_to: { type: "string", maxLength: 64, description: "Usuario responsable (usuario de usuarios_asignables)." },
      tags: { type: "array", maxItems: 20, items: { type: "string", maxLength: 40 } },
      tlp: TLP,
      analysisType: ANALISIS,
      analysisId: { type: "string", maxLength: 64, description: "Id del análisis a vincular (junto con analysisType)." },
    }, ["title"]),
    resumir: (e) => `Abrir el caso "${corto(e.title)}" (${e.severity || "medium"}${e.assigned_to ? `, asignado a ${e.assigned_to}` : ""})`,
    destino: (e, r) => r?.id ? { tipo: "caso", id: String(r.id), detalle: corto(e.title, 60) } : null }),

  E({ nombre: "caso_modificar", metodo: "PATCH", ruta: "/api/cases/:id",
    descripcion: "Modifica un caso: título, descripción, severidad, estado, responsable, etiquetas o TLP. Solo los campos que se pasen. Requiere la aprobación de la persona.",
    parametros: obj({
      id: ID_CASO,
      title: { type: "string", minLength: 3, maxLength: 200 },
      description: { type: "string", maxLength: 8000 },
      severity: SEVERIDAD, status: ESTADO,
      assigned_to: { type: "string", maxLength: 64, description: "Username del responsable; cadena vacía para quitarlo." },
      tags: { type: "array", maxItems: 20, items: { type: "string", maxLength: 40 } },
      tlp: TLP,
    }, ["id"]),
    resumir: (e) => {
      const campos = definidos(e, ["title", "description", "severity", "status", "assigned_to", "tags", "tlp"]);
      const partes = campos.map((k) => k === "status" ? `estado ${e.status}` : k === "severity" ? `severidad ${e.severity}`
        : k === "assigned_to" ? (e.assigned_to ? `asignar a ${e.assigned_to}` : "quitar responsable") : k);
      return `Modificar el caso ${idc(e.id)}: ${partes.join(", ") || "sin cambios"}`;
    },
    destino: (e) => ({ tipo: "caso", id: String(e.id), detalle: e.title ? corto(e.title, 60) : undefined }) }),

  E({ nombre: "caso_nota_agregar", metodo: "POST", ruta: "/api/cases/:id/notes",
    descripcion: "Agrega una nota a un caso (hallazgos, decisiones, contacto con el usuario afectado). Queda con el nombre de la persona y en la actividad del caso. Requiere la aprobación de la persona.",
    parametros: obj({ id: ID_CASO, content: { type: "string", minLength: 3, maxLength: 8000, description: "Texto de la nota (markdown)." } }, ["id", "content"]),
    resumir: (e) => `Agregar una nota al caso ${idc(e.id)}: "${corto(e.content)}"`,
    destino: (e) => ({ tipo: "caso", id: String(e.id) }) }),

  E({ nombre: "caso_observable_agregar", metodo: "POST", ruta: "/api/cases/:id/observables",
    descripcion: "Agrega un observable a un caso (IP, dominio, URL, hash, correo, archivo, equipo, usuario u otro) y opcionalmente lo marca como IOC. Solo lo registra en el caso: no bloquea ni consulta nada afuera. Requiere la aprobación de la persona.",
    parametros: obj({
      id: ID_CASO,
      obs_type: { type: "string", enum: ["ip", "domain", "url", "hash", "email", "filename", "hostname", "user", "other"] },
      value: { type: "string", minLength: 1, maxLength: 500 },
      is_ioc: { type: "boolean", description: "true si es un indicador de compromiso confirmado." },
      description: { type: "string", maxLength: 1000 },
    }, ["id", "obs_type", "value"]),
    resumir: (e) => `Agregar al caso ${idc(e.id)} el observable ${e.obs_type} ${corto(e.value, 60)}${e.is_ioc ? " como IOC" : ""}`,
    destino: (e) => ({ tipo: "caso", id: String(e.id) }) }),

  E({ nombre: "caso_vincular_analisis", metodo: "POST", ruta: "/api/cases/:id/analyses",
    descripcion: "Vincula a un caso un análisis ya hecho (investigación de IOC, archivo, correo o sandbox), para que aparezca en el caso y en su informe. Requiere la aprobación de la persona.",
    parametros: obj({ id: ID_CASO, analysisType: ANALISIS, analysisId: { type: "string", maxLength: 64 } }, ["id", "analysisType", "analysisId"]),
    resumir: (e) => `Vincular al caso ${idc(e.id)} el análisis ${e.analysisType} ${idc(e.analysisId)}`,
    destino: (e) => ({ tipo: "caso", id: String(e.id) }) }),

  // ── Borrados: destructivos, cada uno con su tarjeta ────────────────────────────────────────────────────────────
  // El caso entero NO: DELETE /api/cases/:id es solo de administración (adminOnly).
  E({ nombre: "caso_nota_eliminar", riesgo: "destructiva", metodo: "DELETE", ruta: "/api/cases/:id/notes/:noteId",
    descripcion: "Elimina una nota de un caso. No se puede deshacer. Requiere la aprobación de la persona.",
    parametros: obj({ id: ID_CASO, noteId: { type: "string", maxLength: 64 } }, ["id", "noteId"]),
    resumir: (e) => `Eliminar la nota ${idc(e.noteId)} del caso ${idc(e.id)}`,
    destino: (e) => ({ tipo: "caso", id: String(e.id) }) }),
  E({ nombre: "caso_observable_eliminar", riesgo: "destructiva", metodo: "DELETE", ruta: "/api/cases/:id/observables/:obsId",
    descripcion: "Elimina un observable de un caso. No se puede deshacer. Requiere la aprobación de la persona.",
    parametros: obj({ id: ID_CASO, obsId: { type: "string", maxLength: 64 } }, ["id", "obsId"]),
    resumir: (e) => `Eliminar el observable ${idc(e.obsId)} del caso ${idc(e.id)}`,
    destino: (e) => ({ tipo: "caso", id: String(e.id) }) }),
  E({ nombre: "caso_desvincular_analisis", riesgo: "destructiva", metodo: "DELETE", ruta: "/api/cases/:id/analyses/:analysisType/:analysisId",
    descripcion: "Quita de un caso el vínculo con un análisis (el análisis no se borra). Requiere la aprobación de la persona.",
    parametros: obj({ id: ID_CASO, analysisType: ANALISIS, analysisId: { type: "string", maxLength: 64 } }, ["id", "analysisType", "analysisId"]),
    resumir: (e) => `Desvincular del caso ${idc(e.id)} el análisis ${e.analysisType} ${idc(e.analysisId)}`,
    destino: (e) => ({ tipo: "caso", id: String(e.id) }) }),
];

// ── Acciones con efecto afuera (llevan `aviso`, la tarjeta lo muestra destacado antes de aprobar) ───────────────────
const A = (h) => ({ modulo: h.modulo || "soc", riesgo: h.metodo === "DELETE" ? "destructiva" : "escritura", ...h });

const ACCIONES = [
  A({ nombre: "ioc_investigar", modulo: "threat_intel", metodo: "POST", ruta: "/api/ioc/investigate",
    descripcion: "Investiga un indicador (IP, dominio, URL, hash o correo) en las fuentes de inteligencia configuradas y guarda el resultado con veredicto y puntaje. Antes de repetir, mirar ioc_historial. Requiere la aprobación de la persona.",
    parametros: obj({ ioc: { type: "string", minLength: 3, maxLength: 500 } }, ["ioc"]),
    aviso: "Consulta el indicador en servicios externos (VirusTotal, AbuseIPDB, OTX y otros) con las claves configuradas.",
    resumir: (e) => `Investigar el indicador ${corto(e.ioc, 80)}` }),
  A({ nombre: "velociraptor_caceria", metodo: "POST", ruta: "/api/soc/velociraptor/hunts",
    descripcion: "Crea una cacería (hunt) de Velociraptor: corre un artefacto en los equipos, filtrando por sistema operativo o etiquetas. Con iniciar=false queda en borrador para revisarla. Requiere la aprobación de la persona.",
    parametros: obj({
      artifact: { type: "string", maxLength: 200, description: "Artefacto de Velociraptor, por ejemplo Windows.Detection.Yara.Process." },
      description: { type: "string", maxLength: 300 },
      iniciar: { type: "boolean", description: "true la arranca ya; false la deja en borrador." },
      sistema: { type: "string", enum: ["windows", "linux", "darwin"], description: "Solo equipos de ese sistema (vacío: todos)." },
      etiquetas: { type: "array", maxItems: 10, items: { type: "string", maxLength: 40 } },
      dias: { type: "integer", minimum: 1, maximum: 30, description: "Días que queda activa (por defecto 7)." },
    }, ["artifact"]),
    aviso: "Ejecuta el artefacto en los equipos reales que coincidan con el filtro.",
    resumir: (e) => `${e.iniciar ? "Lanzar" : "Crear en borrador"} una cacería de Velociraptor con ${e.artifact} en ${e.sistema || "todos los equipos"}${e.etiquetas?.length ? ` (etiquetas ${e.etiquetas.join(", ")})` : ""}` }),
  A({ nombre: "velociraptor_caceria_estado", metodo: "POST", ruta: "/api/soc/velociraptor/hunts/:huntId/estado",
    descripcion: "Arranca (RUNNING), pausa (PAUSED) o detiene (STOPPED) una cacería de Velociraptor. Requiere la aprobación de la persona.",
    parametros: obj({ huntId: { type: "string", maxLength: 40, description: "Id de la cacería (H.XXXX)." }, estado: { type: "string", enum: ["RUNNING", "PAUSED", "STOPPED"] } }, ["huntId", "estado"]),
    aviso: "Cambia una cacería real: arrancarla ejecuta el artefacto en los equipos.",
    resumir: (e) => `Pasar la cacería ${e.huntId} a ${e.estado}` }),
  A({ nombre: "velociraptor_recolectar", metodo: "POST", ruta: "/api/soc/velociraptor/collect",
    descripcion: "Recolecta un artefacto en UN equipo con Velociraptor (por ejemplo Hayabusa en el equipo bajo investigación); el equipo sale de velociraptor_equipos. Requiere la aprobación de la persona.",
    parametros: obj({ equipo: { type: "string", maxLength: 64, description: "Id del equipo en Velociraptor (C.xxxx)." }, artifact: { type: "string", maxLength: 200 } }, ["equipo", "artifact"]),
    renombrar: { equipo: "clientId" },
    aviso: "Ejecuta el artefacto en un equipo real.",
    resumir: (e) => `Recolectar ${e.artifact} en el equipo ${e.equipo} con Velociraptor` }),

  // Exportar a TheHive (solo si la plataforma está configurada; si no, la API avisa que no lo está).
  A({ nombre: "ioc_caso_thehive", metodo: "POST", ruta: "/api/ioc/:id/create-case",
    descripcion: "Abre en TheHive un caso con una investigación de IOC ya hecha. Para un caso local usar caso_crear con analysisType ioc. Requiere la aprobación de la persona.",
    parametros: obj({ id: { type: "string", maxLength: 64, description: "Id de la investigación (de ioc_historial)." } }, ["id"]),
    aviso: "Crea el caso en TheHive, fuera de Gjallarhorn (necesita TheHive configurado).",
    resumir: (e) => `Abrir en TheHive un caso con la investigación ${idc(e.id)}` }),
  A({ nombre: "correo_caso_thehive", metodo: "POST", ruta: "/api/emails/:id/create-case",
    descripcion: "Abre en TheHive un caso con un análisis de correo ya hecho. Requiere la aprobación de la persona.",
    parametros: obj({ id: { type: "string", maxLength: 64, description: "Id del análisis de correo (de correos_historial)." } }, ["id"]),
    aviso: "Crea el caso en TheHive, fuera de Gjallarhorn (necesita TheHive configurado).",
    resumir: (e) => `Abrir en TheHive un caso con el análisis de correo ${idc(e.id)}` }),
  A({ nombre: "archivo_caso_thehive", metodo: "POST", ruta: "/api/files/:id/create-case",
    descripcion: "Abre en TheHive un caso con un análisis de archivo ya hecho. Requiere la aprobación de la persona.",
    parametros: obj({ id: { type: "string", maxLength: 64, description: "Id del análisis de archivo (de archivos_historial)." } }, ["id"]),
    aviso: "Crea el caso en TheHive, fuera de Gjallarhorn (necesita TheHive configurado).",
    resumir: (e) => `Abrir en TheHive un caso con el análisis de archivo ${idc(e.id)}` }),
  A({ nombre: "sandbox_caso_thehive", modulo: "sandbox", metodo: "POST", ruta: "/api/sandbox/:id/create-case", permite: SOLO_ADMIN,
    descripcion: "Abre un caso con una detonación del sandbox ya terminada. Requiere la aprobación de la persona.",
    parametros: obj({ id: { type: "string", maxLength: 64, description: "Id del envío al sandbox (de sandbox_historial)." } }, ["id"]),
    aviso: "Crea el caso a partir de la detonación (necesita el análisis terminado).",
    resumir: (e) => `Abrir un caso con la detonación ${idc(e.id)}` }),
];

module.exports = { ESCRITURAS: [...ESCRITURAS, ...ACCIONES] };
