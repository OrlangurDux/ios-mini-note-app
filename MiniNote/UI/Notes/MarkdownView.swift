//
//  MarkdownView.swift
//  MiniNote
//
//  §6.3: полноценный рендер markdown для просмотра заметки — заголовки, списки, code block,
//  blockquote, инлайн bold/italic/code/ссылки. AttributedString(markdown:) Apple поддерживает
//  только инлайн-разметку, без блочных элементов — этого недостаточно самого по себе.
//
//  swift-markdown даёт настоящее CommonMark-дерево для блочной структуры. Инлайны когда-то
//  сериализовались обратно в markdown-текст через Markup.format() и парсились нативным
//  AttributedString(markdown:) — округление через текст оказалось ненадёжным: hard line break
//  (LineBreak-узел от двух пробелов в конце строки) при реформатировании не превращался в то,
//  что AttributedString(markdown:) опознаёт как перенос, и просто схлопывался в пробел
//  (эмпирически подтверждено на живом бэкенде). Теперь инлайн-дерево обходится напрямую и
//  собирается в AttributedString вручную — LineBreak даёт буквальный "\n" в результате, без
//  посредника, которому нужно верить на слово. WYSIWYG-редактор (MilkdownEditor, см.
//  NoteEdit.swift) — на WKWebView, без единой C-библиотеки, поэтому больше нет конфликта
//  символов cmark/Down, который раньше вынуждал держать здесь самодельный построчный парсер
//  вместо swift-markdown.
//

import SwiftUI
import Markdown

struct MarkdownView: View {
    let markdown: String

    var body: some View {
        let document = Document(parsing: markdown)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(document.children.enumerated()), id: \.offset) { _, child in
                BlockView(markup: child)
            }
        }
    }
}

private struct BlockView: View {
    let markup: any Markup
    @Environment(\.noteLinkResolver) private var resolver

    var body: some View {
        switch markup {
        case let heading as Heading:
            SwiftUI.Text(InlineMarkdown.attributedString(of: heading, resolver: resolver))
                .font(headingFont(level: heading.level))
        case let paragraph as Paragraph:
            ParagraphView(paragraph: paragraph)
        case let list as UnorderedList:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(list.listItems.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 6) {
                        if let checkbox = item.checkbox {
                            ChecklistBox(item: item, checkbox: checkbox)
                        } else {
                            SwiftUI.Text("•").foregroundStyle(.secondary)
                        }
                        ListItemContentView(item: item)
                    }
                }
            }
        case let list as OrderedList:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(list.listItems.enumerated()), id: \.offset) { offset, item in
                    HStack(alignment: .top, spacing: 6) {
                        // Нумерованный пункт с чекбоксом: чекбокс вместо номера (§6.15).
                        if let checkbox = item.checkbox {
                            ChecklistBox(item: item, checkbox: checkbox)
                        } else {
                            SwiftUI.Text("\(Int(list.startIndex) + offset).").foregroundStyle(.secondary)
                        }
                        ListItemContentView(item: item)
                    }
                }
            }
        case let quote as BlockQuote:
            HStack(alignment: .top, spacing: 8) {
                Rectangle().fill(.secondary).frame(width: 3)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(quote.children.enumerated()), id: \.offset) { _, child in
                        BlockView(markup: child)
                    }
                }
            }
            .foregroundStyle(.secondary)
        case let code as CodeBlock:
            SwiftUI.Text(code.code)
                .font(.system(.body, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case is ThematicBreak:
            Divider()
        case let table as Markdown.Table:
            TableView(table: table)
        default:
            // HTML-блоки и т.п. — показываем как есть, а не молча теряем содержимое.
            SwiftUI.Text(markup.format())
        }
    }

    private func headingFont(level: Int) -> Font {
        switch level {
        case 1: .title.bold()
        case 2: .title2.bold()
        case 3: .title3.bold()
        default: .headline
        }
    }
}

/// Абзац. Картинки (`![alt](url)`) SwiftUI.Text внутри строки показать не может, поэтому абзац
/// с картинками режется на отрезки: текст между картинками — Text, каждая картинка — отдельный
/// блок AsyncImage. Абзац без картинок — один Text, как раньше.
private struct ParagraphView: View {
    let paragraph: Paragraph
    @Environment(\.noteLinkResolver) private var resolver

    private enum Segment {
        case text(AttributedString)
        case image(source: String, alt: String)
    }

    private var segments: [Segment] {
        var result: [Segment] = []
        var pending = AttributedString()
        for child in paragraph.children {
            if let image = child as? Markdown.Image {
                if !pending.characters.isEmpty { result.append(.text(pending)) }
                pending = AttributedString()
                result.append(.image(source: image.source ?? "", alt: image.plainText))
            } else {
                pending += InlineMarkdown.attributedString(forInline: child, resolver: resolver)
            }
        }
        if !pending.characters.isEmpty || result.isEmpty { result.append(.text(pending)) }
        return result
    }

