import SwiftUI

/// One screen, three lines, one button. Camera permission is asked on the camera screen
/// afterwards, with context.
struct OnboardingView: View {
    let done: () -> Void

    var body: some View {
        ZStack {
            Theme.backgroundPrimary.ignoresSafeArea()
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                Spacer()
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("PhotoPilot")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.brandAccent)
                        .textCase(.uppercase)
                        .tracking(1.5)
                    Text("Take photos without asking someone else.")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                }
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    step("iphone.and.arrow.forward", "Set your phone down.")
                    step("camera.aperture", "PhotoPilot automatically takes your photos.")
                    step("heart", "Pick your favorites. Review a whole shoot in seconds.")
                }
                Spacer()
                Button(action: done) {
                    Text("Continue")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.brandAccent)
                .foregroundStyle(Theme.onAccent)
                .accessibilityIdentifier("onboarding.continue")
            }
            .padding(Theme.Space.xl)
        }
        .preferredColorScheme(.dark)
    }

    private func step(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.brandAccent)
                .frame(width: 28)
            Text(text)
                .font(.title3)
                .foregroundStyle(Theme.textPrimary)
        }
    }
}
