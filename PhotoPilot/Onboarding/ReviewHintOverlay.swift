import SwiftUI

/// One-time hint on the first review: the three directions around the photo and one line on
/// what Favorite is for. It never blocks a swipe (only "Got it" takes touches) and goes away
/// on "Got it" or the first decision.
struct ReviewHintOverlay: View {
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            HStack {
                arrowStamp(.reject, symbol: "arrow.left")
                Spacer()
                arrowStamp(.keep, symbol: "arrow.right", trailing: true)
            }
            .padding(.horizontal, Theme.Space.l)
            VStack {
                arrowStamp(.favorite, symbol: "arrow.up")
                    .padding(.top, 96)
                Spacer()
                VStack(spacing: Theme.Space.m) {
                    Text(OnboardingCopy.hintLine)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                    Button(action: dismiss) {
                        Text(OnboardingCopy.hintDismiss)
                            .font(.headline)
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, Theme.Space.xl)
                            .frame(minHeight: Theme.touchTarget)
                            .background(Theme.brandAccent, in: Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("reviewHint.dismiss")
                }
                .padding(Theme.Space.l)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large))
                .padding(.horizontal, Theme.Space.xl)
                .padding(.bottom, 150)   // clear of the Reject / Favorite / Keep buttons
            }
        }
        .opacity(appeared ? 1 : 0)
        .onAppear { withAnimation(reduceMotion ? .easeIn(duration: 0.2) : Theme.settle.delay(0.3)) { appeared = true } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(OnboardingCopy.hintAccessibility))
        .accessibilityIdentifier("reviewHint")
    }

    private func arrowStamp(_ style: ReviewDecisionStyle, symbol: String, trailing: Bool = false) -> some View {
        HStack(spacing: Theme.Space.xs) {
            if !trailing { Image(systemName: symbol) }
            DecisionStamp(style: style, compact: true)
            if trailing { Image(systemName: symbol) }
        }
        .font(.subheadline.weight(.bold))
        .foregroundStyle(style.color)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
