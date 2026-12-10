/**
 * Panel del asistente: lateral derecho, sin tapar la pantalla (la persona sigue viendo y usando lo que tiene
 * abierto mientras le pregunta). Se abre con el botón del encabezado o con Ctrl+J; Ctrl+K ya es la búsqueda.
 *
 * Boceto aprobado por Emiliano el 04/12/2026 (cerebro: Plan - módulo de IA, ejecución).
 */
import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { ArrowUp, ArrowUpRight, Bot, Check, AlertCircle, History, Plus, Square, X } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Textarea } from '@/components/ui/textarea'
import { cn } from '@/lib/utils'
import * as api from './api-asistente'
import { Markdown } from './markdown'
import type { ConfigAsistente, EstadoAsistente, Mensaje, SesionResumen } from './tipos'

type Ctx = { cfg: ConfigAsistente; estado: EstadoAsistente | null; abierto: boolean; setAbierto: (v: boolean) => void }
const AsistenteContext = createContext<Ctx | null>(null)

// eslint-disable-next-line react-refresh/only-export-components
export const useAsistente = () => useContext(AsistenteContext)

/** Va una sola vez en el layout autenticado: carga el estado, escucha Ctrl+J y monta el panel. */
export function ProveedorAsistente({ cfg, children }: { cfg: ConfigAsistente; children: ReactNode }) {
  const [estado, setEstado] = useState<EstadoAsistente | null>(null)
  const [abierto, setAbierto] = useState(false)

  useEffect(() => {
    let vivo = true
    api.estado(cfg).then((e) => vivo && setEstado(e)).catch(() => vivo && setEstado(null))
    return () => { vivo = false }
  }, [cfg])

  useEffect(() => {
    if (!estado?.disponible) return
    const tecla = (e: KeyboardEvent) => {
      if (e.key.toLowerCase() === 'j' && (e.ctrlKey || e.metaKey)) { e.preventDefault(); setAbierto((v) => !v) }
      else if (e.key === 'Escape') setAbierto(false)
    }
    document.addEventListener('keydown', tecla)
    return () => document.removeEventListener('keydown', tecla)
  }, [estado?.disponible])

  return (
    // .Provider (y AlertCircle) para que ande igual en React 18 y 19 y en las versiones de lucide de cada sistema.
    <AsistenteContext.Provider value={{ cfg, estado, abierto, setAbierto }}>
      {children}
      {estado?.disponible && <PanelAsistente />}
    </AsistenteContext.Provider>
  )
}

/** Ícono del encabezado, al lado del de cambiar el tema (Emiliano, 04/12). Si el asistente no está disponible para
 * esta persona se ve apagado y al tocarlo dice por qué (Emiliano, 07/12); al personal administrador le ofrece la
 * pantalla de configuración. */
