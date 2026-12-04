//
//  CacheOwnership.swift
//  MiniNote
//
//  §7.5 ТЗ: локальный кэш привязан к владельцу — паре «сервер + аккаунт» (ownerKey = baseUrl|email).
//

import Foundation
import SwiftData

enum CacheOwnership {
    /// Метаданные, не секрет — UserDefaults допустим (веб-референс: meta-хранилище).
    private static let userDefaultsKey = "cache_owner_key"

    static func ownerKey(email: String, baseUrl: String) -> String {
        "\(baseUrl.lowercased())|\(email.lowercased())"
    }

    /// Вызывать при успешном входе ДО первого триггера синка. Логика §7.5:
    /// - тот же владелец (включая повторный вход после истёкшего токена) — кэш и outbox
    ///   сохраняются, неотправленное уйдёт на сервер;
    /// - другой пользователь или другой сервер — wipe, иначе неотправленные операции
    ///   прежнего владельца ушли бы под чужим токеном, а чужой кэш показывался до pull.
    @MainActor
    static func ensureOwnership(email: String, baseUrl: String, context: ModelContext) {
        let key = ownerKey(email: email, baseUrl: baseUrl)
        let stored = UserDefaults.standard.string(forKey: userDefaultsKey)
        if let stored, stored != key {
            AppDataReset.clearNotesAndCategories(context: context)
        }
        UserDefaults.standard.set(key, forKey: userDefaultsKey)
    }
}
