//
//  Note.swift
//  MiniNote
//
//  Локальная SwiftData-сущность (§8 ТЗ). Наполняется репозиторной логикой в M2/M3 —
//  сейчас только поля, необходимые схеме офлайн-хранилища и конфликт-чека.
//

import Foundation
import SwiftData

@Model
final class Note {
    @Attribute(.unique) var localId: UUID
    var serverId: String?

    var title: String
    var note: String
    var status: String

    var categoryLocalId: UUID?

    var isStarred: Bool
    var serverFavorite: Bool

    var createdAt: Date
    var updatedAt: Date
    var serverUpdatedAt: Date?

    var conflictServerTitle: String?
    var conflictServerNote: String?
    var conflictServerStatus: String?
    var conflictServerUpdatedAt: Date?

    var pendingDelete: Bool

    init(
        localId: UUID = UUID(),
        serverId: String? = nil,
        title: String = "",
        note: String = "",
        status: String = "draft",
        categoryLocalId: UUID? = nil,
        isStarred: Bool = false,
        serverFavorite: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        serverUpdatedAt: Date? = nil,
        pendingDelete: Bool = false
    ) {
        self.localId = localId
        self.serverId = serverId
        self.title = title
        self.note = note
        self.status = status
        self.categoryLocalId = categoryLocalId
        self.isStarred = isStarred
        self.serverFavorite = serverFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.serverUpdatedAt = serverUpdatedAt
        self.pendingDelete = pendingDelete
    }
}