export function BotonAsistente() {
  const a = useAsistente()
  const { t } = useTranslation()
  const [aviso, setAviso] = useState(false)
  if (!a?.estado) return null
  const nombre = a.estado.nombre || t('asistente.titulo', 'Asistente')
  if (!a.estado.disponible) {
    const e = a.estado
    const titulo = e.motivo === 'organizacion' ? t('asistente.apagado.organizacion', 'No habilitado para tu organización')
      : e.motivo === 'usuario' ? t('asistente.apagado.usuario', 'No habilitado para tu usuario')
      : e.motivo === 'error' ? t('asistente.apagado.error', 'Configuración de IA no válida')
      : t('asistente.apagado.sinConfigurar', 'API no configurada')
    const detalle = e.motivo === 'organizacion' ? t('asistente.apagado.organizacionAyuda', 'El asistente de IA no está activado para tu organización. Consultá con AllSafe para activarlo.')
      : e.motivo === 'usuario' ? (e.aviso || t('asistente.apagado.usuarioAyuda', 'El asistente de IA todavía no está habilitado para tu usuario.'))
      : e.motivo === 'error' ? t('asistente.apagado.errorAyuda', 'La configuración del proveedor de IA no es válida. Revisala en la configuración del asistente.')
      : t('asistente.apagado.sinConfigurarAyuda', 'Todavía no hay un proveedor de IA configurado. Sin proveedor no se envía nada.')
    const enlace = e.puedeConfigurar && (a.cfg.rutaConfiguracion || a.cfg.irAConfiguracion) && e.motivo !== 'usuario'
    return (
      <span className='relative'>
        <Button
          variant='ghost' size='icon' className='scale-95 rounded-full text-muted-foreground/60'
          title={`${nombre}: ${titulo}`} aria-label={`${nombre}: ${titulo}`} aria-expanded={aviso}
          onClick={() => setAviso((v) => !v)} onBlur={() => setTimeout(() => setAviso(false), 200)}
        >
          <Bot className='size-[1.2rem]' />
        </Button>
        {aviso && (
          <span role='status' className='absolute end-0 top-full z-50 mt-1 w-72 rounded-md border bg-popover p-3 text-left text-sm text-popover-foreground shadow-md'>
            <span className='block font-medium'>{nombre}: {titulo}</span>
            <span className='mt-1 block text-muted-foreground'>{detalle}</span>
            {enlace && (
              <a href={a.cfg.rutaConfiguracion || '#'} className='mt-2 inline-flex items-center gap-1 font-medium text-primary underline-offset-4 hover:underline'
                onMouseDown={(ev) => ev.preventDefault()}
                onClick={(ev) => { if (a.cfg.irAConfiguracion) { ev.preventDefault(); setAviso(false); a.cfg.irAConfiguracion() } }}>
                {t('asistente.apagado.configurar', 'Configurar el asistente')}<ArrowUpRight className='size-3.5' />
              </a>
            )}
          </span>
        )}
      </span>
    )
  }
  const titulo = `${nombre} (Ctrl+J)`
  return (
    <Button
      variant='ghost' size='icon'
      className={cn('scale-95 rounded-full', a.abierto && 'bg-primary/15 text-primary')}
      title={titulo} aria-label={titulo} aria-keyshortcuts='Control+J' aria-expanded={a.abierto}
      onClick={() => a.setAbierto(!a.abierto)}
    >
      <Bot className='size-[1.2rem]' />
    </Button>
  )
}

const nombreModelo = (m: string | null) =>
  !m ? '' : m.startsWith('claude-') ? m.replace(/^claude-/, 'Claude ').replace(/-(\d+)-(\d+)$/, ' $1.$2').replace(/-(\d+)$/, ' $1').replace(/\b([a-z])/g, (x) => x.toUpperCase()) : m

