import SwiftUI

/// Round icon button used over camera content and in floating bars. 44 pt target.
struct CameraControlButton: View {
    @Environment(\.mountRotation) private var mountRotation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let symbol: String
    let label: String
    var isActive = false
    var size: CGFloat = 44
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .symbolVariant(isActive ? .fill : .none)
                .foregroundStyle(isActive ? Theme.brandAccent : Theme.textPrimary)
                .rotationEffect(mountRotation)
                .animation(reduceMotion ? nil : Theme.settle, value: mountRotation)
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.pressable(scale: 0.92))
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// Value over label ("3s / Delay"): the number carries the weight.
struct ShootParameterControl: View {
    let value: String
    let label: String
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(value)
                    .font(.cameraValue())
                    .foregroundStyle(Theme.textPrimary)
                    .contentTransition(.numericText())
                Text(label)
                    .font(.cameraLabel)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(minWidth: 72, minHeight: Theme.touchTarget)
            .padding(.horizontal, Theme.Space.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(scale: 0.95))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(label): \(value)")
        .accessibilityHint("Opens \(label.lowercased()) options")
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// Bottom bar material container for contextual actions (selection, review).
struct BottomActionBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.m)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large))
            .padding(.horizontal, Theme.Space.l)
            .padding(.bottom, Theme.Space.s)
    }
}

/// Transient message with an optional action, e.g. "Photo rejected · Undo".
struct Toast: View {
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.brandAccent)
                    .accessibilityIdentifier("toast.action")
            }
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
        .background(.regularMaterial, in: Capsule())
        .accessibilityElement(children: .contain)
    }
}

/// Simple empty state: symbol, title, one line, one action.
struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brandAccent)
                    .foregroundStyle(Theme.onAccent)
                    .padding(.top, Theme.Space.s)
            }
        }
        .padding(Theme.Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Thin progress line for long flows (review, finite shoots).
struct ThinProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.controlBackground)
                Capsule().fill(Theme.brandAccent)
                    .frame(width: max(0, min(1, fraction)) * proxy.size.width)
            }
        }
        .frame(height: 3)
        .animation(Theme.settle, value: fraction)
        .accessibilityHidden(true)
    }
}

/// The review decisions' shared look: one symbol, one colour, one word. Used by the review
/// screen's drag stamps, the onboarding demo and the first-review hint so they always agree.
enum ReviewDecisionStyle: CaseIterable {
    case keep, reject, favorite

    var title: LocalizedStringResource {
        switch self {
        case .keep: OnboardingCopy.hintKeep
        case .reject: OnboardingCopy.hintReject
        case .favorite: OnboardingCopy.hintFavorite
        }
    }
    var symbol: String {
        switch self {
        case .keep: "checkmark"
        case .reject: "xmark"
        case .favorite: "heart.fill"
        }
    }
    var color: Color {
        switch self {
        case .keep: Theme.keep
        case .reject: Theme.destructive
        case .favorite: Theme.favorite
        }
    }
}

struct DecisionStamp: View {
    let style: ReviewDecisionStyle
    var compact = false

    var body: some View {
        Label { Text(style.title).lineLimit(1).fixedSize() } icon: { Image(systemName: style.symbol) }
            .font(compact ? .subheadline.weight(.semibold) : .title3.weight(.semibold))
            .foregroundStyle(style.color)
            .padding(.horizontal, compact ? Theme.Space.m : Theme.Space.l)
            .padding(.vertical, compact ? Theme.Space.s : Theme.Space.m)
            .background(.regularMaterial, in: Capsule())
    }
}
