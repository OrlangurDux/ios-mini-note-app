//
//  ProfileRepository.swift
//  MiniNote
//

import Foundation

struct TFAEnableData: Codable {
    var msg: String = ""
    var url: String = ""
}

struct TFAEnableResponse: Codable {
    var success: Bool = false
    var data: TFAEnableData?
    var error: RespError?
}

/// §5.11: PUT /users/tfa {status=false} отдаёт data произвольной строкой — не тот же тип,
/// что enable-ответ ({msg,url}). Декодировать оба случая одним типом на клиенте нельзя.
struct TFADisableResponse: Codable {
    var success: Bool = false
    var data: String?
    var error: RespError?
}

struct TOTPSetupInfo {
    let otpauthURL: String
    let secret: String
}

struct ProfileRepository {
    private let client = APIClient.shared

    func get() async throws -> Profile {
        let response = try await client.send(path: "/api/v1/users/profile", method: "GET", requiresAuth: true, as: RespProfile.self)
        guard response.success, let profile = response.data else {
            throw APIError.server(message: response.error?.message ?? "Could not load profile")
        }
        return profile
    }

    func updateName(_ name: String) async throws {
        let response = try await client.sendMultipart(path: "/api/v1/users/profile", method: "PUT", fields: ["name": name], as: Response.self)
        guard response.success else {
            throw APIError.server(message: response.error?.message ?? "Could not update profile")
        }
    }

    func updatePassword(_ password: String) async throws {
        let response = try await client.send(
            path: "/api/v1/users/password",
            method: "PUT",
            formBody: ["password": password],
            requiresAuth: true,
            as: Response.self
        )
        guard response.success else {
            throw APIError.server(message: response.error?.message ?? "Could not update password")
        }
    }

    func enableTwoFactor() async throws -> TOTPSetupInfo {
        let response = try await client.send(
            path: "/api/v1/users/tfa",
            method: "PUT",
            formBody: ["status": "true"],
            requiresAuth: true,
            as: TFAEnableResponse.self
        )
        guard response.success, let data = response.data else {
            throw APIError.server(message: response.error?.message ?? "Could not enable two-factor authentication")
        }
        guard let secret = extractSecret(from: data.url) else {
            throw APIError.server(message: "Malformed otpauth URL")
        }
        return TOTPSetupInfo(otpauthURL: data.url, secret: secret)
    }

    /// §5.11: без подтверждения кодом — валидного Bearer-токена достаточно, чтобы отключить 2FA.
    func disableTwoFactor() async throws {
        let response = try await client.send(
            path: "/api/v1/users/tfa",
            method: "PUT",
            formBody: ["status": "false"],
            requiresAuth: true,
            as: TFADisableResponse.self
        )
        guard response.success else {
            throw APIError.server(message: response.error?.message ?? "Could not disable two-factor authentication")
        }
    }

    private func extractSecret(from otpauthURL: String) -> String? {
        URLComponents(string: otpauthURL)?.queryItems?.first(where: { $0.name == "secret" })?.value
    }
}
