//
//  SyncEngineEndToEndTests.swift
//  MiniNoteTests
//
//  §7.1 «тестировать обязательно»: end-to-end поведение SyncEngine против stateful
//  fake-backend'а в URLProtocol — строгий FIFO, skip неблокирующий, failure стопорит
//  очередь, перемап local→server id после CREATE, конфликт-детект §7.3.
//

import XCTest
import SwiftData
@testable import MiniNote

/// Stateful fake бэкенда: заметки/категории в словарях, лог запросов для проверки
/// порядка и перемапа id. Static — URLProtocol инстанцируется системой.
private final class FakeBackendURLProtocol: URLProtocol {
    struct StoredNote {
        var id: String
        var title: String
        var note: String
        var status: String
        var categoryId: String
        var favorite: Bool = false
        var updatedAt: String
    }

    static var notes: [String: StoredNote] = [:]
    static var categories: [String: (id: String, name: String, parentId: String, sort: Int)] = [:]
    /// Лог вида "POST /api/v1/notes" — проверка FIFO и того, какие вызовы вообще были.
    static var requestLog: [String] = []
    static var nextNoteSeq = 0
    static var nextCategorySeq = 0
    /// Путь, который отвечает 500 — для сценария «failure стопорит очередь».
    static var failingPaths: Set<String> = []

