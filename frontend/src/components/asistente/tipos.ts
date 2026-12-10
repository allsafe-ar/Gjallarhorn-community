/**
 * Tipos del panel del asistente (copia en cada sistema: components/asistente/). Lo propio del sistema llega por
 * `ConfigAsistente` desde su adaptador (en Skuld, components/asistente-skuld.tsx).
 */

export type ContextoPantalla = {
  ruta?: string
  clientId?: string
  clienteNombre?: string
  pestana?: string
  elemento?: string
  seleccion?: string
}

export type ConfigAsistente = {
  /** Dónde vive la API del sistema (por defecto /api; Heimdall: /heimdall/api). */
  base?: string
  /** Token de la sesión (Bearer). */
  token: () => string | null
  /** Idioma de la interfaz (es, en), viaja como X-Lang. */
  idioma: () => string
  /** Dónde está parada la persona. Se lee en cada pedido. */
  useContexto: () => ContextoPantalla
  /** Cómo se nombra cada módulo en los pasos ("Consultó los riesgos"). */
  modulos?: Record<string, string>
  /** Pedidos de ejemplo según la pantalla, para la conversación vacía. */
  sugerencias?: (ctx: ContextoPantalla) => string[]
  /** Hook que devuelve qué hacer cuando el asistente cambió datos (recargar lo que muestra la pantalla). */
  useAlCambiar?: () => () => void
  /** Hook que devuelve cómo llevar la pantalla hasta lo que cambió el asistente (pestaña, fila resaltada). */
  useIrA?: () => (d: Destino) => void
  /** Hook que devuelve cómo ejecutar en el navegador una acción de pantalla del catálogo (por ejemplo exportar el PDF
   *  de una sección con el botón que ya existe). `avisar` muestra un aviso en el panel si no se pudo. */
  usePantalla?: () => (nombre: string, entrada: Record<string, unknown>, avisar: (texto: string) => void) => void
  /** Cómo se nombra un cambio en el enlace ("Acción 24 · Concientización"). */
  describirDestino?: (d: Destino) => string
  /** Qué hacer cuando la sesión venció (el sistema ya tiene su aviso). */
  alExpirar?: () => void
  /** Ruta de la pantalla "Asistente de IA" de Administración: el ícono apagado la ofrece al personal administrador. */
  rutaConfiguracion?: string
  /** Lo mismo para un sistema que navega por pestañas y no por rutas (Heimdall). */
  irAConfiguracion?: () => void
}

export type EstadoAsistente = {
  nombre: string
  disponible: boolean
  proveedor: string | null
  modelo: string | null
  datosSalen: boolean | null
  herramientas: number
  error: string | null
  /** Por qué no está disponible (el ícono se muestra apagado con el motivo). */
  motivo?: 'sin_configurar' | 'organizacion' | 'usuario' | 'error' | 'no_local' | null
  aviso?: string | null
  /** Personal administrador: puede configurar la IA de la instalación. */
  puedeConfigurar?: boolean
}

export type Paso = { nombre: string; modulo?: string; ok?: boolean; estado?: number; escritura?: boolean; pantalla?: boolean }

/** Dónde quedó un cambio aprobado: lo arma el catálogo del sistema (herramienta.destino). */
export type Destino = { tipo: string; id: string; pestana?: string; clientId?: string; detalle?: string }

/** `aviso`: efecto fuera del sistema (un equipo real del cliente), se muestra destacado en la tarjeta. */
export type Propuesta = { llamadaId: string; herramienta: string; entrada: Record<string, unknown>; riesgo: string; resumen: string; aviso?: string }

export type Mensaje =
  | { rol: 'usuario'; texto: string }
  | { rol: 'asistente'; texto: string; pasos: Paso[]; avisos: string[]; propuestas?: Propuesta[]; decision?: 'aprobar' | 'rechazar'; hechos?: Destino[]; error?: string; enCurso?: boolean }

export type SesionResumen = { id: string; titulo: string | null; estado: string; creada: string; actualizada: string }
