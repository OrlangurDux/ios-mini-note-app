//
//  OutboxRepository.swift
//  MiniNote
//
//  Правила слияния §7.1: очередь не хранит снимок payload'а, поэтому "слияние" — это
//  решение, вставлять ли новую запись или оставить/заменить уже ожидающую, а не merge
//  данных (при отправке всегда перечитывается актуальное состояние сущности).
//

import Foundation
import SwiftData

@MainActor
struct OutboxRepository {
    let context: ModelContext

    func pending() -> [OutboxEntry] {
        (try? context.fetch(FetchDescriptor<OutboxEntry>(sortBy: [SortDescriptor(\.sequence)]))) ?? []
    }

    func pendingLocalEntityIds(for entityType: OutboxEntityType) -> Set<UUID> {
        Set(pending().filter { $0.entityType == entityType }.map(\.localEntityId))
    }

    private func pendingEntry(entityType: OutboxEntityType, localEntityId: UUID) -> OutboxEntry? {
        pending().first(where: { $0.entityType == entityType && $0.localEntityId == localEntityId })
    }

    /// Возвращает true, если сущность в результате слияния (CREATE+DELETE) была физически удалена.
    @discardableResult
    func enqueue(entityType: OutboxEntityType, operation: OutboxOperation, localEntityId: UUID) -> Bool {
        if let existing = pendingEntry(entityType: entityType, localEntityId: localEntityId) {
            switch (existing.operation, operation) {
            case (.create, .update):
                break // §7.1: остаётся CREATE
            case (.create, .delete):
                // §7.1: на сервере записи никогда не было — удаляем физически, отправлять нечего.
                context.delete(existing)
                deleteLocalEntity(entityType: entityType, localEntityId: localEntityId)
                try? context.save()
                return true
            case (.update, .update):
                break // §7.1: остаётся одна UPDATE, последняя побеждает при отправке
            case (.update, .delete):
                existing.operation = .delete // §7.1: заменяется на DELETE
                try? context.save()
            default:
                break
            }
            return false
        }

        let nextSequence = (pending().map(\.sequence).max() ?? 0) + 1
        context.insert(OutboxEntry(sequence: nextSequence, entityType: entityType, operation: operation, localEntityId: localEntityId))
        try? context.save()
        return false
    }

    func remove(_ entry: OutboxEntry) {
        context.delete(entry)
        try? context.save()
    }

    private func deleteLocalEntity(entityType: OutboxEntityType, localEntityId: UUID) {
        switch entityType {
        case .note:
            if let note = (try? context.fetch(FetchDescriptor<Note>()))?.first(where: { $0.localId == localEntityId }) {
                context.delete(note)
            }
        case .category:
            if let category = (try? context.fetch(FetchDescriptor<Category>()))?.first(where: { $0.localId == localEntityId }) {
                context.delete(category)
            }
        }
    }
}
