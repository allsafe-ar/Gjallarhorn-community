/**
 * Pedidos al backend del asistente. La respuesta del mensaje viene en vivo (SSE sobre un POST), así que no se
 * puede usar EventSource: se lee el cuerpo del fetch por partes.
 */
import type { ConfigAsistente, ContextoPantalla, Destino, EstadoAsistente, Propuesta, SesionResumen } from './tipos'

export type EventoAsistente =
  | { tipo: 'texto'; delta: string }
  | { tipo: 'herramienta'; nombre: string; modulo?: string; escritura?: boolean; pantalla?: boolean }
  | { tipo: 'resultado'; nombre: string; ok: boolean; estado: number; escritura?: boolean }
  | { tipo: 'cambios'; cantidad: number }
  | { tipo: 'hecho'; destino: Destino }
  | { tipo: 'pantalla'; nombre: string; entrada: Record<string, unknown> }
  | { tipo: 'aviso'; texto: string }
  | { tipo: 'aprobacion'; propuestas: Propuesta[] }
  | { tipo: 'fin'; motivo: string; texto: string; pasos: number }
  | { tipo: 'error'; error: string }

function cabeceras(cfg: ConfigAsistente): Record<string, string> {
  const t = cfg.token()
  return { 'Content-Type': 'application/json', 'X-Lang': cfg.idioma(), ...(t ? { Authorization: `Bearer ${t}` } : {}) }
}

async function pedir<T>(cfg: ConfigAsistente, ruta: string, init: RequestInit = {}): Promise<T> {
  const r = await fetch(`${cfg.base || '/api'}/asistente${ruta}`, { ...init, headers: cabeceras(cfg) })
  if (r.status === 401) cfg.alExpirar?.()
  const j = await r.json().catch(() => ({}))
  if (!r.ok) throw new Error(j.error || `HTTP ${r.status}`)
  return j as T
}

export const estado = (cfg: ConfigAsistente) => pedir<EstadoAsistente>(cfg, '/estado')
export const sesiones = (cfg: ConfigAsistente) => pedir<{ sesiones: SesionResumen[] }>(cfg, '/sesiones?limite=30')
export const sesion = (cfg: ConfigAsistente, id: string) =>
  pedir<{ mensajes: { rol: 'usuario' | 'asistente'; texto: string; herramientas?: string[] }[] }>(cfg, `/sesiones/${encodeURIComponent(id)}`)
export const abrirSesion = (cfg: ConfigAsistente, contexto: ContextoPantalla) =>
  pedir<{ id: string }>(cfg, '/sesiones', { method: 'POST', body: JSON.stringify({ contexto }) })
export const cortar = (cfg: ConfigAsistente, id: string) =>
  pedir<{ ok: boolean }>(cfg, `/sesiones/${encodeURIComponent(id)}/cortar`, { method: 'POST' })

/** Lee una respuesta en vivo (SSE sobre POST) y entrega cada evento. */
async function leerEventos(cfg: ConfigAsistente, r: Response, alEvento: (e: EventoAsistente) => void) {
  if (r.status === 401) cfg.alExpirar?.()
  if (!r.ok || !r.body) {
    const j = await r.json().catch(() => ({}))
    throw new Error(j.error || `HTTP ${r.status}`)
  }
  const lector = r.body.getReader()
  const dec = new TextDecoder()
  let buf = ''
  for (;;) {
    const { value, done } = await lector.read()
    if (done) break
    buf += dec.decode(value, { stream: true })
    let i
    while ((i = buf.indexOf('\n\n')) >= 0) {
      const bloque = buf.slice(0, i)
      buf = buf.slice(i + 2)
      const data = bloque.split('\n').find((l) => l.startsWith('data: '))
      if (data) { try { alEvento(JSON.parse(data.slice(6))) } catch { /* evento dañado: se ignora */ } }
    }
  }
}

/** Manda un pedido y va entregando los eventos. Termina cuando el servidor cierra la respuesta. */
export async function enviar(cfg: ConfigAsistente, id: string, texto: string, contexto: ContextoPantalla,
  alEvento: (e: EventoAsistente) => void, senal?: AbortSignal) {
  const r = await fetch(`${cfg.base || '/api'}/asistente/sesiones/${encodeURIComponent(id)}/mensajes`, {
    method: 'POST', headers: cabeceras(cfg), body: JSON.stringify({ texto, contexto }), signal: senal,
  })
  await leerEventos(cfg, r, alEvento)
}

/** Aprueba o rechaza los cambios propuestos; si se aprueban, el servidor los ejecuta y el asistente sigue. */
export async function decidir(cfg: ConfigAsistente, id: string, decision: 'aprobar' | 'rechazar', contexto: ContextoPantalla,
  alEvento: (e: EventoAsistente) => void, senal?: AbortSignal) {
  const r = await fetch(`${cfg.base || '/api'}/asistente/sesiones/${encodeURIComponent(id)}/aprobar`, {
    method: 'POST', headers: cabeceras(cfg), body: JSON.stringify({ decision, contexto }), signal: senal,
  })
  await leerEventos(cfg, r, alEvento)
}

