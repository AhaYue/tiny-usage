import XCTest
@testable import TinyUsageCore

final class PanelLayoutTests: XCTestCase {
    func testOneAccountFillsARowAndSeveralSitSideBySide() {
        let families = ["Claude", "Codex", "Codex", "Antigravity", "Antigravity", "OpenCode Go", "openai"]
        XCTAssertEqual(PanelGrid.defaultSizes(families: families),
                       [.medium, .small, .small, .small, .small, .medium, .medium])
        XCTAssertEqual(PanelGrid.defaultSizes(families: [PanelCardID.openAI, PanelCardID.openAI, PanelCardID.gemini]),
                       [.small, .small, .medium])
        XCTAssertEqual(PanelCardID.openAI(OpenAIConfiguration.legacyID), PanelCardID.openAI)
        XCTAssertEqual(PanelCardID.openAI("openrouter"), "openai:openrouter")
    }

    func testSmallCardsPairUpAndAMediumCardTakesItsOwnRow() {
        XCTAssertEqual(PanelGrid.rows([.medium, .small, .small, .small, .small, .medium]), [[0], [1, 2], [3, 4], [5]])
        // A small card with a medium one after it keeps half a row; it doesn't jump ahead or stretch.
        XCTAssertEqual(PanelGrid.rows([.small, .medium, .small]), [[0], [1], [2]])
        XCTAssertEqual(PanelGrid.rows([.small, .small, .small]), [[0, 1], [2]])
        XCTAssertEqual(PanelGrid.rows([]), [])
    }

    func testARowIsAsTallAsItsTallestCard() {
        // 211 wide: two 100-point halves and the 11-point gap. Claude, two Codex, two Antigravity,
        // Command Code, as in the panel.
        let placed = PanelGrid.place([.medium, .small, .small, .small, .small, .medium],
                                     heights: [120, 170, 210, 310, 240, 150], width: 211, spacing: 11)
        XCTAssertEqual(placed.frames, [
            CGRect(x: 0, y: 0, width: 211, height: 120),
            // Both cards of a row take the taller one's height.
            CGRect(x: 0, y: 131, width: 100, height: 210),
            CGRect(x: 111, y: 131, width: 100, height: 210),
            CGRect(x: 0, y: 352, width: 100, height: 310),
            CGRect(x: 111, y: 352, width: 100, height: 310),
            CGRect(x: 0, y: 673, width: 211, height: 150)
        ])
        XCTAssertEqual(placed.height, 823)
        // No fixed height: two short cards stay short, even shorter than they are wide.
        let short = PanelGrid.place([.small, .small], heights: [60, 90], width: 211, spacing: 11)
        XCTAssertEqual(short.frames.map(\.height), [90, 90])
        XCTAssertEqual(short.height, 90)
        XCTAssertEqual(PanelGrid.place([], heights: [], width: 211, spacing: 11).height, 0)
    }

    func testTwoColumnsFollowTheSetting() {
        // Auto widens the panel only once a card is small; the pinned settings ignore the cards.
        XCTAssertTrue(PanelColumns.auto.wantsTwoColumns(anySmall: true))
        XCTAssertFalse(PanelColumns.auto.wantsTwoColumns(anySmall: false))
        XCTAssertFalse(PanelColumns.one.wantsTwoColumns(anySmall: true))
        XCTAssertTrue(PanelColumns.two.wantsTwoColumns(anySmall: false))
        // Saved as its raw value; an unknown one falls back to Auto at the call site.
        XCTAssertEqual(PanelColumns(rawValue: PanelColumns.two.rawValue), .two)
        XCTAssertNil(PanelColumns(rawValue: 9))
        // Between 1.5 and 1.8 times the one-column panel.
        XCTAssertGreaterThanOrEqual(PanelColumns.twoColumnWidth, PopoverMetrics.width * 1.5)
        XCTAssertLessThanOrEqual(PanelColumns.twoColumnWidth, PopoverMetrics.width * 1.8)
    }

