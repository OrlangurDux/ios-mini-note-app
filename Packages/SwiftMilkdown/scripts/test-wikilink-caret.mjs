// §6.19: набор «[[query» сразу после инлайн-кода должен быть обычным текстом,
// чтобы движок caretContext видел wiki-query. Проверяет ту же mark-schema конфигурацию
// и appendTransaction, которые использует боевой редактор.
import { pathToFileURL } from 'node:url'

const { JSDOM } = await import(pathToFileURL(process.env.JSDOM_ENTRY).href)
const dom = new JSDOM('<!doctype html><html><body><div id="editor"></div></body></html>', {
  pretendToBeVisual: true,
})
for (const key of Object.getOwnPropertyNames(dom.window)) {
  if (key in globalThis && key !== 'document' && key !== 'navigator') continue
  try {
    Object.defineProperty(globalThis, key, { value: dom.window[key], configurable: true, writable: true })
  } catch {}
}
Object.defineProperty(globalThis, 'navigator', { value: dom.window.navigator, configurable: true })
globalThis.window = dom.window
for (const name of ['Event', 'CustomEvent', 'EventTarget']) {
  globalThis[name] = dom.window[name]
}
for (const name of ['addEventListener', 'removeEventListener', 'dispatchEvent']) {
  globalThis[name] = dom.window[name].bind(dom.window)
}
globalThis.document = dom.window.document

const { Editor, defaultValueCtx, editorViewCtx, rootCtx } = await import('@milkdown/kit/core')
const { commonmark } = await import('@milkdown/kit/preset/commonmark')
const { gfm } = await import('@milkdown/kit/preset/gfm')
const { TextSelection } = await import('@milkdown/prose/state')
const { computeFormatState, configureMiniNoteMarkSchema, formatStatePlugin } = await import('../src/minote/formatting.ts')
const { configureMarkdownOutput } = await import('../src/minote/markdownOutput.ts')

const initial = 'See [[Beta]] and [[Missing]] and `[[Beta]]`'
const editor = await Editor.make()
  .config((ctx) => {
    ctx.set(rootCtx, document.getElementById('editor'))
    ctx.set(defaultValueCtx, initial)
    configureMarkdownOutput(ctx)
    configureMiniNoteMarkSchema(ctx)
  })
  .use(commonmark)
  .use(gfm)
  .use(formatStatePlugin)
  .create()

let actual
editor.action((ctx) => {
  const view = ctx.get(editorViewCtx)
  view.dispatch(view.state.tr.setSelection(TextSelection.atEnd(view.state.doc)))
  const pos = view.state.selection.from
  const typed = ' [[Be'
  const inlineCode = view.state.schema.marks.inlineCode
  // Имитируем реальный contenteditable: браузер вставляет текст на правой границе
  // внутрь завершающего <code>. Плагин обязан сразу снять mark с такого ввода.
  const markedText = view.state.schema.text(typed, [inlineCode.create()])
  const tr = view.state.tr.replaceWith(pos, pos, markedText)
  tr.setSelection(TextSelection.create(tr.doc, pos + typed.length))
  view.dispatch(tr)
  actual = {
    caretBefore: computeFormatState(view.state).caretBefore,
    typedHasInlineCode: view.state.doc.rangeHasMark(pos, pos + typed.length, inlineCode),
  }
})

const ok = actual.caretBefore.endsWith('[[Be') && !actual.typedHasInlineCode
console.log(`${ok ? 'ok  ' : 'FAIL'} caret after inline code → ${JSON.stringify(actual)}`)
process.exit(ok ? 0 : 1)
