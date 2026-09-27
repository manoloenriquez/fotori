import SwiftUI
import UIKit

/// Design tokens. One accent (Apple-Camera yellow) on black chrome; state colors are
/// reserved for meaning (red = stop/delete, green = keep, pink = favorite).
enum Theme {
    static let accent = Color(red: 1.0, green: 0.84, blue: 0.04)          // #FFD60A
    static let onAccent = Color.black
    static let chrome = Color.black
    static let surface = Color(white: 0.08)
    static let control = Color.white.opacity(0.12)
    static let controlPressed = Color.white.opacity(0.22)
    static let keep = Color.green
    static let delete = Color.red
    static let favorite = Color.pink

    /// Critically damped springs for UI that just moved; a touch of bounce only where a
    /// flick carried momentum into it.
    static let settle = Animation.spring(duration: 0.35, bounce: 0)
    static let flick = Animation.spring(duration: 0.4, bounce: 0.2)
}

/// Feedback on touch-down, not release: scale + brightness the instant the finger lands.
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.spring(duration: 0.18, bounce: 0), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
    static func pressable(scale: CGFloat) -> PressableButtonStyle { PressableButtonStyle(scale: scale) }
}

/// Wraps its children into rows, so every preset chip stays visible without a scroll.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: width == .infinity ? maxX : width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > bounds.width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Apple's momentum projection (Designing Fluid Interfaces): where a flick would come
/// to rest, so a decision can be made from the finger's intent rather than its position.
nonisolated enum Momentum {
    static func project(_ velocity: CGFloat, decelerationRate: CGFloat = 0.998) -> CGFloat {
        (velocity / 1000) * decelerationRate / (1 - decelerationRate)
    }
}