    func testANarrowPanelNeverShowsTwoColumns() {
        // At one column's width every card is a plain full-width card, whatever the setting or the
        // sizes picked; two columns need at least 1.5 times that width.
        for columns in PanelColumns.allCases {
            XCTAssertFalse(columns.showsTwoColumns(anySmall: true, width: PopoverMetrics.width))
            XCTAssertFalse(columns.showsTwoColumns(anySmall: true, width: PopoverMetrics.width * 1.5 - 1))
            XCTAssertFalse(columns.showsTwoColumns(anySmall: true, width: 0))
        }
        XCTAssertTrue(PanelColumns.auto.showsTwoColumns(anySmall: true, width: PanelColumns.twoColumnWidth))
        XCTAssertTrue(PanelColumns.two.showsTwoColumns(anySmall: false, width: PopoverMetrics.width * 1.5))
        XCTAssertFalse(PanelColumns.one.showsTwoColumns(anySmall: true, width: PanelColumns.twoColumnWidth))
    }

    func testWithoutASavedOrderTheDefaultOrderStands() {
        XCTAssertEqual(PanelGrid.ordered(["claude", "codex", "codex-work"], saved: []), ["claude", "codex", "codex-work"])
    }

    func testTheSavedOrderWinsAndANewCardFollowsItsDefaultNeighbour() {
        let ids = ["claude", "codex", "codex-work", "agy-1", "agy-2"]
        // The user put Antigravity first and Claude last. A second Antigravity account added later
        // lands beside the first, and a card gone from the panel drops out of the order.
        XCTAssertEqual(PanelGrid.ordered(ids, saved: ["agy-1", "codex", "codex-work", "claude", "gone"]),
                       ["agy-1", "agy-2", "codex", "codex-work", "claude"])
        // A new card that comes first by default stays first.
        XCTAssertEqual(PanelGrid.ordered(["new", "codex", "claude"], saved: ["claude", "codex"]), ["new", "claude", "codex"])
        // A repeated id in a hand-edited default can't show a card twice.
        XCTAssertEqual(PanelGrid.ordered(["a", "b"], saved: ["b", "a", "b"]), ["b", "a"])
    }

    func testADroppedCardTakesTheTargetsPlace() {
        let ids = ["a", "b", "c", "d"]
        XCTAssertEqual(PanelGrid.moving("a", onto: "c", in: ids), ["b", "c", "a", "d"])
        XCTAssertEqual(PanelGrid.moving("d", onto: "b", in: ids), ["a", "d", "b", "c"])
        // Next to each other it's a swap, which is what "Move Earlier" and "Move Later" do.
        XCTAssertEqual(PanelGrid.moving("b", onto: "a", in: ids), ["b", "a", "c", "d"])
        XCTAssertEqual(PanelGrid.moving("b", onto: "b", in: ids), ids)
        XCTAssertEqual(PanelGrid.moving("x", onto: "b", in: ids), ids)
    }

    func testTheArrangementSurvivesDefaults() {
        let arrangement = PanelArrangement(order: [PanelCardID.service("Codex Work"), PanelCardID.openAI],
                                           sizes: [PanelCardID.service("Claude"): .small])
        XCTAssertEqual(PanelArrangement(rawValue: arrangement.rawValue), arrangement)
        // The same arrangement always writes the same text, so defaults don't churn between saves.
        var many = PanelArrangement()
        for name in ["Claude", "Codex", "Codex Work", "Antigravity 1", "Antigravity 2"] {
            many.sizes[PanelCardID.service(name)] = .small
        }
        XCTAssertEqual(Set((0..<5).map { _ in many.rawValue }).count, 1)
        XCTAssertNotEqual(many, PanelArrangement(sizes: [PanelCardID.service("Claude"): .small]))
        XCTAssertTrue(PanelArrangement().isDefault)
        XCTAssertFalse(arrangement.isDefault)
        XCTAssertNil(PanelArrangement(rawValue: "not json"))
    }
}
