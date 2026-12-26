import Foundation
import SwiftUI

/// A card's footprint in the panel's two-column grid: a small card takes half a row and sits beside
/// the next small one, a medium card takes the whole row.
enum WidgetSize: String, CaseIterable, Codable {
    case small, medium

    var label: String { self == .small ? L("Small") : L("Medium") }
}

/// One column is the classic panel: every card the whole width. Two columns widen the panel so
/// small cards fit side by side. Auto picks two columns as soon as any card is small.
enum PanelColumns: Int, CaseIterable {
    case auto, one, two

    static let defaultsKey = "tinyusage.panelColumns"
    /// 1.6 times the one-column panel: at 1.5 a small card's plan names were cut short, at 1.8 the
    /// cards spread thin.
    static let twoColumnWidth: CGFloat = 460
    /// Narrower than 1.5 times the one-column panel, small cards side by side are strips, not tiles.
    static let minimumTwoColumnWidth = PopoverMetrics.width * 1.5

    var label: String {
        switch self {
        case .auto: L("Auto")
        case .one: L("One column")
        case .two: L("Two columns")
        }
    }

    /// Short: beside the picker the English text gets about 14 characters a line.
    var detail: String {
        switch self {
        case .auto: L("Two columns with small cards.")
        case .one: L("Every card full width.")
        case .two: L("Always the wide panel.")
        }
    }

    /// Whether the panel asks for two columns' width: always, never, or with Auto once a card is small.
    func wantsTwoColumns(anySmall: Bool) -> Bool {
        switch self {
        case .auto: anySmall
        case .one: false
        case .two: true
        }
    }

    /// Small cards sit side by side only in a panel wide enough for them. Narrower (one column's
    /// width, or the moment before the panel widens) every card is a plain full-width card.
    func showsTwoColumns(anySmall: Bool, width: CGFloat) -> Bool {
        wantsTwoColumns(anySmall: anySmall) && width >= Self.minimumTwoColumnWidth
    }
}

/// How one provider's cards are shown when they need more than a row: every row below the last, or
/// one row at a time with the others on further pages.
enum AccountLayout: String, CaseIterable, Codable {
    case tiled, carousel

    var label: String { self == .tiled ? L("Tiled") : L("Carousel") }

    /// Two accounts stay as they always were; from the third on, the provider would take a second row.
    static func standard(cards: Int) -> Self { cards > 2 ? .carousel : .tiled }
}

/// What the user arranged from the cards' context menus: the order they moved the cards into, the
/// sizes they picked and how each provider's cards are laid out. A card never touched keeps its
/// default place and size, so a new account slots in beside its own provider instead of disturbing the rest.
struct PanelArrangement: Equatable {
    static let defaultsKey = "tinyusage.panelArrangement"

    var order: [String] = []
    var sizes: [String: WidgetSize] = [:]
    /// By `PanelCard.family`.
    var layouts: [String: AccountLayout] = [:]

    var isDefault: Bool { order.isEmpty && sizes.isEmpty && layouts.isEmpty }

    func layout(family: String, cards: Int) -> AccountLayout {
        cards > 1 ? layouts[family] ?? .standard(cards: cards) : .tiled
    }

    /// The one size all of a carousel's cards have: small is two a page, medium one. Sizes picked card
    /// by card are for the tiled layout; here they'd leave pages of uneven number. Two accounts would
    /// fit one page as small cards, with nothing to turn to.
    func carouselSize(family: String, cards: Int) -> WidgetSize {
        sizes[PanelCardID.carousel(family)] ?? (cards > 2 ? .small : .medium)
    }

    /// Spelled out: `RawRepresentable` would otherwise compare the JSON, whose key order isn't fixed.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.order == rhs.order && lhs.sizes == rhs.sizes && lhs.layouts == rhs.layouts
    }
}

/// Stored in defaults as JSON through `@AppStorage`. A separate payload type: a `Codable` type that
/// is also `RawRepresentable` would encode itself through `rawValue`, which encodes itself again.
extension PanelArrangement: RawRepresentable {
    private struct Stored: Codable {
        var order: [String]
        var sizes: [String: WidgetSize]
        /// Absent in arrangements saved before 1.4.8.
        var layouts: [String: AccountLayout]?
    }

