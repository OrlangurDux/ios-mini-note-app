//
//  NoteLinks.swift
//  MiniNote
//
//  §6.19 — ссылки между заметками `[[Название]]` / `[[Название|алиас]]` и упоминания.
//  В содержимом и на бэкенде хранится обычный markdown с `[[…]]`: идентификаторов в тексте
//  нет, серверных полей нет. Всё вычисляется на клиенте из локального кэша заметок, поэтому
//  работает офлайн.
//
//  Чистая логика (без UI) — разбор, индекс «заголовок → заметка», упоминания, подсказки,
//  снятие экранирования; покрыта NoteLinksTests.
//

import Foundation
import SwiftData
import SwiftUI

enum NoteLinks {
    struct Link: Equatable {
        let title: String
        let alias: String?
        /// Диапазон всей конструкции `[[…]]` в UTF-16 исходной строки.
        let range: NSRange

        /// Видимый текст: алиас, иначе название.
        var displayText: String { alias ?? title }
    }

    /// Заметка в виде значения — для вычислений вне главного актора.
    struct Snapshot: Equatable, Sendable {
        let id: UUID
        let title: String
        let text: String
    }

    struct Mention: Equatable, Sendable {
        let id: UUID
        let title: String
        let snippet: String
    }

    // MARK: Нормализация

    /// Название сопоставляется без учёта регистра и пробелов по краям.
    static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: Разбор

    private static let pattern = try! NSRegularExpression(
        pattern: #"\[\[([^\[\]\n|\x{0}]+?)(?:\|([^\[\]\n\x{0}]+?))?\]\]"#
    )

    /// Ссылки в сыром тексте заметки. Код не трогаем: fenced-блоки (``` / ~~~, незакрытый
    /// покрывает остаток) и инлайн-код (закрывающая серия обратных кавычек той же длины;
    /// незакрытая — обычный текст) маскируются до поиска.
    static func links(in text: String) -> [Link] {
        guard text.contains("[[") else { return [] } // быстрый отсев до регулярного выражения
        return scan(maskedUTF16(of: text))
    }

    /// Ссылки в обычном тексте без разметки (узел Text дерева swift-markdown): маскировать нечего.
    static func links(inPlainText text: String) -> [Link] {
        guard text.contains("[[") else { return [] }
        return scan(Array(text.utf16))
    }

    private static func scan(_ units: [UInt16]) -> [Link] {
        let string = String(decoding: units, as: UTF16.self)
        let ns = string as NSString
        var result: [Link] = []
        for match in pattern.matches(in: string, range: NSRange(location: 0, length: ns.length)) {
            let title = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { continue }
            var alias: String?
            if match.range(at: 2).location != NSNotFound {
                let value = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                alias = value.isEmpty ? nil : value
            }
            result.append(Link(title: title, alias: alias, range: match.range))
        }
        return result
    }

    /// UTF-16 текста, где символы кода заменены на NUL (на границы строк не влияет).
    private static func maskedUTF16(of text: String) -> [UInt16] {
        var units = Array(text.utf16)
        let mask = codeMask(of: units)
        for index in units.indices where mask[index] { units[index] = 0 }
        return units
    }

