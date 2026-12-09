"use strict";
/**
 * Scripts de campo (Herramientas → Scripts de campo): herramientas que el equipo de soporte o del SOC lleva al
 * equipo del cliente y corre ahí, con la marca de AllSafe · Gjallarhorn. Hoy son tres, en `scripts-campo/`:
 *   - soporte-windows: diagnóstico, mantenimiento y reparación de Windows (PowerShell).
 *   - hardening-windows: auditoría y endurecimiento de Windows con vuelta atrás (PowerShell).
 *   - hardening-linux: auditoría y endurecimiento de Linux con vuelta atrás (bash).
 *
 * Gjallarhorn no los ejecuta ni se conecta al equipo: solo los entrega. Cada uno se baja como un ZIP armado en el
 * momento desde la carpeta (lo que está en el repo es lo que se entrega, sin binarios versionados) y la lista muestra
 * su SHA-256 para que quien lo copia al equipo pueda verificar que no cambió en el camino.
 *
 * No hay datos del cliente ni estado por usuario: son los mismos archivos para todos. La pantalla pide sesión
 * y cada descarga queda en la auditoría con quién y qué versión.
 *
 *   require("./scripts-campo").montar(app, { auth, auditLog });
 */
const fs = require("fs");
const path = require("path");
const zlib = require("zlib");
const crypto = require("crypto");

const RAIZ = path.join(__dirname, "scripts-campo");

/** Catálogo cerrado: el id de la URL nunca se usa para armar una ruta de disco. */
const SCRIPTS = [
  { id: "soporte-windows",   plataforma: "windows", version: "1.0.0",
    nombre: "Soporte técnico de Windows",
    resumen: "Diagnóstico, mantenimiento y reparación: información del equipo, limpieza, SFC, DISM, Windows Update, red e informe HTML." },
  { id: "hardening-windows", plataforma: "windows", version: "1.0.0",
    nombre: "Hardening de Windows",
    resumen: "Auditoría y endurecimiento con vuelta atrás: simula antes de aplicar, respalda cada valor y genera informe HTML y CSV." },
  { id: "hardening-linux",   plataforma: "linux",   version: "1.0.0",
    nombre: "Hardening de Linux",
    resumen: "Auditoría y endurecimiento con vuelta atrás para Debian, Ubuntu y RHEL: sysctl, SSH, permisos y módulos, con respaldo e informe." },
];

/** Archivos de la carpeta, recursivo y ordenado (el ZIP sale igual cada vez). Sin ocultos ni enlaces. */
function listar(dir, base = "") {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
    if (e.name.startsWith(".")) continue;
    const rel = base ? `${base}/${e.name}` : e.name;
    if (e.isDirectory()) out.push(...listar(path.join(dir, e.name), rel));
    else if (e.isFile()) out.push(rel);
  }
  return out;
}

