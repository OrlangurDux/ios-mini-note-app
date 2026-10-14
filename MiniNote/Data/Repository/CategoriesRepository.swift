//
//  CategoriesRepository.swift
//  MiniNote
//
//  С M3 — точка входа для экранов: пишет локально первой и ставит в очередь (§ архитектура),
//  сеть напрямую не дёргает. Онлайн-CRUD из M2 остался в CategoriesRemoteSource (Data/Remote)
//  и теперь используется только SyncEngine/pull().
//

import Foundation
import SwiftData

@MainActor
struct CategoriesRepository {
    let context: ModelContext
    private var outbox: OutboxRepository { OutboxRepository(context: context) }
    private let remote = CategoriesRemoteSource()

    func list() -> [Category] {
        let all = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        return all.filter { !$0.pendingDelete }.sorted { $0.sort < $1.sort }
    }

    @discardableResult
    func create(name: String, sort: Int, parentLocalId: UUID?) -> Category {
        let category = Category(name: name, sort: sort, parentLocalId: parentLocalId)
        context.insert(category)
        try? context.save()
        outbox.enqueue(entityType: .category, operation: .create, localEntityId: category.localId)
        SyncScheduler.shared.triggerOpportunistic()
        return category
    }

    func update(_ category: Category, name: String, sort: Int, parentLocalId: UUID?) {
        category.name = name
        category.sort = sort
        category.parentLocalId = parentLocalId
        try? context.save()
        outbox.enqueue(entityType: .category, operation: .update, localEntityId: category.localId)
        SyncScheduler.shared.triggerOpportunistic()
    }

    func delete(_ category: Category) {
        let physicallyDeleted = outbox.enqueue(entityType: .category, operation: .delete, localEntityId: category.localId)
        if !physicallyDeleted {
            category.pendingDelete = true
            try? context.save()
        }
        SyncScheduler.shared.triggerOpportunistic()
    }

    /// Полный пул с сервера — не затирает категории с неотправленной правкой.
    func pull() async {
        let dtos: [CategoryDTO]
        do {
            dtos = try await remote.list()
        } catch {
            // Раньше ошибка молча проглатывалась — экран так и оставался пустым без единого
            // следа в логах, почему. Печатаем хотя бы в консоль, пока нет UI для этого.
            #if DEBUG
            print("CategoriesRepository.pull() failed: \(error)")
            #endif
            return
        }
        let pendingIds = outbox.pendingLocalEntityIds(for: .category)
        var existing = (try? context.fetch(FetchDescriptor<Category>())) ?? []

        // §7.4: схлопываем дубли по serverId; ссылки заметок и дочерних категорий
        // переносятся на оставшуюся запись.
        let duplicates = DuplicateCollapser.duplicates(
            in: existing,
            serverId: \.serverId,
            isPending: { pendingIds.contains($0.localId) },
            createdAt: { _ in .distantPast },
            stableKey: { $0.localId.uuidString }
        )
        if !duplicates.isEmpty {
            let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
            let removed = Set(duplicates.map { ObjectIdentifier($0.duplicate) })
            for pair in duplicates {
                for note in notes where note.categoryLocalId == pair.duplicate.localId {
                    note.categoryLocalId = pair.keeper.localId
                }
                for category in existing where category.parentLocalId == pair.duplicate.localId {
                    category.parentLocalId = pair.keeper.localId
                }
                context.delete(pair.duplicate)
            }
            existing.removeAll { removed.contains(ObjectIdentifier($0)) }
        }

        var parentLocalIdByServerId: [String: UUID] = [:]
        for dto in dtos {
            if let match = existing.first(where: { $0.serverId == dto.id }) {
                parentLocalIdByServerId[dto.id] = match.localId
            }
        }

        for dto in dtos {
            // §5.3: sentinel-строка нулевого ObjectId — корневая категория, транслируется в nil.
            let parentId = (dto.parent_id.isEmpty || dto.parent_id == "000000000000000000000000")
                ? nil
                : existing.first(where: { $0.serverId == dto.parent_id })?.localId

            if let match = existing.first(where: { $0.serverId == dto.id }) {
                guard !pendingIds.contains(match.localId) else { continue }
                match.name = dto.name
                match.sort = dto.sort
                match.parentLocalId = parentId
            } else {
                let category = Category(serverId: dto.id, name: dto.name, sort: dto.sort, parentLocalId: parentId)
                context.insert(category)
            }
        }

        let serverIds = Set(dtos.map(\.id))
        for local in existing where local.serverId != nil && !serverIds.contains(local.serverId!) {
            guard !pendingIds.contains(local.localId) else { continue }
            context.delete(local)
        }

        try? context.save()
    }
}