    /// true — позиция принадлежит fenced-блоку или инлайн-коду.
    static func codeMask(of units: [UInt16]) -> [Bool] {
        var mask = [Bool](repeating: false, count: units.count)
        let newline: UInt16 = 10, backtick: UInt16 = 96, tilde: UInt16 = 126, space: UInt16 = 32

        var lineStart = 0
        var fence: (char: UInt16, length: Int)?
        while lineStart <= units.count {
            var lineEnd = lineStart
            while lineEnd < units.count && units[lineEnd] != newline { lineEnd += 1 }

            // Открывающая/закрывающая ограда: до 3 пробелов отступа и серия ≥ 3 одинаковых символов.
            var cursor = lineStart
            var indent = 0
            while cursor < lineEnd && units[cursor] == space && indent < 3 { cursor += 1; indent += 1 }
            var runLength = 0
            let runChar: UInt16 = cursor < lineEnd ? units[cursor] : 0
            if runChar == backtick || runChar == tilde {
                while cursor + runLength < lineEnd && units[cursor + runLength] == runChar { runLength += 1 }
            }
            let isFenceLine = runLength >= 3

            if let open = fence {
                for index in lineStart..<lineEnd { mask[index] = true }
                if isFenceLine && runChar == open.char && runLength >= open.length {
                    // Закрывающая ограда не должна содержать ничего, кроме пробелов.
                    var rest = cursor + runLength
                    while rest < lineEnd && units[rest] == space { rest += 1 }
                    if rest == lineEnd { fence = nil }
                }
            } else if isFenceLine {
                fence = (runChar, runLength)
                for index in lineStart..<lineEnd { mask[index] = true }
            } else {
                maskInlineCode(units, from: lineStart, to: lineEnd, mask: &mask)
            }
            lineStart = lineEnd + 1
        }
        return mask
    }

    /// Инлайн-код в пределах строки (для простоты — без многострочных спанов).
    private static func maskInlineCode(_ units: [UInt16], from start: Int, to end: Int, mask: inout [Bool]) {
        let backtick: UInt16 = 96
        var index = start
        while index < end {
            guard units[index] == backtick else { index += 1; continue }
            var length = 0
            while index + length < end && units[index + length] == backtick { length += 1 }
            // Ищем закрывающую серию той же длины.
            var search = index + length
            var closing: Int?
            while search < end {
                if units[search] == backtick {
                    var candidate = 0
                    while search + candidate < end && units[search + candidate] == backtick { candidate += 1 }
                    if candidate == length { closing = search; break }
                    search += candidate
                } else {
                    search += 1
                }
            }
            if let closing {
                for position in index..<(closing + length) { mask[position] = true }
                index = closing + length
            } else {
                index += length // незакрытая серия — обычный текст
            }
        }
    }

    // MARK: Индекс «заголовок → заметка»

    /// Первая заметка в порядке списка (updatedAt по убыванию) выигрывает при одинаковых заголовках.
    struct Index: Equatable, Sendable {
        private let idByKey: [String: UUID]

        /// `notes` — в порядке списка.
        init(notes: [Snapshot]) {
            var map: [String: UUID] = [:]
            for note in notes {
                let k = NoteLinks.key(note.title)
                guard !k.isEmpty, map[k] == nil else { continue }
                map[k] = note.id
            }
            idByKey = map
        }

        func id(forTitle title: String) -> UUID? { idByKey[NoteLinks.key(title)] }
    }

    // MARK: Упоминания

    /// Заметки, ссылающиеся на `target`. Сама заметка не показывается, повторов нет; при
    /// дубликатах заголовков упоминание получает только та, на которую ссылки разрешаются.
    static func mentions(
        of target: UUID,
        in notes: [Snapshot],
        index: Index,
        parsedLinks: (Snapshot) -> [Link] = { links(in: $0.text) }
    ) -> [Mention] {
        var result: [Mention] = []
        for note in notes where note.id != target {
            let refers = parsedLinks(note).contains { index.id(forTitle: $0.title) == target }
            guard refers else { continue }
            result.append(Mention(id: note.id, title: note.title, snippet: snippet(of: note.text)))
        }
        return result
    }

