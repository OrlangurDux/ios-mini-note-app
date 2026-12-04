//
//  NoteLinksTests.swift
//  MiniNoteTests
//
//  §6.19 / §10.1 — разбор ссылок, индекс, упоминания, подсказка при вводе, снятие
//  экранирования и производительность на 5000 заметок.
//

import XCTest
import SwiftMilkdown
@testable import MiniNote

final class NoteLinksTests: XCTestCase {
    private func titles(_ text: String) -> [String] { NoteLinks.links(in: text).map(\.title) }
    private func snap(_ title: String, _ text: String = "") -> NoteLinks.Snapshot {
        NoteLinks.Snapshot(id: UUID(), title: title, text: text)
    }

    // MARK: Разбор

    func testPlainAndAliasLinks() {
        let links = NoteLinks.links(in: "See [[Note B]] and [[Note C|the third]].")
        XCTAssertEqual(links.map(\.title), ["Note B", "Note C"])
        XCTAssertNil(links[0].alias)
        XCTAssertEqual(links[1].alias, "the third")
        XCTAssertEqual(links[1].displayText, "the third")
    }

    func testSeveralLinksAndSurroundingSpaces() {
        XCTAssertEqual(titles("[[A]] [[ B ]] [[C]]"), ["A", "B", "C"])
    }

    func testIncompleteAndEmptyBracketsAreNotLinks() {
        for text in ["[[", "[[]]", "[[A", "A]]", "[[A]", "[ [A]]", "[[   ]]", "[[A\nB]]", "[[A[B]]"] {
            XCTAssertTrue(titles(text).isEmpty, text)
        }
    }

    func testInlineCodeIsIgnored() {
        XCTAssertEqual(titles("`[[Hidden]]` and [[Real]]"), ["Real"])
        XCTAssertEqual(titles("``[[Hidden]]`` [[Real]]"), ["Real"])
    }

    func testUnclosedBacktickIsPlainText() {
        XCTAssertEqual(titles("`unclosed [[A]]"), ["A"])
    }

    func testFencedBlocksAreIgnored() {
        XCTAssertEqual(titles("[[Out]]\n```\n[[In]]\n```\n[[After]]"), ["Out", "After"])
        XCTAssertEqual(titles("~~~\n[[In]]\n~~~\n[[After]]"), ["After"])
    }

    func testUnclosedFenceCoversRestOfText() {
        XCTAssertEqual(titles("[[Out]]\n```\n[[In]]\n[[Also in]]"), ["Out"])
    }

    func testCaseAndWhitespaceInsensitiveMatchingFirstDuplicateWins() {
        let first = snap("Note B"), second = snap(" note b ")
        let index = NoteLinks.Index(notes: [first, second])
        XCTAssertEqual(index.id(forTitle: "NOTE b"), first.id)
        XCTAssertNil(index.id(forTitle: "missing"))
    }

    // MARK: Упоминания

    func testMentionsExcludeSelfAndDuplicates() {
        let target = snap("B", "text [[B]]") // ссылка на себя не считается
        let a = snap("A", "[[B]] and again [[b]] and [[ B|alias ]]")
        let c = snap("C", "no links here")
        let all = [a, target, c]
        let index = NoteLinks.Index(notes: all)

        let mentions = NoteLinks.mentions(of: target.id, in: all, index: index)

        XCTAssertEqual(mentions.map(\.id), [a.id])
    }

    func testLinksInCodeDoNotCountAsMentions() {
        let target = snap("B")
        let a = snap("A", "`[[B]]`\n```\n[[B]]\n```")
        let all = [a, target]
        XCTAssertTrue(NoteLinks.mentions(of: target.id, in: all, index: .init(notes: all)).isEmpty)
    }

    func testDuplicateTitlesMentionOnlyTheFirstNote() {
        let first = snap("B"), second = snap("B")
        let a = snap("A", "[[B]]")
        let all = [a, first, second]
        let index = NoteLinks.Index(notes: all)
        XCTAssertEqual(NoteLinks.mentions(of: first.id, in: all, index: index).map(\.id), [a.id])
        XCTAssertTrue(NoteLinks.mentions(of: second.id, in: all, index: index).isEmpty)
    }

    func testMentionsUpdateAfterLinkRemovedAndNoteDeleted() {
        let target = snap("B")
        var a = snap("A", "[[B]]")
        var all = [a, target]
        XCTAssertEqual(NoteLinks.mentions(of: target.id, in: all, index: .init(notes: all)).count, 1)

        a = NoteLinks.Snapshot(id: a.id, title: "A", text: "no link now")
        all = [a, target]
        XCTAssertTrue(NoteLinks.mentions(of: target.id, in: all, index: .init(notes: all)).isEmpty)

        all = [target] // заметка удалена
        XCTAssertTrue(NoteLinks.mentions(of: target.id, in: all, index: .init(notes: all)).isEmpty)
    }

    func testSnippetShowsVisibleTextWithoutMarkup() {
        let text = "**Bold** see [[Target|the target]] and [[Other]]"
        let snippet = NoteLinks.snippet(of: text)
        XCTAssertEqual(snippet, "Bold see the target and Other")
        XCTAssertFalse(snippet.contains("[["))
    }

