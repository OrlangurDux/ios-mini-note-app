//
//  APIClient.swift
//  MiniNote
//
//  Аналог RoutingInterceptor + AuthInterceptor (§3 ТЗ): строит URLRequest из активного
//  сервера (ActiveServerHolder) и Bearer-токена (Keychain) непосредственно перед каждым
//  вызовом — не один раз при создании клиента.
//

import Foundation

/// Форма ответа POST /notes и POST /categories, подтверждённая curl'ом на живом бэкенде
/// (localhost:9077) — НЕ полная созданная сущность, как можно было бы предположить по
/// конвенции REST, а `{id, message}`. Общая для обоих эндпоинтов.
struct CreatedEntityResponse: Codable {
    var success: Bool = false
    var data: CreatedEntityData?
    var error: RespError?
}

struct CreatedEntityData: Codable {
    var id: String = ""
    var message: String = ""
}

enum APIError: Error, LocalizedError {
    case invalidURL
    case decoding
    case server(message: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return NSLocalizedString("Server address is not correct", comment: "")
        case .decoding:
            return NSLocalizedString("Could not decode server response", comment: "")
        case .server(let message):
            return message
        }
    }
}

actor APIClient {
    static let shared = APIClient()

    /// Без явного таймаута запрос ждёт до 60 с — при недоступном сервере pull-to-refresh
    /// выглядел бесконечной загрузкой.
    private static let requestTimeout: TimeInterval = 15

    /// Отправляет form-urlencoded запрос и декодирует ответ. mfa-токен (§5.10/§6.13) для
    /// POST /users/otp идёт как обычное поле в `formBody`, не как Bearer — при таком вызове
    /// `requiresAuth` остаётся false. Для прочих эндпоинтов `requiresAuth: true` берёт
    /// Bearer-токен из Keychain автоматически.
    func send<T: Decodable>(
        path: String,
        method: String,
        formBody: [String: String]? = nil,
        requiresAuth: Bool = false,
        as type: T.Type
    ) async throws -> T {
        let baseURL = await ActiveServerHolder.shared.baseURL
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = Self.requestTimeout

        if let formBody {
            request.addValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var components = URLComponents()
            components.queryItems = formBody.map { URLQueryItem(name: $0.key, value: $0.value) }
            request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        }

        if requiresAuth {
            let token = KeychainStore.read(for: KeychainKey.accessToken) ?? ""
            request.addValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }

        let (data, _) = try await URLSession.shared.data(for: request)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    /// §5.2: единственный эндпоинт, которому нужен multipart/form-data — даже когда файл не
    /// передаётся, только текстовые поля (в отличие от старой реализации, не сериализует
    /// весь DTO через Mirror — только то, что явно передано в `fields`).
    func sendMultipart<T: Decodable>(
        path: String,
        method: String,
        fields: [String: String],
        requiresAuth: Bool = true,
        as type: T.Type
    ) async throws -> T {
        let baseURL = await ActiveServerHolder.shared.baseURL
        guard let url = URL(string: baseURL + path) else { throw APIError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = Self.requestTimeout
        let boundary = "Boundary-\(UUID().uuidString)"
        request.addValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        if requiresAuth {
            let token = KeychainStore.read(for: KeychainKey.accessToken) ?? ""
            request.addValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        for (key, value) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, _) = try await URLSession.shared.data(for: request)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }
}
