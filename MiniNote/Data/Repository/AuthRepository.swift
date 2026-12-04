//
//  AuthRepository.swift
//  MiniNote
//

import Foundation

struct LoginResponseDTO: Codable {
    var success: Bool = false
    var access_token: String?
    var expires_in: Double?
    var token_type: String?
    var error: RespError?
}

struct EmailCheckResponseDTO: Codable {
    var success: Bool = false
    var status: Int = 0
    var error: RespError?
}

/// Логин — не просто успех/ошибка: при включённой 2FA (§6.13) нужен различимый третий
/// исход. mfa-токен живёт только в памяти экрана ввода кода — сюда он не попадает,
/// а обычная сессия сохраняется в Keychain только при .success.
enum LoginOutcome {
    case success
    case mfaRequired(mfaToken: String, expiresInSeconds: Int)
    case failure(String)
}

enum RegisterOutcome {
    case success
    case failure(String)
}

enum ForgotOutcome {
    case success(message: String)
    case failure(String)
}

struct AuthRepository {
    private let client = APIClient.shared

    func login(email: String, password: String) async -> LoginOutcome {
        do {
            let response = try await client.send(
                path: "/api/v1/users/login",
                method: "POST",
                formBody: ["email": email, "password": password],
                as: LoginResponseDTO.self
            )

            guard response.success, let token = response.access_token else {
                return .failure(response.error?.message ?? NSLocalizedString("Invalid credentials", comment: ""))
            }

            // §5.10: token_type="mfa" — access_token непрозрачен, expires_in — реальная
            // длительность в секундах, а не абсолютный таймстамп (в отличие от Bearer, §5.1).
            if response.token_type == "mfa" {
                return .mfaRequired(mfaToken: token, expiresInSeconds: Int(response.expires_in ?? 0))
            }

            KeychainStore.save(token, for: KeychainKey.accessToken)
            return .success
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// Регистрация — не отдельный эндпоинт, а единая логическая операция из трёх вызовов
    /// (§6.2): register → auto-login → опциональное имя через PUT /users/profile.
    func register(email: String, password: String, name: String) async -> RegisterOutcome {
        do {
            let registerResponse = try await client.send(
                path: "/api/v1/users/register",
                method: "POST",
                formBody: ["email": email, "password": password],
                as: Response.self
            )
            guard registerResponse.success else {
                // §6.23: серверный code 9 (insecure password) маппится на тот же локализованный
                // текст, что и клиентская валидация — пользователь видит единое сообщение.
                if registerResponse.error?.code == 9 {
                    return .failure(PasswordPolicy.rejectionMessage)
                }
                return .failure(registerResponse.error?.message ?? NSLocalizedString("Registration failed", comment: ""))
            }
        } catch {
            return .failure(error.localizedDescription)
        }

        let loginOutcome = await login(email: email, password: password)
        switch loginOutcome {
        case .failure(let message):
            return .failure(message)
        case .mfaRequired:
            // Только что созданный аккаунт не может иметь включённую 2FA — не ожидается.
            return .failure(NSLocalizedString("Unexpected two-factor challenge after registration", comment: ""))
        case .success:
            break
        }

        if !name.isEmpty {
            // §5.2: PUT /users/profile требует multipart, даже без файла — form-urlencoded не пройдёт.
            _ = try? await client.sendMultipart(
                path: "/api/v1/users/profile",
                method: "PUT",
                fields: ["name": name],
                as: Response.self
            )
        }
        return .success
    }

    /// Второй шаг логина при включённой 2FA (§5.10/§6.13): 6-значный TOTP-код + mfa-токен
    /// из тела /users/login (не Bearer). Успех — полноценный JWT (та же форма, что §5.1).
    func verifyOTP(mfaToken: String, code: String) async -> LoginOutcome {
        do {
            let response = try await client.send(
                path: "/api/v1/users/otp",
                method: "POST",
                formBody: ["token": mfaToken, "code": code],
                as: LoginResponseDTO.self
            )
            guard response.success, let token = response.access_token else {
                return .failure(response.error?.message ?? NSLocalizedString("Incorrect code", comment: ""))
            }
            KeychainStore.save(token, for: KeychainKey.accessToken)
            return .success
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    func forgot(email: String, restoreToken: String, password: String) async -> ForgotOutcome {
        var body = ["email": email]
        if !restoreToken.isEmpty && !password.isEmpty {
            body["restore_token"] = restoreToken
            body["password"] = password
        }
        do {
            let response = try await client.send(
                path: "/api/v1/users/forgot",
                method: "POST",
                formBody: body,
                as: RespForgot.self
            )
            guard response.success else {
                // §6.23: маппинг code 9 — см. register().
                if response.error?.code == 9 {
                    return .failure(PasswordPolicy.rejectionMessage)
                }
                return .failure(response.error?.message ?? NSLocalizedString("Request failed", comment: ""))
            }
            return .success(message: response.data?.message ?? "")
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// Ранняя подсказка на blur поля email (§6.2) — не блокирует сабмит.
    func checkEmail(_ email: String) async -> Bool {
        guard !email.isEmpty else { return true }
        let response = try? await client.send(
            path: "/api/v1/users/check",
            method: "POST",
            formBody: ["email": email],
            as: EmailCheckResponseDTO.self
        )
        return response?.success ?? true
    }
}
