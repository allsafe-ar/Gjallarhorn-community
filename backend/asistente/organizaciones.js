"use strict";
/**
 * Configuración del asistente POR ORGANIZACIÓN, para la instalación compartida (SaaS). Decisiones de Emiliano
 * (07/12/2026):
 *
 *   1. Una organización cliente usa SOLO su propia clave. Sin configuración propia, el asistente no existe para sus
 *      usuarios: nunca consume la clave de la instalación (la de AllSafe) por accidente. El personal de AllSafe
 *      (usuarios sin organización) sigue con la configuración del .env.
 *   2. La clave va a la base CIFRADA (AES-256-GCM) con una clave maestra que vive solo en el .env
 *      (ASISTENTE_CLAVE_MAESTRA, 32 bytes en hex o base64). En respaldos y exportaciones viaja ilegible, y el
 *      cifrado se ata a la organización (dato asociado): copiar la fila a otra organización no la descifra.
 *      Sin clave maestra, la configuración por organización queda deshabilitada (no se guarda en claro nunca).
 *   3. La carga y la cambia solo el personal administrador de AllSafe. La clave nunca vuelve al navegador: se
 *      muestran los últimos 4 caracteres.
 *
 * 🔒 Solo proveedores con dirección fija (Anthropic, OpenAI, DeepSeek, Grok, Gemini). Un proveedor con dirección
 * libre (Ollama, compatible) haría que el servidor pida a donde diga la base: queda para el .env de una instalación
 * propia, donde lo decide quien administra el servidor.
 */
const crypto = require("crypto");
const { PRESETS } = require("./proveedores");

const PROVEEDORES_ORG = ["anthropic", "openai", "deepseek", "grok", "gemini"];
const ESFUERZOS = ["low", "medium", "high"];

/**
 * Multi-clave (09/12/2026): una fila POR PROVEEDOR por dueño (org_id), no una sola. El dueño puede dejar varias
 * claves cargadas a la vez y el admin activa una (activo=1 en una sola fila; las demás quedan guardadas, cifradas e
 * inactivas, listas para cambiar de proveedor sin volver a cargarlas). Clave primaria compuesta (org_id, proveedor).
 */
const TABLA = `CREATE TABLE IF NOT EXISTS asistente_config_org (
  org_id VARCHAR(64) NOT NULL,
  proveedor VARCHAR(32) NOT NULL,
  modelo VARCHAR(100) NULL,
  clave_cifrada TEXT NOT NULL,
  esfuerzo VARCHAR(16) NOT NULL DEFAULT 'medium',
  usuarios TEXT NULL,
  activo TINYINT NOT NULL DEFAULT 0,
  actualizado_por VARCHAR(190) NULL,
  actualizado DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (org_id, proveedor)
)`;

/**
 * Migración idempotente: instalaciones que ya tenían la tabla con PK solo (org_id) pasan a la PK compuesta,
 * conservando la fila que ya existía (el único proveedor de cada dueño, que sigue activo). Solo altera si hace falta.
 */
async function migrarConfigOrg(qRun) {
  let columnas = [];
  try {
    const res = await qRun(
      `SELECT COLUMN_NAME AS c FROM information_schema.STATISTICS
       WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'asistente_config_org' AND INDEX_NAME = 'PRIMARY'
       ORDER BY SEQ_IN_INDEX`
    );
    // qRun no tiene la misma forma en todos los sistemas: unos devuelven [filas, campos] y otros las filas solas.
    const filas = Array.isArray(res) && Array.isArray(res[0]) ? res[0] : (Array.isArray(res) ? res : []);
    columnas = filas.map((f) => f && (f.c || f.COLUMN_NAME)).filter(Boolean);
  } catch { return; }
  if (columnas.length === 1 && columnas[0] === "org_id") {
    await qRun("ALTER TABLE asistente_config_org DROP PRIMARY KEY, ADD PRIMARY KEY (org_id, proveedor)");
  }
}