    /// Короткий фрагмент без разметки; ссылки показаны видимым текстом.
    static func snippet(of text: String, limit: Int = 120) -> String {
        let visible = replacingLinksWithDisplayText(text)
        let plain = markdownPreviewText(from: visible)
        guard plain.count > limit else { return plain }
        return String(plain.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func replacingLinksWithDisplayText(_ text: String) -> String {
        let found = links(in: text)
        guard !found.isEmpty else { return text }
        let ns = text as NSString
        var result = ""
        var location = 0
        for link in found {
            result += ns.substring(with: NSRange(location: location, length: link.range.location - location))
            result += link.displayText
            location = link.range.location + link.range.length
        }
        result += ns.substring(from: location)
        return result
    }

    // MARK: Подсказки при вводе

    struct OpenQuery: Equatable {
        /// Набранное после «[[».
        let query: String
        /// Сколько символов слева от курсора заменить (включая «[[»).
        let removeBefore: Int
        /// Сколько символов справа заменить (2, если за курсором уже стоят «]]»).
        let removeAfter: Int
    }

    static let maxQueryLength = 100

    /// Незавершённая ссылка у курсора по тексту слева/справа. nil — подсказку не показывать:
    /// «[[» нет, запрос закрыт `]]`/`|`, содержит перевод строки или длиннее ~100 символов.
    static func openQuery(before: String, after: String) -> OpenQuery? {
        guard let range = before.range(of: "[[", options: .backwards) else { return nil }
        let query = String(before[range.upperBound...])
        guard query.count <= maxQueryLength else { return nil }
        guard !query.contains(where: { $0 == "[" || $0 == "]" || $0 == "|" || $0 == "\n" }) else { return nil }
        let removeBefore = (before as NSString).length - (String(before[..<range.lowerBound]) as NSString).length
        return OpenQuery(query: query, removeBefore: removeBefore, removeAfter: after.hasPrefix("]]") ? 2 : 0)
    }

    /// До 6 названий: сначала начинающиеся с запроса, затем содержащие; без повторов
    /// (регистр не учитывается); текущая заметка исключена.
    static func suggestions(query: String, notes: [Snapshot], excluding current: UUID?, limit: Int = 6) -> [String] {
        let needle = key(query)
        var seen = Set<String>()
        var prefixed: [String] = []
        var containing: [String] = []
        for note in notes where note.id != current {
            let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let k = key(title)
            guard !k.isEmpty, seen.insert(k).inserted else { continue }
            if needle.isEmpty || k.hasPrefix(needle) {
                prefixed.append(title)
            } else if k.contains(needle) {
                containing.append(title)
            }
        }
        return Array((prefixed + containing).prefix(limit))
    }

    // MARK: Экранирование

    /// Редактор (Milkdown) сериализует «[[» как «\[\[»; без снятия экранирования ссылки
    /// перестанут работать. Снимается только у пар, вне кода; одиночные «\[» остаются как есть.
    static func unescapeBrackets(_ text: String) -> String {
        guard text.contains("\\[\\[") || text.contains("\\]\\]") else { return text }
        let units = Array(text.utf16)
        let mask = codeMask(of: units)
        let backslash: UInt16 = 92, open: UInt16 = 91, close: UInt16 = 93
        var out: [UInt16] = []
        out.reserveCapacity(units.count)
        var index = 0
        while index < units.count {
            if !mask[index], index + 3 < units.count, units[index] == backslash, !mask[index + 3] {
                let bracket = units[index + 1]
                if (bracket == open || bracket == close),
                   units[index + 2] == backslash, units[index + 3] == bracket {
                    out.append(bracket)
                    out.append(bracket)
                    index += 4
                    continue
                }
            }
            out.append(units[index])
            index += 1
        }
        return String(decoding: out, as: UTF16.self)
    }

    // MARK: Внутренние URL

    static let urlScheme = "mininote"

    static func url(for id: UUID) -> URL {
        URL(string: "\(urlScheme)://note/\(id.uuidString)")!
    }

    static func noteId(from url: URL) -> UUID? {
        guard url.scheme == urlScheme, url.host == "note" else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }
}

// MARK: - Индексатор вне главного актора

/// Считает индекс и упоминания вне главного актора; разбор текста каждой заметки кэшируется
/// по самому тексту — при правке одной заметки остальные заново не разбираются.
actor NoteLinkIndexer {
    static let shared = NoteLinkIndexer()

    private var cache: [String: [NoteLinks.Link]] = [:]

    struct Result: Equatable, Sendable {
        let index: NoteLinks.Index
        let mentions: [NoteLinks.Mention]
    }

    func compute(target: UUID, notes: [NoteLinks.Snapshot]) -> Result {
        let index = NoteLinks.Index(notes: notes)
        let mentions = NoteLinks.mentions(of: target, in: notes, index: index) { note in
            if let cached = cache[note.text] { return cached }
            let parsed = NoteLinks.links(in: note.text)
            cache[note.text] = parsed
            return parsed
        }
        trimCache(keeping: notes)
        return Result(index: index, mentions: mentions)
    }

    func index(of notes: [NoteLinks.Snapshot]) -> NoteLinks.Index {
        NoteLinks.Index(notes: notes)
    }

    /// Записи кэша удаляются вместе с заметкой (и при правке — старый текст уходит).
    private func trimCache(keeping notes: [NoteLinks.Snapshot]) {
        guard cache.count > notes.count * 2 + 16 else { return }
        let alive = Set(notes.map(\.text))
        cache = cache.filter { alive.contains($0.key) }
    }

    func reset() { cache.removeAll() }
}

// MARK: - Окружение

/// Разрешает название в заметку для просмотра. nil — ссылки в просмотре не обрабатываются.
struct NoteLinkResolver {
    let currentId: UUID
    let index: NoteLinks.Index

    func id(forTitle title: String) -> UUID? { index.id(forTitle: title) }
}

private struct NoteLinkResolverKey: EnvironmentKey {
    static let defaultValue: NoteLinkResolver? = nil
}

extension EnvironmentValues {
    var noteLinkResolver: NoteLinkResolver? {
        get { self[NoteLinkResolverKey.self] }
        set { self[NoteLinkResolverKey.self] = newValue }
    }
}

/// Открыть заметку по ссылке/упоминанию: владелец навигационного стека (AdaptiveShell) кладёт
/// идентификатор в path своего NavigationStack — «Назад» возвращает к предыдущей заметке.
/// Одна точка на весь стек вместо вложенных navigationDestination(item:) в каждом NoteDetailView
/// (вложенные деструкции приводили к лавине обновлений при открытии правки).
private struct OpenNoteLinkKey: EnvironmentKey {
    static let defaultValue: ((UUID) -> Void)? = nil
}

extension EnvironmentValues {
    var openNoteLink: ((UUID) -> Void)? {
        get { self[OpenNoteLinkKey.self] }
        set { self[OpenNoteLinkKey.self] = newValue }
    }
}

/// Пункт назначения для `navigationDestination(for: UUID.self)`: находит заметку по id.
struct LinkedNoteView: View {
    @Query private var notes: [Note]

    init(id: UUID) {
        _notes = Query(filter: #Predicate<Note> { $0.localId == id })
    }

    var body: some View {
        if let note = notes.first {
            NoteDetailView(note: note)
        } else {
            ContentUnavailableView("Select a note", systemImage: "note.text")
        }
    }
}

/// Закрыть экран правки, открытый как элемент path стека: владелец path снимает верхний элемент.
/// `dismiss()` внутри глубокого path-стека (ссылки Alpha → Beta → Alpha → правка) не закрывал
/// правку, поэтому путь снимаем явно.
private struct CloseEditorKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var closeEditor: (() -> Void)? {
        get { self[CloseEditorKey.self] }
        set { self[CloseEditorKey.self] = newValue }
    }
}

/// Правка заметки как значение маршрута: при непустом path стека (переходы по ссылкам)
/// NavigationLink(destination:) нельзя представить в path-массиве UUID, и SwiftUI зацикливался
/// на согласовании стека — поэтому и правка идёт через тот же path-механизм.
struct EditNoteRoute: Hashable {
    let id: UUID
}

struct EditNoteDestination: View {
    @Query private var notes: [Note]

    init(id: UUID) {
        _notes = Query(filter: #Predicate<Note> { $0.localId == id })
    }

    var body: some View {
        if let note = notes.first {
            NoteEdit(existingNote: note)
        } else {
            ContentUnavailableView("Select a note", systemImage: "note.text")
        }
    }
}