    func testFiveThousandNotesFitInBudget() async {
        var notes: [NoteLinks.Snapshot] = []
        for number in 0..<5000 {
            let link = number % 3 == 0 ? " see [[Note \(number / 2)]]" : ""
            notes.append(snap("Note \(number)", "# Heading \(number)\nbody text \(number)\(link)"))
        }
        let target = notes[10].id
        let start = Date()
        let result = await NoteLinkIndexer.shared.compute(target: target, notes: notes)
        let first = Date().timeIntervalSince(start)
        let again = Date()
        _ = await NoteLinkIndexer.shared.compute(target: target, notes: notes)
        let second = Date().timeIntervalSince(again)

        XCTAssertFalse(result.mentions.isEmpty)
        XCTAssertLessThan(second, 0.5, "Повторный подсчёт (кэш разбора) должен укладываться в 0,5 с; первый: \(first)")
    }

    // MARK: Подсказка при вводе

    func testOpenQueryDetection() {
        XCTAssertEqual(NoteLinks.openQuery(before: "text [[No", after: "")?.query, "No")
        XCTAssertEqual(NoteLinks.openQuery(before: "text [[No", after: "")?.removeBefore, 4)
        XCTAssertEqual(NoteLinks.openQuery(before: "[[", after: "")?.query, "")
    }

    func testOpenQueryClosesOnClosersAndLongQueries() {
        XCTAssertNil(NoteLinks.openQuery(before: "[[Note]]", after: ""))
        XCTAssertNil(NoteLinks.openQuery(before: "[[Note|alias", after: ""))
        XCTAssertNil(NoteLinks.openQuery(before: "[[Note\nmore", after: ""))
        XCTAssertNil(NoteLinks.openQuery(before: "no brackets", after: ""))
        XCTAssertNil(NoteLinks.openQuery(before: "[[" + String(repeating: "a", count: 101), after: ""))
        XCTAssertNotNil(NoteLinks.openQuery(before: "[[" + String(repeating: "a", count: 100), after: ""))
    }

    func testOpenQueryReplacesExistingClosingBrackets() {
        XCTAssertEqual(NoteLinks.openQuery(before: "[[No", after: "]]")?.removeAfter, 2)
        XCTAssertEqual(NoteLinks.openQuery(before: "[[No", after: "x]")?.removeAfter, 0)
    }

    func testSuggestionsOrderDedupeLimitAndExclusion() {
        let current = snap("Alpha current")
        let notes = [
            snap("Beta alpha"), snap("Alpha one"), snap("alpha one"), snap("Alphabet"),
            current, snap("Gamma"), snap("Alpha two"), snap("Alpha three"), snap("Alpha four"), snap("Alpha five"),
        ]
        let result = NoteLinks.suggestions(query: "alpha", notes: notes, excluding: current.id)

        XCTAssertEqual(result.count, 6)
        XCTAssertEqual(result.first, "Alpha one", "Сначала начинающиеся с запроса, в порядке списка")
        XCTAssertEqual(result.filter { $0.lowercased() == "alpha one" }.count, 1, "Повторов нет")
        XCTAssertFalse(result.contains("Alpha current"), "Текущая заметка исключена")
        XCTAssertFalse(result.contains("Gamma"))
    }

    func testContainingMatchesFollowPrefixMatches() {
        let notes = [snap("Beta alpha"), snap("Alpha one")]
        XCTAssertEqual(NoteLinks.suggestions(query: "alpha", notes: notes, excluding: nil), ["Alpha one", "Beta alpha"])
    }

    // MARK: Позиционирование popover

    func testWikiLinkPopoverPrefersBelowCaretAndFollowsItHorizontally() {
        var caret = MilkdownCaretRect()
        caret.x = 40
        caret.y = 100
        caret.height = 20

        let placement = WikiLinkPopoverLayout.placement(
            caret: caret,
            editorSize: CGSize(width: 390, height: 600),
            rowCount: 2
        )

        let left = placement.centerX - placement.width / 2
        let top = placement.centerY - placement.height / 2
        XCTAssertEqual(left, 40)
        XCTAssertEqual(top, 126, "top = caret bottom (120) + gap (6)")
    }

    func testWikiLinkPopoverFlipsAboveNearBottomAndClampsRightEdge() {
        var caret = MilkdownCaretRect()
        caret.x = 350
        caret.y = 500
        caret.height = 20

        let placement = WikiLinkPopoverLayout.placement(
            caret: caret,
            editorSize: CGSize(width: 390, height: 560),
            rowCount: 6
        )
        let right = placement.centerX + placement.width / 2
        let bottom = placement.centerY + placement.height / 2

        XCTAssertEqual(right, 382, "правый край не дальше editor width - margin")
        XCTAssertLessThan(bottom, 500, "у нижнего края редактора popover открывается над курсором")
    }

    // MARK: Экранирование

    func testUnescapeRestoresPairsOutsideCode() {
        XCTAssertEqual(NoteLinks.unescapeBrackets("See \\[\\[Note B]] now"), "See [[Note B]] now")
        XCTAssertEqual(NoteLinks.unescapeBrackets("\\[\\[A\\]\\]"), "[[A]]")
    }

    func testUnescapeKeepsSingleEscapesAndCode() {
        XCTAssertEqual(NoteLinks.unescapeBrackets("single \\[bracket] ok"), "single \\[bracket] ok")
        XCTAssertEqual(NoteLinks.unescapeBrackets("`\\[\\[code]]` and \\[\\[real]]"), "`\\[\\[code]]` and [[real]]")
        XCTAssertEqual(NoteLinks.unescapeBrackets("```\n\\[\\[x]]\n```\n\\[\\[y]]"), "```\n\\[\\[x]]\n```\n[[y]]")
    }

    func testInternalURLRoundTrip() {
        let id = UUID()
        XCTAssertEqual(NoteLinks.noteId(from: NoteLinks.url(for: id)), id)
        XCTAssertNil(NoteLinks.noteId(from: URL(string: "https://example.com/note/1")!))
    }
}
