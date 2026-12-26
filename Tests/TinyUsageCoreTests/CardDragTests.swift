import AppKit
import SwiftUI
import XCTest
@testable import TinyUsageCore

/// Real mouse events through a real window: a press that moves at once turns the page, one that is held
/// first moves the card, and a click is still the button's.
@MainActor
final class CardDragTests: XCTestCase {
    @MainActor private final class Log: ObservableObject {
        @Published var page = 0
        var clicks = 0
        var moves: [String] = []
        let drag = CardDrag()
    }

    /// Two pages of two cards, each with a button across its lower half, as wide as a page: 211 points.
    private struct Board: View {
        @ObservedObject var log: Log
        static let ids = ["a", "b", "c", "d"]

        var body: some View {
            CardCarousel(count: 2, width: 211, spacing: 11, page: $log.page) { page in
                HStack(spacing: 11) {
                    ForEach(Self.ids[(page * 2)..<(page * 2 + 2)], id: \.self) { id in
                        VStack(spacing: 0) {
                            Color.gray
                            Button { log.clicks += 1 } label: { Color.blue.contentShape(Rectangle()) }.buttonStyle(.plain)
                        }
                        .frame(width: 100, height: 100)
                        .modifier(CardPress(id: id, drag: log.drag, others: Set(Self.ids), width: 211) { log.moves.append("\(id)>\($0)") })
                    }
                }
            }
            .coordinateSpace(.named(CardDrag.space))
            .frame(width: 211, height: 140, alignment: .top)
        }
    }

    private let log = Log()
    private var window: NSWindow!

    override func setUp() async throws {
        // Far off any screen, so a test run neither shows nor takes anything.
        window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 211, height: 140),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Board(log: log))
        window.orderFrontRegardless()
        wait(0.2)
    }

    override func tearDown() async throws { window.close() }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
        let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 140 - y), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        window.sendEvent(event)
        wait(0.01)
    }

    /// Presses at `from`, holds, then goes to `to` in steps, `y` from the top.
    private func press(from: CGPoint, hold: TimeInterval, to: CGPoint) {
        send(.leftMouseDown, from.x, from.y)
        wait(hold)
        for step in 1...6 where from != to {
            let part = CGFloat(step) / 6
            send(.leftMouseDragged, from.x + (to.x - from.x) * part, from.y + (to.y - from.y) * part)
        }
        send(.leftMouseUp, to.x, to.y)
        wait(0.3)
    }

    func testDraggingAtOnceTurnsThePageAndMovesNothing() {
        press(from: CGPoint(x: 160, y: 20), hold: 0, to: CGPoint(x: 40, y: 20))
        XCTAssertEqual(log.page, 1)
        press(from: CGPoint(x: 40, y: 20), hold: 0.1, to: CGPoint(x: 160, y: 20))
        XCTAssertEqual(log.page, 0)
        // Too short a way: the page springs back.
        press(from: CGPoint(x: 100, y: 20), hold: 0, to: CGPoint(x: 70, y: 20))
        XCTAssertEqual(log.page, 0)
        XCTAssertEqual(log.moves, [])
    }

    func testHoldingFirstMovesTheCardAndKeepsThePage() {
        press(from: CGPoint(x: 40, y: 20), hold: 0.6, to: CGPoint(x: 160, y: 20))
        XCTAssertEqual(log.moves, ["a>b"])
        XCTAssertEqual(log.page, 0)
        // Let go over nothing, or never carried anywhere.
        press(from: CGPoint(x: 40, y: 20), hold: 0.6, to: CGPoint(x: 40, y: 130))
        press(from: CGPoint(x: 40, y: 20), hold: 0.6, to: CGPoint(x: 40, y: 20))
        // Past the edge are the next page's cards, out of sight.
        press(from: CGPoint(x: 160, y: 20), hold: 0.6, to: CGPoint(x: 260, y: 20))
        XCTAssertEqual(log.moves, ["a>b"])
        // The way that would turn the page, had it moved at once.
        press(from: CGPoint(x: 160, y: 20), hold: 0.6, to: CGPoint(x: 40, y: 20))
        XCTAssertEqual(log.moves, ["a>b", "b>a"])
        XCTAssertEqual(log.page, 0)
        // And the next press works as ever.
        press(from: CGPoint(x: 160, y: 20), hold: 0, to: CGPoint(x: 40, y: 20))
        XCTAssertEqual(log.page, 1)
        XCTAssertEqual(log.moves, ["a>b", "b>a"])
    }

    func testACardComesUpWhileItIsStillHeld() {
        // Without a movement to go by: the user holds still and waits for it.
        send(.leftMouseDown, 40, 20)
        wait(0.2)
        XCTAssertNil(log.drag.lifted)
        wait(0.35)
        XCTAssertEqual(log.drag.lifted, "a")
        send(.leftMouseUp, 40, 20)
        wait(0.1)
        XCTAssertNil(log.drag.lifted)

        // A finger on a trackpad never holds quite still.
        send(.leftMouseDown, 40, 20)
        for step in 0..<20 { send(.leftMouseDragged, 40 + CGFloat(step % 3), 20 - CGFloat(step % 2)); wait(0.02) }
        XCTAssertEqual(log.drag.lifted, "a")
        send(.leftMouseUp, 40, 20)
        wait(0.1)
        XCTAssertNil(log.drag.lifted)
        XCTAssertEqual(log.moves, [])
    }

    func testAButtonGetsItsClicksButNotADrag() {
        press(from: CGPoint(x: 40, y: 80), hold: 0, to: CGPoint(x: 40, y: 80))
        XCTAssertEqual(log.clicks, 1)
        press(from: CGPoint(x: 90, y: 80), hold: 0, to: CGPoint(x: 10, y: 80))
        XCTAssertEqual(log.page, 1)
        XCTAssertEqual(log.clicks, 1)
    }

    func testACardIsPickedUpByItsButtonToo() {
        press(from: CGPoint(x: 160, y: 80), hold: 0.6, to: CGPoint(x: 40, y: 80))
        XCTAssertEqual(log.moves, ["b>a"])
        XCTAssertEqual(log.page, 0)
        XCTAssertEqual(log.clicks, 0)
        press(from: CGPoint(x: 160, y: 80), hold: 0.6, to: CGPoint(x: 160, y: 80))
        XCTAssertEqual(log.clicks, 0)
        press(from: CGPoint(x: 160, y: 80), hold: 0.05, to: CGPoint(x: 160, y: 80))
        XCTAssertEqual(log.clicks, 1)
        XCTAssertEqual(log.moves, ["b>a"])
    }
}