    init?(rawValue: String) {
        guard let data = rawValue.data(using: .utf8),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        self.init(order: stored.order, sizes: stored.sizes, layouts: stored.layouts ?? [:])
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try? encoder.encode(Stored(order: order, sizes: sizes, layouts: layouts.isEmpty ? nil : layouts))
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// The ids cards are saved under. A service's is its name ("Codex Work", "Antigravity 2"), which
/// stays the same across relaunches and refreshes.
enum PanelCardID {
    static func service(_ name: String) -> String { "service:\(name)" }
    static let openAI = "openai"
    static func openAI(_ id: String) -> String {
        id == OpenAIConfiguration.legacyID ? openAI : "openai:\(id)"
    }
    static let gemini = "gemini"
    static func carousel(_ family: String) -> String { "carousel:\(family)" }
}

enum PanelGrid {
    /// One account fills its row; two or more accounts of one provider sit side by side.
    static func defaultSizes(families: [String]) -> [WidgetSize] {
        let counts = Dictionary(families.map { ($0, 1) }, uniquingKeysWith: +)
        return families.map { counts[$0, default: 0] > 1 ? .small : .medium }
    }

    /// The cards in display order: those the user moved in the order they left them, and each card
    /// they never placed right after the card it follows by default.
    static func ordered(_ ids: [String], saved: [String]) -> [String] {
        var seen = Set<String>()
        let shown = Set(ids)
        var result = saved.filter { shown.contains($0) && seen.insert($0).inserted }
        for (index, id) in ids.enumerated() where !seen.contains(id) {
            if let previous = ids[..<index].last(where: seen.contains), let at = result.firstIndex(of: previous) {
                result.insert(id, at: at + 1)
            } else {
                result.insert(id, at: 0)
            }
            seen.insert(id)
        }
        return result
    }

    static func cellWidth(_ size: WidgetSize, in width: CGFloat, spacing: CGFloat) -> CGFloat {
        size == .small ? (width - spacing) / 2 : width
    }

    /// Rows of card indices. A medium card has a row to itself; small cards pair up in order, and a
    /// small card with no small card after it keeps half a row with the other half empty.
    static func rows(_ sizes: [WidgetSize]) -> [[Int]] {
        var rows: [[Int]] = [], waiting: Int?
        for (index, size) in sizes.enumerated() {
            switch (size, waiting) {
            case (.medium, let left?):
                rows += [[left], [index]]
                waiting = nil
            case (.medium, nil):
                rows.append([index])
            case (.small, let left?):
                rows.append([left, index])
                waiting = nil
            case (.small, nil):
                waiting = index
            }
        }
        if let left = waiting { rows.append([left]) }
        return rows
    }

    /// Each card's frame, row by row as in a grid: a row is as tall as its tallest card and both
    /// cards of a row take that height. No row is taller than its tallest card.
    static func place(_ sizes: [WidgetSize], heights: [CGFloat], width: CGFloat,
                      spacing: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        var frames = Array(repeating: CGRect.zero, count: sizes.count)
        var y: CGFloat = 0
        for row in rows(sizes) {
            let height = row.map { heights[$0] }.max() ?? 0
            for (slot, index) in row.enumerated() {
                let cell = cellWidth(sizes[index], in: width, spacing: spacing)
                frames[index] = CGRect(x: CGFloat(slot) * (cell + spacing), y: y, width: cell, height: height)
            }
            y += height + spacing
        }
        return (frames, max(0, y - spacing))
    }

    /// `id` takes `target`'s place; the cards between shift over by one.
    static func moving(_ id: String, onto target: String, in ids: [String]) -> [String] {
        guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return ids }
        var result = ids
        result.remove(at: from)
        result.insert(id, at: to)
        return result
    }

    /// What moves as one: a carousel's cards together, at the place of the first of them, and every
    /// other card by itself. `group` names the carousel a card is in.
    static func units<Card>(_ cards: [Card], group: (Card) -> String?) -> [[Card]] {
        var units: [[Card]] = [], places: [String: Int] = [:]
        for card in cards {
            if let name = group(card), let place = places[name] {
                units[place].append(card)
            } else {
                if let name = group(card) { places[name] = units.count }
                units.append([card])
            }
        }
        return units
    }

    /// Within a carousel a card takes the other's place; between units the whole unit does. Moving one
    /// card in between a carousel's would change nothing on screen, as they are gathered again.
    static func moving(_ id: String, onto target: String, in units: [[String]]) -> [String] {
        guard let from = units.firstIndex(where: { $0.contains(id) }),
              let to = units.firstIndex(where: { $0.contains(target) }) else { return units.flatMap { $0 } }
        var result = units
        if from == to {
            result[from] = moving(id, onto: target, in: units[from])
        } else {
            result.insert(result.remove(at: from), at: to)
        }
        return result.flatMap { $0 }
    }
}

/// Lays the cards out by `PanelGrid.place`: rows like a grid, the two small cards of a row at the
/// taller one's height, so a row reads as two tiles rather than two cards that happen to be side by side.
struct WidgetGridLayout: Layout {
    var spacing: CGFloat
    /// One page of a carousel: a single row, as tall as the tallest page.
    var fillsHeight = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = Self.width(proposal), height = placement(subviews, width: width).height
        guard fillsHeight, let offered = proposal.height, offered.isFinite else { return CGSize(width: width, height: height) }
        return CGSize(width: width, height: max(height, offered))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, placement(subviews, width: bounds.width).frames) {
            // A medium card has its row to itself, so it is simply as tall as it asks to be.
            let height = fillsHeight ? bounds.height : subview[WidgetSizeKey.self] == .small ? frame.height : nil
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: height))
        }
    }

    private static func width(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return PopoverMetrics.width - 2 * PopoverMetrics.cardInset }
        return width
    }

    private func placement(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        let sizes = subviews.map { $0[WidgetSizeKey.self] }
        let heights = zip(subviews, sizes).map { subview, size in
            subview.sizeThatFits(ProposedViewSize(width: PanelGrid.cellWidth(size, in: width, spacing: spacing),
                                                  height: nil)).height
        }
        return PanelGrid.place(sizes, heights: heights, width: width, spacing: spacing)
    }
}

