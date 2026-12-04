//
//  FavoriteReconcilerTests.swift
//  MiniNoteTests
//
//  §6.8/§5.7 — сверка избранного: неидемпотентный серверный toggle требует модели
//  «сверка желаемого с baseline», а не очереди команд. Проверяем на in-memory SwiftData
//  со считающим URLProtocol-стабом: ровно один toggle за цикл при расхождении, ноль
//  вызовов при совпадении, подтягивание baseline после успеха.
//

import XCTest
import SwiftData
@testable import MiniNote

private final class FavoriteStubURLProtocol: URLProtocol {
    static var toggleCallCount = 0
    static var shouldSucceed = true

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if request.url?.path.contains("/notes/favorite/") == true {
            FavoriteStubURLProtocol.toggleCallCount += 1
        }
        let status = FavoriteStubURLProtocol.shouldSucceed ? 200 : 500
        let body = FavoriteStubURLProtocol.shouldSucceed ? "{\"success\":true}" : "{\"success\":false}"
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body.data(using: .utf8)!)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class FavoriteReconcilerTests: XCTestCase {
    private var context: ModelContext!

    override func setUpWithError() throws {
        URLProtocol.registerClass(FavoriteStubURLProtocol.self)
        FavoriteStubURLProtocol.toggleCallCount = 0
        FavoriteStubURLProtocol.shouldSucceed = true
        let container = try ModelContainer(
            for: Note.self, Category.self, OutboxEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
    }

    override func tearDownWithError() throws {
        URLProtocol.unregisterClass(FavoriteStubURLProtocol.self)
    }

    private func makeNote(serverId: String?, isStarred: Bool, serverFavorite: Bool) -> Note {
        let note = Note(serverId: serverId)
        note.isStarred = isStarred
        note.serverFavorite = serverFavorite
        context.insert(note)
        try? context.save()
        return note
    }

    func testNoDivergenceMeansZeroNetworkCalls() async {
        _ = makeNote(serverId: "srv-1", isStarred: true, serverFavorite: true)
        _ = makeNote(serverId: "srv-2", isStarred: false, serverFavorite: false)

        await FavoriteReconciler(context: context).reconcile()

        XCTAssertEqual(FavoriteStubURLProtocol.toggleCallCount, 0, "§6.8: совпадение с baseline — ни одного вызова")
    }

    func testDivergenceSendsExactlyOneToggleAndCatchesUpBaseline() async {
        let note = makeNote(serverId: "srv-1", isStarred: true, serverFavorite: false)

        await FavoriteReconciler(context: context).reconcile()

        XCTAssertEqual(FavoriteStubURLProtocol.toggleCallCount, 1, "§6.8: ровно один toggle за цикл, не очередь команд")
        XCTAssertTrue(note.serverFavorite, "baseline подтягивается после успешного toggle")
    }

    func testSecondCycleAfterCatchupIsSilent() async {
        _ = makeNote(serverId: "srv-1", isStarred: true, serverFavorite: false)

        await FavoriteReconciler(context: context).reconcile()
        await FavoriteReconciler(context: context).reconcile()

        XCTAssertEqual(FavoriteStubURLProtocol.toggleCallCount, 1, "повторный цикл без новых действий пользователя не шлёт лишнего")
    }

    func testNoteWithoutServerIdIsSkipped() async {
        _ = makeNote(serverId: nil, isStarred: true, serverFavorite: false)

        await FavoriteReconciler(context: context).reconcile()

        XCTAssertEqual(FavoriteStubURLProtocol.toggleCallCount, 0, "ещё не созданная на сервере заметка не переключается")
    }

    func testFailedToggleKeepsBaselineForNextCycle() async {
        FavoriteStubURLProtocol.shouldSucceed = false
        let note = makeNote(serverId: "srv-1", isStarred: true, serverFavorite: false)

        await FavoriteReconciler(context: context).reconcile()

        XCTAssertFalse(note.serverFavorite, "неуспешный toggle не трогает baseline — расхождение повторится на next cycle")
    }
}
