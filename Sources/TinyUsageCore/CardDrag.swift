import AppKit
import SwiftUI

/// The card picked up to be moved. Picking one up takes a moment's hold, as on the Home Screen: a press
/// that moves at once turns a carousel's page instead, or does nothing.
@MainActor @Observable
final class CardDrag {
    /// The coordinate space of all the cards, which every point and frame here is in.
    nonisolated static let space = "panel.cards"

    private(set) var lifted: String?
    /// The card whose place it would take if let go now.
    private(set) var target: String?
    /// Where it was picked up, and how far it has been carried since.
    private(set) var origin = CGRect.zero
    private(set) var carried = CGSize.zero
    @ObservationIgnored var frames: [String: CGRect] = [:]

    func lift(_ id: String) {
        guard lifted == nil, let frame = frames[id] else { return }
        origin = frame
        carried = .zero
        target = nil
        lifted = id
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    /// `others`: the cards it may trade places with. Those on a carousel's other pages have frames beyond
    /// the panel's edges, where the pointer can go while the button is down; they don't count.
    func carry(to point: CGPoint, by distance: CGSize, among others: Set<String>, width: CGFloat) {
        guard let lifted else { return }
        carried = distance
        let hit = (0...max(0, width)).contains(point.x)
            ? frames.first { $0.key != lifted && others.contains($0.key) && $0.value.contains(point) }?.key : nil
        if target != hit { target = hit }
    }

    /// Lets go of the card; the card whose place it takes, if it is over one.
    func drop() -> String? {
        defer { lifted = nil; target = nil }
        return target
    }
}

/// Turns a carousel's pages by dragging the cards on it.
struct PageDrag: Sendable {
    let pull: @MainActor (CGFloat) -> Void
    let end: @MainActor (CGFloat) -> Void
}

private struct PageDragKey: EnvironmentKey {
    static let defaultValue: PageDrag? = nil
}

extension EnvironmentValues {
    /// Set on the cards of a carousel with more than one page.
    var pageDrag: PageDrag? {
        get { self[PageDragKey.self] }
        set { self[PageDragKey.self] = newValue }
    }
}

/// What pressing a card and moving does. The buttons on the card still get their clicks, but not a press
/// that went on to turn the page or pick the card up.
struct CardPress: ViewModifier {
    static let hold: TimeInterval = 0.4
    /// How far a hand may shake while holding still.
    static let slack: CGFloat = 5

    let id: String
    let drag: CardDrag
    let others: Set<String>
    let width: CGFloat
    let onDrop: (String) -> Void
    @Environment(\.pageDrag) private var pageDrag
    @GestureState private var pressing = false
    @State private var timer: Task<Void, Never>?
    @State private var turning = false

    func body(content: Content) -> some View {
        content
            // A press that became something else is no longer a button's click.
            .disabled(drag.lifted == id || turning)
            .opacity(drag.lifted == id ? 0.25 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardDrag.space)) } action: { drag.frames[id] = $0 }
            .simultaneousGesture(press)
            // Also reached when the gesture is called off, which ends without `onEnded`.
            .onChange(of: pressing) { _, pressing in
                guard !pressing else { return }
                stopWaiting()
                if turning { turning = false; pageDrag?.end(0) }
                if drag.lifted == id { _ = drag.drop() }
            }
    }

    /// One gesture for all of it, as two would shut each other out: held still it picks the card up,
    /// moved before that it turns the page. In a space that stays put, unlike the card. The hold is timed
    /// here: `LongPressGesture` passed every test, but in the running app it never came.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(CardDrag.space))
            .updating($pressing) { _, pressing, _ in pressing = true }
            .onChanged { value in
                if drag.lifted == id {
                    drag.carry(to: value.location, by: value.translation, among: others, width: width)
                } else if turning || hypot(value.translation.width, value.translation.height) >= Self.slack {
                    stopWaiting()
                    turning = true
                    pageDrag?.pull(value.translation.width)
                } else if timer == nil {
                    timer = Task {
                        try? await Task.sleep(for: .seconds(Self.hold))
                        if !Task.isCancelled { drag.lift(id) }
                    }
                }
            }
            .onEnded { value in
                stopWaiting()
                if turning { turning = false; pageDrag?.end(value.translation.width) }
                if drag.lifted == id, let target = drag.drop() { onDrop(target) }
            }
    }

    private func stopWaiting() {
        timer?.cancel()
        timer = nil
    }
}

/// The picked-up card under the pointer, above all others: larger, lighter and outlined, as a shadow
/// alone doesn't show on the dark panel.
struct LiftedCard<Card: View>: View {
    let drag: CardDrag
    @ViewBuilder let card: () -> Card
    @State private var up = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PopoverMetrics.cardCornerRadius, style: .circular)
        card()
            .frame(width: drag.origin.width, height: drag.origin.height)
            // The cards themselves are see-through; this one lies on top of others.
            .background(scheme == .dark ? Color(white: 0.27) : .white, in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(up ? 0.3 : 0), lineWidth: 1))
            .compositingGroup()
            .shadow(color: .black.opacity(up ? 0.5 : 0), radius: 14, y: 8)
            // The same few points whatever the card's width: a wide one has only the panel's margin to grow into.
            .scaleEffect(up ? 1 + 14 / max(drag.origin.width, 1) : 1)
            .offset(x: drag.origin.minX + drag.carried.width, y: drag.origin.minY + drag.carried.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { withAnimation(.spring(duration: 0.28, bounce: 0.35)) { up = true } }
    }
}
