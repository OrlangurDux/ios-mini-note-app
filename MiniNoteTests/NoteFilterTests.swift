//
//  NoteFilterTests.swift
//  MiniNoteTests
//
//  §6.18 v2.1 / §10.1 — кодирование комбинируемого фильтра, повреждённые значения, тап по
//  категории и сброс при выходе.
//

import XCTest
@testable import MiniNote

final class NoteFilterTests: XCTestCase {
    override func setUp() {
        NoteFilterStore.reset()
    }

    override func tearDown() {
        NoteFilterStore.reset()
    }

    private func makeFilter(status: String? = nil, category: UUID? = nil, starred: Bool = false) -> NoteFilter {
        var filter = NoteFilter()
        filter.status = status
        filter.category = category
        filter.starred = starred
        return filter
    }

    func testRoundTripForCombinations() {
        let id = UUID()
        let cases = [
            NoteFilter(),
            makeFilter(starred: true),
            makeFilter(status: "draft"),
            makeFilter(status: "archive"),
            makeFilter(category: id),
            makeFilter(status: "draft", category: id),
            makeFilter(status: "public", category: id, starred: true),
            makeFilter(category: id, starred: true),
            makeFilter(status: "archive", starred: true)
        ]
        for filter in cases {
            XCTAssertEqual(NoteFilter(rawValue: filter.rawValue), filter)
        }
    }

    func testStoredFormatFixedOrderPartsJoinedByPlus() {
        let id = UUID()
        XCTAssertEqual(NoteFilter().rawValue, "all")
        XCTAssertEqual(makeFilter(starred: true).rawValue, "starred")
        XCTAssertEqual(makeFilter(status: "public").rawValue, "status:public")
        XCTAssertEqual(makeFilter(category: id).rawValue, "category:\(id.uuidString)")
        // §6.18: фиксированный порядок частей — status, затем category, затем starred.
        XCTAssertEqual(
            makeFilter(status: "draft", category: id, starred: true).rawValue,
            "status:draft+category:\(id.uuidString)+starred"
        )
    }

    func testGarbageFallsBackToEmpty() {
        for value in ["", "bogus", "all", "category:not-a-uuid", "category:"] {
            XCTAssertTrue(NoteFilter(rawValue: value).isEmpty, value)
        }
    }

    func testUnknownPartsDroppedButKnownPartsSurvive() {
        let id = UUID()
        let parsed = NoteFilter(rawValue: "boguspart+status:draft+category:\(id.uuidString)")
        XCTAssertEqual(parsed.status, "draft")
        XCTAssertEqual(parsed.category, id)
        XCTAssertFalse(parsed.starred)
        // Невалидный статус не поднимается, но валидная категория выживает.
        let partial = NoteFilter(rawValue: "status:bogus+category:\(id.uuidString)")
        XCTAssertNil(partial.status)
        XCTAssertEqual(partial.category, id)
    }

    func testDimensionsAreIndependent() {
        var filter = NoteFilter()
        filter.status = "draft"
        filter.starred = true
        // Выбор статуса не сбрасывает звезду и наоборот.
        XCTAssertTrue(filter.starred)
        filter.status = nil
        XCTAssertTrue(filter.starred)
    }

    func testShowCategoryResetsOtherDimensionsAndPostsNotification() {
        UserDefaults.standard.set(makeFilter(status: "archive", starred: true).rawValue, forKey: NoteFilterStore.key)
        let category = Category(name: "Work")
        let posted = expectation(forNotification: .miniNoteCategoryFilterOpened, object: nil)

        NoteFilterStore.show(category: category)

        wait(for: [posted], timeout: 1)
        let stored = UserDefaults.standard.string(forKey: NoteFilterStore.key) ?? ""
        let parsed = NoteFilter(rawValue: stored)
        XCTAssertEqual(parsed.category, category.localId)
        XCTAssertNil(parsed.status)
        XCTAssertFalse(parsed.starred)
    }

    func testResetClearsFilter() {
        UserDefaults.standard.set(makeFilter(starred: true).rawValue, forKey: NoteFilterStore.key)
        NoteFilterStore.reset()
        XCTAssertNil(UserDefaults.standard.string(forKey: NoteFilterStore.key))
    }
}
