/**
 * MiniNote: команды форматирования и отчёт о текущем форматировании для нативной панели
 * инструментов. Локальное дополнение к SwiftMilkdown — весь код здесь, в оригинальных файлах
 * автора только точка подключения в main.ts (см. UPSTREAM.md), чтобы обновление до новой
 * версии SwiftMilkdown сводилось к переносу пары строк.
 *
 * Swift → JS:  window.editorBridge.runCommand(name, arg?)
 * JS → Swift:  postMessage({ type: 'formatState', state })  — при каждом изменении состояния
 */
import type { Ctx } from '@milkdown/kit/ctx'
import type { Editor } from '@milkdown/kit/core'
import { commandsCtx, editorViewCtx } from '@milkdown/kit/core'
import { $prose } from '@milkdown/kit/utils'
import {
  createCodeBlockCommand,
  insertHardbreakCommand,
  insertHrCommand,
  insertImageCommand,
  inlineCodeSchema,
  liftListItemCommand,
  linkSchema,
  sinkListItemCommand,
  toggleEmphasisCommand,
  toggleInlineCodeCommand,
  toggleLinkCommand,
  toggleStrongCommand,
  turnIntoTextCommand,
  wrapInBlockquoteCommand,
  wrapInBulletListCommand,
  wrapInHeadingCommand,
  wrapInOrderedListCommand,
} from '@milkdown/kit/preset/commonmark'
import { insertTableCommand, toggleStrikethroughCommand } from '@milkdown/kit/preset/gfm'
import { redoCommand, undoCommand } from '@milkdown/kit/plugin/history'
import { lift } from '@milkdown/prose/commands'
import { redoDepth, undoDepth } from '@milkdown/prose/history'
import type { Mark, MarkType } from '@milkdown/prose/model'
import { liftListItem, sinkListItem } from '@milkdown/prose/schema-list'
import type { EditorState } from '@milkdown/prose/state'
import { Plugin, PluginKey, TextSelection } from '@milkdown/prose/state'
import {
  addColumnAfter,
  addColumnBefore,
  addRowAfter,
  addRowBefore,
  deleteColumn,
  deleteRow,
  deleteTable,
} from '@milkdown/prose/tables'
import type { EditorView } from '@milkdown/prose/view'

export interface FormatState {
  bold: boolean
  italic: boolean
  strikethrough: boolean
  inlineCode: boolean
  link: boolean
  /** href ссылки под курсором ('' — ссылки нет) — для предзаполнения диалога правки */
  linkHref: string
  /** 0 — не заголовок, 1…6 — уровень заголовка */
  heading: number
  bulletList: boolean
  orderedList: boolean
  taskList: boolean
  blockquote: boolean
  codeBlock: boolean
  inTable: boolean
  canIndent: boolean
  canOutdent: boolean
  canUndo: boolean
  canRedo: boolean
  /** §6.19: текст блока слева от курсора (до 120 символов) — Swift ищет в нём незакрытую «[[». */
  caretBefore: string
  /** Два символа справа от курсора — чтобы заменить уже стоящие «]]» при правке готовой ссылки. */
  caretAfter: string
  /** Позиция курсора в координатах WKWebView (CSS px = pt); null — курсор не в обычном тексте. */
  caretRect: { x: number; y: number; width: number; height: number } | null
  /** Видимый размер web view в тех же координатах, что caretRect. */
  viewportWidth: number
  viewportHeight: number
}

/** MiniNote-правки схемы marks: границы link/inline-code не затягивают новый обычный текст. */
export function configureMiniNoteMarkSchema(ctx: Ctx) {
  // Link mark must not be inclusive: typing right after a link should start plain text,
  // not extend the link. Milkdown core закрывает это как app-level customization.
  ctx.update(linkSchema.key, (prev) => (c) => ({
    ...prev(c),
    inclusive: false,
  }))

  // Аналогично inline code: иначе курсор в конце строки после закрывающего backtick
  // продолжает код, и введённая там «[[…» справедливо не считается wiki-ссылкой.
  ctx.update(inlineCodeSchema.key, (prev) => (c) => ({
    ...prev(c),
    inclusive: false,
  }))
}