/* ── Configuración por organización (instalación compartida; solo personal administrador) ──
 * Multi-clave: cada dueño puede tener varias claves cargadas (una por proveedor) y el admin activa una. */
export type ProveedorIA = {
  proveedor: string; modelo: string | null; esfuerzo: string; usuarios: string[]; activo: boolean
  clave: string; actualizadoPor: string | null; actualizado: string | null
}
/** Config de un dueño: la lista de proveedores cargados y cuál está activo (null = ninguno = asistente apagado). */
export type ConfigDueno = { activo: string | null; proveedores: ProveedorIA[] }
export type OrganizacionIA = {
  id: string; nombre: string; config: ConfigDueno | null
  uso: { entrada: number; salida: number; sesiones: number }
}
type CfgPedido = Pick<ConfigAsistente, 'base' | 'token' | 'idioma' | 'alExpirar'>
const enc = encodeURIComponent
const qp = (proveedor?: string) => (proveedor ? `?proveedor=${enc(proveedor)}` : '')
export const organizaciones = (cfg: CfgPedido) =>
  pedir<{ habilitada: boolean; proveedores: string[]; organizaciones: OrganizacionIA[] }>(cfg as ConfigAsistente, '/organizaciones')
export const guardarOrganizacion = (cfg: CfgPedido, id: string, datos: { proveedor: string; modelo: string; clave?: string; esfuerzo: string; usuarios: string; activo: boolean }) =>
  pedir<{ ok: boolean }>(cfg as ConfigAsistente, `/organizaciones/${enc(id)}`, { method: 'PUT', body: JSON.stringify(datos) })
export const activarOrganizacion = (cfg: CfgPedido, id: string, proveedor: string | null) =>
  pedir<{ ok: boolean }>(cfg as ConfigAsistente, `/organizaciones/${enc(id)}/activar`, { method: 'POST', body: JSON.stringify({ proveedor: proveedor || '' }) })
export const borrarOrganizacion = (cfg: CfgPedido, id: string, proveedor?: string) =>
  pedir<{ ok: boolean }>(cfg as ConfigAsistente, `/organizaciones/${enc(id)}${qp(proveedor)}`, { method: 'DELETE' })
export const probarOrganizacion = (cfg: CfgPedido, id: string, proveedor?: string) =>
  pedir<{ ok: boolean; modelo: string; ms: number; respuesta: string }>(cfg as ConfigAsistente, `/organizaciones/${enc(id)}/probar${qp(proveedor)}`, { method: 'POST' })
export const modelosOrganizacion = (cfg: CfgPedido, id: string, proveedor?: string) =>
  pedir<{ modelo: string; instalado: boolean; modelos: string[] }>(cfg as ConfigAsistente, `/organizaciones/${enc(id)}/modelos${qp(proveedor)}`)

export type UsuarioIA = { username: string; nombre?: string | null }
export const usuariosOrganizacion = (cfg: CfgPedido, id: string) =>
  pedir<{ usuarios: UsuarioIA[] }>(cfg as ConfigAsistente, `/organizaciones/${enc(id)}/usuarios`)

/* ── Configuración de la propia instalación (personal administrador; la del .env queda de respaldo) ── */
export type ConfigInstalacion = {
  habilitada: boolean
  proveedores: string[]
  config: ConfigDueno | null
  entorno: { proveedor?: string; modelo?: string | null; usuarios?: string[]; clave?: string | null; error?: string } | null
  vigente: 'pantalla' | 'entorno' | null
  uso: { entrada: number; salida: number; sesiones: number }
}
export const instalacion = (cfg: CfgPedido) => pedir<ConfigInstalacion>(cfg as ConfigAsistente, '/instalacion')
export const guardarInstalacion = (cfg: CfgPedido, datos: { proveedor: string; modelo: string; clave?: string; esfuerzo: string; usuarios: string; activo: boolean }) =>
  pedir<{ ok: boolean }>(cfg as ConfigAsistente, '/instalacion', { method: 'PUT', body: JSON.stringify(datos) })
export const activarInstalacion = (cfg: CfgPedido, proveedor: string | null) =>
  pedir<{ ok: boolean }>(cfg as ConfigAsistente, '/instalacion/activar', { method: 'POST', body: JSON.stringify({ proveedor: proveedor || '' }) })
export const borrarInstalacion = (cfg: CfgPedido, proveedor?: string) =>
  pedir<{ ok: boolean }>(cfg as ConfigAsistente, `/instalacion${qp(proveedor)}`, { method: 'DELETE' })
export const probarInstalacion = (cfg: CfgPedido, proveedor?: string) =>
  pedir<{ ok: boolean; modelo: string; ms: number; respuesta: string }>(cfg as ConfigAsistente, `/instalacion/probar${qp(proveedor)}`, { method: 'POST' })
export const modelosInstalacion = (cfg: CfgPedido, proveedor?: string) =>
  pedir<{ modelo: string; instalado: boolean; modelos: string[] }>(cfg as ConfigAsistente, `/instalacion/modelos${qp(proveedor)}`)
export const usuariosInstalacion = (cfg: CfgPedido) =>
  pedir<{ usuarios: UsuarioIA[] }>(cfg as ConfigAsistente, '/instalacion/usuarios')
