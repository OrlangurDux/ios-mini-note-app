//
//  WordCount.swift
//  MiniNote
//
//  §6.4: счётчик слов в карточке заметки. Считаем по plain-text превью (тот же рендер,
//  что у строки-превью) — markdown-разметка словами не является.
//

import Foundation

enum WordCount {
    static func count(in markdown: String) -> Int {
        let plain = markdownPreviewText(from: markdown)
        let words = plain.split { $0.isWhitespace || $0.isNewline }
        return words.count
    }

    /// Плюрализованная строка «N слов» через Localizable.stringsdict (§10.1:
    /// one/few/many для RU, one/other для EN — без плюрализации считалось бы дефектом).
    static func localized(_ count: Int) -> String {
        String(format: NSLocalizedString("words_count", tableName: "Plurals", comment: ""), count)
    }

    /// Относительное время («2 часа назад») — системный форматтер сам плюрализует RU/EN.
    static func relativeTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