export type FormatCommand =
  | 'bold'
  | 'italic'
  | 'strikethrough'
  | 'inlineCode'
  | 'link' // arg: { href, text? } — ставит/меняет ссылку
  | 'unlink'
  | 'heading' // arg: уровень 1…6
  | 'paragraph'
  | 'bulletList'
  | 'orderedList'
  | 'taskList'
  | 'indent'
  | 'outdent'
  | 'blockquote'
  | 'codeBlock'
  | 'horizontalRule'
  | 'hardBreak'
  | 'image' // arg: { src, alt? }
  | 'table' // arg: { rows?, cols? }
  | 'addRowBefore'
  | 'addRowAfter'
  | 'addColumnBefore'
  | 'addColumnAfter'
  | 'deleteRow'
  | 'deleteColumn'
  | 'deleteTable'
  | 'clearFormatting'
  | 'wikiLink' // arg: { title, removeBefore, removeAfter } — §6.19, вставка «[[Название]]»
  | 'undo'
  | 'redo'

function isMarkActive(state: EditorState, name: string): boolean {
  const type = state.schema.marks[name]
  if (!type) return false
  const { from, to, empty, $from } = state.selection
  if (empty) return !!type.isInSet(state.storedMarks ?? $from.marks())
  return state.doc.rangeHasMark(from, to, type)
}

/** Непрерывный диапазон марки `type` вокруг позиции `pos` в пределах текстового блока. */
function markRange(state: EditorState, pos: number, type: MarkType): { from: number; to: number; mark: Mark } | null {
  const $pos = state.doc.resolve(pos)
  const parent = $pos.parent
  let childFrom = $pos.start()
  // Склеиваем соседние текстовые узлы с одинаковой маркой в отрезки и берём тот,
  // что содержит pos (включая границы — курсор сразу за ссылкой тоже «в ссылке»).
  let current: { from: number; to: number; mark: Mark } | null = null
  for (let i = 0; i < parent.childCount; i++) {
    const child = parent.child(i)
    const childTo = childFrom + child.nodeSize
    const found = type.isInSet(child.marks)
    if (found && current && found.eq(current.mark)) {
      current.to = childTo
    } else {
      if (current && current.from <= pos && pos <= current.to) return current
      current = found ? { from: childFrom, to: childTo, mark: found } : null
    }
    childFrom = childTo
  }
  return current && current.from <= pos && pos <= current.to ? current : null
}

function currentLinkHref(state: EditorState): string {
  const type = state.schema.marks.link
  if (!type) return ''
  const { $from, from, to, empty } = state.selection
  if (empty) {
    const range = markRange(state, from, type)
    return range ? String(range.mark.attrs.href ?? '') : ''
  }
  let href = ''
  state.doc.nodesBetween(from, to, (node) => {
    const mark = type.isInSet(node.marks)
    if (mark && !href) href = String(mark.attrs.href ?? '')
  })
  return href || String(type.isInSet($from.marks())?.attrs.href ?? '')
}

export function computeFormatState(state: EditorState, view?: EditorView): FormatState {
  const { $from } = state.selection
  let bulletList = false
  let orderedList = false
  let taskList = false
  let blockquote = false
  let inTable = false
  let listFound = false
  // Снизу вверх: для вложенных списков значение имеет ближайший к курсору список.
  for (let depth = $from.depth; depth > 0; depth--) {
    const node = $from.node(depth)
    const name = node.type.name
    if (!listFound && name === 'list_item') {
      taskList = node.attrs.checked != null
    }
    if (!listFound && (name === 'bullet_list' || name === 'ordered_list')) {
      listFound = true
      bulletList = name === 'bullet_list' && !taskList
      orderedList = name === 'ordered_list' && !taskList
    }
    if (name === 'blockquote') blockquote = true
    if (name === 'table') inTable = true
  }
  const listItem = state.schema.nodes.list_item
  const parent = $from.parent
  const linkHref = currentLinkHref(state)
  return {
    bold: isMarkActive(state, 'strong'),
    italic: isMarkActive(state, 'emphasis'),
    strikethrough: isMarkActive(state, 'strike_through'),
    inlineCode: isMarkActive(state, 'inlineCode'),
    link: linkHref !== '' || isMarkActive(state, 'link'),
    linkHref,
    heading: parent.type.name === 'heading' ? Number(parent.attrs.level) || 0 : 0,
    bulletList,
    orderedList,
    taskList,
    blockquote,
    codeBlock: parent.type.name === 'code_block',
    inTable,
    canIndent: listItem ? sinkListItem(listItem)(state) : false,
    canOutdent: listItem ? liftListItem(listItem)(state) : false,
    canUndo: undoDepth(state) > 0,
    canRedo: redoDepth(state) > 0,
    ...caretContext(state, view),
    ...viewportSize(),
  }
}