function PanelAsistente() {
  const { cfg, estado, abierto, setAbierto } = useAsistente()!
  const { t } = useTranslation()
  const contexto = cfg.useContexto()
  const [vista, setVista] = useState<'chat' | 'historial'>('chat')
  const [sesionId, setSesionId] = useState<string | null>(null)
  const [mensajes, setMensajes] = useState<Mensaje[]>([])
  const [texto, setTexto] = useState('')
  const [trabajando, setTrabajando] = useState(false)
  const [historial, setHistorial] = useState<SesionResumen[]>([])
  const control = useRef<AbortController | null>(null)
  const fondo = useRef<HTMLDivElement>(null)
  const entrada = useRef<HTMLTextAreaElement>(null)

  useEffect(() => { if (abierto) setTimeout(() => entrada.current?.focus(), 50) }, [abierto])
  useEffect(() => { fondo.current?.scrollTo({ top: fondo.current.scrollHeight }) }, [mensajes])

  const actualizarUltimo = useCallback((f: (m: Extract<Mensaje, { rol: 'asistente' }>) => Extract<Mensaje, { rol: 'asistente' }>) => {
    setMensajes((ms) => {
      const ult = ms[ms.length - 1]
      if (!ult || ult.rol !== 'asistente') return ms
      return [...ms.slice(0, -1), f(ult)]
    })
  }, [])

  const alCambiar = cfg.useAlCambiar?.()
  const irA = cfg.useIrA?.()
  const enPantalla = cfg.usePantalla?.()

  /** Corre un turno (pedido nuevo o decisión sobre cambios) y va volcando los eventos en el último mensaje. */
  async function trabajar(arrancar: (id: string, alEvento: (e: api.EventoAsistente) => void, senal: AbortSignal) => Promise<void>) {
    setMensajes((ms) => [...ms, { rol: 'asistente', texto: '', pasos: [], avisos: [], enCurso: true }])
    setTrabajando(true)
    const ac = new AbortController()
    control.current = ac
    let corte = false   // separa en párrafos el texto de antes y después de usar una herramienta
    try {
      let id = sesionId
      if (!id) { id = (await api.abrirSesion(cfg, { ...contexto })).id; setSesionId(id) }
      await arrancar(id, (e) => {
        if (e.tipo === 'texto') {
          // ⚠️ Capturado antes: el actualizador de React corre después, cuando `corte` ya volvió a false ("IP.Hay").
          const separar = corte
          corte = false
          actualizarUltimo((m) => ({ ...m, texto: m.texto + (separar && m.texto ? '\n\n' : '') + e.delta }))
        } else if (e.tipo === 'herramienta') {
          corte = true
          actualizarUltimo((m) => ({ ...m, pasos: [...m.pasos, { nombre: e.nombre, modulo: e.modulo, escritura: e.escritura, pantalla: e.pantalla }] }))
        } else if (e.tipo === 'resultado') {
          actualizarUltimo((m) => {
            const pasos = [...m.pasos]
            const i = pasos.map((x) => x.nombre).lastIndexOf(e.nombre)
            if (i >= 0) pasos[i] = { ...pasos[i], ok: e.ok, estado: e.estado }
            return { ...m, pasos }
          })
        } else if (e.tipo === 'aprobacion') actualizarUltimo((m) => ({ ...m, propuestas: e.propuestas }))
        else if (e.tipo === 'cambios') alCambiar?.()
        else if (e.tipo === 'pantalla') enPantalla?.(e.nombre, e.entrada, (texto) => actualizarUltimo((m) => ({ ...m, avisos: [...m.avisos, texto] })))
        else if (e.tipo === 'hecho') actualizarUltimo((m) => ({ ...m, hechos: [...(m.hechos || []), e.destino] }))
        else if (e.tipo === 'aviso') actualizarUltimo((m) => ({ ...m, avisos: [...m.avisos, e.texto] }))
        else if (e.tipo === 'error') actualizarUltimo((m) => ({ ...m, error: e.error }))
        else if (e.tipo === 'fin' && e.motivo !== 'fin' && e.motivo !== 'esperando_aprobacion') {
          const motivos: Record<string, string> = {
            tope_pasos: t('asistente.topePasos', 'Llegué al máximo de pasos para un pedido. Pedime que siga o acotá la pregunta.'),
            rechazo: t('asistente.rechazo', 'No voy a hacer este pedido. Si es sobre administración (usuarios, roles, permisos, licencias o configuración), lo hace un administrador desde la pantalla: el asistente solo hace trabajo operativo.'),
            salida_truncada: t('asistente.truncada', 'La respuesta quedó cortada por largo.'),
            cortado: t('asistente.cortado', 'Cortado.'),
          }
          if (motivos[e.motivo]) actualizarUltimo((m) => ({ ...m, avisos: [...m.avisos, motivos[e.motivo]] }))
        }
      }, ac.signal)
    } catch (err) {
      const msg = ac.signal.aborted ? t('asistente.cortado', 'Cortado.') : (err as Error).message
      actualizarUltimo((m) => ({ ...m, error: msg }))
    } finally {
      actualizarUltimo((m) => ({ ...m, enCurso: false }))
      setTrabajando(false)
      control.current = null
    }
  }

  async function mandar(pedido: string) {
    const p = pedido.trim()
    if (!p || trabajando) return
    setTexto('')
    setVista('chat')
    // Un pedido nuevo deja sin efecto la tarjeta que estaba esperando.
    setMensajes((ms) => [...ms.map((m) => (m.rol === 'asistente' && m.propuestas && !m.decision ? { ...m, decision: 'rechazar' as const } : m)), { rol: 'usuario', texto: p }])
    await trabajar((id, alEvento, senal) => api.enviar(cfg, id, p, { ...contexto }, alEvento, senal))
  }

  async function decidir(indice: number, decision: 'aprobar' | 'rechazar') {
    if (trabajando || !sesionId) return
    setMensajes((ms) => ms.map((m, i) => (i === indice && m.rol === 'asistente' ? { ...m, decision } : m)))
    await trabajar((id, alEvento, senal) => api.decidir(cfg, id, decision, { ...contexto }, alEvento, senal))
  }

  function detener() {
    control.current?.abort()
    if (sesionId) api.cortar(cfg, sesionId).catch(() => {})
  }

  function nueva() {
    if (trabajando) return
    setSesionId(null); setMensajes([]); setVista('chat')
    setTimeout(() => entrada.current?.focus(), 30)
  }

  async function verHistorial() {
    setVista('historial')
    try { setHistorial((await api.sesiones(cfg)).sesiones) } catch { setHistorial([]) }
  }

  async function abrirAnterior(id: string) {
    try {
      const s = await api.sesion(cfg, id)
      setMensajes(s.mensajes.map((m) => (m.rol === 'usuario'
        ? { rol: 'usuario' as const, texto: m.texto }
        : { rol: 'asistente' as const, texto: m.texto || '', pasos: (m.herramientas || []).map((n) => ({ nombre: n, ok: true })), avisos: [] }))
        .filter((m) => m.rol === 'usuario' || m.texto || m.pasos.length))
      setSesionId(id)
      setVista('chat')
    } catch { /* sin acceso o borrada: se queda en el historial */ }
  }

  const etiquetaPaso = (modulo?: string, nombre?: string) =>
    cfg.modulos?.[modulo || ''] || (modulo || nombre || '').replace(/_/g, ' ')
  const sugerencias = cfg.sugerencias?.(contexto) || []

  return (
    <aside
      aria-label={estado?.nombre}
      className={cn(
        'fixed inset-y-0 end-0 z-50 flex w-full max-w-[460px] flex-col border-s bg-card shadow-2xl transition-transform duration-300',
        abierto ? 'translate-x-0' : 'pointer-events-none translate-x-full rtl:-translate-x-full'
      )}
    >
      <div className='flex items-center gap-2 border-b px-4 py-3'>
        <Bot className='size-4' />
        <span className='font-semibold'>{estado?.nombre}</span>
        <div className='ms-auto flex items-center gap-1'>
          <Button variant='ghost' size='sm' className='h-8 gap-1.5 text-xs' onClick={verHistorial}><History className='size-3.5' />{t('asistente.historial', 'Historial')}</Button>
          <Button variant='ghost' size='sm' className='h-8 gap-1.5 text-xs' onClick={nueva} disabled={trabajando}><Plus className='size-3.5' />{t('asistente.nueva', 'Nueva')}</Button>
          <Button variant='ghost' size='icon' className='size-8' onClick={() => setAbierto(false)} aria-label={t('asistente.cerrar', 'Cerrar')}><X className='size-4' /></Button>
        </div>
      </div>

      <div className='flex flex-wrap items-center gap-1.5 border-b px-4 py-2.5 text-xs text-muted-foreground'>
        {contexto.clienteNombre || contexto.pestana ? (
          <>
            <span>{t('asistente.mirando', 'Mirando')}</span>
            {contexto.clienteNombre && <span className='rounded-full border px-2.5 py-0.5 text-foreground'>{contexto.clienteNombre}</span>}
            {contexto.pestana && <span className='rounded-full border px-2.5 py-0.5 text-foreground'>{contexto.pestana}</span>}
          </>
        ) : <span>{t('asistente.sinContexto', 'Sin organización abierta')}</span>}
        {estado?.datosSalen && (
          <span className='ms-auto flex items-center gap-1 text-amber-600 dark:text-amber-400' title={t('asistente.datosSalenAyuda', 'El modelo corre en un servicio externo: lo que el asistente lee de esta organización se envía a ese proveedor.')}>
            <AlertCircle className='size-3.5' />{t('asistente.datosSalen', 'Proveedor externo: los datos salen de la red')}
          </span>
        )}
      </div>

      <div ref={fondo} className='flex-1 overflow-y-auto px-4 py-4'>
        {vista === 'historial' ? (
          <div className='space-y-1'>
            {!historial.length && <p className='text-sm text-muted-foreground'>{t('asistente.sinHistorial', 'Todavía no hay conversaciones.')}</p>}
            {historial.map((s) => (
              <button key={s.id} onClick={() => abrirAnterior(s.id)} className='block w-full rounded-md px-3 py-2 text-start hover:bg-muted'>
                <span className='block truncate text-sm'>{s.titulo || t('asistente.sinTitulo', 'Sin título')}</span>
                <span className='text-xs text-muted-foreground'>{new Date(s.actualizada).toLocaleString()}</span>
              </button>
            ))}
          </div>
        ) : !mensajes.length ? (
          <div className='flex h-full flex-col justify-end gap-2'>
            <p className='text-sm text-muted-foreground'>
              {t('asistente.bienvenida', 'Pedile algo sobre lo que tenés abierto: métricas, revisar un documento, cruzar la política con el SoA, preparar una auditoría.')}
            </p>
            {sugerencias.map((s) => (
              <button key={s} onClick={() => mandar(s)} className='rounded-md border px-3 py-2 text-start text-sm hover:bg-muted'>{s}</button>
            ))}
          </div>
        ) : (
          <div className='flex flex-col gap-4'>
            {mensajes.map((m, i) => m.rol === 'usuario' ? (
              <div key={i} className='max-w-[85%] self-end rounded-xl rounded-ee-sm bg-muted px-3 py-2 text-sm whitespace-pre-wrap'>{m.texto}</div>
            ) : (
              <div key={i} className='flex flex-col gap-2'>
                {!!m.pasos.length && (
                  <ul className='space-y-0.5 text-xs text-muted-foreground'>
                    {m.pasos.map((p, j) => (
                      <li key={j} className='flex items-center gap-1.5'>
                        {p.ok === undefined ? <span className='size-3 animate-pulse rounded-full bg-primary/60' />
                          : p.ok ? <Check className='size-3.5 text-emerald-600 dark:text-emerald-400' /> : <X className='size-3.5 text-destructive' />}
                        {p.pantalla ? t('asistente.generoEnPantalla', 'Generó') : p.escritura ? t('asistente.ejecuto', 'Modificó') : t('asistente.consulto', 'Consultó')} {etiquetaPaso(p.modulo, p.nombre)}
                        {p.ok === false && p.estado === 403 && <span>· {t('asistente.sinPermiso', 'sin permiso')}</span>}
                      </li>
                    ))}
                  </ul>
                )}
                {m.texto && <Markdown texto={m.texto} />}
                {!!m.hechos?.length && irA && (
                  <div className='flex flex-col items-start gap-1'>
                    {m.hechos.map((d, j) => (
                      <button key={j} onClick={() => irA(d)}
                        className='inline-flex items-center gap-1.5 rounded-md text-sm text-primary underline-offset-4 hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring'>
                        <ArrowUpRight className='size-3.5 shrink-0' />
                        {cfg.describirDestino?.(d) ?? `${d.tipo} ${d.id}`}
                      </button>
                    ))}
                  </div>
                )}
                {m.enCurso && !m.texto && <span className='text-sm text-muted-foreground'>{t('asistente.pensando', 'Trabajando…')}</span>}
                {!!m.propuestas?.length && (
                  <div className='rounded-lg border bg-background'>
                    <div className='flex items-baseline justify-between gap-2 border-b px-3 py-2.5'>
                      <span className='text-sm font-semibold'>{t('asistente.cambiosAprobar', 'Cambios para aprobar')}</span>
                      <span className='text-xs text-muted-foreground'>{t('asistente.cantCambios', '{{n}} cambio(s)', { n: m.propuestas.length })}</span>
                    </div>
                    <ul>
                      {m.propuestas.map((p) => (
                        <li key={p.llamadaId} className='flex gap-3 border-b px-3 py-2.5 text-sm last:border-0'>
                          <span className={cn('w-16 shrink-0 text-xs', p.riesgo === 'destructiva' ? 'font-semibold text-destructive' : 'text-primary')}>
                            {p.riesgo === 'destructiva' ? t('asistente.borrar', 'Borrar') : t('asistente.cambiar', 'Cambiar')}
                          </span>
                          <span className='min-w-0'>
                            {p.resumen}
                            {p.aviso && (
                              <span className='mt-1 flex items-start gap-1.5 text-xs font-medium text-amber-700 dark:text-amber-400'>
                                <AlertCircle className='mt-px size-3.5 shrink-0' />{p.aviso}
                              </span>
                            )}
                          </span>
                        </li>
                      ))}
                    </ul>
                    {m.decision ? (
                      <p className='border-t px-3 py-2.5 text-xs text-muted-foreground'>
                        {m.decision === 'aprobar' ? t('asistente.aprobado', 'Aprobado: se ejecutó con tus permisos.') : t('asistente.rechazado', 'Rechazado: no se hizo ningún cambio.')}
                      </p>
                    ) : (
                      <div className='flex justify-end gap-2 border-t px-3 py-2.5'>
                        <Button variant='outline' size='sm' disabled={trabajando} onClick={() => decidir(i, 'rechazar')}>{t('asistente.rechazar', 'Rechazar')}</Button>
                        <Button size='sm' disabled={trabajando} onClick={() => decidir(i, 'aprobar')}>{t('asistente.aprobar', 'Aprobar y ejecutar')}</Button>
                      </div>
                    )}
                  </div>
                )}
                {m.avisos.map((a, j) => <p key={j} className='text-xs text-amber-600 dark:text-amber-400'>{a}</p>)}
                {m.error && <p className='text-xs text-destructive'>{m.error}</p>}
              </div>
            ))}
          </div>
        )}
      </div>

      <div className='border-t px-4 py-3'>
        <div className='flex items-end gap-2 rounded-lg border px-3 py-2 focus-within:ring-2 focus-within:ring-ring'>
          <Textarea
            ref={entrada} value={texto} rows={2} maxLength={8000}
            onChange={(e) => setTexto(e.target.value)}
            onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); mandar(texto) } }}
            placeholder={t('asistente.placeholder', 'Pedile algo sobre esta organización…')}
            className='max-h-40 min-h-0 resize-none border-0 p-0 text-sm shadow-none focus-visible:ring-0'
          />
          {trabajando ? (
            <Button size='icon' variant='outline' className='size-8 shrink-0' onClick={detener} aria-label={t('asistente.detener', 'Detener')}><Square className='size-3.5' /></Button>
          ) : (
            <Button size='icon' className='size-8 shrink-0' onClick={() => mandar(texto)} disabled={!texto.trim()} aria-label={t('asistente.enviar', 'Enviar')}><ArrowUp className='size-4' /></Button>
          )}
        </div>
        <div className='mt-2 flex justify-between gap-3 text-xs text-muted-foreground'>
          <span>{t('asistente.pie', 'Actúa con tus permisos y no cambia nada sin tu aprobación. Todo queda en la auditoría.')}</span>
          <span className='whitespace-nowrap'>{nombreModelo(estado?.modelo ?? null)}</span>
        </div>
      </div>
    </aside>
  )
}
