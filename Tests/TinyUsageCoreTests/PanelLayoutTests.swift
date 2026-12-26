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

    func testAThirdAccountTurnsAProviderIntoACarouselUnlessToldOtherwise() {
        var arrangement = PanelArrangement()
        XCTAssertEqual((1...4).map { arrangement.layout(family: "Codex", cards: $0) }, [.tiled, .tiled, .carousel, .carousel])
        arrangement.layouts = ["Codex": .tiled, "Antigravity": .carousel]
        XCTAssertEqual(arrangement.layout(family: "Codex", cards: 3), .tiled)
        XCTAssertEqual(arrangement.layout(family: "Antigravity", cards: 2), .carousel)
        XCTAssertEqual(arrangement.layout(family: "Antigravity", cards: 1), .tiled, "one card has no pages to turn")
        // One provider's choice leaves the others alone.
        XCTAssertEqual(arrangement.layout(family: PanelCardID.openAI, cards: 3), .carousel)
    }

    func testACarouselsCardsShareASizeWhateverWasPickedForEach() {
        var arrangement = PanelArrangement(sizes: [PanelCardID.service("Codex Work"): .medium])
        // Two a page, so the third account comes on the next one; two accounts take turns.
        XCTAssertEqual(arrangement.carouselSize(family: "Codex", cards: 3), .small)
        XCTAssertEqual(arrangement.carouselSize(family: "Codex", cards: 2), .medium)
        arrangement.sizes[PanelCardID.carousel("Codex")] = .medium
        XCTAssertEqual(arrangement.carouselSize(family: "Codex", cards: 3), .medium)
        XCTAssertEqual(arrangement.carouselSize(family: PanelCardID.openAI, cards: 3), .small)
    }

    func testACarouselMovesAsOne() {
        let codex: (String) -> String? = { $0.hasPrefix("codex") ? "Codex" : nil }
        // Cards scattered by an earlier arrangement are gathered at the first one's place.
        let units = PanelGrid.units(["claude", "codex-1", "agy", "codex-2", "codex-3"], group: codex)
        XCTAssertEqual(units, [["claude"], ["codex-1", "codex-2", "codex-3"], ["agy"]])
        XCTAssertEqual(PanelGrid.units(["a", "b"]) { _ in nil }, [["a"], ["b"]])

        XCTAssertEqual(PanelGrid.moving("codex-3", onto: "codex-1", in: units), ["claude", "codex-3", "codex-1", "codex-2", "agy"])
        // "Move Earlier" on the card after the carousel and "Move Later" on the carousel's last card
        // name the neighbour in the list; both have to get past the whole carousel.
        XCTAssertEqual(PanelGrid.moving("agy", onto: "codex-3", in: units), ["claude", "agy", "codex-1", "codex-2", "codex-3"])
        XCTAssertEqual(PanelGrid.moving("codex-3", onto: "agy", in: units), ["claude", "agy", "codex-1", "codex-2", "codex-3"])
        XCTAssertEqual(PanelGrid.moving("claude", onto: "codex-1", in: units), ["codex-1", "codex-2", "codex-3", "claude", "agy"])
        XCTAssertEqual(PanelGrid.moving("gone", onto: "agy", in: units), units.flatMap { $0 })
        // Without a carousel it is the plain move.
        XCTAssertEqual(PanelGrid.moving("a", onto: "c", in: [["a"], ["b"], ["c"], ["d"]]), ["b", "c", "a", "d"])
    }

    func testOnlyASidewaysSwipeTurnsPages() {
        func run(_ events: [(NSEvent.Phase, NSEvent.Phase, CGFloat, CGFloat)]) -> [SwipeTracker.Outcome] {
            var tracker = SwipeTracker()
            return events.enumerated().map { tracker.handle(phase: $1.0, momentum: $1.1, x: $1.2, y: $1.3, time: Double($0) * 0.01) }
        }
        XCTAssertEqual(run([(.mayBegin, [], 0, 0), (.began, [], -4, 1), (.changed, [], -30, 9), (.changed, [], -40, 0),
                            (.ended, [], 0, 0), ([], .began, -20, 0), ([], .ended, 0, 0)]),
                       [.pass, .pull(-4), .pull(-34), .pull(-74), .end(-74), .ignore, .ignore])
        // Begun up or down it stays the panel's, however it goes on, and so does its momentum.
        XCTAssertEqual(run([(.began, [], 1, -5), (.changed, [], -30, -2), (.ended, [], 0, 0), ([], .changed, -9, -8)]),
                       [.pass, .pass, .pass, .pass])
        // Some swipes begin with an event that hasn't moved yet.
        XCTAssertEqual(run([(.began, [], 0, 0), (.changed, [], 6, 0), (.cancelled, [], 0, 0)]), [.pass, .pull(6), .end(0)])
        // A sideways wheel sends a burst for one turn of the finger; an upright one is the panel's.
        XCTAssertEqual(run([([], [], -1, 0), ([], [], -3, 0), ([], [], 0, -3)]), [.step(1), .ignore, .pass])
    }

    func testAnArrangementSavedBeforeCarouselsStillLoads() {
        let old = #"{"order":["service:Codex"],"sizes":{"service:Claude":"small"}}"#
        let loaded = PanelArrangement(rawValue: old)
        XCTAssertEqual(loaded, PanelArrangement(order: ["service:Codex"], sizes: ["service:Claude": .small]))
        XCTAssertEqual(loaded?.rawValue, old)
        let picked = PanelArrangement(layouts: ["Codex": .carousel])
        XCTAssertEqual(PanelArrangement(rawValue: picked.rawValue), picked)
        XCTAssertFalse(picked.isDefault)
        XCTAssertNotEqual(picked, PanelArrangement())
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