function viewportSize(): { viewportWidth: number; viewportHeight: number } {
  const viewport = window.visualViewport
  const scale = viewport?.scale || 1
  const round = (value: number) => Math.round(value * 2) / 2
  return {
    viewportWidth: round((viewport?.width ?? window.innerWidth) * scale),
    viewportHeight: round((viewport?.height ?? window.innerHeight) * scale),
  }
}

/** Текст вокруг курсора внутри его текстового блока (пусто при выделении и в коде). */
function caretContext(
  state: EditorState,
  view?: EditorView,
): { caretBefore: string; caretAfter: string; caretRect: FormatState['caretRect'] } {
  const empty = { caretBefore: '', caretAfter: '', caretRect: null }
  const { selection } = state
  const { $from } = selection
  const parent = $from.parent
  const inlineCode = state.schema.marks.inlineCode
  const start = $from.start()
  const end = $from.end()
  const pos = $from.pos
  // На границе сразу после инлайн-кода `$from.marks()` всё ещё может содержать code,
  // хотя новые символы уже обычные. Поэтому смотрим на реальный последний символ
  // перед курсором: только если он сам в коде, контекст ссылок подавляем.
  const lastCharIsInlineCode = !!inlineCode && pos > start && state.doc.rangeHasMark(pos - 1, pos, inlineCode)
  if (!selection.empty || !parent.isTextblock || parent.type.spec.code || lastCharIsInlineCode) {
    return empty
  }
  const before = state.doc.textBetween(Math.max(start, pos - 120), pos, '\n', '\ufffc')
  const after = state.doc.textBetween(pos, Math.min(end, pos + 2), '\n', '\ufffc')

  let caretRect: FormatState['caretRect'] = null
  if (view) {
    try {
      const coords = view.coordsAtPos(pos)
      const viewport = window.visualViewport
      const scale = viewport?.scale || 1
      const offsetX = viewport?.offsetLeft || 0
      const offsetY = viewport?.offsetTop || 0
      const round = (value: number) => Math.round(value * 2) / 2
      caretRect = {
        x: round((coords.left - offsetX) * scale),
        y: round((coords.top - offsetY) * scale),
        width: round((coords.right - coords.left) * scale),
        height: round((coords.bottom - coords.top) * scale),
      }
    } catch {
      caretRect = null
    }
  }
  return { caretBefore: before, caretAfter: after, caretRect }
}

/** Заменяет набранное «[[запрос» (и стоящие следом «]]») на «[[Название]]», курсор — после скобок. */
function insertWikiLink(view: EditorView, arg: { title: string; removeBefore?: number; removeAfter?: number }) {
  const { state } = view
  const { $from } = state.selection
  if (!state.selection.empty || !$from.parent.isTextblock) return
  const pos = $from.pos
  const from = Math.max($from.start(), pos - Math.max(0, arg.removeBefore ?? 0))
  const to = Math.min($from.end(), pos + Math.max(0, arg.removeAfter ?? 0))
  const text = `[[${arg.title}]]`
  // Вставляем именно plain text node: insertText унаследовал бы marks позиции
  // (например inline code на границе), а wiki-ссылка по §6.19 в коде не работает.
  const tr = state.tr.replaceWith(from, to, state.schema.text(text))
  tr.setSelection(TextSelection.create(tr.doc, from + text.length))
  view.dispatch(tr)
}

