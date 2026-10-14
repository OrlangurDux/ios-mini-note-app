//
//  AppDataReset.swift
//  MiniNote
//
//  §6.10: логаут очищает локальный кэш заметок/категорий/outbox — список серверов не
//  трогается (это настройка устройства, не аккаунта).
//

import Foundation
import SwiftData

@MainActor
enum AppDataReset {
    static func clearNotesAndCategories(context: ModelContext) {
        for note in (try? context.fetch(FetchDescriptor<Note>())) ?? [] {
            context.delete(note)
        }
        for category in (try? context.fetch(FetchDescriptor<Category>())) ?? [] {
            context.delete(category)
        }
        for entry in (try? context.fetch(FetchDescriptor<OutboxEntry>())) ?? [] {
            context.delete(entry)
        }
        try? context.save()
        NoteFilterStore.reset()
        // §6.19: кэш разбора ссылок принадлежит стёртому пользователю.
        Task { await NoteLinkIndexer.shared.reset() }
    }
}
