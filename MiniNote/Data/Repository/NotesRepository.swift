//
//  NotesRepository.swift
//  MiniNote
//
//  С M3 — точка входа для экранов: пишет локально первой и ставит в очередь (§ архитектура),
//  сеть напрямую не дёргает. Онлайн-CRUD из M2 остался в NotesRemoteSource (Data/Remote)
//  и теперь используется только SyncEngine/pull(). Поиск — локальный LIKE всегда (§6.4:
//  раньше требовал отдельного онлайн/офлайн пути, теперь один и тот же локальный store и
//  online, и offline, так что различать не нужно).
//

import Foundation
import SwiftData

@MainActor
struct NotesRepository {
    let context: ModelContext
    private var outbox: OutboxRepository { OutboxRepository(context: context) }
    private let remote = NotesRemoteSource()

    func list() -> [Note] {
        let all = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        return all.filter { !$0.pendingDelete }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func search(_ query: String) -> [Note] {
        guard !query.isEmpty else { return list() }
        let q = query.lowercased()
        return list().filter { $0.title.lowercased().contains(q) || $0.note.lowercased().contains(q) }
    }

    /// §6.4: онлайн-поиск `/notes/search`; офлайн или сетевая ошибка — nil (вызывающая сторона
    /// тихо откатывается на локальный поиск без ошибки в UI). Серверные результаты маппятся
    /// на локальные сущности по serverId — данные зеркалируются, а редактировать/открывать
    /// нужно локальную запись. Заметки, которых нет в локальном кэше (ещё не дотянуты),
    /// пропускаются — после pull появятся и в результатах.
    func searchOnline(_ query: String) async -> [Note]? {
        guard let dtos = try? await remote.search(query: query) else { return nil }
        let serverIds = dtos.map { $0.id }.filter { !$0.isEmpty }
        var byServerId: [String: Note] = [:]
        for note in list() {
            if let serverId = note.serverId { byServerId[serverId] = note }
        }
        return serverIds.compactMap { byServerId[$0] }
    }

    func categoryName(for note: Note, categories: [Category]) -> String? {
        guard let id = note.categoryLocalId else { return nil }
        return categories.first(where: { $0.localId == id })?.name
    }

    @discardableResult
    func create(title: String, note: String, status: String, categoryLocalId: UUID?) -> Note {
        let entity = Note(title: title, note: note, status: status, categoryLocalId: categoryLocalId)
        context.insert(entity)
        try? context.save()
        outbox.enqueue(entityType: .note, operation: .create, localEntityId: entity.localId)
        SyncScheduler.shared.triggerOpportunistic()
        return entity
    }

    func update(_ entity: Note, title: String, note: String, status: String, categoryLocalId: UUID?) {
        entity.title = title
        entity.note = note
        entity.status = status
        entity.categoryLocalId = categoryLocalId
        entity.updatedAt = .now
        try? context.save()
        outbox.enqueue(entityType: .note, operation: .update, localEntityId: entity.localId)
        SyncScheduler.shared.triggerOpportunistic()
    }

    func delete(_ entity: Note) {
        let physicallyDeleted = outbox.enqueue(entityType: .note, operation: .delete, localEntityId: entity.localId)
        if !physicallyDeleted {
            entity.pendingDelete = true
            try? context.save()
        }
        SyncScheduler.shared.triggerOpportunistic()
    }

    /// Полный пул с сервера — не затирает заметки с неотправленной правкой, а также не
    /// затирает заметки с ещё не разрешённым конфликтом (§7.3: снимок в conflictServer*
    /// уже актуален на момент детекта, свежий pull поверх него только запутает пользователя
    /// до явного выбора «оставить свою / принять сервер»).
    func pull() async {
        let dtos: [NoteDTO]
        do {
            dtos = try await remote.list()
        } catch {
            #if DEBUG
            print("NotesRepository.pull() failed: \(error)")
            #endif
            return
        }
        let pendingIds = outbox.pendingLocalEntityIds(for: .note)
        var existing = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []

        // §7.4: схлопываем дубли по serverId (след гонок прежних версий), прежде чем upsert
        // искал совпадение — иначе правка попадала бы в случайный из дублей.
        let duplicates = DuplicateCollapser.duplicates(
            in: existing,
            serverId: \.serverId,
            isPending: { pendingIds.contains($0.localId) },
            createdAt: \.createdAt,
            stableKey: { $0.localId.uuidString }
        )
        if !duplicates.isEmpty {
            let removed = Set(duplicates.map { ObjectIdentifier($0.duplicate) })
            for pair in duplicates {
                // Избранное — желаемое состояние: если у дубля оно отличалось, не теряем.
                if pair.duplicate.isStarred != pair.duplicate.serverFavorite {
                    pair.keeper.isStarred = pair.duplicate.isStarred
                }
                context.delete(pair.duplicate)
            }
            existing.removeAll { removed.contains(ObjectIdentifier($0)) }
        }

        for dto in dtos {
            let categoryLocalId = categories.first(where: { $0.serverId == dto.category_id })?.localId

            if let match = existing.first(where: { $0.serverId == dto.id }) {
                guard !pendingIds.contains(match.localId), match.conflictServerUpdatedAt == nil else { continue }
                match.title = dto.title
                match.note = dto.note
                match.status = dto.status
                match.categoryLocalId = categoryLocalId
                if let updatedAt = DateParsing.parseServerDate(dto.updated_at) {
                    match.updatedAt = updatedAt
                    match.serverUpdatedAt = updatedAt
                }
                // createdAt НЕ трогаем — §5.4: сервер зануляет его после PUT, источник истины локальный.

                // §6.8: избранное подтягиваем с сервера, только если локально не было расхождения
                // с прежним baseline — иначе затираем ещё не отправленное локальное намерение
                // (FavoriteReconciler сам его досогласует отдельным вызовом).
                if match.isStarred == match.serverFavorite {
                    match.isStarred = dto.favorite
                }
                match.serverFavorite = dto.favorite
            } else {
                let entity = Note(serverId: dto.id, title: dto.title, note: dto.note, status: dto.status, categoryLocalId: categoryLocalId)
                entity.createdAt = DateParsing.parseServerDate(dto.created_at) ?? .now
                let updatedAt = DateParsing.parseServerDate(dto.updated_at) ?? .now
                entity.updatedAt = updatedAt
                entity.serverUpdatedAt = updatedAt
                entity.isStarred = dto.favorite
                entity.serverFavorite = dto.favorite
                context.insert(entity)
            }
        }

        let serverIds = Set(dtos.map(\.id))
        for local in existing where local.serverId != nil && !serverIds.contains(local.serverId!) {
            guard !pendingIds.contains(local.localId) else { continue }
            context.delete(local)
        }

        try? context.save()
    }

    /// §6.8: локально меняем только желаемое состояние — сам toggle-вызов на сервер шлёт
    /// FavoriteReconciler при следующем цикле синка (эндпоинт не идемпотентен, поэтому его
    /// нельзя дёргать напрямую отсюда без риска двойного переключения при повторном сохранении).
    func toggleFavorite(_ entity: Note) {
        entity.isStarred.toggle()
        try? context.save()
        SyncScheduler.shared.triggerOpportunistic()
    }

    /// §7.3, «оставить свою»: принимаем текущий серверный updated_at как новый baseline и
    /// заново ставим заметку в очередь — следующий цикл отправит локальную версию поверх.
    func resolveConflictKeepMine(_ entity: Note) {
        guard let conflictUpdatedAt = entity.conflictServerUpdatedAt else { return }
        entity.serverUpdatedAt = conflictUpdatedAt
        clearConflict(entity)
        try? context.save()
        outbox.enqueue(entityType: .note, operation: .update, localEntityId: entity.localId)
        SyncScheduler.shared.triggerOpportunistic()
    }

    /// §7.3, «принять сервер»: локальная версия заменяется серверным снимком, отправлять
    /// больше нечего — запись в очередь НЕ ставим.
    func resolveConflictUseServer(_ entity: Note) {
        guard let conflictUpdatedAt = entity.conflictServerUpdatedAt else { return }
        entity.title = entity.conflictServerTitle ?? entity.title
        entity.note = entity.conflictServerNote ?? entity.note
        entity.status = entity.conflictServerStatus ?? entity.status
        entity.updatedAt = conflictUpdatedAt
        entity.serverUpdatedAt = conflictUpdatedAt
        clearConflict(entity)
        try? context.save()
    }

    private func clearConflict(_ entity: Note) {
        entity.conflictServerTitle = nil
        entity.conflictServerNote = nil
        entity.conflictServerStatus = nil
        entity.conflictServerUpdatedAt = nil
    }
}
