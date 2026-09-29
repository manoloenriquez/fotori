import SwiftUI

/// The three onboarding stages. Each is a lightweight picture of the real workflow built
/// from Fotori's own components and tokens, driven by `DemoTimeline`. Nothing here touches
/// the camera or the shoot engine.
struct OnboardingStage: View {
    let page: DemoPage
    /// Reduce Motion or VoiceOver: show the composed final frame instead of motion.
    let still: Bool
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
            let t = context.date.timeIntervalSince(start)
            Group {
                switch page {
                case .set: SetStage(frame: DemoTimeline.setFrame(at: t, still: still))
                case .shoot: ShootStage(frame: DemoTimeline.shootFrame(at: t, still: still))
                case .pick: PickStage(frame: DemoTimeline.pickFrame(at: t, still: still), still: still)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.backgroundElevated, in: RoundedRectangle(cornerRadius: Theme.Radius.large))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large))
        .onAppear { start = .now }
        .allowsHitTesting(false)
        // The stage is a picture of the UI (VoiceOver reads its description instead), so its
        // miniature labels stay at a fixed size; the page's real text scales freely.
        .dynamicTypeSize(.large)
    }
}

/// Abstract stand-in for a photo: flat colour fields, no people, no assets.
struct SampleFrame: View {
    let index: Int

    private static let palettes: [(Color, Color, Color)] = [
        (Color(red: 0.36, green: 0.45, blue: 0.62), Color(red: 0.55, green: 0.47, blue: 0.36), Color(red: 0.95, green: 0.84, blue: 0.48)),
        (Color(red: 0.42, green: 0.36, blue: 0.55), Color(red: 0.33, green: 0.45, blue: 0.38), Color(red: 0.92, green: 0.62, blue: 0.52)),
        (Color(red: 0.30, green: 0.50, blue: 0.55), Color(red: 0.50, green: 0.42, blue: 0.30), Color(red: 0.88, green: 0.88, blue: 0.80)),
        (Color(red: 0.52, green: 0.38, blue: 0.40), Color(red: 0.36, green: 0.40, blue: 0.48), Color(red: 0.72, green: 0.84, blue: 0.66)),
    ]

    var body: some View {
        let (sky, ground, accent) = Self.palettes[index % Self.palettes.count]
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                sky
                ground.frame(height: proxy.size.height * 0.38)
                Circle()
                    .fill(accent)
                    .frame(width: proxy.size.width * 0.22)
                    .offset(x: proxy.size.width * (index.isMultiple(of: 2) ? 0.24 : -0.24), y: -proxy.size.height * 0.74)
            }
        }
    }
}

// MARK: Page 1

