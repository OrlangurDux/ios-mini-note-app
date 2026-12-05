//
//  VersionRepository.swift
//  MiniNote
//

import Foundation

// Подтверждено curl'ом на живом бэкенде (localhost:9077): нет поля name, есть contact.
struct VersionInfo: Codable {
    var version: String = ""
    var author: String = ""
    var contact: String = ""
}

struct VersionResponse: Codable {
    var success: Bool = false
    var data: VersionInfo?
    var error: RespError?
}

struct VersionRepository {
    func get() async throws -> VersionInfo {
        let response = try await APIClient.shared.send(path: "/api/v1/version", method: "GET", as: VersionResponse.self)
        guard response.success, let info = response.data else {
            throw APIError.server(message: response.error?.message ?? "Could not load version info")
        }
        return info
    }

    /// §4 (таблица эндпоинтов): GET /version — «используется... как health-check при
    /// добавлении сервера». Проверяем КАНДИДАТА напрямую по переданному baseUrl, а не через
    /// ActiveServerHolder/APIClient — сервер ещё не активен и может им не стать.
    func check(baseUrl: String) async -> Bool {
        guard let url = URL(string: baseUrl + "/api/v1/version") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
            let decoded = try? JSONDecoder().decode(VersionResponse.self, from: data)
            return decoded?.success == true
        } catch {
            return false
        }
    }
}

/// §5.6 в ТЗ описывает /send/request как отдающий 404 (маршрут не зарегистрирован) и не
/// требующий авторизации. Проверено curl'ом на живом бэкенде (localhost:9077) — расходится:
/// маршрут зарегистрирован, но требует Bearer-токен (401 без него, 200 с ним). Ещё один
/// пример того, что бэкенд дорабатывается «живьём» (§12 ТЗ) — обрабатываем оба варианта
/// (404 и 401-без-токена) как «недоступно», а не падаем молча.
enum FeedbackOutcome {
    case success
    case failure(String)
}

struct FeedbackRepository {
    private struct RequestBody: Codable {
        let name: String
        let phone: String
        let message: String
    }

    func send(name: String, phone: String, message: String) async -> FeedbackOutcome {
        let baseURL = await ActiveServerHolder.shared.baseURL
        guard let url = URL(string: baseURL + "/api/v1/send/request") else {
            return .failure(NSLocalizedString("Server address is not correct", comment: ""))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        let token = KeychainStore.read(for: KeychainKey.accessToken) ?? ""
        request.addValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONEncoder().encode(RequestBody(name: name, phone: phone, message: message))

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 404 || http.statusCode == 401 {
                // Известное ограничение окружения бэкенда (§5.6, §12) — не баг клиента.
                return .failure(NSLocalizedString("Feedback isn't available on this server yet", comment: ""))
            }
            let decoded = try? JSONDecoder().decode(Response.self, from: data)
            if decoded?.success == true {
                return .success
            }
            return .failure(decoded?.error?.message ?? NSLocalizedString("Could not send feedback", comment: ""))
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}
