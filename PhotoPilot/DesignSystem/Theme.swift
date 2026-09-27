import SwiftUI
import UIKit

/// Semantic design tokens. Camera surfaces are black regardless of system appearance;
/// list screens follow the same dark base so the photograph supplies the colour.
enum Theme {
    // Colour
    static let backgroundPrimary = Color.black
    static let backgroundElevated = Color(white: 0.09)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.4)
    static let controlBackground = Color.white.opacity(0.12)
    static let controlActive = Color.white.opacity(0.22)
    static let separator = Color.white.opacity(0.1)
    /// Butter yellow: the one brand accent, used sparingly for active states, favorites,
    /// selected presets, progress and branded moments.
    static let brandAccent = Color(red: 0.95, green: 0.84, blue: 0.48)   // #F2D77A
    static let onAccent = Color.black
    static let destructive = Color(red: 1.0, green: 0.35, blue: 0.33)
    static let favorite = Color(red: 1.0, green: 0.42, blue: 0.55)
    static let keep = Color(red: 0.35, green: 0.85, blue: 0.55)

    // Legacy names used across the app; map to the semantic tokens above.
    static var accent: Color { brandAccent }
    static var chrome: Color { backgroundPrimary }
    static var surface: Color { backgroundElevated }
    static var control: Color { controlBackground }
    static var controlPressed: Color { controlActive }
    static var delete: Color { destructive }

    // Spacing scale
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    // Corner radii
    enum Radius {
        static let small: CGFloat = 8
        static let medium: CGFloat = 14
        static let large: CGFloat = 22
    }

    /// Minimum comfortable touch target.
    static let touchTarget: CGFloat = 44

    // Motion: short, low-amplitude, spring-based. Bounce only where a flick preceded it.
    static let settle = Animation.spring(duration: 0.3, bounce: 0)
    static let quick = Animation.spring(duration: 0.2, bounce: 0)
    static let flick = Animation.spring(duration: 0.35, bounce: 0.12)
}

/// Typography: system type, few levels. Numeric camera values get rounded, heavier
/// digits so the value outweighs its label.
extension Font {
    static func cameraValue(_ size: CGFloat = 22) -> Font {
        .system(size: size, weight: .semibold, design: .rounded).monospacedDigit()
    }
    static let cameraLabel = Font.caption.weight(.medium)
    static let countdown = Font.system(size: 148, weight: .semibold, design: .rounded)
}

/// One haptic hierarchy for the whole app. Selection for choosing things, medium impact
/// for the shoot itself, light impact for review decisions, notification for completion.
@MainActor
enum Haptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let notification = UINotificationFeedbackGenerator()

    static var isEnabled: () -> Bool = { true }

    static func selection() { guard isEnabled() else { return }; selectionGenerator.selectionChanged() }
    static func decision() { guard isEnabled() else { return }; light.impactOccurred(intensity: 0.7) }
    static func shoot() { guard isEnabled() else { return }; medium.impactOccurred() }
    static func stop() { guard isEnabled() else { return }; rigid.impactOccurred(intensity: 0.8) }
    static func success() { guard isEnabled() else { return }; notification.notificationOccurred(.success) }
    static func warning() { guard isEnabled() else { return }; notification.notificationOccurred(.warning) }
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

/// Wraps its children into rows, so every option stays visible without a scroll.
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

/// Apple's momentum projection: where a flick would come to rest.
nonisolated enum Momentum {
    static func project(_ velocity: CGFloat, decelerationRate: CGFloat = 0.998) -> CGFloat {
        (velocity / 1000) * decelerationRate / (1 - decelerationRate)
    }
}
