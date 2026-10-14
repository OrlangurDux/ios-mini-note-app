//
//  NoteFilterTests.swift
//  MiniNoteTests
//
//  §6.18 / §10.1 — кодирование сохранённого фильтра, повреждённые значения, тап по категории
//  и сброс при выходе.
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

    func testRoundTripForEveryKind() {
        let id = UUID()
        for filter in [NoteFilter.all, .starred, .status("draft"), .status("archive"), .category(id)] {
            XCTAssertEqual(NoteFilter(rawValue: filter.rawValue), filter)
        }
    }

    func testStoredFormat() {
        let id = UUID()
        XCTAssertEqual(NoteFilter.all.rawValue, "all")
        XCTAssertEqual(NoteFilter.starred.rawValue, "starred")
        XCTAssertEqual(NoteFilter.status("public").rawValue, "status:public")
        XCTAssertEqual(NoteFilter.category(id).rawValue, "category:\(id.uuidString)")
    }

    func testGarbageFallsBackToAll() {
        for value in ["", "bogus", "status:bogus", "category:not-a-uuid", "category:"] {
            XCTAssertEqual(NoteFilter(rawValue: value), .all, value)
        }
    }

    func testShowCategoryReplacesPreviousFilterAndPostsNotification() {
        UserDefaults.standard.set(NoteFilter.status("archive").rawValue, forKey: NoteFilterStore.key)
        let category = Category(name: "Work")
        let posted = expectation(forNotification: .miniNoteCategoryFilterOpened, object: nil)

        NoteFilterStore.show(category: category)

        wait(for: [posted], timeout: 1)
        let stored = UserDefaults.standard.string(forKey: NoteFilterStore.key) ?? ""
        XCTAssertEqual(NoteFilter(rawValue: stored), .category(category.localId))
    }

    func testResetClearsFilter() {
        UserDefaults.standard.set(NoteFilter.starred.rawValue, forKey: NoteFilterStore.key)
        NoteFilterStore.reset()
        XCTAssertNil(UserDefaults.standard.string(forKey: NoteFilterStore.key))
    }
}
