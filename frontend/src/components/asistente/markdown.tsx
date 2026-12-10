/**
 * Markdown mínimo para las respuestas del asistente: títulos, párrafos, listas, tablas, negrita, cursiva y código.
 *
 * 🔑 Arma elementos de React, nunca HTML: lo que escribe el modelo puede traer texto de documentos de la
 * organización, y con `dangerouslySetInnerHTML` un documento con <script> o <img onerror> se ejecutaría en la
 * sesión de la persona. Acá todo termina como texto.
 */
import { Fragment, type ReactNode } from 'react'

function enLinea(texto: string, clave: string): ReactNode[] {
  const out: ReactNode[] = []
  const re = /(\*\*[^*]+\*\*|`[^`]+`|\*[^*\s][^*]*\*)/g
  let ultimo = 0
  let m: RegExpExecArray | null
  let n = 0
  while ((m = re.exec(texto))) {
    if (m.index > ultimo) out.push(texto.slice(ultimo, m.index))
    const t = m[0]
    const k = `${clave}-${n++}`
    if (t.startsWith('**')) out.push(<strong key={k} className='font-semibold'>{t.slice(2, -2)}</strong>)
    else if (t.startsWith('`')) out.push(<code key={k} className='rounded bg-muted px-1 py-0.5 font-mono text-xs'>{t.slice(1, -1)}</code>)
    else out.push(<em key={k}>{t.slice(1, -1)}</em>)
    ultimo = m.index + t.length
  }
  if (ultimo < texto.length) out.push(texto.slice(ultimo))
  return out
}

const celdas = (l: string) => l.trim().replace(/^\||\|$/g, '').split('|').map((c) => c.trim())
const esSeparador = (l: string) => /^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$/.test(l)

export function Markdown({ texto }: { texto: string }) {
  const lineas = texto.replace(/\r/g, '').split('\n')
  const bloques: ReactNode[] = []
  let i = 0
  let k = 0
  while (i < lineas.length) {
    const l = lineas[i]
    if (!l.trim()) { i++; continue }
    const clave = `b${k++}`
    const titulo = l.match(/^(#{1,4})\s+(.*)$/)
    if (titulo) {
      bloques.push(<p key={clave} className='mt-3 mb-1 font-semibold first:mt-0'>{enLinea(titulo[2], clave)}</p>)
      i++
      continue
    }
    if (l.trim().startsWith('|') && i + 1 < lineas.length && esSeparador(lineas[i + 1])) {
      const cab = celdas(l)
      const filas: string[][] = []
      i += 2
      while (i < lineas.length && lineas[i].trim().startsWith('|')) filas.push(celdas(lineas[i++]))
      bloques.push(
        <div key={clave} className='my-2 overflow-x-auto rounded-md border'>
          <table className='w-full text-xs'>
            <thead><tr>{cab.map((c, j) => <th key={j} className='border-b px-2 py-1.5 text-start font-medium text-muted-foreground'>{enLinea(c, `${clave}h${j}`)}</th>)}</tr></thead>
            <tbody>{filas.map((f, r) => <tr key={r} className='border-b last:border-0'>{f.map((c, j) => <td key={j} className='px-2 py-1.5 align-top'>{enLinea(c, `${clave}${r}-${j}`)}</td>)}</tr>)}</tbody>
          </table>
        </div>
      )
      continue
    }
    const lista = l.match(/^\s*([-*•]|\d+[.)])\s+/)
    if (lista) {
      const numerada = /\d/.test(lista[1])
      const items: string[] = []
      while (i < lineas.length && /^\s*([-*•]|\d+[.)])\s+/.test(lineas[i])) items.push(lineas[i++].replace(/^\s*([-*•]|\d+[.)])\s+/, ''))
      const Lista = numerada ? 'ol' : 'ul'
      bloques.push(
        <Lista key={clave} className={`my-1.5 space-y-1 ps-5 ${numerada ? 'list-decimal' : 'list-disc'}`}>
          {items.map((it, j) => <li key={j}>{enLinea(it, `${clave}${j}`)}</li>)}
        </Lista>
      )
      continue
    }
    const parrafo: string[] = []
    while (i < lineas.length && lineas[i].trim() && !/^(#{1,4}\s|\s*([-*•]|\d+[.)])\s+|\s*\|)/.test(lineas[i])) parrafo.push(lineas[i++])
    if (!parrafo.length) parrafo.push(lineas[i++])
    bloques.push(
      <p key={clave} className='my-1.5'>
        {parrafo.map((p, j) => <Fragment key={j}>{j > 0 && <br />}{enLinea(p, `${clave}${j}`)}</Fragment>)}
      </p>
    )
  }
  return <div className='text-sm leading-relaxed'>{bloques}</div>
}
