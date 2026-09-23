//
//  TokenGateTests.swift
//  MiniNoteTests
//
//  §7.2 — истёкший токен должен гейтить синк как no-op, не как ошибку. Проверяем чистую
//  функцию TokenGate.isValid(token:) напрямую, без похода в реальный Keychain.
//

import XCTest
@testable import MiniNote

final class TokenGateTests: XCTestCase {
    private func fakeJWT(exp: TimeInterval?) -> String {
        var payload: [String: Any] = [:]
        if let exp {
            payload["exp"] = exp
        }
        let payloadData = try! JSONSerialization.data(withJSONObject: payload)
        let payloadSegment = payloadData.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "header.\(payloadSegment).signature"
    }

    func testValidWhenExpiryIsInTheFuture() {
        let token = fakeJWT(exp: Date().addingTimeInterval(3600).timeIntervalSince1970)
        XCTAssertTrue(TokenGate.isValid(token: token))
    }

    func testInvalidWhenExpiryIsInThePast() {
        let token = fakeJWT(exp: Date().addingTimeInterval(-3600).timeIntervalSince1970)
        XCTAssertFalse(TokenGate.isValid(token: token))
    }

    func testInvalidWhenExpiryIsMissing() {
        let token = fakeJWT(exp: nil)
        XCTAssertFalse(TokenGate.isValid(token: token))
    }

    func testInvalidWhenTokenIsMalformed() {
        XCTAssertFalse(TokenGate.isValid(token: "not-a-jwt"))
    }

    func testInvalidWhenTokenIsEmpty() {
        XCTAssertFalse(TokenGate.isValid(token: ""))
    }
}