    static func reset() {
        notes = [:]
        categories = [:]
        requestLog = []
        nextNoteSeq = 0
        nextCategorySeq = 0
        failingPaths = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        Self.requestLog.append("\(method) \(path)")

        if Self.failingPaths.contains("\(method) \(path)") {
            respond(status: 500, json: #"{"success":false,"error":{"code":1,"message":"fake failure"}}"#)
            return
        }

        let body = formBody()
        let components = path.split(separator: "/").map(String.init)

        if path == "/api/v1/notes", method == "POST" {
            Self.nextNoteSeq += 1
            let id = String(format: "srv-note-%024d", Self.nextNoteSeq)
            Self.notes[id] = StoredNote(
                id: id,
                title: body["title"] ?? "",
                note: body["note"] ?? "",
                status: body["status"] ?? "draft",
                categoryId: body["category_id"] ?? "",
                updatedAt: timestamp()
            )
            respond(status: 200, json: #"{"success":true,"status":200,"data":{"id":"\#(id)","message":"Note added"}}"#)
            return
        }

        if path == "/api/v1/categories", method == "POST" {
            Self.nextCategorySeq += 1
            let id = String(format: "srv-cat-%024d", Self.nextCategorySeq)
            Self.categories[id] = (id: id, name: body["name"] ?? "", parentId: body["parent_id"] ?? "", sort: Int(body["sort"] ?? "0") ?? 0)
            respond(status: 200, json: #"{"success":true,"status":200,"data":{"id":"\#(id)","message":"Category added"}}"#)
            return
        }

        // /api/v1/notes/{id} — GET/PUT/DELETE; /api/v1/notes/favorite/{id} — PUT toggle
        if components.count == 4, components[2] == "notes" {
            let id = components[3]
            switch method {
            case "GET":
                guard let note = Self.notes[id] else {
                    respond(status: 404, json: #"{"success":false,"error":{"code":75,"message":"not found"}}"#)
                    return
                }
                respond(status: 200, json: noteJSON(note))
                return
            case "PUT":
                guard var note = Self.notes[id] else {
                    respond(status: 404, json: #"{"success":false,"error":{"code":75,"message":"not found"}}"#)
                    return
                }
                note.title = body["title"] ?? note.title
                note.note = body["note"] ?? note.note
                note.status = body["status"] ?? note.status
                note.updatedAt = timestamp()
                Self.notes[id] = note
                respond(status: 200, json: #"{"success":true,"status":200}"#)
                return
            case "DELETE":
                Self.notes.removeValue(forKey: id)
                respond(status: 200, json: #"{"success":true,"status":200}"#)
                return
            default:
                break
            }
        }

        if components.count == 5, components[2] == "notes", components[3] == "favorite", method == "PUT" {
            let id = components[4]
            if var note = Self.notes[id] {
                note.favorite.toggle()
                Self.notes[id] = note
            }
            respond(status: 200, json: #"{"success":true,"status":200}"#)
            return
        }

        if path == "/api/v1/categories", method == "GET" {
            let items = Self.categories.values.map { cat in
                #"{"id":"\#(cat.id)","parent_id":"\#(cat.parentId)","name":"\#(cat.name)","sort":\#(cat.sort),"user_id":"u"}"#
            }.joined(separator: ",")
            respond(status: 200, json: #"{"success":true,"status":200,"data":{"items":[\#(items)]}}"#)
            return
        }

        if path == "/api/v1/notes", method == "GET" {
            let items = Self.notes.values.map { noteJSON($0, envelope: false) }.joined(separator: ",")
            respond(status: 200, json: #"{"success":true,"status":200,"data":{"items":[\#(items)]}}"#)
            return
        }

        if components.count == 4, components[2] == "categories" {
            let id = components[3]
            if method == "PUT" {
                if var cat = Self.categories[id] {
                    cat.name = body["name"] ?? cat.name
                    Self.categories[id] = cat
                }
                respond(status: 200, json: #"{"success":true,"status":200}"#)
                return
            }
            if method == "DELETE" {
                Self.categories.removeValue(forKey: id)
                respond(status: 200, json: #"{"success":true,"status":200}"#)
                return
            }
        }

        respond(status: 404, json: #"{"success":false,"error":{"code":404,"message":"unhandled fake path"}}"#)
    }

    override func stopLoading() {}

    // Millisecond-precision RFC3339 — как у живого Go-бэкенда.
    private func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: Date())
    }

    private func noteJSON(_ note: FakeBackendURLProtocol.StoredNote, envelope: Bool = true) -> String {
        let inner = #"{"id":"\#(note.id)","category_id":"\#(note.categoryId.isEmpty ? "000000000000000000000000" : note.categoryId)","user_id":"u","categories":{"id":"000000000000000000000000","name":""},"title":"\#(note.title)","note":"\#(note.note)","favorite":\#(note.favorite),"status":"\#(note.status)","created_at":"\#(note.updatedAt)","updated_at":"\#(note.updatedAt)"}"#
        return envelope ? #"{"success":true,"status":200,"data":\#(inner)}"# : inner
    }

    private func formBody() -> [String: String] {
        // Грабля URLProtocol: httpBody у POST-запросов часто nil — URLSession переносит тело
        // в поток. Читаем stream синхронно: тела форм маленькие и memory-backed, блокировки нет.
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            var buffer = Data()
            let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { chunk.deallocate() }
            while stream.hasBytesAvailable {
                let read = stream.read(chunk, maxLength: 4096)
                if read <= 0 { break }
                buffer.append(chunk, count: read)
            }
            stream.close()
            data = buffer
        }
        guard let data,
              let string = String(data: data, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        for pair in string.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 {
                result[String(kv[0])] = String(kv[1]).removingPercentEncoding?.replacingOccurrences(of: "+", with: " ") ?? String(kv[1])
            }
        }
        return result
    }

    private func respond(status: Int, json: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: json.data(using: .utf8)!)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class SyncEngineEndToEndTests: XCTestCase {
    private var context: ModelContext!

    override func setUp() async throws {
        let container = try ModelContainer(
            for: Note.self, Category.self, OutboxEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        FakeBackendURLProtocol.reset()
        URLProtocol.registerClass(FakeBackendURLProtocol.self)
        await ActiveServerHolder.shared.update(baseURL: "http://fake-backend.local")
        // TokenGate читает Keychain — кладём валидный JWT с exp в будущем; подпись не проверяется.
        let payload = #"{"exp":\#(Int(Date().timeIntervalSince1970) + 3600)}"#
        let base64 = Data(payload.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        KeychainStore.save("header.\(base64).sig", for: KeychainKey.accessToken)
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(FakeBackendURLProtocol.self)
        KeychainStore.delete(for: KeychainKey.accessToken)
    }

    private func makeNote(title: String, category: MiniNote.Category? = nil) -> Note {
        let note = Note(serverId: nil, title: title, note: "", status: "draft", categoryLocalId: category?.localId)
        context.insert(note)
        return note
    }

    private func enqueue(_ entityType: OutboxEntityType, _ operation: OutboxOperation, _ localId: UUID) {
        OutboxRepository(context: context).enqueue(entityType: entityType, operation: operation, localEntityId: localId)
    }

    private func pendingEntries() -> [OutboxEntry] {
        OutboxRepository(context: context).pending()
    }

    // §7.1: записи обрабатываются строго FIFO; после CREATE серверный id пишется на сущность
    // и следующая UPDATE (в последующих циклах) использует уже его — перемап local→server.
    // NB: CREATE+UPDATE в одной очереди схлопывается merge-правилом в один CREATE (§7.1) —
    // поэтому UPDATE проверяется отдельным циклом, как и происходит в реальной жизни.
    func testFIFOOrderAndIdRemapAfterCreate() async {
        let noteA = makeNote(title: "First")
        let noteB = makeNote(title: "Second")
        enqueue(.note, .create, noteA.localId)
        enqueue(.note, .create, noteB.localId)

        await SyncEngine.shared.runFullCycle(context: context, userData: nil)

        let posts = FakeBackendURLProtocol.requestLog.filter { $0 == "POST /api/v1/notes" }
        XCTAssertEqual(posts.count, 2, "Обе заметки созданы за один FIFO-цикл. Лог: \(FakeBackendURLProtocol.requestLog)")
        XCTAssertNotNil(noteA.serverId, "CREATE пишет serverId на локальную сущность")
        XCTAssertNotNil(noteB.serverId)
        XCTAssertTrue(pendingEntries().isEmpty, "Очередь пуста после успешного цикла. Лог: \(FakeBackendURLProtocol.requestLog)")
        XCTAssertNotNil(noteA.serverUpdatedAt, "После CREATE подтягивается baseline updated_at для конфликт-чека")

        // Второй цикл: правка использует серверный id, полученный из CREATE в первом.
        noteA.title = "First edited"
        try? context.save()
        enqueue(.note, .update, noteA.localId)
        await SyncEngine.shared.runFullCycle(context: context, userData: nil)

        let puts = FakeBackendURLProtocol.requestLog.filter { $0.hasPrefix("PUT /api/v1/notes/") && !$0.contains("favorite") }
        XCTAssertEqual(puts.count, 1, "Ровно один PUT во втором цикле. Лог: \(FakeBackendURLProtocol.requestLog)")
        if let serverId = noteA.serverId {
            XCTAssertTrue(puts.first?.contains(serverId) == true, "PUT использует серверный id — перемап local→server")
            XCTAssertEqual(FakeBackendURLProtocol.notes[serverId]?.title, "First edited")
        }
        XCTAssertTrue(pendingEntries().isEmpty)
    }

    // §7.1: запись про заметку с ещё не синхронизированной категорией пропускается,
    // не блокируя очередь — следующая запись обрабатывается.
    func testSkipDoesNotBlockQueue() async {
        let unsyncedCategory = MiniNote.Category(serverId: nil, name: "Unsynced", sort: 0)
        context.insert(unsyncedCategory)
        let blocked = makeNote(title: "Blocked", category: unsyncedCategory)
        let free = makeNote(title: "Free")
        enqueue(.note, .create, blocked.localId)
        enqueue(.note, .create, free.localId)

        await SyncEngine.shared.runFullCycle(context: context, userData: nil)

        XCTAssertNil(blocked.serverId, "Заметка с несинхронизированной категорией не отправлена")
        XCTAssertNotNil(free.serverId, "Следующая запись обработана — skip не блокирует очередь")
        XCTAssertEqual(pendingEntries().count, 1, "Пропущенная запись остаётся в очереди")
        XCTAssertEqual(pendingEntries().first?.localEntityId, blocked.localId)
    }

    // §7.1: любая ошибка (сеть/сервер) останавливает цикл — следующие записи не трогаем.
    func testFailureStopsQueue() async {
        let first = makeNote(title: "Failing")
        let second = makeNote(title: "Never reached")
        enqueue(.note, .create, first.localId)
        enqueue(.note, .create, second.localId)
        FakeBackendURLProtocol.failingPaths = ["POST /api/v1/notes"]

        await SyncEngine.shared.runFullCycle(context: context, userData: nil)

        XCTAssertEqual(pendingEntries().count, 2, "Обе записи остаются в очереди — FIFO не перепрыгивает")
        XCTAssertEqual(pendingEntries().first?.attemptCount, 1, "Счётчик попыток увеличен у упавшей")
        XCTAssertEqual(pendingEntries().last?.attemptCount, 0, "Вторая запись даже не пыталась")
        let posts = FakeBackendURLProtocol.requestLog.filter { $0 == "POST /api/v1/notes" }
        XCTAssertEqual(posts.count, 1, "POST был ровно один — цикл остановлен после первой ошибки")
    }

    // §7.3: перед PUT сверяем updated_at с baseline — при расхождении правка НЕ уходит,
    // на заметке появляется серверный снимок конфликта.
    func testConflictDetectedBeforePut() async {
        let note = makeNote(title: "Local title")
        enqueue(.note, .create, note.localId)
        await SyncEngine.shared.runFullCycle(context: context, userData: nil)
        guard let serverId = note.serverId else {
            XCTFail("CREATE должен был проставить serverId")
            return
        }

        // Внешняя правка прямо в fake-backend — updated_at уходит вперёд от baseline.
        if var serverNote = FakeBackendURLProtocol.notes[serverId] {
            serverNote.title = "Externally edited"
            serverNote.updatedAt = "2099-01-01T00:00:00.000Z"
            FakeBackendURLProtocol.notes[serverId] = serverNote
        }

        note.title = "Local edit"
        try? context.save()
        enqueue(.note, .update, note.localId)
        await SyncEngine.shared.runFullCycle(context: context, userData: nil)

        XCTAssertNotNil(note.conflictServerUpdatedAt, "Конфликт зафиксирован на заметке")
        XCTAssertEqual(note.conflictServerTitle, "Externally edited", "Снимок серверной версии сохранён")
        XCTAssertEqual(FakeBackendURLProtocol.notes[serverId]?.title, "Externally edited",
                       "Внешняя правка НЕ затёрта локальной — PUT не ушёл")
        let puts = FakeBackendURLProtocol.requestLog.filter { $0.hasPrefix("PUT /api/v1/notes/") && !$0.contains("favorite") }
        XCTAssertTrue(puts.isEmpty, "PUT заметки не отправлялся после детекта конфликта")
        XCTAssertTrue(pendingEntries().isEmpty, "Запись покидает очередь — конфликт не ретраится как ошибка")
    }

    // §7.1: после успешного CREATE категории заметка со skip в прошлом цикле уходит следующим.
    func testPreviouslySkippedNoteGoesOutAfterCategorySyncs() async {
        let category = MiniNote.Category(serverId: nil, name: "Cat", sort: 0)
        context.insert(category)
        let note = makeNote(title: "Waiting note", category: category)
        enqueue(.category, .create, category.localId)
        enqueue(.note, .create, note.localId)

        await SyncEngine.shared.runFullCycle(context: context, userData: nil)

        XCTAssertNotNil(category.serverId, "Категория синхронизирована первой. Лог: \(FakeBackendURLProtocol.requestLog) errors: \(pendingEntries().map { $0.lastError ?? "none" })")
        XCTAssertNotNil(note.serverId, "Заметка ушла в том же цикле после категории")
        if let noteServerId = note.serverId, let catServerId = category.serverId {
            XCTAssertEqual(FakeBackendURLProtocol.notes[noteServerId]?.categoryId, catServerId,
                           "Заметка ссылается на серверный id категории — перемап внешнего ключа")
        }
    }
}