private struct SetStage: View {
    let frame: DemoTimeline.SetFrame

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            SampleFrame(index: 2)
                .opacity(0.5)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
            HStack(spacing: 0) {
                control("\(frame.delaySeconds)s", OnboardingCopy.delay, .delay)
                control("1s", OnboardingCopy.interval, .interval)
                control("25", OnboardingCopy.shots, .shots)
            }
            let active = frame.highlighted == .start
            ZStack {
                Circle().strokeBorder(Theme.textPrimary.opacity(active ? 0.9 : 0.35), lineWidth: 3).frame(width: 84, height: 84)
                Circle().fill(Theme.brandAccent).frame(width: 70, height: 70)
                Text(OnboardingCopy.start).font(.headline).foregroundStyle(Theme.onAccent)
            }
            .scaleEffect(1 + 0.08 * frame.startPulse)
        }
        .padding(Theme.Space.l)
    }

    private func control(_ value: String, _ label: LocalizedStringResource, _ id: DemoTimeline.Control) -> some View {
        let active = frame.highlighted == id
        return VStack(spacing: Theme.Space.xs) {
            // The real camera control, inert.
            ShootParameterControl(value: value, label: String(localized: label)) {}
            Capsule()
                .fill(Theme.brandAccent)
                .frame(width: 28, height: 3)
                .opacity(active ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .opacity(frame.highlighted == nil || active || frame.highlighted == .start ? 1 : 0.45)
    }
}

// MARK: Page 2

private struct ShootStage: View {
    let frame: DemoTimeline.ShootFrame

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            ZStack {
                SampleFrame(index: 0).opacity(0.55)
                if let countdown = frame.countdown {
                    Text("\(countdown)")
                        .font(.system(size: 88, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.brandAccent)
                        .shadow(color: .black.opacity(0.5), radius: 8)
                        .contentTransition(.numericText(countsDown: true))
                } else {
                    VStack(spacing: Theme.Space.xs) {
                        Text("\(frame.captured) / \(DemoTimeline.demoShotCount)")
                            .font(.cameraValue(40))
                            .foregroundStyle(Theme.textPrimary)
                            .shadow(color: .black.opacity(0.5), radius: 8)
                            .contentTransition(.numericText())
                    }
                }
                RoundedRectangle(cornerRadius: Theme.Radius.medium)
                    .strokeBorder(Theme.textPrimary, lineWidth: 5)
                    .opacity(frame.flash ? 0.7 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
            HStack(spacing: 3) {
                ForEach(0..<DemoTimeline.demoCapturedMax, id: \.self) { slot in
                    ZStack {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.controlBackground)
                        if slot < frame.captured {
                            SampleFrame(index: slot).clipShape(RoundedRectangle(cornerRadius: 3)).transition(.opacity)
                        }
                    }
                    .aspectRatio(3 / 4, contentMode: .fit)
                }
            }
        }
        .padding(Theme.Space.l)
        .animation(.easeOut(duration: 0.15), value: frame)
    }
}

// MARK: Page 3

private struct PickStage: View {
    let frame: DemoTimeline.PickFrame
    let still: Bool

    var body: some View {
        if still {
            // Every decision at once, side by side.
            HStack(spacing: Theme.Space.s) {
                ForEach(Array(DemoTimeline.pickSequence.enumerated()), id: \.offset) { index, decision in
                    VStack(spacing: Theme.Space.s) {
                        SampleFrame(index: index + 1)
                            .aspectRatio(3 / 4, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
                        DecisionStamp(style: style(decision), compact: true)
                    }
                }
            }
            .padding(Theme.Space.l)
        } else {
            GeometryReader { proxy in
                ZStack {
                    ForEach((frame.decided..<DemoTimeline.pickSequence.count).reversed(), id: \.self) { index in
                        card(index: index, in: proxy.size)
                    }
                    if frame.decided == DemoTimeline.pickSequence.count {
                        HStack(spacing: Theme.Space.s) {
                            ForEach(DemoTimeline.pickSequence, id: \.self) { DecisionStamp(style: style($0), compact: true) }
                        }
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(Theme.Space.l)
            .animation(.easeOut(duration: 0.2), value: frame.decided)
        }
    }

    private func card(index: Int, in size: CGSize) -> some View {
        let isTop = index == frame.decided
        let leaving = isTop ? frame.leaving : nil
        let eased = leaving == nil ? 0 : 1 - pow(1 - frame.progress, 2)
        let offset: CGSize = switch leaving {
        case .keep: CGSize(width: size.width * 0.9 * eased, height: 0)
        case .reject: CGSize(width: -size.width * 0.9 * eased, height: 0)
        case .favorite: CGSize(width: 0, height: -size.height * 0.9 * eased)
        case nil: .zero
        }
        return SampleFrame(index: index + 1)
            .frame(width: min(size.width * 0.78, size.height * 0.9 * 0.75), height: min(size.height * 0.9, size.width * 0.78 / 0.75))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
            .overlay(alignment: .top) {
                if let leaving, frame.progress > 0.05 {
                    DecisionStamp(style: style(leaving), compact: true).padding(.top, Theme.Space.m).opacity(min(1, frame.progress * 3))
                }
            }
            .scaleEffect(isTop ? 1 : 0.94)
            .opacity(isTop ? 1 : 0.55)
            .offset(offset)
            .rotationEffect(.degrees(leaving == .keep ? 6 * eased : leaving == .reject ? -6 * eased : 0))
    }

    private func style(_ decision: DemoTimeline.Decision) -> ReviewDecisionStyle {
        switch decision {
        case .keep: .keep
        case .reject: .reject
        case .favorite: .favorite
        }
    }
}
