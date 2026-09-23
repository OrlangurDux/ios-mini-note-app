//
//  TokenGate.swift
//  MiniNote
//
//  §7.2: если токен истёк, синк должен завершаться как no-op, не как ошибка.
//

import Foundation

enum TokenGate {
    static func isValid() -> Bool {
        guard let token = KeychainStore.read(for: KeychainKey.accessToken) else { return false }
        return isValid(token: token)
    }

    /// Чистая функция без Keychain-ввода/вывода — вынесена отдельно, чтобы правило
    /// «истёкший токен → синк no-op, не ошибка» (§7.2) можно было юнит-тестировать напрямую.
    static func isValid(token: String) -> Bool {
        let payload = decode(jwtToken: token)
        guard let expValue = payload["exp"], let timestamp = Double("\(expValue)") else { return false }
        return Date(timeIntervalSince1970: timestamp) > .now
    }
}
