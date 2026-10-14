//
//  ServerAddressTests.swift
//  MiniNoteTests
//
//  §6.1 / §9 / §10.1 — проверка адреса сервера (http:// в Release отклоняется, в Debug
//  допустим; адрес без схемы получает https://) и правка активного сервера.
//

import XCTest
import SwiftData
@testable import MiniNote

final class ServerAddressTests: XCTestCase {
    private func normalize(_ input: String, cleartext: Bool) -> Result<String, ServerAddress.Failure> {
        ServerAddress.normalize(input, allowsCleartext: cleartext)
    }

    func testReleaseRejectsHTTP() {
        XCTAssertEqual(normalize("http://notes.example.com", cleartext: false), .failure(.httpNotAllowed))
        XCTAssertEqual(normalize("HTTP://notes.example.com", cleartext: false), .failure(.httpNotAllowed))
    }

    func testDebugAllowsHTTP() {
        XCTAssertEqual(normalize("http://localhost:9077", cleartext: true), .success("http://localhost:9077"))
    }

    func testSchemeLessAddressGetsHTTPS() {
        XCTAssertEqual(normalize("notes.example.com", cleartext: false), .success("https://notes.example.com"))
        XCTAssertEqual(normalize("  notes.example.com:8443  ", cleartext: false), .success("https://notes.example.com:8443"))
    }

    func testServiceSuffixAndTrailingSlashAreStripped() {
        XCTAssertEqual(normalize("https://notes.example.com/api/v1/", cleartext: false), .success("https://notes.example.com"))
        XCTAssertEqual(normalize("https://notes.example.com/api/v1", cleartext: false), .success("https://notes.example.com"))
        XCTAssertEqual(normalize("https://notes.example.com/", cleartext: false), .success("https://notes.example.com"))
        XCTAssertEqual(normalize("https://notes.example.com/mini/api/v1/", cleartext: false), .success("https://notes.example.com/mini"))
    }

    func testEmptyAndInvalid() {
        XCTAssertEqual(normalize("   ", cleartext: true), .failure(.empty))
        XCTAssertEqual(normalize("ftp://example.com", cleartext: true), .failure(.invalid))
        XCTAssertEqual(normalize("https://", cleartext: true), .failure(.invalid))
    }

    @MainActor
    func testUpdatingActiveServerAppliesAddressImmediately() async throws {
        let container = try ModelContainer(for: Server.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let repository = ServerRepository(context: context)
        let server = Server(name: "Custom", baseUrl: "https://old.example.com")
        context.insert(server)
        await repository.setActive(server)

        await repository.update(server, name: "Custom 2", baseUrl: "https://new.example.com")

        let holderURL = await ActiveServerHolder.shared.baseURL
        XCTAssertEqual(holderURL, "https://new.example.com")
        XCTAssertEqual(server.name, "Custom 2")
    }

    @MainActor
    func testDefaultServerIsNotEditable() async throws {
        let container = try ModelContainer(for: Server.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let defaultServer = Server(name: "MiniNote", baseUrl: "https://mini-note.app", isDefault: true)
        context.insert(defaultServer)

        await ServerRepository(context: context).update(defaultServer, name: "Hacked", baseUrl: "https://evil.example.com")

        XCTAssertEqual(defaultServer.baseUrl, "https://mini-note.app")
        XCTAssertEqual(defaultServer.name, "MiniNote")
    }
}
