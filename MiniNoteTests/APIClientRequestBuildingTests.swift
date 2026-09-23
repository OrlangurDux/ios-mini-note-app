//
//  APIClientRequestBuildingTests.swift
//  MiniNoteTests
//
//  §3/§7.2 — APIClient — аналог RoutingInterceptor+AuthInterceptor: строит URL из активного
//  сервера и добавляет Bearer только когда просят. Перехватываем реальный HTTP-запрос через
//  URLProtocol-заглушку (без сети) и проверяем то, что реально уходит на провод, а не только
//  побочный эффект (декодированный ответ).
//

import XCTest
@testable import MiniNote

private struct EmptyResponse: Codable {
    var success: Bool = false
}

/// Перехватывает каждый исходящий запрос вместо реальной сети — регистрируется глобально
/// через URLProtocol.registerClass, что работает и для URLSession.shared (APIClient его не
/// подменяет через DI, поэтому единственный способ перехватить запрос без сети).
private final class StubURLProtocol: URLProtocol {
    static var capturedRequest: URLRequest?
    static var responseData: Data = "{\"success\":true}".data(using: .utf8)!

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        StubURLProtocol.capturedRequest = request
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: StubURLProtocol.responseData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class APIClientRequestBuildingTests: XCTestCase {
    override func setUpWithError() throws {
        URLProtocol.registerClass(StubURLProtocol.self)
        StubURLProtocol.capturedRequest = nil
        StubURLProtocol.responseData = "{\"success\":true}".data(using: .utf8)!
    }

    override func tearDownWithError() throws {
        URLProtocol.unregisterClass(StubURLProtocol.self)
    }

    func testRequestIsBuiltAgainstActiveServerBaseURL() async throws {
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")

        _ = try? await APIClient.shared.send(path: "/api/v1/notes", method: "GET", requiresAuth: false, as: EmptyResponse.self)

        XCTAssertEqual(StubURLProtocol.capturedRequest?.url?.absoluteString, "http://stub.example.com/api/v1/notes")
        XCTAssertEqual(StubURLProtocol.capturedRequest?.httpMethod, "GET")
    }

    func testRequiresAuthAttachesBearerTokenFromKeychain() async throws {
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")
        KeychainStore.save("token-under-test", for: KeychainKey.accessToken)
        defer { KeychainStore.delete(for: KeychainKey.accessToken) }

        _ = try? await APIClient.shared.send(path: "/api/v1/notes", method: "GET", requiresAuth: true, as: EmptyResponse.self)

        XCTAssertEqual(StubURLProtocol.capturedRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer token-under-test")
    }

    func testRequestWithoutAuthHasNoAuthorizationHeader() async throws {
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")
        KeychainStore.save("should-not-be-sent", for: KeychainKey.accessToken)
        defer { KeychainStore.delete(for: KeychainKey.accessToken) }

        _ = try? await APIClient.shared.send(path: "/api/v1/users/otp", method: "POST", requiresAuth: false, as: EmptyResponse.self)

        XCTAssertNil(StubURLProtocol.capturedRequest?.value(forHTTPHeaderField: "Authorization"), "mfa-flow token travels as a form field, not Bearer (§5.10)")
    }

    func testFormBodyIsPercentEncodedFormURLEncoded() async throws {
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")

        _ = try? await APIClient.shared.send(
            path: "/api/v1/users/login",
            method: "POST",
            formBody: ["email": "user@example.com", "password": "p@ss word"],
            requiresAuth: false,
            as: EmptyResponse.self
        )

        XCTAssertEqual(StubURLProtocol.capturedRequest?.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        let bodyData = StubURLProtocol.capturedRequest?.httpBody ?? StubURLProtocol.capturedRequest?.httpBodyStream.map(Self.readAll)?.data(using: .utf8)
        let bodyString = bodyData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        // "@" is a valid query character per RFC 3986 and URLComponents leaves it unescaped —
        // the backend has always parsed unescaped "@" in email fields fine (confirmed against
        // the live server). The space in the password is what must actually be escaped.
        XCTAssertTrue(bodyString.contains("email=user@example.com"), "Got: \(bodyString)")
        XCTAssertTrue(bodyString.contains("password=p@ss%20word"), "Got: \(bodyString)")
    }

    private static func readAll(_ stream: InputStream) -> String {
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 1024
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read > 0 { data.append(buffer, count: read) } else { break }
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
