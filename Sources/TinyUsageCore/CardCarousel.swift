import AppKit
import SwiftUI

/// One provider's cards a page at a time: swiped with the trackpad, dragged with the mouse, or turned
/// with the arrows and dots below. It turns only when asked; numbers that move away by themselves can't be read.
struct CardCarousel<Page: View>: View {
    let count: Int
    let width: CGFloat
    let spacing: CGFloat
    /// Off while the settings cover the panel.
    var takesSwipes = true
    @Binding var page: Int
    @ViewBuilder let content: (Int) -> Page

    /// How far a swipe under way has pulled the page.
    @State private var pull: CGFloat = 0

    var body: some View {
        VStack(spacing: 4) {
            // Placed by the page number, not a paging ScrollView: that one lost its page whenever the
            // panel changed width, as it does on the way to the settings and back.
            HStack(alignment: .top, spacing: spacing) {
                ForEach(0..<count, id: \.self) { index in
                    content(index)
                        .frame(width: width)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .accessibilityHidden(index != page)
                }
            }
            // The tallest page's height for all of them, so turning a page never resizes the panel.
            .fixedSize(horizontal: false, vertical: true)
            .offset(x: pull - CGFloat(page) * (width + spacing))
            .frame(width: width, alignment: .leading)
            .clipped()
            .background { if count > 1, takesSwipes { SwipeReader(onPull: pulled, onEnd: released, onStep: { turn(to: page + $0) }) } }
            .environment(\.onCarouselPage, true)
            .environment(\.pageDrag, count > 1 ? PageDrag(pull: pulled, end: released) : nil)

            if count > 1 { pager }
        }
    }

    private func pulled(_ distance: CGFloat) {
        let beyond = distance > 0 ? page == 0 : page == count - 1
        pull = beyond ? distance * 0.25 : distance
    }

    private func released(_ distance: CGFloat) {
        turn(to: abs(distance) < 50 ? page : page + (distance > 0 ? -1 : 1))
    }

    private var pager: some View {
        HStack(spacing: 2) {
            arrow("chevron.left", L("Previous page"), to: page - 1)
            ForEach(0..<count, id: \.self) { index in
                Button { turn(to: index) } label: {
                    Circle()
                        .fill(Color.primary.opacity(index == page ? 0.65 : 0.2))
                        .frame(width: 5, height: 5)
                        .frame(width: 12, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .accessibilityLabel(L("Page \(index + 1) of \(count)"))
                .accessibilityAddTraits(index == page ? .isSelected : [])
            }
            arrow("chevron.right", L("Next page"), to: page + 1)
        }
        .frame(maxWidth: .infinity)
    }

    private func arrow(_ symbol: String, _ label: String, to index: Int) -> some View {
        Button { turn(to: index) } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.primary.opacity((0..<count).contains(index) ? 0.55 : 0.18))
                .frame(width: 22, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .disabled(!(0..<count).contains(index))
        .help(label)
        .accessibilityLabel(label)
    }

    private func turn(to index: Int) {
        withAnimation(.snappy(duration: 0.3)) {
            page = min(max(index, 0), count - 1)
            pull = 0
        }
    }
}

/// Which scroll events over a carousel are a sideways swipe. Everything else goes on to the panel, so
/// scrolling up and down works with the pointer over a carousel too.
struct SwipeTracker {
    enum Outcome: Equatable {
        /// Not ours: the panel gets the event.
        case pass
        case ignore
        case pull(CGFloat)
        case end(CGFloat)
        /// A mouse wheel turned sideways has no end to wait for: a page at a time.
        case step(Int)
    }

    private enum State {
        case idle, undecided, sideways(CGFloat), settling
    }
    private var state = State.idle
    private var stepped = -Double.infinity

    mutating func handle(phase: NSEvent.Phase, momentum: NSEvent.Phase, x: CGFloat, y: CGFloat, time: TimeInterval) -> Outcome {
        if !momentum.isEmpty {
            // What a finished swipe still coasts on belongs to it.
            if case .settling = state { return .ignore }
            return .pass
        }
        if phase.isEmpty {
            guard abs(x) > abs(y) else { return .pass }
            guard time - stepped > 0.35 else { return .ignore }
            stepped = time
            return .step(x > 0 ? -1 : 1)
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            guard case let .sideways(total) = state else { state = .idle; return .pass }
            state = .settling
            return .end(phase.contains(.cancelled) ? 0 : total)
        }
        if phase.contains(.began) || phase.contains(.mayBegin) { state = .undecided }
        switch state {
        case let .sideways(total):
            state = .sideways(total + x)
            return .pull(total + x)
        case .undecided where x != 0 || y != 0:
            // The first movement decides: one that begins up or down stays the panel's to its end.
            guard abs(x) > abs(y) else { state = .idle; return .pass }
            state = .sideways(x)
            return .pull(x)
        default: return .pass
        }
    }
}

private struct SwipeReader: NSViewRepresentable {
    let onPull: (CGFloat) -> Void
    let onEnd: (CGFloat) -> Void
    let onStep: (Int) -> Void

    func makeNSView(context: Context) -> SwipeView { SwipeView() }

    func updateNSView(_ view: SwipeView, context: Context) {
        view.act = { outcome in
            switch outcome {
            case .pass, .ignore: break
            case let .pull(distance): onPull(distance)
            case let .end(distance): onEnd(distance)
            case let .step(pages): onStep(pages)
            }
        }
    }

    /// SwiftUI reports scrolling only through a ScrollView, so this watches the window's scroll events
    /// over its own bounds. It takes no clicks: those are the cards'.
    final class SwipeView: NSView {
        var act: (SwipeTracker.Outcome) -> Void = { _ in }
        private var tracker = SwipeTracker()
        private var swiping = false
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow window: NSWindow?) {
            super.viewWillMove(toWindow: window)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
            }
        }

        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return false }
            guard swiping || bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
            let outcome = tracker.handle(phase: event.phase, momentum: event.momentumPhase,
                                         x: event.scrollingDeltaX, y: event.scrollingDeltaY, time: event.timestamp)
            if case .pull = outcome { swiping = true } else { swiping = false }
            act(outcome)
            return outcome != .pass
        }
    }
}