/** Проставляет attrs.checked всем пунктам списка в выделении (null — обычный пункт). */
function setTaskChecked(view: EditorView, checked: boolean | null) {
  const { state } = view
  const listItem = state.schema.nodes.list_item
  const { from, to, $from } = state.selection
  const tr = state.tr
  const positions = new Set<number>()
  state.doc.nodesBetween(from, to, (node, pos) => {
    if (node.type === listItem) positions.add(pos)
  })
  for (let depth = $from.depth; depth > 0; depth--) {
    if ($from.node(depth).type === listItem) {
      positions.add($from.before(depth))
      break
    }
  }
  positions.forEach((pos) => {
    const node = tr.doc.nodeAt(pos)
    if (node) tr.setNodeMarkup(pos, undefined, { ...node.attrs, checked })
  })
  if (tr.docChanged) view.dispatch(tr)
}

function applyLink(view: EditorView, href: string, text?: string) {
  const { state } = view
  const type = state.schema.marks.link
  if (!type || !href) return
  const mark = type.create({ href })
  const { from, to, empty } = state.selection
  if (empty) {
    const existing = markRange(state, from, type)
    if (existing) {
      view.dispatch(state.tr.removeMark(existing.from, existing.to, type).addMark(existing.from, existing.to, mark))
      return
    }
    // Нечего выделять — вставляем текст ссылки (подпись или сам адрес).
    const label = text && text.trim() ? text : href
    const tr = state.tr.insert(from, state.schema.text(label, [mark]))
    tr.setSelection(TextSelection.create(tr.doc, from + label.length))
    tr.setStoredMarks([])
    view.dispatch(tr)
    return
  }
  view.dispatch(state.tr.removeMark(from, to, type).addMark(from, to, mark))
}

function removeLink(view: EditorView) {
  const { state } = view
  const type = state.schema.marks.link
  if (!type) return
  const { from, to, empty } = state.selection
  const range = empty ? markRange(state, from, type) : { from, to }
  if (range) view.dispatch(state.tr.removeMark(range.from, range.to, type))
}

function clearFormatting(ctx: Ctx, view: EditorView) {
  const { state } = view
  const { from, to, empty } = state.selection
  if (empty) {
    view.dispatch(state.tr.setStoredMarks([]))
  } else {
    view.dispatch(state.tr.removeMark(from, to))
  }
  const parent = view.state.selection.$from.parent.type.name
  if (parent === 'heading' || parent === 'code_block') {
    ctx.get(commandsCtx).call(turnIntoTextCommand.key)
  }
}

/**
 * Кнопки-переключатели: повторное нажатие снимает форматирование
 * (заголовок → текст, список → обычные абзацы, цитата → без цитаты, блок кода → текст).
 */
