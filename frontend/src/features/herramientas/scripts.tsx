import { useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { SquareTerminal, Download, Loader2, Copy, ShieldCheck, Wrench } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Badge } from '@/components/ui/badge'
import { apiFetch } from '@/lib/api'
import { HelpTip } from '@/components/help-tip'

/**
 * Scripts de campo (backend/scripts-campo.js): herramientas de soporte y de hardening que el equipo lleva al equipo del
 * cliente y corre ahí. Gjallarhorn no los ejecuta: los entrega en un ZIP con su SHA-256 y deja la descarga en la
 * auditoría. Los textos de cada script vienen en español del backend, como el resto del catálogo.
 */
type Script = {
  id: string; plataforma: 'windows' | 'linux'; version: string; nombre: string; resumen: string
  sha256: string; tamano: number; archivos: number; archivo: string
}

const USO: Record<string, string> = {
  'soporte-windows': 'Iniciar.bat  (clic derecho > Ejecutar como administrador)',
  'hardening-windows': 'Iniciar.bat  o  .\\Gjallarhorn-Hardening.ps1 -Modo Auditar',
  'hardening-linux': 'sudo ./gjallarhorn-hardening.sh auditar',
}

export function ScriptsCampoView() {
  const { t } = useTranslation()
  const [scripts, setScripts] = useState<Script[] | null>(null)
  const [bajando, setBajando] = useState<string | null>(null)

  useEffect(() => {
    apiFetch<{ scripts: Script[] }>('/scripts-campo')
      .then((r) => setScripts(r.scripts))
      .catch((e: any) => { toast.error(e.message); setScripts([]) })
  }, [])

  /** Con la sesión: un enlace directo no manda la cabecera de autorización (ver licencia.tsx). */
  async function descargar(s: Script) {
    setBajando(s.id)
    try {
      const token = localStorage.getItem('gjallarhorn_token')
      const r = await fetch(`/api/scripts-campo/${encodeURIComponent(s.id)}/descarga`, {
        headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}) },
      })
      if (!r.ok) throw new Error(String(r.status))
      const url = URL.createObjectURL(await r.blob())
      const a = document.createElement('a')
      a.href = url; a.download = s.archivo; a.click()
      URL.revokeObjectURL(url)
    } catch { toast.error(t('scripts.noSePudo', 'No se pudo descargar el script')) }
    setBajando(null)
  }

  function copiar(texto: string) {
    navigator.clipboard?.writeText(texto).then(() => toast.success(t('scripts.copiado', 'Copiado')), () => {})
  }

  return (
    <div className='p-8 max-w-5xl'>
      <div className='mb-6'>
        <h1 className='text-2xl font-bold flex items-center gap-2'>
          <SquareTerminal className='h-5 w-5 text-primary' />{t('scripts.titulo', 'Scripts de campo')}{' '}
          <HelpTip title={t('help.scripts.title', 'Scripts de campo')} description={t('help.scripts.desc', 'Herramientas para correr en el equipo del cliente. Gjallarhorn no las ejecuta ni se conecta al equipo: las entrega.')}
            tips={[t('help.scripts.tip1', 'Verificá el SHA-256 del ZIP en el equipo antes de descomprimirlo.'), t('help.scripts.tip2', 'Los de hardening arrancan en modo auditoría: no cambian nada hasta que se elige aplicar.')]} />
        </h1>
        <p className='text-sm text-muted-foreground mt-1 max-w-3xl'>
          {t('scripts.sub', 'Soporte técnico y hardening de Windows y Linux, con la marca de AllSafe · Gjallarhorn. Se llevan al equipo del cliente y se corren ahí: no descargan nada, no envían datos afuera y todo lo que cambia el equipo pide confirmación y queda registrado. Cada descarga queda en la auditoría.')}
        </p>
      </div>

      {scripts === null ? (
        <div className='flex items-center gap-2 text-sm text-muted-foreground'><Loader2 className='h-4 w-4 animate-spin' />{t('common.loading', 'Cargando…')}</div>
      ) : scripts.length === 0 ? (
        <p className='text-sm text-muted-foreground'>{t('scripts.vacio', 'No hay scripts disponibles en esta instalación.')}</p>
      ) : (
        <div className='grid gap-4'>
          {scripts.map((s) => {
            const Icono = s.id.startsWith('hardening') ? ShieldCheck : Wrench
            return (
              <section key={s.id} className='rounded-lg border p-5'>
                <div className='flex flex-wrap items-start justify-between gap-3'>
                  <div className='min-w-0'>
                    <h2 className='text-base font-semibold flex items-center gap-2'>
                      <Icono className='h-4 w-4 text-primary' />{s.nombre}
                      <Badge variant='outline'>{s.plataforma === 'windows' ? 'Windows' : 'Linux'}</Badge>
                      <Badge variant='secondary'>v{s.version}</Badge>
                    </h2>
                    <p className='text-sm text-muted-foreground mt-1 max-w-2xl'>{s.resumen}</p>
                  </div>
                  <Button size='sm' disabled={bajando === s.id} onClick={() => descargar(s)}>
                    {bajando === s.id ? <Loader2 className='h-3.5 w-3.5 animate-spin mr-1.5' /> : <Download className='h-3.5 w-3.5 mr-1.5' />}
                    {t('scripts.descargar', 'Descargar ZIP')}
                  </Button>
                </div>
                <dl className='mt-4 grid gap-2 text-sm sm:grid-cols-[8rem_1fr]'>
                  <dt className='text-muted-foreground'>{t('scripts.uso', 'Cómo se corre')}</dt>
                  <dd><code className='rounded bg-muted px-1.5 py-0.5 text-xs'>{USO[s.id] ?? '-'}</code></dd>
                  <dt className='text-muted-foreground'>SHA-256</dt>
                  <dd className='flex items-center gap-2 min-w-0'>
                    <code className='truncate text-xs'>{s.sha256}</code>
                    <Button variant='ghost' size='icon' className='h-7 w-7 shrink-0' aria-label={t('scripts.copiar', 'Copiar SHA-256')} onClick={() => copiar(s.sha256)}><Copy className='h-3.5 w-3.5' /></Button>
                  </dd>
                  <dt className='text-muted-foreground'>{t('scripts.paquete', 'Paquete')}</dt>
                  <dd className='text-muted-foreground'>{s.archivo} · {s.archivos} {t('scripts.archivos', 'archivos')} · {(s.tamano / 1024).toFixed(0)} KB</dd>
                </dl>
              </section>
            )
          })}
          <p className='text-xs text-muted-foreground'>
            {t('scripts.verificar', 'Para verificar en Windows: Get-FileHash .\\archivo.zip -Algorithm SHA256. En Linux: sha256sum archivo.zip.')}
          </p>
        </div>
      )}
    </div>
  )
}
