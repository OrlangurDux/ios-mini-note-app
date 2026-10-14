//
//  NoteDisplay.swift
//  MiniNote
//
//  Превью и статус-маппинг для списка/карточки заметки (§6.4, §6.7). Полноценный
//  CommonMark-рендер для просмотра заметки — отдельная задача M6, тут только
//  text-content извлечение для одной строки превью в списке.
//

import Foundation
import Markdown

/// Одна строка текста для превью в списке: только видимый текст, без разметки. Раньше —
/// регулярка по `**`/`#`/`-`, которая не знала о ссылках (`[текст](url)`), чек-листах
/// (`[ ]`), таблицах и `<br />` — теперь тот же разбор swift-markdown, что и в MarkdownView.
func markdownPreviewText(from markdown: String) -> String {
    var collector = PlainTextCollector()
    collector.visit(Document(parsing: markdown))
    return collector.text
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

private struct PlainTextCollector: MarkupWalker {
    var text = ""

    mutating func visitText(_ text: Markdown.Text) { self.text += text.string }
    mutating func visitInlineCode(_ inlineCode: InlineCode) { text += inlineCode.code }
    mutating func visitCodeBlock(_ codeBlock: CodeBlock) { text += " " + codeBlock.code + " " }
    mutating func visitSoftBreak(_ softBreak: SoftBreak) { text += " " }
    mutating func visitLineBreak(_ lineBreak: LineBreak) { text += " " }
    mutating func visitInlineHTML(_ inlineHTML: InlineHTML) { text += " " }
    mutating func visitHTMLBlock(_ html: HTMLBlock) { text += " " }
    mutating func visitImage(_ image: Markdown.Image) { text += image.plainText }

    // §6.15: пункты чек-листа в однострочном превью — ☐/☑, а не сырые [ ]/[x].
    mutating func visitListItem(_ listItem: ListItem) {
        switch listItem.checkbox {
        case .checked: text += "☑ "
        case .unchecked: text += "☐ "
        case nil: break
        }
        descendInto(listItem)
        text += " "
    }

    // Границы блоков/ячеек — пробел, иначе соседние абзацы и ячейки слипаются в одно слово.
    mutating func defaultVisit(_ markup: any Markup) {
        descendInto(markup)
        if markup is BlockMarkup || markup is Markdown.Table.Cell { text += " " }
    }
}

func statusDisplayName(_ raw: String) -> String {
    switch raw {
    case "public": return NSLocalizedString("Public", comment: "")
    case "archive": return NSLocalizedString("Archive", comment: "")
    case "draft": return NSLocalizedString("Draft", comment: "")
    default: return raw.capitalized
    }
}

func statusSystemImage(_ raw: String) -> String {
    switch raw {
    case "public": return "globe"
    case "archive": return "archivebox"
    case "draft": return "pencil"
    default: return "circle"
    }
}
