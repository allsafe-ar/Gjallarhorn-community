"use strict";
/**
 * Registro completo de cada sesión del asistente: quién la abrió, desde qué pantalla, cada mensaje (incluidas
 * las llamadas a herramientas) y cada acción con su resultado.
 *
 * 🔑 Las acciones del asistente quedan además en el registro propio del sistema, porque pasan por su API con
 * la sesión del usuario. Estas tablas agregan lo que ese registro no sabe: que fue el asistente y por qué.
 *
 * ⚠️ SQL portable MariaDB (VMs) y MySQL 8 (producción): JSON en LONGTEXT, sin funciones JSON del motor.
 */

const { TABLA: TABLA_CONFIG_ORG, migrarConfigOrg } = require("./organizaciones");

const TABLAS = [
  `CREATE TABLE IF NOT EXISTS asistente_sesiones (
    id VARCHAR(36) PRIMARY KEY,
    user_id VARCHAR(64) NOT NULL,
    username VARCHAR(190) NULL,
    client_id VARCHAR(64) NULL,
    org_id VARCHAR(64) NULL,
    sistema VARCHAR(32) NOT NULL,
    proveedor VARCHAR(32) NULL,
    modelo VARCHAR(100) NULL,
    titulo VARCHAR(200) NULL,
    contexto LONGTEXT NULL,
    pendientes LONGTEXT NULL,
    estado VARCHAR(32) NOT NULL DEFAULT 'abierta',
    tokens_entrada INT NOT NULL DEFAULT 0,
    tokens_salida INT NOT NULL DEFAULT 0,
    tokens_cache INT NOT NULL DEFAULT 0,
    creada DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    actualizada DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_asis_ses_usuario (user_id, creada),
    INDEX idx_asis_ses_cliente (client_id, creada)
  )`,
  `CREATE TABLE IF NOT EXISTS asistente_mensajes (
    id VARCHAR(36) PRIMARY KEY,
    sesion_id VARCHAR(36) NOT NULL,
    orden INT NOT NULL,
    rol VARCHAR(16) NOT NULL,
    contenido LONGTEXT NOT NULL,
    creado DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_asis_msj_sesion (sesion_id, orden)
  )`,
  `CREATE TABLE IF NOT EXISTS asistente_acciones (
    id VARCHAR(36) PRIMARY KEY,
    sesion_id VARCHAR(36) NOT NULL,
    herramienta VARCHAR(64) NOT NULL,
    metodo VARCHAR(8) NULL,
    ruta VARCHAR(255) NULL,
    parametros LONGTEXT NULL,
    riesgo VARCHAR(16) NOT NULL,
    estado VARCHAR(16) NOT NULL,
    aprobada_por VARCHAR(190) NULL,
    codigo INT NULL,
    resumen VARCHAR(500) NULL,
    creada DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_asis_acc_sesion (sesion_id, creada)
  )`,
];

async function prepararEsquema(qRun) {
  for (const sql of TABLAS) await qRun(sql);
  await qRun(TABLA_CONFIG_ORG);
  // Multi-clave (09/12/2026): PK compuesta (org_id, proveedor) en instalaciones que tenían PK solo (org_id).
  await Promise.resolve(migrarConfigOrg(qRun)).catch(() => {});
  // Cambios propuestos esperando la aprobación de la persona (04/12/2026). En instalaciones que ya tenían la tabla.
  await Promise.resolve(qRun("ALTER TABLE asistente_sesiones ADD COLUMN pendientes LONGTEXT NULL")).catch(() => {});
  // Qué organización pagó la sesión (su clave propia), para medir el consumo de cada una (07/12/2026).
  await Promise.resolve(qRun("ALTER TABLE asistente_sesiones ADD COLUMN org_id VARCHAR(64) NULL")).catch(() => {});
  await Promise.resolve(qRun("ALTER TABLE asistente_sesiones ADD INDEX idx_asis_ses_org (org_id, creada)")).catch(() => {});
}

