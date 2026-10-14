//
//  RestoreTokenTests.swift
//  MiniNoteTests
//
//  §6.2 / §10.1 — ввод кода восстановления: токен из 32 hex-символов принимается целиком,
//  пробелы и переводы строк отбрасываются, регистр сохраняется, слишком короткий отклоняется.
//

import XCTest
@testable import MiniNote

final class RestoreTokenTests: XCTestCase {
    func testFullHexTokenIsAcceptedUnchanged() {
        let token = "fb6a1246aefe40d757dd84094bce2e98"
        XCTAssertEqual(RestoreToken.sanitize(token), token)
        XCTAssertEqual(RestoreToken.sanitize(token).count, 32)
    }

    func testWhitespaceAndNewlinesFromPasteAreDropped() {
        XCTAssertEqual(RestoreToken.sanitize("  fb6a1246 aefe40d7\n57dd8409\t4bce2e98 \r\n"), "fb6a1246aefe40d757dd84094bce2e98")
    }

    func testCaseIsPreserved() {
        XCTAssertEqual(RestoreToken.sanitize("AbCd1234"), "AbCd1234")
    }

    func testLengthIsCappedAt64() {
        let long = String(repeating: "a", count: 100)
        XCTAssertEqual(RestoreToken.sanitize(long).count, 64)
    }

    func testEmptyOrJunkIsRejected() {
        XCTAssertFalse(RestoreToken.isPlausible(""))
        XCTAssertFalse(RestoreToken.isPlausible(" \n\t "))
        XCTAssertFalse(RestoreToken.isPlausible("---"))
        XCTAssertTrue(RestoreToken.isPlausible("fb6a"))
    }
}
