//
//  AccountDeletionTests.swift
//  MiniNoteTests
//
//  §6.16 / §10.1 — удаление аккаунта: успех, ошибка, один запрос при повторном нажатии.
//  Мок URLProtocol, реальный бэкенд не нужен.
//

import XCTest
@testable import MiniNote

private final class DeleteStubURLProtocol: URLProtocol {
    static var statusCode = 200
    static var body = "{}"
    static var delay: TimeInterval = 0
    static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        let respond = {
            let response = HTTPURLResponse(url: self.request.url!, statusCode: Self.statusCode, httpVersion: nil, headerFields: nil)!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Self.body.data(using: .utf8)!)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if Self.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.delay, execute: respond)
        } else {
            respond()
        }
    }

    override func stopLoading() {}
}

@MainActor
final class AccountDeletionTests: XCTestCase {
    override func setUp() async throws {
        URLProtocol.registerClass(DeleteStubURLProtocol.self)
        DeleteStubURLProtocol.requests = []
        DeleteStubURLProtocol.delay = 0
        DeleteStubURLProtocol.statusCode = 200
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(DeleteStubURLProtocol.self)
    }

    func testSuccessSendsDeleteWithBearerAndNoBody() async {
        KeychainStore.save("jwt-token", for: KeychainKey.accessToken)
        defer { KeychainStore.delete(for: KeychainKey.accessToken) }
        DeleteStubURLProtocol.body = #"{"status":200,"success":true,"error":{"code":0,"message":""},"data":"User and notes deleted"}"#

        let outcome = await ProfileRepository().deleteAccount()

        XCTAssertEqual(outcome, .success)
        let request = DeleteStubURLProtocol.requests.first
        XCTAssertEqual(request?.httpMethod, "DELETE")
        XCTAssertEqual(request?.url?.path, "/api/v1/users/profile")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Authorization"), "Bearer jwt-token")
        XCTAssertNil(request?.httpBody)
    }

    func testServerErrorIsReportedAndModelStaysUsable() async {
        DeleteStubURLProtocol.body = #"{"status":400,"success":false,"error":{"code":80,"message":"boom"},"data":null}"#
        let model = AccountDeletionModel()

        let deleted = await model.delete()

        XCTAssertFalse(deleted)
        XCTAssertEqual(model.errorMessage, "boom")
        XCTAssertFalse(model.isDeleting)

        // Повтор доступен: следующий вызов снова уходит на сервер.
        DeleteStubURLProtocol.body = #"{"success":true}"#
        let retried = await model.delete()
        XCTAssertTrue(retried)
        XCTAssertNil(model.errorMessage)
    }

    func testDoubleTapSendsSingleRequest() async {
        DeleteStubURLProtocol.body = #"{"success":true}"#
        DeleteStubURLProtocol.delay = 0.3
        let model = AccountDeletionModel()

        async let first = model.delete()
        try? await Task.sleep(nanoseconds: 50_000_000)
        let second = await model.delete()
        let firstResult = await first

        XCTAssertTrue(firstResult)
        XCTAssertFalse(second, "Повторный вызов в полёте игнорируется")
        XCTAssertEqual(DeleteStubURLProtocol.requests.count, 1)
    }
}
