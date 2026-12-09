import { createFileRoute } from '@tanstack/react-router'
import { ScriptsCampoView } from '@/features/herramientas/scripts'

export const Route = createFileRoute('/_authenticated/herramientas/scripts')({
  component: ScriptsCampoView,
})
