//
//  MarkdownView.swift
//  MiniNote
//
//  §6.3: полноценный рендер markdown для просмотра заметки — заголовки, списки, code block,
//  blockquote, инлайн bold/italic/code/ссылки. AttributedString(markdown:) Apple поддерживает
//  только инлайн-разметку, без блочных элементов — этого недостаточно самого по себе.
//
//  Изначально здесь стоял swift-markdown (полноценное CommonMark-дерево), но он тянет
//  swift-cmark, чьи C-символы (cmark_chunk, cmark_parser, ...) конфликтуют один в один с
//  cmark, который вендорит Down — а Down нужен SwiftDown (WYSIWYG-редактор, остаётся в M6
//  по плану). Собрать оба в одном таргете нельзя ("redefinition of cmark_parser" и т.п.,
//  проверено сборкой). Решение: свой лёгкий построчный блочный парсер на чистом Swift без
//  единой C-зависимости + нативный AttributedString(markdown:) для инлайнов внутри блока —
//  того самого API, которого по ТЗ "недостаточно" только для БЛОЧНОЙ разметки.
//

import SwiftUI

struct MarkdownView: View {
    let markdown: String

    var body: some View {
        let blocks = MarkdownBlockParser.parse(markdown)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                BlockView(block: block)
            }
        }
    }
}

private struct BlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(InlineMarkdown.attributedString(text))
                .font(headingFont(level: level))
        case .paragraph(let text):
            Text(InlineMarkdown.attributedString(text))
        case .unorderedListItem(let text):
            HStack(alignment: .top, spacing: 6) {
                Text("•").foregroundStyle(.secondary)
                Text(InlineMarkdown.attributedString(text))
            }
        case .orderedListItem(let index, let text):
            HStack(alignment: .top, spacing: 6) {
                Text("\(index).").foregroundStyle(.secondary)
                Text(InlineMarkdown.attributedString(text))
            }
        case .blockQuote(let text):
            HStack(alignment: .top, spacing: 8) {
                Rectangle().fill(.secondary).frame(width: 3)
                Text(InlineMarkdown.attributedString(text))
            }
            .foregroundStyle(.secondary)
        case .codeBlock(let code):
            Text(code)
                .font(.system(.body, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .thematicBreak:
            Divider()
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

/// Инлайн-разметка (bold/italic/code/ссылки) внутри одного блока — целиком нативный парсер
/// Apple, без сторонних библиотек.
private enum InlineMarkdown {
    static func attributedString(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}

enum MarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case unorderedListItem(text: String)
    case orderedListItem(index: Int, text: String)
    case blockQuote(text: String)
    case codeBlock(code: String)
    case thematicBreak
}

enum MarkdownBlockParser {
    static func parse(_ markdown: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        let lines = markdown.components(separatedBy: "\n")
        var i = 0
        // CommonMark: строка, заканчивающаяся двумя и более пробелами (или "\"), внутри
        // абзаца — принудительный перенос строки ("\n" в результате), а не обычный "мягкий"
        // перенос (схлопывается в один пробел). Надо смотреть на СЫРУЮ строку до trimming —
        // иначе сигнал (пробелы) стирается раньше, чем до него доходит очередь.
        var paragraphLines: [(text: String, hardBreakAfter: Bool)] = []

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            var text = ""
            for (index, line) in paragraphLines.enumerated() {
                text += line.text
                if index < paragraphLines.count - 1 {
                    text += line.hardBreakAfter ? "\n" : " "
                }
            }
            blocks.append(.paragraph(text: text))
            paragraphLines.removeAll()
        }

        while i < lines.count {
            let raw = lines[i]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            if trimmed.hasPrefix("```") {
                flushParagraph()
                var codeLines: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                i += 1 // skip closing fence, if any
                blocks.append(.codeBlock(code: codeLines.joined(separator: "\n")))
                continue
            }

            if let heading = headingPrefix(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                i += 1
                continue
            }

            if isThematicBreak(trimmed) {
                flushParagraph()
                blocks.append(.thematicBreak)
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoteLines: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var content = lines[i].trimmingCharacters(in: .whitespaces)
                    content.removeFirst()
                    quoteLines.append(content.trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.blockQuote(text: quoteLines.joined(separator: " ")))
                continue
            }

            if let text = unorderedListItemText(trimmed) {
                flushParagraph()
                blocks.append(.unorderedListItem(text: text))
                i += 1
                continue
            }

            if let item = orderedListItemText(trimmed) {
                flushParagraph()
                blocks.append(.orderedListItem(index: item.index, text: item.text))
                i += 1
                continue
            }

            // Пробелы — по СЫРОЙ строке (raw), backslash — по уже обрезанной (trimmed), чтобы
            // не путать хвостовой пробел перед "\" с обычным висящим пробелом строки.
            let hardBreak = raw.hasSuffix("  ") || trimmed.hasSuffix("\\")
            let content = (hardBreak && trimmed.hasSuffix("\\")) ? String(trimmed.dropLast()) : trimmed
            paragraphLines.append((text: content, hardBreakAfter: hardBreak))
            i += 1
        }

        flushParagraph()
        return blocks
    }

    private static func headingPrefix(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        var rest = Substring(line)
        while rest.first == "#", level < 6 {
            level += 1
            rest.removeFirst()
        }
        guard level > 0, rest.first == " " else { return nil }
        return (level, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func isThematicBreak(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" } || stripped.allSatisfy { $0 == "*" } || stripped.allSatisfy { $0 == "_" }
    }

    private static func unorderedListItemText(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func orderedListItemText(_ line: String) -> (index: Int, text: String)? {
        guard let dotIndex = line.firstIndex(of: "."),
              let number = Int(line[line.startIndex..<dotIndex]) else { return nil }
        let rest = line[line.index(after: dotIndex)...]
        guard rest.first == " " else { return nil }
        return (number, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
    }
}