export function runFormatCommand(ctx: Ctx, command: FormatCommand, arg?: any) {
  const commands = ctx.get(commandsCtx)
  const view = ctx.get(editorViewCtx)
  const current = computeFormatState(view.state)
  const run = (cmd: (state: EditorState, dispatch?: EditorView['dispatch']) => boolean) =>
    cmd(view.state, view.dispatch)

  switch (command) {
    case 'bold':
      commands.call(toggleStrongCommand.key)
      break
    case 'italic':
      commands.call(toggleEmphasisCommand.key)
      break
    case 'strikethrough':
      commands.call(toggleStrikethroughCommand.key)
      break
    case 'inlineCode':
      commands.call(toggleInlineCodeCommand.key)
      break
    case 'link':
      if (arg?.href) applyLink(view, String(arg.href), arg.text ? String(arg.text) : undefined)
      else if (current.link) removeLink(view)
      else commands.call(toggleLinkCommand.key, { href: '' })
      break
    case 'unlink':
      removeLink(view)
      break
    case 'heading': {
      const target = Math.min(Math.max(Number(arg) || 1, 1), 6)
      if (current.heading === target) commands.call(turnIntoTextCommand.key)
      else commands.call(wrapInHeadingCommand.key, target)
      break
    }
    case 'paragraph':
      commands.call(turnIntoTextCommand.key)
      break
    case 'bulletList':
      if (current.bulletList) {
        commands.call(liftListItemCommand.key)
      } else if (current.taskList) {
        setTaskChecked(view, null)
        if (!computeFormatState(view.state).bulletList) {
          commands.call(liftListItemCommand.key)
          commands.call(wrapInBulletListCommand.key)
        }
      } else {
        if (current.orderedList) commands.call(liftListItemCommand.key)
        commands.call(wrapInBulletListCommand.key)
      }
      break
    case 'orderedList':
      if (current.orderedList) {
        commands.call(liftListItemCommand.key)
      } else {
        if (current.taskList) setTaskChecked(view, null)
        if (current.bulletList || current.taskList) commands.call(liftListItemCommand.key)
        commands.call(wrapInOrderedListCommand.key)
      }
      break
    case 'taskList':
      if (current.taskList) {
        setTaskChecked(view, null)
      } else {
        if (current.orderedList) commands.call(liftListItemCommand.key)
        if (!computeFormatState(view.state).bulletList) commands.call(wrapInBulletListCommand.key)
        setTaskChecked(view, false)
      }
      break
    case 'indent':
      commands.call(sinkListItemCommand.key)
      break
    case 'outdent':
      commands.call(liftListItemCommand.key)
      break
    case 'blockquote':
      if (current.blockquote) run(lift)
      else commands.call(wrapInBlockquoteCommand.key)
      break
    case 'codeBlock':
      if (current.codeBlock) commands.call(turnIntoTextCommand.key)
      else commands.call(createCodeBlockCommand.key)
      break
    case 'horizontalRule':
      commands.call(insertHrCommand.key)
      break
    case 'hardBreak':
      commands.call(insertHardbreakCommand.key)
      break
    case 'image':
      if (arg?.src) commands.call(insertImageCommand.key, { src: String(arg.src), alt: String(arg.alt ?? '') })
      break
    case 'table': {
      const before = view.state.selection.from
      commands.call(insertTableCommand.key, {
        row: Math.max(Number(arg?.rows) || 3, 2),
        col: Math.max(Number(arg?.cols) || 3, 1),
      })
      // Вставка в непустой абзац кладёт таблицу ПОСЛЕ него, а курсор оставляет в абзаце —
      // переносим курсор в первую ячейку новой таблицы, чтобы сразу печатать в ней.
      const { doc } = view.state
      let tablePos = -1
      doc.nodesBetween(Math.max(before - 1, 0), doc.content.size, (node, pos) => {
        if (tablePos >= 0) return false
        if (node.type.name === 'table' && pos + node.nodeSize > before) {
          tablePos = pos
          return false
        }
        return true
      })
      if (tablePos >= 0) {
        view.dispatch(view.state.tr.setSelection(TextSelection.near(doc.resolve(tablePos + 1))).scrollIntoView())
      }
      break
    }
    case 'addRowBefore':
      run(addRowBefore)
      break
    case 'addRowAfter':
      run(addRowAfter)
      break
    case 'addColumnBefore':
      run(addColumnBefore)
      break
    case 'addColumnAfter':
      run(addColumnAfter)
      break
    case 'deleteRow':
      run(deleteRow)
      break
    case 'deleteColumn':
      run(deleteColumn)
      break
    case 'deleteTable':
      run(deleteTable)
      break
    case 'clearFormatting':
      clearFormatting(ctx, view)
      break
    case 'wikiLink':
      insertWikiLink(view, arg)
      break
    case 'undo':
      commands.call(undoCommand.key)
      break
    case 'redo':
      commands.call(redoCommand.key)
      break
  }
  view.focus()
}

function postFormatState(state: FormatState) {
  window.webkit?.messageHandlers?.editorBridge?.postMessage({ type: 'formatState', state })
}

let wikiLinkPopoverVisible = false