/** La clave maestra del .env, o null si falta o es inválida (32 bytes en hex de 64 o en base64). */
function claveMaestra(env = process.env) {
  const t = String(env.ASISTENTE_CLAVE_MAESTRA || "").trim();
  if (!t) return null;
  const b = /^[0-9a-f]{64}$/i.test(t) ? Buffer.from(t, "hex") : Buffer.from(t, "base64");
  return b.length === 32 ? b : null;
}

function cifrar(texto, orgId, maestra) {
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv("aes-256-gcm", maestra, iv);
  c.setAAD(Buffer.from(`asistente:${orgId}`));
  const ct = Buffer.concat([c.update(String(texto), "utf8"), c.final()]);
  return `v1:${iv.toString("base64")}:${c.getAuthTag().toString("base64")}:${ct.toString("base64")}`;
}

function descifrar(guardado, orgId, maestra) {
  const [v, iv, tag, ct] = String(guardado || "").split(":");
  if (v !== "v1" || !iv || !tag || !ct) throw new Error("clave guardada con un formato desconocido");
  const d = crypto.createDecipheriv("aes-256-gcm", maestra, Buffer.from(iv, "base64"));
  d.setAAD(Buffer.from(`asistente:${orgId}`));
  d.setAuthTag(Buffer.from(tag, "base64"));
  return Buffer.concat([d.update(Buffer.from(ct, "base64")), d.final()]).toString("utf8");
}

const listaUsuarios = (v) => (Array.isArray(v) ? v : String(v || "").split(","))
  .map((u) => String(u).trim()).filter(Boolean).slice(0, 200).map((u) => u.slice(0, 190));

/**
 * Valida lo que manda la pantalla. `clave` vacía = conservar la guardada. Devuelve { ok, datos } o { ok:false, error }.
 */
function validar(body, { hayGuardada }) {
  const proveedor = String(body?.proveedor || "").trim().toLowerCase();
  if (!PROVEEDORES_ORG.includes(proveedor)) return { ok: false, error: `Proveedor no permitido (${PROVEEDORES_ORG.join(", ")})` };
  const modelo = String(body?.modelo || "").trim().slice(0, 100);
  if (!modelo && proveedor !== "anthropic") return { ok: false, error: "Elegí el modelo (los nombres cambian seguido; \"Ver modelos\" lista los disponibles)" };
  if (modelo && !/^[\w.:/-]+$/.test(modelo)) return { ok: false, error: "Nombre de modelo inválido" };
  const clave = typeof body?.clave === "string" ? body.clave.trim() : "";
  if (!clave && !hayGuardada) return { ok: false, error: "Falta la clave de API de la organización" };
  if (clave && (clave.length < 20 || clave.length > 300 || /\s/.test(clave))) return { ok: false, error: "La clave de API no tiene un formato válido" };
  const esfuerzo = ESFUERZOS.includes(body?.esfuerzo) ? body.esfuerzo : "medium";
  return { ok: true, datos: { proveedor, modelo, clave, esfuerzo, usuarios: listaUsuarios(body?.usuarios), activo: body?.activo === false ? 0 : 1 } };
}

/**
 * Lectura y escritura de la configuración por organización.
 *   configDe(orgId) -> cfg del proveedor (como configDesdeEntorno) | null si no hay, está inactiva o falta la maestra
 */