/** ZIP mínimo (deflate, sin cifrado) con fecha fija: el mismo contenido da el mismo SHA-256. */
function armarZip(carpeta, prefijo) {
  const locales = [], centrales = [];
  let offset = 0;
  // 01/01/2026 00:00 en formato DOS.
  const hora = 0, fecha = ((2026 - 1980) << 9) | (1 << 5) | 1;
  for (const rel of listar(carpeta)) {
    const datos = fs.readFileSync(path.join(carpeta, rel));
    const comp = zlib.deflateRawSync(datos, { level: 9 });
    const nombre = Buffer.from(`${prefijo}/${rel}`, "utf8");
    const crc = zlib.crc32(datos) >>> 0;
    const ejecutable = rel.endsWith(".sh");
    const loc = Buffer.alloc(30);
    loc.writeUInt32LE(0x04034b50, 0); loc.writeUInt16LE(20, 4); loc.writeUInt16LE(0x0800, 6); loc.writeUInt16LE(8, 8);
    loc.writeUInt16LE(hora, 10); loc.writeUInt16LE(fecha, 12); loc.writeUInt32LE(crc, 14);
    loc.writeUInt32LE(comp.length, 18); loc.writeUInt32LE(datos.length, 22); loc.writeUInt16LE(nombre.length, 26);
    locales.push(loc, nombre, comp);
    const cen = Buffer.alloc(46);
    cen.writeUInt32LE(0x02014b50, 0); cen.writeUInt16LE((3 << 8) | 20, 4); cen.writeUInt16LE(20, 6); cen.writeUInt16LE(0x0800, 8);
    cen.writeUInt16LE(8, 10); cen.writeUInt16LE(hora, 12); cen.writeUInt16LE(fecha, 14); cen.writeUInt32LE(crc, 16);
    cen.writeUInt32LE(comp.length, 20); cen.writeUInt32LE(datos.length, 24); cen.writeUInt16LE(nombre.length, 28);
    // Permisos Unix en los atributos externos: el .sh sale ejecutable al descomprimir en Linux.
    cen.writeUInt32LE(((ejecutable ? 0o100755 : 0o100644) << 16) >>> 0, 38); cen.writeUInt32LE(offset, 42);
    centrales.push(cen, nombre);
    offset += loc.length + nombre.length + comp.length;
  }
  const dirCentral = Buffer.concat(centrales);
  const fin = Buffer.alloc(22);
  const n = centrales.length / 2;
  fin.writeUInt32LE(0x06054b50, 0); fin.writeUInt16LE(n, 8); fin.writeUInt16LE(n, 10);
  fin.writeUInt32LE(dirCentral.length, 12); fin.writeUInt32LE(offset, 16);
  return Buffer.concat([...locales, dirCentral, fin]);
}

// Se arma una vez por proceso: los scripts cambian solo con un despliegue, que reinicia el proceso.
const cache = new Map();
function paquete(s) {
  if (!cache.has(s.id)) {
    const carpeta = path.join(RAIZ, s.id);
    if (!fs.existsSync(carpeta)) return null;
    const zip = armarZip(carpeta, `Gjallarhorn-${s.id}-${s.version}`);
    cache.set(s.id, { zip, sha256: crypto.createHash("sha256").update(zip).digest("hex"), archivos: listar(carpeta).length,
      nombreArchivo: `Gjallarhorn-${s.id}-${s.version}.zip` });
  }
  return cache.get(s.id);
}

function montar(app, { auth, auditLog }) {
  app.get("/api/scripts-campo", auth, (req, res) => {
    try {
      const scripts = SCRIPTS.map((s) => {
        const p = paquete(s);
        return p ? { ...s, sha256: p.sha256, tamano: p.zip.length, archivos: p.archivos, archivo: p.nombreArchivo } : null;
      }).filter(Boolean);
      res.json({ scripts });
    } catch (e) {
      console.error("[scripts-campo]", e.message);
      res.status(500).json({ error: "No se pudo leer la lista de scripts" });
    }
  });

  app.get("/api/scripts-campo/:id/descarga", auth, async (req, res) => {
    const s = SCRIPTS.find((x) => x.id === req.params.id);
    if (!s) return res.status(404).json({ error: "Script no encontrado" });
    let p;
    try { p = paquete(s); } catch (e) { console.error("[scripts-campo]", e.message); }
    if (!p) return res.status(404).json({ error: "Script no disponible en esta instalación" });
    await auditLog("SCRIPT_CAMPO_DESCARGA", `Script de campo descargado: ${s.nombre} ${s.version} (sha256 ${p.sha256.slice(0, 16)}…)`,
      req.user.username, req.user.role, req.ip, "ok");
    res.setHeader("Content-Type", "application/zip");
    res.setHeader("Content-Disposition", `attachment; filename="${p.nombreArchivo}"`);
    res.setHeader("X-Content-Type-Options", "nosniff");
    res.setHeader("Cache-Control", "no-store");
    res.end(p.zip);
  });
}

module.exports = { montar, SCRIPTS, armarZip, listar };
