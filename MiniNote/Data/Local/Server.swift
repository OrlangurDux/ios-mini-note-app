//
//  Server.swift
//  MiniNote
//
//  Локальная SwiftData-сущность (§6.1, §8 ТЗ). Наполняется репозиторной логикой в M1.
//

import Foundation
import SwiftData

@Model
final class Server {
    @Attribute(.unique) var id: UUID
    var name: String
    var baseUrl: String
    var isDefault: Bool

    init(id: UUID = UUID(), name: String, baseUrl: String, isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.baseUrl = baseUrl
        self.isDefault = isDefault
    }
}