/// A card's content inside its grid cell: at its own height, top-left, with the row's extra height
/// left below it for the card's background to fill. Proposed the row's exact height instead, the
/// taller card of a row had its scalable text shrunk to make room nobody needed.
struct WidgetTileFrame: ViewModifier {
    @Environment(\.widgetSize) private var widgetSize
    @Environment(\.onCarouselPage) private var onCarouselPage

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: widgetSize == .small || onCarouselPage ? .infinity : nil,
                   alignment: .topLeading)
    }
}

private struct WidgetSizeKey: LayoutValueKey {
    static let defaultValue = WidgetSize.medium
}

private struct WidgetSizeEnvironmentKey: EnvironmentKey {
    static let defaultValue = WidgetSize.medium
}

private struct OnCarouselPageKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Which face a card draws: the whole card, or the small widget's numbers-only tile.
    var widgetSize: WidgetSize {
        get { self[WidgetSizeEnvironmentKey.self] }
        set { self[WidgetSizeEnvironmentKey.self] = newValue }
    }

    /// Every page of a carousel is as tall as the tallest, and its cards fill it.
    var onCarouselPage: Bool {
        get { self[OnCarouselPageKey.self] }
        set { self[OnCarouselPageKey.self] = newValue }
    }
}

extension View {
    /// Sizes a card in `WidgetGridLayout` and tells the card which face to draw. Goes last, so the
    /// layout reads it off the card's outermost view.
    func widgetSize(_ size: WidgetSize) -> some View {
        environment(\.widgetSize, size).layoutValue(key: WidgetSizeKey.self, value: size)
    }
}