/** ProseMirror-плагин: после каждого обновления вида шлёт состояние в Swift, если оно изменилось. */
export const formatStatePlugin = $prose(() => {
  let last = ''
  const report = (view: EditorView) => {
    const next = computeFormatState(view.state, view)
    const json = JSON.stringify(next)
    if (json === last) return
    last = json
    postFormatState(next)
  }
  return new Plugin({
    key: new PluginKey('MINOTE_FORMAT_STATE'),
    appendTransaction: (transactions, oldState, newState) => {
      const inlineCode = newState.schema.marks.inlineCode
      const { selection, storedMarks } = newState
      if (!inlineCode || !selection.empty) return null
      const { $from } = selection
      const pos = $from.pos
      if (!$from.parent.isTextblock) return null

      const oldFrom = oldState.selection.$from
      const oldPos = oldFrom.pos
      const oldStart = oldFrom.start()
      const oldEnd = oldFrom.end()
      const oldBeforeIsCode = oldPos > oldStart && oldState.doc.rangeHasMark(oldPos - 1, oldPos, inlineCode)
      const oldAfterIsCode = oldPos < oldEnd && oldState.doc.rangeHasMark(oldPos, oldPos + 1, inlineCode)

      // В contenteditable браузер физически вставляет символы внутрь завершающего <code>,
      // даже если курсор логически стоял на его правой границе. Освобождаем такой freshly-
      // typed текст от inline-code: иначе «[[query» после `кода` навсегда остаётся кодом.
      if (
        transactions.some((tr) => tr.docChanged) &&
        oldBeforeIsCode &&
        !oldAfterIsCode &&
        pos > oldPos &&
        newState.doc.rangeHasMark(oldPos, pos, inlineCode)
      ) {
        return newState.tr.removeMark(oldPos, pos, inlineCode)
      }

      // Дополнительно держим storedMarks пустыми на правой границе — это нужно для
      // программных вставок и для правильного состояния нативной кнопки Inline code.
      if (storedMarks && storedMarks.length === 0) return null
      const start = $from.start()
      const end = $from.end()
      const beforeIsCode = pos > start && newState.doc.rangeHasMark(pos - 1, pos, inlineCode)
      const afterIsCode = pos < end && newState.doc.rangeHasMark(pos, pos + 1, inlineCode)
      if (beforeIsCode && !afterIsCode) return newState.tr.setStoredMarks([])
      return null
    },
    view: (view) => {
      let frame = 0
      const scheduleReport = () => {
        if (frame) return
        frame = requestAnimationFrame(() => {
          frame = 0
          report(view)
        })
      }
      const onKeyDown = (event: KeyboardEvent) => {
        if (!wikiLinkPopoverVisible || event.isComposing) return
        if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return
        let key: string | null = null
        if (event.key === 'ArrowDown') key = 'down'
        else if (event.key === 'ArrowUp') key = 'up'
        else if (event.key === 'Enter' || event.key === 'Tab') key = 'confirm'
        else if (event.key === 'Escape') key = 'dismiss'
        if (!key) return
        event.preventDefault()
        event.stopPropagation()
        window.webkit?.messageHandlers?.editorBridge?.postMessage({ type: 'wikilink-key', key })
      }

      const scroller = view.dom.closest('#editor')
      scroller?.addEventListener('scroll', scheduleReport, { passive: true })
      window.addEventListener('resize', scheduleReport)
      window.visualViewport?.addEventListener('resize', scheduleReport)
      window.visualViewport?.addEventListener('scroll', scheduleReport)
      view.dom.addEventListener('keydown', onKeyDown, true)
      report(view)

      return {
        update: (updatedView) => report(updatedView),
        destroy: () => {
          if (frame) cancelAnimationFrame(frame)
          scroller?.removeEventListener('scroll', scheduleReport)
          window.removeEventListener('resize', scheduleReport)
          window.visualViewport?.removeEventListener('resize', scheduleReport)
          window.visualViewport?.removeEventListener('scroll', scheduleReport)
          view.dom.removeEventListener('keydown', onKeyDown, true)
        },
      }
    },
  })
})

/** Добавляет runCommand к window.editorBridge (объект бриджа автора не меняется). */
export function installFormattingBridge(editor: Editor, bridge: object) {
  Object.assign(bridge, {
    runCommand(command: FormatCommand, arg?: unknown) {
      try {
        editor.action((ctx) => runFormatCommand(ctx, command, arg))
      } catch (error) {
        console.error('Error running format command:', error)
      }
    },
    setWikiLinkPopoverVisible(visible: unknown) {
      wikiLinkPopoverVisible = visible === true
    },
  })
}