function crearConfigOrg({ qRow, qRows, qRun }, { env = process.env, base } = {}) {
  const maestra = () => claveMaestra(env);
  const nombre = () => (env.ASISTENTE_NOMBRE || "Forseti").trim().slice(0, 40);

  // Una fila concreta (dueño + proveedor), o la activa del dueño si no se da proveedor.
  async function fila(orgId, proveedor) {
    if (proveedor) return qRow("SELECT * FROM asistente_config_org WHERE org_id = ? AND proveedor = ?", [String(orgId), String(proveedor)]);
    return qRow("SELECT * FROM asistente_config_org WHERE org_id = ? AND activo = 1 LIMIT 1", [String(orgId)]);
  }

  // Fila de la base -> config del proveedor (con la clave descifrada), o null si no se puede leer.
  function cfgDeFila(orgId, f, m) {
    let clave;
    try { clave = descifrar(f.clave_cifrada, String(orgId), m); }
    catch (e) { console.error(`[asistente] no se pudo descifrar la clave de ${orgId}/${f.proveedor}: ${e.message}`); return null; }
    return {
      proveedor: f.proveedor,
      modelo: f.modelo || (f.proveedor === "anthropic" ? "claude-opus-5-5" : ""),
      url: PRESETS[f.proveedor]?.url || "",
      clave,
      esfuerzo: f.esfuerzo || "medium",
      maxPasos: Number(base?.maxPasos) || Number(env.ASISTENTE_MAX_PASOS) || 15,
      contexto: 32768,
      nombre: base?.nombre || nombre(),
      usuarios: listaUsuarios(f.usuarios),
      organizacion: String(orgId),
      activo: !!Number(f.activo),
    };
  }

  return {
    habilitada: () => !!maestra(),

    /**
     * La config EN USO del dueño: su proveedor activo. Con `proveedor`, la de ese proveedor aunque esté inactivo
     * (para probar o listar modelos de uno recién cargado, antes de activarlo).
     */
    async configDe(orgId, { proveedor } = {}) {
      const m = maestra();
      if (!m || orgId === null || orgId === undefined || orgId === "") return null;
      const f = await fila(orgId, proveedor);
      if (!f) return null;
      return cfgDeFila(orgId, f, m);
    },

    /**
     * Para la pantalla: por dueño, la lista de proveedores cargados (nunca la clave, solo sus últimos 4) y cuál está
     * activo. Map<org_id, { activo: proveedor|null, proveedores: [...] }>.
     */
    async resumen() {
      const m = maestra();
      const filas = await qRows("SELECT org_id, proveedor, modelo, clave_cifrada, esfuerzo, usuarios, activo, actualizado_por, actualizado FROM asistente_config_org ORDER BY org_id, proveedor");
      const r = new Map();
      for (const f of filas) {
        let final = null;
        if (m) { try { final = descifrar(f.clave_cifrada, f.org_id, m).slice(-4); } catch { final = null; } }
        const entrada = r.get(String(f.org_id)) || { activo: null, proveedores: [] };
        const activo = !!Number(f.activo);
        if (activo) entrada.activo = f.proveedor;
        entrada.proveedores.push({ proveedor: f.proveedor, modelo: f.modelo, esfuerzo: f.esfuerzo, usuarios: listaUsuarios(f.usuarios),
          activo, clave: final ? `…${final}` : "(no se puede leer: cambió la clave maestra)", actualizadoPor: f.actualizado_por, actualizado: f.actualizado });
        r.set(String(f.org_id), entrada);
      }
      return r;
    },

    /** Deja un solo proveedor activo para el dueño (los demás a inactivo). `proveedor` null/"" = ninguno (apaga). */
    async soloActivo(orgId, proveedor) {
      if (proveedor) await qRun("UPDATE asistente_config_org SET activo = 0 WHERE org_id = ? AND proveedor <> ?", [String(orgId), String(proveedor)]);
      else await qRun("UPDATE asistente_config_org SET activo = 0 WHERE org_id = ?", [String(orgId)]);
      if (proveedor) await qRun("UPDATE asistente_config_org SET activo = 1 WHERE org_id = ? AND proveedor = ?", [String(orgId), String(proveedor)]);
    },

    async guardar(orgId, body, quien) {
      const m = maestra();
      if (!m) return { ok: false, estado: 503, error: "Falta ASISTENTE_CLAVE_MAESTRA en el .env del servidor: sin ella no se guardan claves" };
      // La clave guardada es la de ESE proveedor (clave vacía = conservar la de ese proveedor, no la de otro).
      const prov = String(body?.proveedor || "").trim().toLowerCase();
      const previa = prov ? await fila(orgId, prov) : null;
      const v = validar(body, { hayGuardada: !!previa });
      if (!v.ok) return { ok: false, estado: 400, error: v.error };
      const d = v.datos;
      let cifrada = previa?.clave_cifrada;
      if (d.clave) cifrada = cifrar(d.clave, String(orgId), m);
      else { try { descifrar(cifrada, String(orgId), m); } catch { return { ok: false, estado: 400, error: "La clave guardada no se puede leer con la clave maestra actual: cargala de nuevo" }; } }
      await qRun(`INSERT INTO asistente_config_org (org_id, proveedor, modelo, clave_cifrada, esfuerzo, usuarios, activo, actualizado_por, actualizado)
                  VALUES (?,?,?,?,?,?,?,?,CURRENT_TIMESTAMP)
                  ON DUPLICATE KEY UPDATE modelo=VALUES(modelo), clave_cifrada=VALUES(clave_cifrada), esfuerzo=VALUES(esfuerzo),
                    usuarios=VALUES(usuarios), activo=VALUES(activo), actualizado_por=VALUES(actualizado_por), actualizado=CURRENT_TIMESTAMP`,
        [String(orgId), d.proveedor, d.modelo || null, cifrada, d.esfuerzo, d.usuarios.join(",") || null, d.activo, quien || null]);
      // Un solo activo por dueño: si este queda activo, los demás proveedores del dueño se desactivan.
      if (d.activo) await qRun("UPDATE asistente_config_org SET activo = 0 WHERE org_id = ? AND proveedor <> ?", [String(orgId), d.proveedor]);
      return { ok: true, claveNueva: !!d.clave, proveedor: d.proveedor, modelo: d.modelo, activo: !!d.activo };
    },

    /** ¿Hay alguna fila guardada (de cualquier proveedor, activa o no)? La de la instalación manda sobre el .env. */
    async existe(orgId) {
      const f = await qRow("SELECT 1 AS hay FROM asistente_config_org WHERE org_id = ? LIMIT 1", [String(orgId)]);
      return !!f;
    },

    /** Borra un proveedor del dueño, o todos si no se da proveedor. */
    async borrar(orgId, proveedor) {
      if (proveedor) await qRun("DELETE FROM asistente_config_org WHERE org_id = ? AND proveedor = ?", [String(orgId), String(proveedor)]);
      else await qRun("DELETE FROM asistente_config_org WHERE org_id = ?", [String(orgId)]);
    },

    /** Tokens del mes en curso por organización (lo que paga cada una). */
    async usoDelMes() {
      const filas = await qRows(`SELECT org_id, SUM(tokens_entrada) AS entrada, SUM(tokens_salida) AS salida, COUNT(*) AS sesiones
        FROM asistente_sesiones WHERE org_id IS NOT NULL AND creada >= DATE_FORMAT(CURRENT_DATE, '%Y-%m-01') GROUP BY org_id`);
      return new Map(filas.map((f) => [String(f.org_id), { entrada: Number(f.entrada) || 0, salida: Number(f.salida) || 0, sesiones: Number(f.sesiones) || 0 }]));
    },

    /** Tokens del mes del personal de la instalación (conversaciones sin organización). */
    async usoInstalacion() {
      const f = await qRow(`SELECT SUM(tokens_entrada) AS entrada, SUM(tokens_salida) AS salida, COUNT(*) AS sesiones
        FROM asistente_sesiones WHERE org_id IS NULL AND creada >= DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')`);
      return { entrada: Number(f?.entrada) || 0, salida: Number(f?.salida) || 0, sesiones: Number(f?.sesiones) || 0 };
    },
  };
}

/** Fila reservada para la configuración de la propia instalación (personal sin organización), cargada desde la pantalla. */
const ORG_INSTALACION = "_instalacion";

module.exports = { ORG_INSTALACION, crearConfigOrg, claveMaestra, cifrar, descifrar, validar, TABLA, migrarConfigOrg, PROVEEDORES_ORG };
