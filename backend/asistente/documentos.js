"use strict";
/**
 * Texto de los documentos del sistema (PDF, Word, PowerPoint, texto plano), para que el asistente pueda leerlos.
 *
 * - PDF con `unpdf` (pdf.js empaquetado para servidor, sin dependencias). Se carga recién al leer el primer PDF,
 *   así el sistema arranca aunque no esté instalado.
 * - Word (.docx) y PowerPoint (.pptx) son ZIP con XML: se leen con zlib de Node, sin librerías.
 * - Imágenes y PDF escaneados no tienen texto: se avisa en vez de devolver vacío (no hay reconocimiento óptico).
 *
 * 🔑 El texto se entrega por partes (`desde`, `cantidad`): una política de 30 páginas no entra entera en el
 * contexto de un modelo chico, y el modelo pide la parte siguiente si la necesita.
 */

const zlib = require("zlib");
const crypto = require("crypto");

const MAX_PARTE = 20000;

// ── ZIP mínimo (solo lectura, métodos 0 y 8) ───────────────────────────────────────────────────────────────────
function leerZip(buf) {
  // Fin del directorio central: firma 0x06054b50, buscada desde el final (puede haber comentario).
  let fin = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) if (buf.readUInt32LE(i) === 0x06054b50) { fin = i; break; }
  if (fin < 0) throw new Error("no es un ZIP válido");
  const total = buf.readUInt16LE(fin + 10);
  let p = buf.readUInt32LE(fin + 16);
  const archivos = new Map();
  for (let n = 0; n < total; n++) {
    if (buf.readUInt32LE(p) !== 0x02014b50) throw new Error("directorio del ZIP dañado");
    const metodo = buf.readUInt16LE(p + 10);
    const comprimido = buf.readUInt32LE(p + 20);
    const largoNombre = buf.readUInt16LE(p + 28), largoExtra = buf.readUInt16LE(p + 30), largoComent = buf.readUInt16LE(p + 32);
    const local = buf.readUInt32LE(p + 42);
    const nombre = buf.toString("utf8", p + 46, p + 46 + largoNombre);
    archivos.set(nombre, () => {
      const ini = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28);
      const datos = buf.subarray(ini, ini + comprimido);
      if (metodo === 0) return datos;
      if (metodo === 8) return zlib.inflateRawSync(datos, { maxOutputLength: 64 * 1024 * 1024 });
      throw new Error(`método de compresión ${metodo} no soportado`);
    });
    p += 46 + largoNombre + largoExtra + largoComent;
  }
  return archivos;
}

const ENTIDADES = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" };
function desescapar(s) {
  return s.replace(/&(#x[0-9a-f]+|#\d+|\w+);/gi, (m, e) => {
    if (e[0] === "#") return String.fromCodePoint(e[1].toLowerCase() === "x" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10));
    return ENTIDADES[e] ?? m;
  });
}

/** Texto de un XML de Office: párrafos en líneas, celdas de tabla separadas, sin etiquetas. */
function textoDeXmlOffice(xml) {
  return desescapar(xml
    .replace(/<w:tab\/>|<a:tab\/>/g, "\t")
    .replace(/<w:br\/>|<a:br\/>/g, "\n")
    .replace(/<\/w:tc>/g, " | ")
    .replace(/<\/w:p>|<\/a:p>/g, "\n")
    .replace(/<[^>]+>/g, ""))
    .replace(/[ \t]+\n/g, "\n").replace(/\n{3,}/g, "\n\n").trim();
}

function textoDocx(buf) {
  const zip = leerZip(buf);
  const partes = ["word/document.xml", ...[...zip.keys()].filter((k) => /^word\/(header|footer|footnotes)\d*\.xml$/.test(k)).sort()];
  return partes.filter((k) => zip.has(k)).map((k) => textoDeXmlOffice(zip.get(k)().toString("utf8"))).filter(Boolean).join("\n\n");
}

function textoPptx(buf) {
  const zip = leerZip(buf);
  const num = (k) => Number(k.match(/(\d+)\.xml$/)[1]);
  const diapos = [...zip.keys()].filter((k) => /^ppt\/slides\/slide\d+\.xml$/.test(k)).sort((a, b) => num(a) - num(b));
  return diapos.map((k, i) => `[Diapositiva ${i + 1}]\n${textoDeXmlOffice(zip.get(k)().toString("utf8"))}`).join("\n\n");
}

