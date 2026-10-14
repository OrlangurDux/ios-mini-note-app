//
//  ChecklistTests.swift
//  MiniNoteTests
//
//  §10.1 — чек-листы: переключение именно нужной строки (блок кода, одинаковые пункты,
//  вложенность, нумерация) и превью ☐/☑. Round-trip редактора проверяется JS-стороной
//  (Packages/SwiftMilkdown/scripts/test-roundtrip.sh).
//

import XCTest
import Markdown
@testable import MiniNote

final class ChecklistTests: XCTestCase {
    func testTogglesUncheckedToChecked() {
        XCTAssertEqual(Checklist.toggling(markdown: "- [ ] a", atLine: 1), "- [x] a")
    }

    func testTogglesCheckedToUnchecked() {
        XCTAssertEqual(Checklist.toggling(markdown: "- [x] a", atLine: 1), "- [ ] a")
        XCTAssertEqual(Checklist.toggling(markdown: "- [X] a", atLine: 1), "- [ ] a")
    }

    func testTogglesOnlyRequestedLineWhenItemsAreIdentical() {
        let markdown = "- [ ] same\n- [ ] same\n- [ ] same"
        XCTAssertEqual(Checklist.toggling(markdown: markdown, atLine: 2), "- [ ] same\n- [x] same\n- [ ] same")
    }

    func testDoesNotTouchExampleInsideCodeBlock() {
        let markdown = "```\n- [ ] example\n```\n\n- [ ] real"
        let line = realItemLine(in: markdown)
        XCTAssertEqual(line, 5)
        XCTAssertEqual(
            Checklist.toggling(markdown: markdown, atLine: line),
            "```\n- [ ] example\n```\n\n- [x] real"
        )
    }

    func testNestedAndOrderedAndQuotedItems() {
        XCTAssertEqual(Checklist.toggling(markdown: "- [ ] a\n  - [ ] b", atLine: 2), "- [ ] a\n  - [x] b")
        XCTAssertEqual(Checklist.toggling(markdown: "1. [ ] a", atLine: 1), "1. [x] a")
        XCTAssertEqual(Checklist.toggling(markdown: "1) [x] a", atLine: 1), "1) [ ] a")
        XCTAssertEqual(Checklist.toggling(markdown: "> - [ ] a", atLine: 1), "> - [x] a")
        XCTAssertEqual(Checklist.toggling(markdown: "* [ ] a\n+ [x] b", atLine: 2), "* [ ] a\n+ [ ] b")
    }

    func testPreservesCRLFLineEndings() {
        XCTAssertEqual(Checklist.toggling(markdown: "- [ ] a\r\n- [ ] b\r\n", atLine: 2), "- [ ] a\r\n- [x] b\r\n")
    }

    func testReturnsNilForNonChecklistLine() {
        XCTAssertNil(Checklist.toggling(markdown: "plain text\n- item", atLine: 1))
        XCTAssertNil(Checklist.toggling(markdown: "- item", atLine: 1))
        XCTAssertNil(Checklist.toggling(markdown: "- [ ] a", atLine: 5))
        XCTAssertNil(Checklist.toggling(markdown: "- [ ] a", atLine: 0))
    }

    /// Строка, которую вернёт вьювер для тапа: берётся из SourceRange пункта swift-markdown.
    func testSourceRangeLineMatchesToggledLine() {
        let markdown = "# Title\n\n- [ ] one\n- [x] two\n\n1. [ ] three\n"
        var lines: [Int] = []
        for item in Document(parsing: markdown).allListItems where item.checkbox != nil {
            lines.append(item.range!.lowerBound.line)
        }
        XCTAssertEqual(lines, [3, 4, 6])
        XCTAssertEqual(
            Checklist.toggling(markdown: markdown, atLine: 6),
            "# Title\n\n- [ ] one\n- [x] two\n\n1. [x] three\n"
        )
    }

    func testPreviewShowsBallotBoxes() {
        XCTAssertEqual(markdownPreviewText(from: "- [ ] buy milk\n- [x] call mom"), "☐ buy milk ☑ call mom")
    }

    func testPreviewHasNoRawBrackets() {
        XCTAssertFalse(markdownPreviewText(from: "- [ ] a\n- [x] b").contains("["))
    }

    func testNormalizesBrokenMarkersOutsideCodeBlocks() {
        let markdown = "* [] a\n- [] b\n1. [] c\n> - [] d\n\n```\n- [] keep\n```\n\n- [x] ok"
        XCTAssertEqual(
            Checklist.normalizingBrokenMarkers(markdown),
            "* [ ] a\n- [ ] b\n1. [ ] c\n> - [ ] d\n\n```\n- [] keep\n```\n\n- [x] ok"
        )
    }

    func testNormalizationLeavesRegularTextAlone() {
        let markdown = "see [] brackets\n- item []\n- [link](https://example.com)"
        XCTAssertEqual(Checklist.normalizingBrokenMarkers(markdown), markdown)
    }

    private func realItemLine(in markdown: String) -> Int {
        Document(parsing: markdown).allListItems.first { $0.checkbox != nil }!.range!.lowerBound.line
    }
}

private extension Markup {
    var allListItems: [ListItem] {
        var result: [ListItem] = []
        if let item = self as? ListItem { result.append(item) }
        for child in children { result += child.allListItems }
        return result
    }
}
