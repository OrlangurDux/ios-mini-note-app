//
//  NoteDisplay.swift
//  MiniNote
//
//  Превью и статус-маппинг для списка/карточки заметки (§6.4, §6.7). Полноценный
//  CommonMark-рендер для просмотра заметки — отдельная задача M6, тут только
//  text-content извлечение для одной строки превью в списке.
//

import Foundation

func markdownPreviewText(from markdown: String) -> String {
    var text = markdown
    text = text.replacingOccurrences(of: #"(\*\*|__|\*|`|>\s?|#+\s?|^-\s|\d+\.\s)"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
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