let unpdf = null;
async function textoPdf(buf) {
  if (!unpdf) unpdf = await import("unpdf");
  const pdf = await unpdf.getDocumentProxy(new Uint8Array(buf));
  const { totalPages, text } = await unpdf.extractText(pdf, { mergePages: false });
  const paginas = Array.isArray(text) ? text : [text];
  return { texto: paginas.map((t, i) => `[Página ${i + 1}]\n${String(t).trim()}`).join("\n\n"), paginas: totalPages };
}

function tipoDe(nombre = "", mime = "") {
  const ext = String(nombre).toLowerCase().split(".").pop();
  const m = String(mime).toLowerCase();
  if (m === "application/pdf" || ext === "pdf") return "pdf";
  if (m.includes("wordprocessingml") || ext === "docx") return "docx";
  if (m.includes("presentationml") || ext === "pptx") return "pptx";
  if (m.startsWith("text/") || ["txt", "md", "csv", "json", "xml", "html", "htm", "log"].includes(ext)) return "texto";
  if (m.startsWith("image/") || ["png", "jpg", "jpeg", "gif", "webp", "bmp"].includes(ext)) return "imagen";
  if (ext === "doc" || ext === "xls" || ext === "ppt") return "office_viejo";
  return "otro";
}

// Caché chica por contenido: el modelo suele pedir varias partes del mismo documento seguidas.
const cache = new Map();
const MAX_CACHE = 20;

/** Extrae el texto completo. Devuelve { texto, paginas?, tipo } o { aviso, tipo } si no tiene texto legible. */
async function extraerTexto({ nombre, mime, base64 }) {
  const b64 = String(base64 || "").replace(/^data:[^,]*,/, "");
  const clave = crypto.createHash("sha256").update(b64).digest("hex");
  if (cache.has(clave)) return cache.get(clave);
  const tipo = tipoDe(nombre, mime);
  const buf = Buffer.from(b64, "base64");
  let r;
  if (tipo === "pdf") {
    const { texto, paginas } = await textoPdf(buf);
    r = texto.replace(/\[Página \d+\]\s*/g, "").trim()
      ? { tipo, texto, paginas }
      : { tipo, paginas, aviso: "El PDF no tiene texto (parece escaneado). Sin reconocimiento óptico no se puede leer." };
  } else if (tipo === "docx") r = { tipo, texto: textoDocx(buf) };
  else if (tipo === "pptx") r = { tipo, texto: textoPptx(buf) };
  else if (tipo === "texto") {
    let t = buf.toString("utf8");
    if (/^html?$/.test(String(nombre).toLowerCase().split(".").pop()) || String(mime).includes("html")) t = desescapar(t.replace(/<(script|style)[\s\S]*?<\/\1>/gi, "").replace(/<[^>]+>/g, " ")).replace(/\s+\n/g, "\n");
    r = { tipo, texto: t };
  } else if (tipo === "imagen") r = { tipo, aviso: "Es una imagen: no tiene texto que leer." };
  else if (tipo === "office_viejo") r = { tipo, aviso: "Formato de Office anterior a 2007 (.doc, .xls, .ppt): no se puede leer. Pedí que se suba en .docx o PDF." };
  else r = { tipo, aviso: `No sé leer este tipo de archivo (${mime || nombre}).` };
  cache.set(clave, r);
  if (cache.size > MAX_CACHE) cache.delete(cache.keys().next().value);
  return r;
}

/** Una parte del texto, lista para el modelo. */
async function parte({ nombre, mime, base64 }, { desde = 0, cantidad = MAX_PARTE } = {}) {
  const r = await extraerTexto({ nombre, mime, base64 });
  if (!r.texto) return { archivo: nombre, tipo: r.tipo, paginas: r.paginas, aviso: r.aviso };
  const ini = Math.max(0, Number(desde) || 0);
  const n = Math.min(MAX_PARTE, Math.max(1000, Number(cantidad) || MAX_PARTE));
  const texto = r.texto.slice(ini, ini + n);
  const fin = ini + texto.length;
  return {
    archivo: nombre, tipo: r.tipo, paginas: r.paginas, totalCaracteres: r.texto.length, desde: ini, hasta: fin,
    ...(fin < r.texto.length ? { siguiente: fin, nota: `Hay más texto: pedí desde=${fin} para seguir.` } : {}),
    texto,
  };
}

module.exports = { extraerTexto, parte, leerZip, textoDeXmlOffice, tipoDe, MAX_PARTE };
