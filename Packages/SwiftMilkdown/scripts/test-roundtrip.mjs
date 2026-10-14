// Round-trip чек-листов (§6.15, §10.1 ТЗ): markdown → модель редактора Milkdown → markdown
// без потерь. Парсер и сериализатор — те же пресеты (commonmark + gfm), что в src/main.ts.
// Запуск: ./scripts/test-roundtrip.sh   (Docker, Node на машине не нужен)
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
// У Node свои Event/CustomEvent — jsdom-овский dispatchEvent принимает только свои.
for (const name of ['Event', 'CustomEvent', 'EventTarget']) {
  globalThis[name] = dom.window[name]
}
// Методы EventTarget лежат на прототипе window и в getOwnPropertyNames не попадают.
for (const name of ['addEventListener', 'removeEventListener', 'dispatchEvent']) {
  globalThis[name] = dom.window[name].bind(dom.window)
}
globalThis.document = dom.window.document

const { configureMarkdownOutput } = await import('../src/minote/markdownOutput.ts')
const { Editor, rootCtx, parserCtx, serializerCtx } = await import('@milkdown/kit/core')
const { commonmark } = await import('@milkdown/kit/preset/commonmark')
const { gfm } = await import('@milkdown/kit/preset/gfm')

const editor = await Editor.make()
  .config((ctx) => {
    ctx.set(rootCtx, document.getElementById('editor'))
    configureMarkdownOutput(ctx)
  })
  .use(commonmark)
  .use(gfm)
  .create()

function roundTrip(markdown) {
  let output = ''
  editor.action((ctx) => {
    output = ctx.get(serializerCtx)(ctx.get(parserCtx)(markdown))
  })
  return output.replace(/\n+$/, '')
}

// [вход, ожидаемый выход]. Нормализация «[]» → «[ ]» живёт в Swift (Checklist.normalizingBrokenMarkers)
// и покрыта юнит-тестами там — до редактора доходит уже нормализованный текст.
const cases = [
  ['- [ ] a', '- [ ] a'],
  ['- [x] a', '- [x] a'],
  ['- [X] a', '- [x] a'],
  ['* [ ] a', '- [ ] a'],
  ['+ [x] a', '- [x] a'],
  ['- [ ] a\n- [x] b\n- [ ] c', '- [ ] a\n- [x] b\n- [ ] c'],
  ['- [ ] a\n  - [x] b\n  - [ ] c', '- [ ] a\n  - [x] b\n  - [ ] c'],
  ['1. [ ] a\n2. [x] b', '1. [ ] a\n2. [x] b'],
  ['1) [ ] a', '1. [ ] a'],
  ['> - [ ] a\n> - [x] b', '> - [ ] a\n> - [x] b'],
  ['- [ ] a\n\n```\n- [ ] example\n```', '- [ ] a\n\n```\n- [ ] example\n```'],
  ['- plain\n- [ ] task', '- plain\n- [ ] task'],
  ['- [ ] **bold** and [link](https://example.com)', '- [ ] **bold** and [link](https://example.com)'],
  // §6.19: Milkdown экранирует «[[» → «\[\[» (закрывающие скобки остаются). Это ожидаемо:
  // защиту снимает Swift перед сохранением (NoteLinks.unescapeBrackets, покрыто юнит-тестами).
  // Здесь фиксируем форму, на которую рассчитан unescape, — смена поведения Milkdown заметна.
  ['See [[Note B]] now', 'See \\[\\[Note B]] now'],
  ['See [[Note B|alias]] now', 'See \\[\\[Note B|alias]] now'],
  ['- [[A]] and [[B]]', '- \\[\\[A]] and \\[\\[B]]'],
  ['`[[code]]` and [[real]]', '`[[code]]` and \\[\\[real]]'],
]

let failed = 0
for (const [input, expected] of cases) {
  const actual = roundTrip(input)
  const ok = actual === expected
  if (!ok) failed += 1
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${JSON.stringify(input)}\n       → ${JSON.stringify(actual)}${ok ? '' : `\n       expected ${JSON.stringify(expected)}`}`)
}

// Идемпотентность: повторный проход ничего не меняет.
for (const [input] of cases) {
  const once = roundTrip(input)
  const twice = roundTrip(once)
  if (once !== twice) {
    failed += 1
    console.log(`FAIL not idempotent: ${JSON.stringify(input)}\n       ${JSON.stringify(once)}\n       ${JSON.stringify(twice)}`)
  }
}

console.log(failed === 0 ? '\nAll checklist round-trip cases passed' : `\n${failed} case(s) failed`)
process.exit(failed === 0 ? 0 : 1)
