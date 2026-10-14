//
//  PullIntegrityTests.swift
//  MiniNoteTests
//
//  §7.4 / §10.1 — pull не создаёт дублей по serverId: ни при параллельных вызовах, ни при
//  уже накопленных дублях (они схлопываются, ссылки переносятся).
//

import XCTest
import SwiftData
@testable import MiniNote

private final class ListStubURLProtocol: URLProtocol {
    static var json = #"{"success":true,"data":{"items":[]}}"#

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.json.data(using: .utf8)!)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class PullIntegrityTests: XCTestCase {
    private var context: ModelContext!

    override func setUp() async throws {
        let container = try ModelContainer(
            for: Note.self, Category.self, OutboxEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        URLProtocol.registerClass(ListStubURLProtocol.self)
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(ListStubURLProtocol.self)
    }

    private func notesJSON(_ ids: [String]) -> String {
        let items = ids.map { #"{"id":"\#($0)","category_id":"","title":"T\#($0)","note":"","status":"draft","created_at":"2026-10-01T10:00:00Z","updated_at":"2026-10-01T10:00:00Z","user_id":"u","favorite":false}"# }
        return #"{"success":true,"data":{"items":[\#(items.joined(separator: ","))]}}"#
    }

    func testParallelPullsDoNotCreateDuplicates() async throws {
        ListStubURLProtocol.json = notesJSON(["a", "b"])
        let repository = NotesRepository(context: context)

        async let first: Void = repository.pull()
        async let second: Void = repository.pull()
        _ = await (first, second)

        let notes = try context.fetch(FetchDescriptor<Note>())
        XCTAssertEqual(notes.count, 2)
        XCTAssertEqual(Set(notes.compactMap(\.serverId)), ["a", "b"])
    }

    func testExistingDuplicatesAreCollapsedAndPendingOneIsKept() async throws {
        let older = Note(serverId: "a", title: "old", createdAt: Date(timeIntervalSince1970: 100))
        let pending = Note(serverId: "a", title: "pending", createdAt: Date(timeIntervalSince1970: 200))
        context.insert(older)
        context.insert(pending)
        context.insert(OutboxEntry(sequence: 1, entityType: .note, operation: .update, localEntityId: pending.localId))
        try context.save()
        ListStubURLProtocol.json = notesJSON(["a"])

        await NotesRepository(context: context).pull()

        let notes = try context.fetch(FetchDescriptor<Note>())
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.localId, pending.localId, "Запись с неотправленной правкой переживает схлопывание")
    }

    func testDuplicateCategoryCollapseRepointsNotes() async throws {
        let keeper = MiniNote.Category(serverId: "c1", name: "Work")
        let duplicate = MiniNote.Category(serverId: "c1", name: "Work")
        context.insert(keeper)
        context.insert(duplicate)
        let (survivor, loser) = keeper.localId.uuidString < duplicate.localId.uuidString ? (keeper, duplicate) : (duplicate, keeper)
        let note = Note(title: "n", categoryLocalId: loser.localId)
        context.insert(note)
        try context.save()
        ListStubURLProtocol.json = #"{"success":true,"status":200,"data":{"items":[{"id":"c1","parent_id":"000000000000000000000000","name":"Work","sort":0,"user_id":"u"}]}}"#

        await CategoriesRepository(context: context).pull()

        let categories = try context.fetch(FetchDescriptor<MiniNote.Category>())
        XCTAssertEqual(categories.count, 1)
        XCTAssertEqual(categories.first?.localId, survivor.localId)
        XCTAssertEqual(note.categoryLocalId, survivor.localId)
    }

    func testDuplicateCollapserIgnoresNilServerIds() {
        let a = Note(title: "a"), b = Note(title: "b")
        let pairs = DuplicateCollapser.duplicates(
            in: [a, b], serverId: \.serverId, isPending: { _ in false },
            createdAt: \.createdAt, stableKey: { $0.localId.uuidString }
        )
        XCTAssertTrue(pairs.isEmpty, "Несинхронизированные записи (serverId = nil) допустимы многократно")
    }
}
