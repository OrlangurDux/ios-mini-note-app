//
//  CategoryTreeTests.swift
//  MiniNoteTests
//
//  §6.6: защита от циклов в иерархии категорий — пикер родителя исключает саму категорию
//  и всех её потомков; обход дерева не зацикливается даже на битых данных.
//

import XCTest
import SwiftData
@testable import MiniNote

@MainActor
final class CategoryTreeTests: XCTestCase {
    private var context: ModelContext!

    override func setUp() async throws {
        let container = try ModelContainer(
            for: Note.self, Category.self, OutboxEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
    }

    private func makeCategory(sort: Int, parent: MiniNote.Category? = nil) -> MiniNote.Category {
        let category = MiniNote.Category(serverId: nil, name: "C\(sort)", sort: sort)
        category.parentLocalId = parent?.localId
        context.insert(category)
        return category
    }

    // Пикер родителя для категории исключает её саму и всех потомков (иначе цикл).
    func testValidParentOptionsExcludesSelfAndDescendants() {
        let root = makeCategory(sort: 0)
        let child = makeCategory(sort: 1, parent: root)
        let grandchild = makeCategory(sort: 2, parent: child)
        let unrelated = makeCategory(sort: 3)

        let all = [root, child, grandchild, unrelated]
        let options = CategoryTree.validParentOptions(excluding: root.localId, in: all)
        let ids = options.map { $0.category.localId }

        XCTAssertFalse(ids.contains(root.localId), "Сама категория недопустима как родитель")
        XCTAssertFalse(ids.contains(child.localId), "Потомок недопустим как родитель — цикл")
        XCTAssertFalse(ids.contains(grandchild.localId), "Внук тоже исключается транзитивно")
        XCTAssertTrue(ids.contains(unrelated.localId), "Несвязанная категория остаётся допустимой")
    }

    // Транзитивность: для середины цепочки исключается её поддерево, но не предки.
    func testValidParentOptionsForMiddleNodeKeepsAncestors() {
        let root = makeCategory(sort: 0)
        let child = makeCategory(sort: 1, parent: root)
        let grandchild = makeCategory(sort: 2, parent: child)

        let options = CategoryTree.validParentOptions(excluding: child.localId, in: [root, child, grandchild])
        let ids = options.map { $0.category.localId }

        XCTAssertTrue(ids.contains(root.localId), "Предок допустим как родитель")
        XCTAssertFalse(ids.contains(child.localId))
        XCTAssertFalse(ids.contains(grandchild.localId))
    }

    // Обход дерева не зацикливается на битых данных (цикл A↔B, достижимый от корня).
    func testFlattenedTerminatesOnCyclicData() {
        let root = makeCategory(sort: 0)
        let a = makeCategory(sort: 1, parent: root)
        let b = makeCategory(sort: 2, parent: a)
        a.parentLocalId = b.localId // цикл A→B→A поверх нормальной связи root→A

        // Не должно виснуть/падать; каждая категория в выдаче максимум один раз.
        let flat = CategoryTree.flattened([root, a, b])
        let ids = flat.map { $0.category.localId }
        XCTAssertEqual(Set(ids).count, ids.count, "Категория не должна повторяться в обходе")
    }

    // idsIncludingDescendants терминирует и на циклических данных.
    func testIdsIncludingDescendantsTerminatesOnCycle() {
        let a = makeCategory(sort: 0)
        let b = makeCategory(sort: 1, parent: a)
        a.parentLocalId = b.localId

        let ids = CategoryTree.idsIncludingDescendants(of: a.localId, in: [a, b])
        XCTAssertTrue(ids.contains(a.localId))
        XCTAssertTrue(ids.contains(b.localId))
        XCTAssertEqual(ids.count, 2)
    }
}
