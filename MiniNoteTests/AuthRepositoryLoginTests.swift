//
//  AuthRepositoryLoginTests.swift
//  MiniNoteTests
//
//  §6.13/§5.10 — логин обязан различать три исхода (успех / нужен второй фактор / ошибка),
//  а не просто bool — ветвление на token_type == "mfa" легко сломать невнимательной правкой,
//  поэтому оно закреплено тестом на стабе сети, без реального бэкенда.
//

import XCTest
@testable import MiniNote

private final class LoginStubURLProtocol: URLProtocol {
    static var responseJSON: String = "{\"success\":true}"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: LoginStubURLProtocol.responseJSON.data(using: .utf8)!)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class AuthRepositoryLoginTests: XCTestCase {
    override func setUpWithError() throws {
        URLProtocol.registerClass(LoginStubURLProtocol.self)
        KeychainStore.delete(for: KeychainKey.accessToken)
    }

    override func tearDownWithError() throws {
        URLProtocol.unregisterClass(LoginStubURLProtocol.self)
        KeychainStore.delete(for: KeychainKey.accessToken)
    }

    func testPlainBearerLoginSavesTokenAndReturnsSuccess() async {
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")
        LoginStubURLProtocol.responseJSON = """
        {"success":true,"access_token":"real-jwt","token_type":"Bearer"}
        """

        let outcome = await AuthRepository().login(email: "user@example.com", password: "pw")

        guard case .success = outcome else {
            return XCTFail("Expected .success, got \(outcome)")
        }
        XCTAssertEqual(KeychainStore.read(for: KeychainKey.accessToken), "real-jwt", "§9: successful login must persist the token")
    }

    func testMFATokenTypeReturnsMfaRequiredAndDoesNotPersistToKeychain() async {
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")
        LoginStubURLProtocol.responseJSON = """
        {"success":true,"access_token":"mfa-opaque-token","token_type":"mfa","expires_in":120}
        """

        let outcome = await AuthRepository().login(email: "user@example.com", password: "pw")

        guard case .mfaRequired(let mfaToken, let expiresIn) = outcome else {
            return XCTFail("Expected .mfaRequired, got \(outcome)")
        }
        XCTAssertEqual(mfaToken, "mfa-opaque-token")
        XCTAssertEqual(expiresIn, 120, "§5.10: expires_in for token_type=mfa is a real duration in seconds, not an absolute timestamp")
        XCTAssertNil(KeychainStore.read(for: KeychainKey.accessToken), "mfa-token must stay in memory only, never reach Keychain (§6.13)")
    }

    func testServerRejectionReturnsFailureWithMessage() async {
        await ActiveServerHolder.shared.update(baseURL: "http://stub.example.com")
        LoginStubURLProtocol.responseJSON = """
        {"success":false,"error":{"code":1,"message":"Invalid credentials"}}
        """

        let outcome = await AuthRepository().login(email: "user@example.com", password: "wrong")

        guard case .failure(let message) = outcome else {
            return XCTFail("Expected .failure, got \(outcome)")
        }
        XCTAssertEqual(message, "Invalid credentials")
        XCTAssertNil(KeychainStore.read(for: KeychainKey.accessToken))
    }
}
