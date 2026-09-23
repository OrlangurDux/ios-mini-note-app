//
//  FavoriteReconciler.swift
//  MiniNote
//
//  §6.8/§5.7: PUT /notes/favorite/{id} ПЕРЕКЛЮЧАЕТ состояние, а не задаёт его явно —
//  подтверждено curl'ом на живом бэкенде. Обычная outbox-очередь (§7.1) тут не годится:
//  два поставленных в очередь toggle подряд («поставил звезду», потом «убрал звезду» до
//  первой отправки) обязаны схлопнуться в ноль сетевых вызовов, а FIFO-очередь отправила бы
//  оба и вернула бы на сервере противоположное намерению состояние.
//
//  Вместо очереди — сверка: isStarred (желаемое, меняется мгновенно в UI) сравнивается с
//  serverFavorite (последнее подтверждённое состояние сервера). При расхождении шлём РОВНО
//  один toggle-вызов за цикл синка и, при успехе, подтягиваем baseline. Если за это время
//  пользователь снова переключил звезду — на следующем цикле будет новое расхождение и
//  новый одиночный toggle; лишних вызовов не возникает.
//

import Foundation
import SwiftData

@MainActor
struct FavoriteReconciler {
    let context: ModelContext
    private let remote = NotesRemoteSource()

    func reconcile() async {
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        for note in notes where note.isStarred != note.serverFavorite {
            guard let serverId = note.serverId else { continue } // ещё не создана на сервере — нечего переключать
            guard let outcome = try? await remote.toggleFavorite(id: serverId), outcome.success else { continue }
            note.serverFavorite.toggle()
        }
        try? context.save()
    }
}
