//
//  Checklist.swift
//  MiniNote
//
//  §6.15 ТЗ: чек-листы — обычный GFM task list в тексте заметки (`- [ ] a` / `- [x] a`),
//  серверной семантики у них нет. Отметка в просмотре правит ровно ту строку исходника,
//  по которой тапнули (номер строки даёт SourceRange пункта из swift-markdown), а не первое
//  вхождение `[ ]` в тексте: пример внутри блока кода и одинаковые пункты в разных местах
//  от этого не страдают.
//

import SwiftUI

enum Checklist {
    /// Маркер пункта + `[ ]`/`[x]` — регулярка из §6.15: допускает отступ, цитату `>` перед
    /// маркером, маркеры `-`/`*`/`+` и `1.`/`1)`, любой регистр `x`.
    private static let markerPattern = try! NSRegularExpression(
        pattern: #"^(\s*(?:>\s*)*(?:[-*+]|\d{1,9}[.)])\s+)\[([ xX])\]"#
    )

    /// Возвращает markdown с переключённым чекбоксом на строке `line` (нумерация с 1),
    /// либо nil, если на этой строке нет пункта чек-листа (ничего не меняем).
    static func toggling(markdown: String, atLine line: Int) -> String? {
        var lines = markdown.components(separatedBy: "\n") // \r у CRLF остаётся в конце строки
        guard line >= 1, line <= lines.count else { return nil }

        let source = lines[line - 1]
        let nsSource = source as NSString
        guard let match = markerPattern.firstMatch(
            in: source, range: NSRange(location: 0, length: nsSource.length)
        ) else { return nil }

        let state = nsSource.substring(with: match.range(at: 2))
        let replacement = state == " " ? "x" : " "
        lines[line - 1] = nsSource.replacingCharacters(in: match.range(at: 2), with: replacement)
        return lines.joined(separator: "\n")
    }
}

extension Checklist {
    /// Пункт с «[]» без пробела внутри скобок (так портил чек-лист Android-редактор) GFM
    /// чекбоксом не считает. Приводим к «[ ]» при открытии заметки в редакторе — старые заметки
    /// «чинятся» при первом сохранении (§6.15). Строки внутри fenced-блоков кода не трогаем.
    static func normalizingBrokenMarkers(_ markdown: String) -> String {
        guard markdown.contains("[]") else { return markdown }
        let broken = try! NSRegularExpression(pattern: #"^(\s*(?:>\s*)*(?:[-*+]|\d{1,9}[.)])\s+)\[\](?=\s)"#)
        let fence = try! NSRegularExpression(pattern: #"^\s*(`{3,}|~{3,})"#)

        var openFence: Character?
        let lines = markdown.components(separatedBy: "\n").map { line -> String in
            let ns = line as NSString
            let whole = NSRange(location: 0, length: ns.length)
            if let match = fence.firstMatch(in: line, range: whole) {
                let marker = ns.substring(with: match.range(at: 1)).first!
                if openFence == nil { openFence = marker } else if openFence == marker { openFence = nil }
                return line
            }
            guard openFence == nil else { return line }
            return broken.stringByReplacingMatches(in: line, range: whole, withTemplate: "$1[ ]")
        }
        return lines.joined(separator: "\n")
    }
}

private struct ChecklistToggleKey: EnvironmentKey {
    static let defaultValue: ((Int) -> Void)? = nil
}

extension EnvironmentValues {
    /// Колбэк «переключить чекбокс на строке N исходника». nil — чекбоксы только отображаются
    /// (режим, где сохранять нечего: правка, превью новой заметки).
    var checklistToggle: ((Int) -> Void)? {
        get { self[ChecklistToggleKey.self] }
        set { self[ChecklistToggleKey.self] = newValue }
    }
}
