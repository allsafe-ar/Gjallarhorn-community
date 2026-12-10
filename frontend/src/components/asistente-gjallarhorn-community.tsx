/**
 * Adaptador de Gjallarhorn Community para el panel del asistente (components/asistente/, copia del canónico de
 * utiles/asistente/ui). Acá va SOLO lo propio de Community: token, contexto de pantalla y recarga tras un cambio.
 *
 * Community es de una sola organización: no hay contexto de cliente (clientId siempre vacío) y no hay pantalla de
 * configuración de IA (el proveedor local sale del .env), así que no se define rutaConfiguracion.
 */
import { useSyncExternalStore } from 'react'
import { useNavigate, useRouterState } from '@tanstack/react-router'
import { useQueryClient } from '@tanstack/react-query'
import i18n from 'i18next'
import type { ConfigAsistente, ContextoPantalla, Destino } from '@/components/asistente/tipos'

// ── Recarga de la pantalla tras un cambio aprobado ──────────────────────────────────────────────────────────────
let version = 0
const oyentes = new Set<() => void>()
const suscribir = (f: () => void) => { oyentes.add(f); return () => { oyentes.delete(f) } }
export function useRecargaAsistente() {
  return useSyncExternalStore(suscribir, () => version)
}

// ── Contexto: en qué pantalla está la persona ───────────────────────────────────────────────────────────────────
const PANTALLAS: { prefijo: string; titulo: string }[] = [
  { prefijo: '/dashboard', titulo: 'Tablero' },
  { prefijo: '/incidentes/casos', titulo: 'Casos' },
  { prefijo: '/incidentes/timeline', titulo: 'Línea de tiempo' },
  { prefijo: '/inteligencia', titulo: 'Inteligencia de amenazas' },
  { prefijo: '/analisis', titulo: 'Análisis' },
  { prefijo: '/sandbox', titulo: 'Sandbox' },
  { prefijo: '/monitoreo', titulo: 'Monitoreo' },
  { prefijo: '/activos', titulo: 'Activos' },
  { prefijo: '/soc', titulo: 'Integraciones del SOC' },
].sort((a, b) => b.prefijo.length - a.prefijo.length)

function useContextoCommunity(): ContextoPantalla {
  const ruta = useRouterState({ select: (s) => s.location.pathname })
  const p = PANTALLAS.find((x) => ruta === x.prefijo || ruta.startsWith(`${x.prefijo}/`))
  return { ruta, pestana: p?.titulo }
}

// ── Enlace a un caso cambiado ───────────────────────────────────────────────────────────────────────────────────
function useIrACommunity() {
  const navegar = useNavigate()
  return (d: Destino) => {
    if (d.tipo !== 'caso') return
    navegar({ to: '/incidentes/casos' })
  }
}
function describirDestinoCommunity(d: Destino) {
  if (d.tipo === 'caso') return d.detalle ? `Caso · ${d.detalle}` : 'Ver el caso'
  return 'Ver el cambio'
}

export const configAsistenteGjallarhornCommunity: ConfigAsistente = {
  base: '/api',
  token: () => localStorage.getItem('gjallarhorn_token'),
  idioma: () => (i18n.language || 'es').slice(0, 2),
  useContexto: useContextoCommunity,
  alExpirar: () => window.dispatchEvent(new CustomEvent('session-expired')),
  useAlCambiar: () => {
    const qc = useQueryClient()
    return () => { qc.invalidateQueries(); version++; oyentes.forEach((f) => f()) }
  },
  useIrA: useIrACommunity,
  describirDestino: describirDestinoCommunity,
  modulos: {
    tablero: 'el tablero', incidentes: 'los casos', threat_intel: 'la inteligencia de amenazas',
    analisis: 'los análisis', sandbox: 'el sandbox', reportes: 'los informes', monitoreo: 'el monitoreo',
    soc: 'las integraciones del SOC',
  },
  sugerencias: () => [
    'Qué casos abiertos tienen severidad alta o crítica y quién los tiene asignados?',
    'Resumime la actividad de la última semana: indicadores, análisis y casos nuevos.',
    'Qué activos monitoreados están caídos o degradados ahora?',
  ],
}