function crearRegistro({ qRow, qRows, qRun, uuidv4 }) {
  const json = (v) => JSON.stringify(v ?? null);

  return {
    async crearSesion({ usuario, clientId, orgId, sistema, proveedor, modelo, contexto }) {
      const id = uuidv4();
      await qRun(`INSERT INTO asistente_sesiones (id, user_id, username, client_id, org_id, sistema, proveedor, modelo, contexto)
                  VALUES (?,?,?,?,?,?,?,?,?)`,
        [id, String(usuario.id), usuario.username || null, clientId || null, orgId || null, sistema, proveedor || null, modelo || null, json(contexto)]);
      return id;
    },
    async sesion(id) {
      return qRow("SELECT * FROM asistente_sesiones WHERE id = ?", [id]);
    },
    async sesionesDe(userId, limite = 50) {
      const n = Math.max(1, Math.min(200, Number(limite) || 50));
      return qRows(`SELECT id, client_id, titulo, estado, proveedor, modelo, tokens_entrada, tokens_salida, creada, actualizada
                    FROM asistente_sesiones WHERE user_id = ? ORDER BY actualizada DESC LIMIT ${n}`, [String(userId)]);
    },
    async mensajes(sesionId) {
      const filas = await qRows("SELECT rol, contenido FROM asistente_mensajes WHERE sesion_id = ? ORDER BY orden", [sesionId]);
      return filas.map((f) => { try { return JSON.parse(f.contenido); } catch { return null; } }).filter(Boolean);
    },
    async acciones(sesionId) {
      return qRows(`SELECT herramienta, metodo, ruta, parametros, riesgo, estado, aprobada_por, codigo, resumen, creada
                    FROM asistente_acciones WHERE sesion_id = ? ORDER BY creada`, [sesionId]);
    },
    /** Devuelve una función que agrega mensajes en orden a partir del último guardado. */
    async escritorDeMensajes(sesionId) {
      const fila = await qRow("SELECT COALESCE(MAX(orden), 0) AS n FROM asistente_mensajes WHERE sesion_id = ?", [sesionId]);
      let orden = Number(fila?.n || 0);
      return async (m) => {
        orden += 1;
        await qRun("INSERT INTO asistente_mensajes (id, sesion_id, orden, rol, contenido) VALUES (?,?,?,?,?)",
          [uuidv4(), sesionId, orden, m.rol, json(m)]);
      };
    },
    async accion(sesionId, a) {
      await qRun(`INSERT INTO asistente_acciones (id, sesion_id, herramienta, metodo, ruta, parametros, riesgo, estado, aprobada_por, codigo, resumen)
                  VALUES (?,?,?,?,?,?,?,?,?,?,?)`,
        [uuidv4(), sesionId, String(a.herramienta).slice(0, 64), a.metodo || null, a.ruta || null, json(a.entrada),
         a.riesgo || "-", a.estado, a.aprobadaPor || null, a.codigo ?? null, a.resumen ? String(a.resumen).slice(0, 500) : null]);
    },
    async cerrarTurno(sesionId, { uso, estado, titulo, pendientes }) {
      await qRun(`UPDATE asistente_sesiones SET tokens_entrada = tokens_entrada + ?, tokens_salida = tokens_salida + ?,
                  tokens_cache = tokens_cache + ?, estado = ?, titulo = COALESCE(titulo, ?), pendientes = ?, actualizada = CURRENT_TIMESTAMP WHERE id = ?`,
        [uso.entrada || 0, uso.salida || 0, (uso.cacheLeida || 0) + (uso.cacheEscrita || 0), estado, titulo ? String(titulo).slice(0, 200) : null,
         pendientes && pendientes.length ? json(pendientes) : null, sesionId]);
    },
    async descartarPendientes(sesionId) {
      await qRun("UPDATE asistente_sesiones SET pendientes = NULL, estado = 'abierta' WHERE id = ?", [sesionId]);
    },
  };
}

module.exports = { prepararEsquema, crearRegistro, TABLAS };
