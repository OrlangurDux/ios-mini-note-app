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

/// Build-time константы (§6.1, §9): сервер по умолчанию и допустимость HTTP зависят от
/// конфигурации сборки. Всё приложение читает их отсюда, а не из литералов на экранах.
enum AppConfig {
    #if DEBUG
    static let allowsCleartext = true
    static let defaultServerName = "Local server"
    static let defaultServerBaseUrl = "http://localhost:9077"
    static let addressPlaceholder = "http://localhost:9077"
    #else
    static let allowsCleartext = false
    static let defaultServerName = "MiniNote"
    static let defaultServerBaseUrl = "https://mini-note.app"
    static let addressPlaceholder = "https://notes.example.com"
    #endif
}

/// Нормализация и проверка адреса сервера (§6.1): общая для добавления и правки.
/// Хранится адрес без служебного хвоста `/api/v1` — путь к API добавляет APIClient.
enum ServerAddress {
    enum Failure: Error, Equatable {
        case empty
        /// http:// в сборке, где разрешён только HTTPS.
        case httpNotAllowed
        case invalid
    }

    static func normalize(_ input: String, allowsCleartext: Bool = AppConfig.allowsCleartext) -> Result<String, Failure> {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.empty) }

        if let range = text.range(of: "://") {
            let scheme = text[..<range.lowerBound].lowercased()
            switch scheme {
            case "https": break
            case "http": if !allowsCleartext { return .failure(.httpNotAllowed) }
            default: return .failure(.invalid)
            }
            text = scheme + "://" + text[range.upperBound...]
        } else {
            text = "https://" + text
        }

        guard var components = URLComponents(string: text),
              let host = components.host, !host.isEmpty
        else { return .failure(.invalid) }
        components.query = nil
        components.fragment = nil

        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.lowercased().hasSuffix("/api/v1") { path.removeLast("/api/v1".count) }
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path

        guard let result = components.string else { return .failure(.invalid) }
        return .success(result)
    }
}

@MainActor
struct ServerRepository {
    private let context: ModelContext
    private static let activeServerIdKey = "active_server_id"
    private static let legacyApiUrlKey = "api_url"

    init(context: ModelContext) {
        self.context = context
    }

    private static let productionBaseUrl = "https://mini-note.app"

    /// Создаёт сервер по умолчанию при первом запуске (мигрируя старый одиночный api_url,
    /// если он уже был сохранён предыдущей версией приложения) и синхронизирует ActiveServerHolder.
    func bootstrap() async {
        let servers = list()
        if servers.isEmpty {
            let migratedURL = UserDefaults.standard.string(forKey: Self.legacyApiUrlKey)
            let defaultServer = Server(name: AppConfig.defaultServerName, baseUrl: migratedURL ?? AppConfig.defaultServerBaseUrl, isDefault: true)
            context.insert(defaultServer)
            try? context.save()
            await setActive(defaultServer)
        } else {
            // Миграция для уже существующих локальных установок: более ранняя версия этого
            // же кода могла создать Default с пустым baseUrl (до того как появился реальный
            // дефолт-адрес) — чиним на лету, а не оставляем нерабочую запись навсегда.
            if let defaultServer = servers.first(where: { $0.isDefault }) {
                if defaultServer.baseUrl.isEmpty {
                    defaultServer.baseUrl = AppConfig.defaultServerBaseUrl
                }
                // §6.1: сервер по умолчанию задаётся конфигурацией сборки. Debug-установка,
                // созданная до этого правила (продовый «Default»), переезжает на локальный.
                if defaultServer.name == "Default" {
                    defaultServer.name = AppConfig.defaultServerName
                    if defaultServer.baseUrl == Self.productionBaseUrl {
                        defaultServer.baseUrl = AppConfig.defaultServerBaseUrl
                    }
                }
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
            ?? Server(name: AppConfig.defaultServerName, baseUrl: AppConfig.defaultServerBaseUrl, isDefault: true)
    }

    func setActive(_ server: Server) async {
        UserDefaults.standard.set(server.id.uuidString, forKey: Self.activeServerIdKey)
        await ActiveServerHolder.shared.update(baseURL: server.baseUrl)
    }

    func add(name: String, baseUrl: String) {
        context.insert(Server(name: name, baseUrl: baseUrl, isDefault: false))
        try? context.save()
    }

    /// §6.1: правка пользовательского сервера. Если он активен — новый адрес применяется
    /// со следующего же запроса (ActiveServerHolder обновляется сразу).
    func update(_ server: Server, name: String, baseUrl: String) async {
        guard !server.isDefault else { return }
        server.name = name
        server.baseUrl = baseUrl
        try? context.save()
        if server.id.uuidString == UserDefaults.standard.string(forKey: Self.activeServerIdKey) {
            await ActiveServerHolder.shared.update(baseURL: baseUrl)
        }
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
