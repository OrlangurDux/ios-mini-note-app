//
//  OutboxEntry.swift
//  MiniNote
//
//  Локальная SwiftData-сущность (§7, §8 ТЗ). Без снимка payload'а — при отправке
//  перечитывается актуальное состояние сущности. Наполняется логикой SyncEngine в M3.
//

import Foundation
import SwiftData

enum OutboxEntityType: String, Codable {
    case note
    case category
}

enum OutboxOperation: String, Codable {
    case create
    case update
    case delete
}

@Model
final class OutboxEntry {
    /// Автоинкрементный порядок отправки (глобальный FIFO, §7.1).
    var sequence: Int
    var entityType: OutboxEntityType
    var operation: OutboxOperation
    var localEntityId: UUID
    var createdAt: Date
    var attemptCount: Int
    var lastError: String?

    init(
        sequence: Int,
        entityType: OutboxEntityType,
        operation: OutboxOperation,
        localEntityId: UUID,
        createdAt: Date = .now,
        attemptCount: Int = 0,
        lastError: String? = nil
    ) {
        self.sequence = sequence
        self.entityType = entityType
        self.operation = operation
        self.localEntityId = localEntityId
        self.createdAt = createdAt
        self.attemptCount = attemptCount
        self.lastError = lastError
    }
}