    var body: some View {
        let segments = segments
        if segments.count == 1, case .text(let text) = segments[0] {
            SwiftUI.Text(text)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case .text(let text):
                        SwiftUI.Text(text)
                    case .image(let source, let alt):
                        MarkdownImage(source: source, alt: alt)
                    }
                }
            }
        }
    }
}

private struct MarkdownImage: View {
    let source: String
    let alt: String

    var body: some View {
        AsyncImage(url: URL(string: source)) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            case .failure:
                Label(alt.isEmpty ? source : alt, systemImage: "photo")
                    .foregroundStyle(.secondary)
            default:
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .accessibilityLabel(alt.isEmpty ? String(localized: "Image") : alt)
    }
}

/// GFM-таблица: нативный Grid, заголовок жирным, выравнивание колонок из разметки
/// (`:---`, `:---:`, `---:`); широкие таблицы прокручиваются горизонтально.
private struct TableView: View {
    @Environment(\.noteLinkResolver) private var resolver
    let table: Markdown.Table

    var body: some View {
        let alignments = table.columnAlignments
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.head.cells.enumerated()), id: \.offset) { column, cell in
                        cellView(cell, alignment: alignments, column: column)
                            .font(.body.bold())
                            .background(.quaternary)
                    }
                }
                ForEach(Array(table.body.rows.enumerated()), id: \.offset) { _, row in
                    Divider()
                    GridRow {
                        ForEach(Array(row.cells.enumerated()), id: \.offset) { column, cell in
                            cellView(cell, alignment: alignments, column: column)
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(.quaternary))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    private func cellView(_ cell: Markdown.Table.Cell, alignment: [Markdown.Table.ColumnAlignment?], column: Int) -> some View {
        let columnAlignment = column < alignment.count ? alignment[column] : nil
        let horizontal: HorizontalAlignment = switch columnAlignment {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
        return SwiftUI.Text(InlineMarkdown.attributedString(of: cell, resolver: resolver).trimmingNewlines())
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minWidth: 60, maxWidth: .infinity, alignment: Alignment(horizontal: horizontal, vertical: .center))
            .gridColumnAlignment(horizontal)
    }
}

/// Чекбокс пункта чек-листа (§6.15): нативная иконка-кнопка. Тап — только по иконке, чтобы не
/// мешать выделению текста пункта. Номер строки исходника берётся из SourceRange пункта.
private struct ChecklistBox: View {
    let item: ListItem
    let checkbox: Checkbox

    @Environment(\.checklistToggle) private var toggle

    private var isChecked: Bool { checkbox == .checked }

    var body: some View {
        let image = Image(systemName: isChecked ? "checkmark.square.fill" : "square")
            .foregroundStyle(isChecked ? Color.accentColor : .secondary)
            .frame(minWidth: 24, minHeight: 24)
            .contentShape(Rectangle())

        if let toggle, let line = item.range?.lowerBound.line {
            Button { toggle(line) } label: { image }
                .buttonStyle(.plain)
                .accessibilityLabel(isChecked ? "Done" : "Not done")
                .accessibilityAddTraits(.isToggle)
                .accessibilityIdentifier("checklist.box.\(line)")
        } else {
            image
                .accessibilityLabel(isChecked ? "Done" : "Not done")
        }
    }
}

/// Содержимое элемента списка — обычно один Paragraph, но по CommonMark может быть несколько
/// блоков (вложенный список, несколько абзацев в "рыхлом" списке) — рендерим их все как блоки.
/// Отмеченный пункт чек-листа: свой текст зачёркнут и приглушён, вложенные списки — нет
/// (у них свои пункты и своё состояние).
private struct ListItemContentView: View {
    let item: ListItem

    private var isDone: Bool { item.checkbox == .checked }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(item.children.enumerated()), id: \.offset) { _, child in
                let isNestedList = child is UnorderedList || child is OrderedList
                BlockView(markup: child)
                    .strikethrough(isDone && !isNestedList)
                    .foregroundStyle(isDone && !isNestedList ? .secondary : .primary)
            }
        }
    }
}

