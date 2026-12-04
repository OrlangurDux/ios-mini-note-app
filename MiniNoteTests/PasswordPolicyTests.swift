//
//  PasswordPolicyTests.swift
//  MiniNoteTests
//
//  §6.23 — энтропийная парольная политика. Кейсы сверены с живым бэкендом веб-клиентом
//  (25/25 в StrengthMeter.jsx): порог 60 бит, штрафы за последовательности и повторы.
//

import XCTest
@testable import MiniNote

final class PasswordPolicyTests: XCTestCase {
    // Принимаются бэкендом (подтверждено живым API через веб-референс)
    func testAcceptedPasswordsPassPolicy() {
        for pw in ["MyStr0ng!Pass", "Aa11!!xxyy", "axb1cyd2ezf3", "TestPass1234!xyz", "Xk9#mQ2$vL8&nP4zR"] {
            XCTAssertTrue(PasswordPolicy.isPolicyOk(pw), "should pass: \(pw)")
        }
    }

    // Отклоняются бэкендом с code 9 (подтверждено живым API)
    func testRejectedPasswordsFailPolicy() {
        for pw in ["TestPass1234", "xQ9mZ2vKwN", "Abcdefg1!xxx", "abcdefghijklmno1P", "1", "password", "qwerty123"] {
            XCTAssertFalse(PasswordPolicy.isPolicyOk(pw), "should fail: \(pw)")
        }
    }

    func testAnythingUpToNineCharsFails() {
        // Подтверждено живым API: «всё ≤9» не проходит независимо от набора символов.
        XCTAssertFalse(PasswordPolicy.isPolicyOk("Aa1!x"))
        XCTAssertFalse(PasswordPolicy.isPolicyOk("Zz9#qQ2&v"))
    }

    func testSequencePenalty() {
        XCTAssertEqual(PasswordPolicy.longestSeqRun("abcdefg"), 7)
        XCTAssertEqual(PasswordPolicy.longestSeqRun("zyx"), 3) // по кодпоинтам, не по алфавиту: Z(90)->y(121) не ±1
        XCTAssertEqual(PasswordPolicy.longestSeqRun("axxbc"), 2)
        // «abcdefg» внутри длинного пароля — штраф seq*4 бит
        XCTAssertLessThan(PasswordPolicy.entropy("Abcdefg1!xxx"), PasswordPolicy.minEntropy)
    }

    func testRepeatPenalty() {
        XCTAssertEqual(PasswordPolicy.longestRepeatRun("xxx"), 3)
        XCTAssertEqual(PasswordPolicy.longestRepeatRun("Aa11!!xxyy"), 2)
        XCTAssertEqual(PasswordPolicy.longestRepeatRun("aaaa"), 4)
    }

    func testEmptyPassword() {
        XCTAssertEqual(PasswordPolicy.entropy(""), 0)
        XCTAssertEqual(PasswordPolicy.score(""), -1)
        XCTAssertFalse(PasswordPolicy.isPolicyOk(""))
    }

    func testScoreCapsWeakAtOne() {
        // Пароль слабее политики не может скориться выше 1 (честность измерителя).
        XCTAssertLessThanOrEqual(PasswordPolicy.score("TestPass1234"), 1)
        XCTAssertEqual(PasswordPolicy.score("weak"), 0)
    }

    func testStrongPasswordsScoreHigh() {
        XCTAssertGreaterThanOrEqual(PasswordPolicy.score("Xk9#mQ2$vL8&nP4zR"), 3)
    }
}
