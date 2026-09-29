import SwiftUI

/// Three short pages that show the workflow with the product itself: set the shoot, Fotori
/// shoots, keep the best. Pages never advance on their own; the stage animations loop.
/// First run ends in the camera (which then asks for camera access with its own primer);
/// replay from Settings ends where it started and never touches first-run state.
struct OnboardingView: View {
    enum Mode { case firstRun, replay }
    enum Outcome { case completed, skipped }

    let mode: Mode
    let finish: (Outcome) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var page: DemoPage = .set

    private var still: Bool { reduceMotion || voiceOver }
    private var isLast: Bool { page == DemoPage.allCases.last }

    var body: some View {
        ZStack {
            Theme.backgroundPrimary.ignoresSafeArea()
            VStack(spacing: Theme.Space.l) {
                topBar
                pages
                footer
            }
            .padding(.horizontal, Theme.Space.xl)
            .padding(.bottom, Theme.Space.l)
        }
        .preferredColorScheme(.dark)
        .onAppear { ProductEvents.record(mode == .firstRun ? .onboardingStarted : .onboardingReplayed) }
        .sensoryFeedback(.selection, trigger: page)
    }

    // MARK: Pieces

    private var topBar: some View {
        HStack {
            Spacer()
            if mode == .replay || !isLast {
                Button {
                    if mode == .firstRun { ProductEvents.record(.onboardingSkipped) }
                    finish(.skipped)
                } label: {
                    Text(mode == .replay ? OnboardingCopy.close : OnboardingCopy.skip)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minWidth: Theme.touchTarget, minHeight: Theme.touchTarget)
                }
                .accessibilityIdentifier("onboarding.skip")
            }
        }
        .frame(height: Theme.touchTarget)
    }

    @ViewBuilder
    private var pages: some View {
        if still {
            // Reduce Motion / VoiceOver: no sliding; pages cross-fade.
            pageContent(page)
                .id(page)
                .transition(.opacity)
                .gesture(DragGesture(minimumDistance: 30).onEnded { value in
                    if value.translation.width < -40 { advance() } else if value.translation.width > 40 { goBack() }
                })
        } else {
            TabView(selection: $page) {
                ForEach(DemoPage.allCases, id: \.self) { pageContent($0).tag($0) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }

    private func pageContent(_ page: DemoPage) -> some View {
        let text = VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(title(page))
                .font(.title.weight(.bold))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(line(page))
                .font(.body)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)

        let stage = OnboardingStage(page: page, still: still)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(stageDescription(page)))
            .accessibilityAddTraits(.isImage)

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Large text: the words matter more than the picture, and they scroll.
                ScrollView {
                    VStack(spacing: Theme.Space.l) {
                        stage.frame(height: 200)
                        text
                    }
                }
            } else {
                VStack(spacing: Theme.Space.xl) {
                    stage.frame(minHeight: 180)
                    text
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var footer: some View {
        VStack(spacing: Theme.Space.l) {
            HStack(spacing: Theme.Space.s) {
                ForEach(DemoPage.allCases, id: \.self) { dot in
                    Capsule()
                        .fill(dot == page ? Theme.brandAccent : Theme.controlActive)
                        .frame(width: dot == page ? 18 : 6, height: 6)
                }
            }
            .animation(still ? nil : Theme.quick, value: page)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(OnboardingCopy.pageLabel(page.rawValue + 1, of: DemoPage.allCases.count)))

            Button {
                if isLast {
                    if mode == .firstRun { ProductEvents.record(.onboardingCompleted) }
                    finish(.completed)
                } else {
                    advance()
                }
            } label: {
                Text(isLast ? (mode == .firstRun ? OnboardingCopy.finish : OnboardingCopy.done) : OnboardingCopy.next)
                    .font(.headline)
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.brandAccent, in: Capsule())
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier(isLast ? "onboarding.finish" : "onboarding.next")
        }
    }

    // MARK: Navigation

    private func advance() {
        guard let next = DemoPage(rawValue: page.rawValue + 1) else { return }
        withAnimation(still ? .easeInOut(duration: 0.2) : Theme.settle) { page = next }
    }

    private func goBack() {
        guard let previous = DemoPage(rawValue: page.rawValue - 1) else { return }
        withAnimation(.easeInOut(duration: 0.2)) { page = previous }
    }

    // MARK: Copy

    private func title(_ page: DemoPage) -> LocalizedStringResource {
        switch page {
        case .set: OnboardingCopy.setTitle
        case .shoot: OnboardingCopy.shootTitle
        case .pick: OnboardingCopy.pickTitle
        }
    }

    private func line(_ page: DemoPage) -> LocalizedStringResource {
        switch page {
        case .set: OnboardingCopy.setBody
        case .shoot: OnboardingCopy.shootBody
        case .pick: OnboardingCopy.pickBody
        }
    }

    private func stageDescription(_ page: DemoPage) -> LocalizedStringResource {
        switch page {
        case .set: OnboardingCopy.setStage
        case .shoot: OnboardingCopy.shootStage
        case .pick: OnboardingCopy.pickStage
        }
    }
}
