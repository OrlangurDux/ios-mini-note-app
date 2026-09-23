//
//  AppCommands.swift
//  MiniNote
//
//  §6.12 (M5): меню-команда и клавиатурный шорткат на Mac — ⌘N новая заметка.
//  Commands объявляется на уровне Scene, вне дерева AdaptiveShell, поэтому использует
//  NotificationCenter как мост к текущему экрану (NoteList), а не прямой вызов состояния.
//
//  ⌘F не реализован: программный фокус на поле .searchable (searchFocused) появился
//  только в iOS 18/macOS 15, наш baseline — iOS 17/macOS 14.
//

import SwiftUI

extension Notification.Name {
    static let miniNoteRequestNewNote = Notification.Name("miniNoteRequestNewNote")
}

struct MiniNoteCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Note") {
                NotificationCenter.default.post(name: .miniNoteRequestNewNote, object: nil)
            }
            .keyboardShortcut("n", modifiers: .command)
        }
    }
}
