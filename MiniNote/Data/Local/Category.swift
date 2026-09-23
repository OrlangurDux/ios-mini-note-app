//
//  Category.swift
//  MiniNote
//
//  Локальная SwiftData-сущность (§8 ТЗ). Наполняется репозиторной логикой в M2/M6.
//

import Foundation
import SwiftData

@Model
final class Category {
    @Attribute(.unique) var localId: UUID
    var serverId: String?

    var name: String
    var sort: Int

    /// nil = корневая категория; sentinel-строка бэкенда (§5.3) транслируется в nil на границе DTO.
    var parentLocalId: UUID?

    var pendingDelete: Bool

    init(
        localId: UUID = UUID(),
        serverId: String? = nil,
        name: String = "",
        sort: Int = 0,
        parentLocalId: UUID? = nil,
        pendingDelete: Bool = false
    ) {
        self.localId = localId
        self.serverId = serverId
        self.name = name
        self.sort = sort
        self.parentLocalId = parentLocalId
        self.pendingDelete = pendingDelete
    }
}
