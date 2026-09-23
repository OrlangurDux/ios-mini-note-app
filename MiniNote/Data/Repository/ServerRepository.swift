//
//  ServerRepository.swift
//  MiniNote
//
//  Экран «Серверы» (§6.1 ТЗ): сервер по умолчанию неудаляемый, пользовательские — можно
//  удалить. Активный сервер переживает перезапуск и не зависит от состояния логина —
//  хранится отдельным ключом UserDefaults (id выбранного Server), а не полем на самой записи.
//

import Foundation
import SwiftData

@MainActor
struct ServerRepository {
    private let context: ModelContext
    private static let activeServerIdKey = "active_server_id"
    private static let legacyApiUrlKey = "api_url"

    init(context: ModelContext) {
        self.context = context
    }

    /// Подтверждено пользователем (домен в §5.8 ТЗ про аватары был лишь предположением).
    private static let productionBaseUrl = "https://mini-note.app"

    /// Создаёт сервер по умолчанию при первом запуске (мигрируя старый одиночный api_url,
    /// если он уже был сохранён предыдущей версией приложения) и синхронизирует ActiveServerHolder.
    func bootstrap() async {
        let servers = list()
        if servers.isEmpty {
            let migratedURL = UserDefaults.standard.string(forKey: Self.legacyApiUrlKey)
            let defaultServer = Server(name: "Default", baseUrl: migratedURL ?? Self.productionBaseUrl, isDefault: true)
            context.insert(defaultServer)
            try? context.save()
            await setActive(defaultServer)
        } else {
            // Миграция для уже существующих локальных установок: более ранняя версия этого
            // же кода могла создать Default с пустым baseUrl (до того как появился реальный
            // дефолт-адрес) — чиним на лету, а не оставляем нерабочую запись навсегда.
            if let defaultServer = servers.first(where: { $0.isDefault }), defaultServer.baseUrl.isEmpty {
                defaultServer.baseUrl = Self.productionBaseUrl
                try? context.save()
            }
            await ActiveServerHolder.shared.update(baseURL: activeServer(in: servers).baseUrl)
        }
    }

    func list() -> [Server] {
        (try? context.fetch(FetchDescriptor<Server>(sortBy: [SortDescriptor(\.name)]))) ?? []
    }

    func activeServer() -> Server {
        activeServer(in: list())
    }

    private func activeServer(in servers: [Server]) -> Server {
        let activeId = UserDefaults.standard.string(forKey: Self.activeServerIdKey)
        return servers.first(where: { $0.id.uuidString == activeId })
            ?? servers.first(where: { $0.isDefault })
            ?? servers.first
            ?? Server(name: "Default", baseUrl: Self.productionBaseUrl, isDefault: true)
    }

    func setActive(_ server: Server) async {
        UserDefaults.standard.set(server.id.uuidString, forKey: Self.activeServerIdKey)
        await ActiveServerHolder.shared.update(baseURL: server.baseUrl)
    }

    func add(name: String, baseUrl: String) {
        context.insert(Server(name: name, baseUrl: baseUrl, isDefault: false))
        try? context.save()
    }

    func delete(_ server: Server) async {
        guard !server.isDefault else { return }
        let wasActive = server.id.uuidString == UserDefaults.standard.string(forKey: Self.activeServerIdKey)
        context.delete(server)
        try? context.save()
        if wasActive {
            await setActive(activeServer(in: list()))
        }
    }
}
