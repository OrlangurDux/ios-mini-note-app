//
//  MilkdownCommander.swift
//  SwiftMilkdown (локальное дополнение MiniNote, см. UPSTREAM.md)
//
//  Мост для нативной панели форматирования. Команды уходят в JS как
//  window.editorBridge.runCommand(name, arg) (src/minote/formatting.ts), а редактор после
//  каждого изменения курсора/документа присылает текущее форматирование (`formatState`) —
//  по нему панель подсвечивает активные кнопки и включает/выключает зависимые.
//

import Combine
import WebKit

public enum MilkdownCommand: Sendable, Equatable {
  case bold
  case italic
  case strikethrough
  case inlineCode
  /// Ставит ссылку на выделение (или правит ссылку под курсором); без выделения вставляет
  /// `text` (или сам адрес) как текст ссылки.
  case link(href: String, text: String? = nil)
  case unlink
  case heading(Int)
  case paragraph
  case bulletList
  case orderedList
  case taskList
  case indent
  case outdent
  case blockquote
  case codeBlock
  case horizontalRule
  case hardBreak
  case image(src: String, alt: String = "")
  case table(rows: Int = 3, columns: Int = 3)
  case addRowBefore
  case addRowAfter
  case addColumnBefore
  case addColumnAfter
  case deleteRow
  case deleteColumn
  case deleteTable
  case clearFormatting
  /// §6.19: заменяет набранное «[[запрос» (и стоящие следом «]]») на «[[Название]]».
  case wikiLink(title: String, removeBefore: Int, removeAfter: Int)
  case undo
  case redo

  fileprivate var name: String {
    switch self {
    case .bold: "bold"
    case .italic: "italic"
    case .strikethrough: "strikethrough"
    case .inlineCode: "inlineCode"
    case .link: "link"
    case .unlink: "unlink"
    case .heading: "heading"
    case .paragraph: "paragraph"
    case .bulletList: "bulletList"
    case .orderedList: "orderedList"
    case .taskList: "taskList"
    case .indent: "indent"
    case .outdent: "outdent"
    case .blockquote: "blockquote"
    case .codeBlock: "codeBlock"
    case .horizontalRule: "horizontalRule"
    case .hardBreak: "hardBreak"
    case .image: "image"
    case .table: "table"
    case .addRowBefore: "addRowBefore"
    case .addRowAfter: "addRowAfter"
    case .addColumnBefore: "addColumnBefore"
    case .addColumnAfter: "addColumnAfter"
    case .deleteRow: "deleteRow"
    case .deleteColumn: "deleteColumn"
    case .deleteTable: "deleteTable"
    case .clearFormatting: "clearFormatting"
    case .wikiLink: "wikiLink"
    case .undo: "undo"
    case .redo: "redo"
    }
  }

  fileprivate var argument: Any? {
    switch self {
    case .link(let href, let text):
      var payload: [String: String] = ["href": href]
      if let text { payload["text"] = text }
      return payload
    case .heading(let level): return min(max(level, 1), 6)
    case .image(let src, let alt): return ["src": src, "alt": alt]
    case .table(let rows, let columns): return ["rows": rows, "cols": columns]
    case .wikiLink(let title, let removeBefore, let removeAfter):
      return ["title": title, "removeBefore": removeBefore, "removeAfter": removeAfter]
    default: return nil
    }
  }
}

/// Прямоугольник курсора в координатах WKWebView (в пунктах, не device pixels).
public struct MilkdownCaretRect: Equatable, Sendable, Decodable {
  public var x = 0.0
  public var y = 0.0
  public var width = 0.0
  public var height = 0.0

  public init() {}
}

/// Клавиша, перехваченная JS-стороной, пока открыт popover wiki-подсказок.
public enum MilkdownWikiLinkKey: String, Sendable {
  case down
  case up
  case confirm
  case dismiss
}

/// Форматирование в позиции курсора/выделения — зеркало FormatState из formatting.ts.
public struct MilkdownFormatState: Equatable, Sendable, Decodable {
  public var bold = false
  public var italic = false
  public var strikethrough = false
  public var inlineCode = false
  public var link = false
  /// Адрес ссылки под курсором ("" — ссылки нет).
  public var linkHref = ""
  /// 0 — обычный текст, 1…6 — уровень заголовка.
  public var heading = 0
  public var bulletList = false
  public var orderedList = false
  public var taskList = false
  public var blockquote = false
  public var codeBlock = false
  public var inTable = false
  public var canIndent = false
  public var canOutdent = false
  public var canUndo = false
  public var canRedo = false
  /// Текст блока слева от курсора и два символа справа — по ним приложение определяет «[[…».
  public var caretBefore = ""
  public var caretAfter = ""
  /// Координаты курсора внутри web view; nil — курсор не в обычном тексте.
  public var caretRect: MilkdownCaretRect?
  /// Видимый размер web view в тех же координатах, что caretRect.
  public var viewportWidth = 0.0
  public var viewportHeight = 0.0

  public init() {}
}

@MainActor
public final class MilkdownCommander: ObservableObject {
  @Published public private(set) var state = MilkdownFormatState()
  public let wikiLinkKeyEvents = PassthroughSubject<MilkdownWikiLinkKey, Never>()
  weak var webView: WKWebView?

  public init() {}

  public func perform(_ command: MilkdownCommand) {
    var arguments = [command.name]
    // JSON-кодирование аргумента — безопасная передача пользовательских строк (ссылки,
    // подписи) в JS без ручного экранирования.
    if let argument = command.argument,
      let data = try? JSONSerialization.data(withJSONObject: [argument]),
      let json = String(data: data, encoding: .utf8)
    {
      arguments = [command.name, String(json.dropFirst().dropLast())]
    }
    let nameLiteral = "'\(arguments[0])'"
    let call = ([nameLiteral] + arguments.dropFirst()).joined(separator: ", ")
    webView?.evaluateJavaScript("window.editorBridge?.runCommand?.(\(call));", completionHandler: nil)
  }

  /// Сообщает JS, виден ли нативный popover подсказок: только тогда стрелки/Enter/Esc
  /// перехватываются у редактора и уходят в приложение.
  public func setWikiLinkPopoverVisible(_ visible: Bool) {
    let flag = visible ? "true" : "false"
    webView?.evaluateJavaScript(
      "window.editorBridge?.setWikiLinkPopoverVisible?.(\(flag));",
      completionHandler: nil
    )
  }

  func receive(stateMessage: Any) {
    guard JSONSerialization.isValidJSONObject(stateMessage),
      let data = try? JSONSerialization.data(withJSONObject: stateMessage),
      let decoded = try? JSONDecoder().decode(MilkdownFormatState.self, from: data),
      decoded != state
    else { return }
    state = decoded
  }

  func receive(wikiLinkKey rawValue: String) {
    guard let key = MilkdownWikiLinkKey(rawValue: rawValue) else { return }
    wikiLinkKeyEvents.send(key)
  }
}
