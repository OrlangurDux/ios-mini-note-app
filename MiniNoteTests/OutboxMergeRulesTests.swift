//
//  OutboxMergeRulesTests.swift
//  MiniNoteTests
//
//  §7.1 — таблица слияния outbox явно названа в ТЗ одной из зон, где риск тихой поломки
//  синка выше всего (двойная отправка, потерянное удаление и т.п.), поэтому покрывается
//  юнит-тестами на изолированном in-memory SwiftData-контейнере, а не только вручную.
//

import XCTest
import SwiftData
@testable import MiniNote

@MainActor
final class OutboxMergeRulesTests: XCTestCase {
    private var context: ModelContext!

    override func setUpWithError() throws {
        let container = try ModelContainer(
            for: Note.self, Category.self, OutboxEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
    }

    private var repository: OutboxRepository { OutboxRepository(context: context) }

    private func entries() -> [OutboxEntry] {
        (try? context.fetch(FetchDescriptor<OutboxEntry>(sortBy: [SortDescriptor(\.sequence)]))) ?? []
    }

    func testCreateThenUpdateStaysCreate() {
        let note = Note()
        context.insert(note)

        repository.enqueue(entityType: .note, operation: .create, localEntityId: note.localId)
        repository.enqueue(entityType: .note, operation: .update, localEntityId: note.localId)

        let pending = entries()
        XCTAssertEqual(pending.count, 1, "CREATE+UPDATE must collapse into a single entry")
        XCTAssertEqual(pending.first?.operation, .create, "§7.1: CREATE+UPDATE → CREATE")
    }

    func testCreateThenDeletePhysicallyRemovesEntityAndEntry() {
        let note = Note()
        context.insert(note)

        repository.enqueue(entityType: .note, operation: .create, localEntityId: note.localId)
        let physicallyDeleted = repository.enqueue(entityType: .note, operation: .delete, localEntityId: note.localId)

        XCTAssertTrue(physicallyDeleted, "§7.1: CREATE+DELETE → physical local delete, server never saw it")
        XCTAssertTrue(entries().isEmpty, "No outbox entry should survive — nothing to send")
        let remainingNotes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        XCTAssertTrue(remainingNotes.isEmpty, "The note itself must be physically removed, not just soft-deleted")
    }

    func testUpdateThenUpdateCollapsesToOneEntry() {
        let note = Note(serverId: "server-1")
        context.insert(note)

        repository.enqueue(entityType: .note, operation: .update, localEntityId: note.localId)
        repository.enqueue(entityType: .note, operation: .update, localEntityId: note.localId)
        repository.enqueue(entityType: .note, operation: .update, localEntityId: note.localId)

        let pending = entries()
        XCTAssertEqual(pending.count, 1, "§7.1: UPDATE+UPDATE(+UPDATE…) → a single UPDATE, last write wins on send")
        XCTAssertEqual(pending.first?.operation, .update)
    }

    func testUpdateThenDeleteBecomesDelete() {
        let note = Note(serverId: "server-1")
        context.insert(note)

        repository.enqueue(entityType: .note, operation: .update, localEntityId: note.localId)
        let physicallyDeleted = repository.enqueue(entityType: .note, operation: .delete, localEntityId: note.localId)

        XCTAssertFalse(physicallyDeleted, "Entity was already on the server — must go through a real DELETE, not vanish locally")
        let pending = entries()
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.operation, .delete, "§7.1: UPDATE+DELETE → DELETE")
    }

    func testGlobalFIFOSequenceAcrossEntityTypes() {
        let note = Note()
        let category = Category()
        context.insert(note)
        context.insert(category)

        repository.enqueue(entityType: .category, operation: .create, localEntityId: category.localId)
        repository.enqueue(entityType: .note, operation: .create, localEntityId: note.localId)

        let pending = entries()
        XCTAssertEqual(pending.count, 2)
        XCTAssertLessThan(pending[0].sequence, pending[1].sequence, "Insertion order must be preserved for strict FIFO processing (§7.1)")
        XCTAssertEqual(pending[0].entityType, .category)
        XCTAssertEqual(pending[1].entityType, .note)
    }

    func testIndependentEntriesForDifferentEntitiesDoNotMerge() {
        let noteA = Note()
        let noteB = Note()
        context.insert(noteA)
        context.insert(noteB)

        repository.enqueue(entityType: .note, operation: .create, localEntityId: noteA.localId)
        repository.enqueue(entityType: .note, operation: .update, localEntityId: noteB.localId)

        XCTAssertEqual(entries().count, 2, "Merge rules apply per-entity, unrelated notes must not collapse into each other")
    }
}
