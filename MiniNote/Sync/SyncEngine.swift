//
//  SyncEngine.swift
//  MiniNote
//
//  Обрабатывает outbox строго FIFO, без параллелизма по сущностям (§7.1). Единственное
//  исключение из строгого порядка — запись про заметку с ещё не синхронизированной
//  категорией: она пропускается и обработка переходит к следующей (§7.1), вместо того
//  чтобы блокировать всю очередь. Любая другая ошибка (сеть, сервер) останавливает цикл —
//  следующий цикл начнёт с той же записи.
//

import Foundation
import SwiftData

@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()
    private init() {}

    private var currentCycle: Task<Void, Never>?
    /// §6.4: состояние для индикатора ручной синхронизации берётся отсюда, а не из локального
    /// флага экрана — иначе индикатор расходился бы с реальностью после автоматического синка.
    @Published private(set) var isSyncing = false
    private let notesRemote = NotesRemoteSource()
    private let categoriesRemote = CategoriesRemoteSource()

    /// Один цикл за раз: повторный вызов (экран, сеть, pull-to-refresh) дожидается уже идущего
    /// цикла, а не стартует второй — иначе два параллельных pull() вставляют дубли заметок.
    /// Возврат — когда цикл действительно завершён, поэтому на нём можно держать .refreshable.
    func runFullCycle(context: ModelContext, userData: UserData?) async {
        if let currentCycle {
            await currentCycle.value
            return
        }
        let cycle = Task { @MainActor in
            await self.performCycle(context: context, userData: userData)
        }
        currentCycle = cycle
        isSyncing = true
        await cycle.value
        currentCycle = nil
        isSyncing = false
    }

    /// §7.2: гейтинг по токену — истёкший токен завершает синк как no-op, не как ошибку.
    private func performCycle(context: ModelContext, userData: UserData?) async {
        guard TokenGate.isValid() else {
            if userData?.isLogin == true {
                userData?.sessionExpired = true
            }
            return
        }

        await pushOutbox(context: context)
        await CategoriesRepository(context: context).pull()
        await NotesRepository(context: context).pull()
        await FavoriteReconciler(context: context).reconcile()
    }

    private enum Outcome {
        case success
        case skip
        case failure(String)
    }

    private func pushOutbox(context: ModelContext) async {
        let outbox = OutboxRepository(context: context)
        for entry in outbox.pending() {
            switch await process(entry: entry, context: context) {
            case .success:
                outbox.remove(entry)
            case .skip:
                continue
            case .failure(let message):
                entry.attemptCount += 1
                entry.lastError = message
                try? context.save()
                return // строгий FIFO — не перепрыгиваем через упавшую запись
            }
        }
    }

    private func process(entry: OutboxEntry, context: ModelContext) async -> Outcome {
        switch entry.entityType {
        case .note:
            return await processNote(entry: entry, context: context)
        case .category:
            return await processCategory(entry: entry, context: context)
        }
    }

    private func processCategory(entry: OutboxEntry, context: ModelContext) async -> Outcome {
        guard let category = fetchCategory(localId: entry.localEntityId, context: context) else {
            return .success // сущности уже нет локально — запись устарела
        }
        let parentServerId = category.parentLocalId.flatMap { fetchCategory(localId: $0, context: context)?.serverId } ?? ""

        do {
            switch entry.operation {
            case .create:
                let dto = CategoryDTO(id: "", parent_id: parentServerId, name: category.name, sort: category.sort)
                category.serverId = try await categoriesRemote.create(dto)
                try? context.save()
                return .success
            case .update:
                guard let serverId = category.serverId else {
                    return .failure("Category has no server id yet")
                }
                let dto = CategoryDTO(id: serverId, parent_id: parentServerId, name: category.name, sort: category.sort)
                _ = try await categoriesRemote.update(dto)
                return .success
            case .delete:
                if let serverId = category.serverId {
                    _ = try await categoriesRemote.delete(id: serverId)
                }
                context.delete(category)
                try? context.save()
                return .success
            }
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func processNote(entry: OutboxEntry, context: ModelContext) async -> Outcome {
        guard let note = fetchNote(localId: entry.localEntityId, context: context) else {
            return .success // сущности уже нет локально — запись устарела
        }

        var categoryServerId = ""
        if let categoryLocalId = note.categoryLocalId,
           let category = fetchCategory(localId: categoryLocalId, context: context) {
            guard let serverId = category.serverId else {
                return .skip // §7.1: категория ещё не синхронизирована
            }
            categoryServerId = serverId
        }

        do {
            switch entry.operation {
            case .create:
                let dto = NoteDTO(id: "", category_id: categoryServerId, title: note.title, note: note.note, status: note.status)
                let serverId = try await notesRemote.create(dto)
                note.serverId = serverId
                // POST отдаёт только {id, message} — баллон updated_at подтягиваем отдельным GET,
                // чтобы у свежесозданной заметки сразу был корректный baseline для конфликт-чека.
                if let created = try? await notesRemote.get(id: serverId),
                   let updatedAt = DateParsing.parseServerDate(created.updated_at) {
                    note.serverUpdatedAt = updatedAt
                }
                try? context.save()
                return .success
            case .update:
                guard let serverId = note.serverId else {
                    return .failure("Note has no server id yet")
                }

                // §7.3: конфликт-чек перед отправкой правки — сверяем текущий updated_at на
                // сервере с последним известным baseline. Если они разошлись, значит заметку
                // поменяли параллельно (например, curl'ом или с другого устройства) — правку
                // НЕ отправляем, а сохраняем снимок серверной версии на самой заметке и отдаём
                // .success (запись покидает очередь; конфликт живёт в conflictServer*-полях
                // до ручного разрешения пользователем, а не бесконечно ретраится как ошибка).
                if let currentServer = try? await notesRemote.get(id: serverId),
                   let currentServerUpdatedAt = DateParsing.parseServerDate(currentServer.updated_at),
                   let baseline = note.serverUpdatedAt,
                   currentServerUpdatedAt != baseline {
                    note.conflictServerTitle = currentServer.title
                    note.conflictServerNote = currentServer.note
                    note.conflictServerStatus = currentServer.status
                    note.conflictServerUpdatedAt = currentServerUpdatedAt
                    try? context.save()
                    return .success
                }

                let dto = NoteDTO(id: serverId, category_id: categoryServerId, title: note.title, note: note.note, status: note.status)
                _ = try await notesRemote.update(dto)
                if let refreshed = try? await notesRemote.get(id: serverId),
                   let updatedAt = DateParsing.parseServerDate(refreshed.updated_at) {
                    note.serverUpdatedAt = updatedAt
                }
                try? context.save()
                return .success
            case .delete:
                if let serverId = note.serverId {
                    _ = try await notesRemote.delete(id: serverId)
                }
                context.delete(note)
                try? context.save()
                return .success
            }
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func fetchNote(localId: UUID, context: ModelContext) -> Note? {
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.localId == localId })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func fetchCategory(localId: UUID, context: ModelContext) -> Category? {
        var descriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.localId == localId })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

/// §7.4: уникальность serverId среди записей, у которых он есть. На уровне схемы SwiftData
/// @Attribute(.unique) на существующем хранилище с уже накопленными дублями не применить без
/// риска падения при миграции, поэтому инвариант держит upsert: серийный pull на MainActor
/// (дубли не создаются) плюс схлопывание дублей, оставшихся от прежних версий.
enum DuplicateCollapser {
    /// Для каждого serverId, встречающегося более одного раза, выбирает «оставляемую» запись:
    /// сначала та, у которой есть неотправленная операция (`isPending`), затем самая ранняя (при равенстве — по стабильному ключу).
    /// Возвращает пары (дубль, оставляемая) — вызывающий переносит ссылки и удаляет дубли.
    static func duplicates<T>(
        in items: [T],
        serverId: (T) -> String?,
        isPending: (T) -> Bool,
        createdAt: (T) -> Date,
        stableKey: (T) -> String
    ) -> [(duplicate: T, keeper: T)] {
        var groups: [String: [T]] = [:]
        for item in items {
            guard let id = serverId(item), !id.isEmpty else { continue }
            groups[id, default: []].append(item)
        }
        var result: [(duplicate: T, keeper: T)] = []
        for group in groups.values where group.count > 1 {
            let sorted = group.sorted { lhs, rhs in
                let lp = isPending(lhs), rp = isPending(rhs)
                if lp != rp { return lp }
                let lc = createdAt(lhs), rc = createdAt(rhs)
                if lc != rc { return lc < rc }
                return stableKey(lhs) < stableKey(rhs)
            }
            for duplicate in sorted.dropFirst() {
                result.append((duplicate, sorted[0]))
            }
        }
        return result
    }
}