/// Инлайн-содержимое блока (bold/italic/code/ссылки/переносы строк) собирается в
/// AttributedString прямым обходом дерева swift-markdown — LineBreak/SoftBreak дают буквальный
/// "\n"/" " в результате напрямую, без риска, что промежуточная сериализация через
/// Markup.format() и повторный парсинг нативным AttributedString(markdown:) потеряет сигнал
/// (именно так терялся hard line break — эмпирически подтверждено на живом бэкенде).
private enum InlineMarkdown {
    static func attributedString(of container: any Markup, resolver: NoteLinkResolver? = nil, insideLink: Bool = false) -> AttributedString {
        var result = AttributedString()
        // Соседние Text-узлы склеиваем: cmark может отдать «[[Название]]» кусками, а ссылку
        // [[…]] нужно искать в цельной строке.
        var pendingText = ""
        func flushText() {
            guard !pendingText.isEmpty else { return }
            result += textWithNoteLinks(pendingText, resolver: insideLink ? nil : resolver)
            pendingText = ""
        }
        for child in container.children {
            if let text = child as? Markdown.Text {
                pendingText += text.string
            } else {
                flushText()
                result += attributedString(forInlineNode: child, resolver: resolver, insideLink: insideLink)
            }
        }
        flushText()
        return result
    }

    static func attributedString(forInline markup: any Markup, resolver: NoteLinkResolver? = nil) -> AttributedString {
        attributedString(forInlineNode: markup, resolver: resolver, insideLink: false)
    }

    /// §6.19: `[[Название]]` / `[[Название|алиас]]` в обычном тексте. Ссылка на существующую
    /// заметку — кликабельный фрагмент с внутренним URL (mininote://note/<id>), на себя — просто
    /// выделенный текст, на несуществующую — приглушённый, без ссылки.
    private static func textWithNoteLinks(_ text: String, resolver: NoteLinkResolver?) -> AttributedString {
        guard let resolver else { return AttributedString(text) }
        let found = NoteLinks.links(inPlainText: text)
        guard !found.isEmpty else { return AttributedString(text) }
        let ns = text as NSString
        var result = AttributedString()
        var location = 0
        for link in found {
            result += AttributedString(ns.substring(with: NSRange(location: location, length: link.range.location - location)))
            var piece = AttributedString(link.displayText)
            if let id = resolver.id(forTitle: link.title) {
                if id != resolver.currentId {
                    piece.link = NoteLinks.url(for: id)
                } else {
                    piece.foregroundColor = .accentColor
                }
            } else {
                piece.foregroundColor = .secondary
            }
            result += piece
            location = link.range.location + link.range.length
        }
        result += AttributedString(ns.substring(from: location))
        return result
    }

    private static func attributedString(forInlineNode markup: any Markup, resolver: NoteLinkResolver?, insideLink: Bool) -> AttributedString {
        switch markup {
        case let text as Markdown.Text:
            return textWithNoteLinks(text.string, resolver: insideLink ? nil : resolver)
        case is LineBreak:
            return AttributedString("\n")
        case is SoftBreak:
            return AttributedString(" ")
        case let code as InlineCode:
            var attr = AttributedString(code.code)
            attr.font = .system(.body, design: .monospaced)
            return attr
        case let emphasis as Emphasis:
            var attr = attributedString(of: emphasis, resolver: resolver, insideLink: insideLink)
            attr.inlinePresentationIntent = .emphasized
            return attr
        case let strong as Strong:
            var attr = attributedString(of: strong, resolver: resolver, insideLink: insideLink)
            attr.inlinePresentationIntent = .stronglyEmphasized
            return attr
        case let strikethrough as Strikethrough:
            var attr = attributedString(of: strikethrough, resolver: resolver, insideLink: insideLink)
            attr.strikethroughStyle = .single
            return attr
        case let link as Markdown.Link:
            // Внутри явной markdown-ссылки [[…]] не разбираем.
            var attr = attributedString(of: link, resolver: resolver, insideLink: true)
            if let destination = link.destination, let url = URL(string: destination) {
                attr.link = url
            }
            return attr
        case let html as InlineHTML where html.rawHTML.range(of: #"^<br\s*/?>$"#, options: [.regularExpression, .caseInsensitive]) != nil:
            // Milkdown сохраняет перенос внутри ячейки таблицы (и пустую ячейку) как <br />.
            return AttributedString("\n")
        case let image as Markdown.Image:
            // Картинка внутри ячейки таблицы/заголовка — там AsyncImage не встроить, даём подпись.
            return AttributedString(image.plainText.isEmpty ? (image.source ?? "") : image.plainText)
        default:
            // Неизвестный инлайн-узел (например, InlineHTML) — показываем как есть, а не теряем.
            return AttributedString(markup.format())
        }
    }
}

private extension AttributedString {
    /// Без переводов строк по краям — пустая ячейка из Milkdown приходит как одиночный <br />.
    func trimmingNewlines() -> AttributedString {
        var result = self
        while let first = result.characters.first, first.isNewline {
            result.removeSubrange(result.startIndex..<result.index(afterCharacter: result.startIndex))
        }
        while let last = result.characters.last, last.isNewline {
            result.removeSubrange(result.index(beforeCharacter: result.endIndex)..<result.endIndex)
        }
        return result
    }
}
