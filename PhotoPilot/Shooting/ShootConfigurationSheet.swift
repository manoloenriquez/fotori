import SwiftUI

/// Delay / interval / shot count. Presets are large chips (tripod-friendly); "Custom"
/// reveals a stepper with the documented ranges.
struct ShootConfigurationSheet: View {
    @Binding var configuration: ShootConfiguration
    @Environment(\.dismiss) private var dismiss

    @State private var customDelay = false
    @State private var customInterval = false
    @State private var customCount = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Start delay") {
                    PresetChips(
                        options: ShootConfiguration.delayPresets.map { ($0, $0 == .zero ? "Off" : $0.shortLabel) },
                        selection: configuration.startDelay,
                        isCustom: $customDelay
                    ) { configuration.startDelay = $0 }
                    if customDelay {
                        Stepper(value: delaySeconds, in: ShootConfiguration.customDelayRange) {
                            LabeledContent("Delay", value: configuration.startDelay.shortLabel)
                        }
                    }
                }
                Section {
                    PresetChips(
                        options: ShootConfiguration.intervalPresets.map { ($0, $0 == .zero ? "Fastest" : $0.shortLabel) },
                        selection: configuration.interval,
                        isCustom: $customInterval
                    ) { configuration.interval = $0 }
                    if customInterval {
                        Stepper(value: intervalSeconds, in: ShootConfiguration.customIntervalRange, step: 0.5) {
                            LabeledContent("Interval", value: configuration.interval.shortLabel)
                        }
                    }
                } header: {
                    Text("Interval")
                } footer: {
                    Text("Time from one photo to the next. Very short intervals depend on the camera and are shown as “limited by device” when the hardware can’t keep up.")
                }
                Section("Number of shots") {
                    PresetChips(
                        options: ShootConfiguration.countPresets.map { ($0, $0.map(String.init) ?? "Unlimited") },
                        selection: configuration.shotCount,
                        isCustom: $customCount
                    ) { configuration.shotCount = $0 }
                    if customCount {
                        Stepper(value: shotCount, in: ShootConfiguration.customCountRange, step: 5) {
                            LabeledContent("Shots", value: "\(configuration.shotCount ?? 1)")
                        }
                    }
                }
            }
            .navigationTitle("Shoot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("shoot.configure.done")
                }
            }
        }
        .onAppear {
            customDelay = !ShootConfiguration.delayPresets.contains(configuration.startDelay)
            customInterval = !ShootConfiguration.intervalPresets.contains(configuration.interval)
            customCount = !ShootConfiguration.countPresets.contains(configuration.shotCount)
        }
    }

    private var delaySeconds: Binding<Int> {
        Binding(
            get: { max(1, Int(configuration.startDelay.totalSeconds.rounded())) },
            set: { configuration.startDelay = .seconds($0) }
        )
    }

    private var intervalSeconds: Binding<Double> {
        Binding(
            get: { max(0.5, configuration.interval.totalSeconds) },
            set: { configuration.interval = .milliseconds(Int(($0 * 1000).rounded())) }
        )
    }

    private var shotCount: Binding<Int> {
        Binding(
            get: { configuration.shotCount ?? 10 },
            set: { configuration.shotCount = $0 }
        )
    }
}

struct PresetChips<Value: Hashable>: View {
    let options: [(Value, String)]
    let selection: Value
    @Binding var isCustom: Bool
    let select: (Value) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    chip(option.1, selected: !isCustom && option.0 == selection) {
                        isCustom = false
                        select(option.0)
                    }
                }
                chip("Custom", selected: isCustom) { isCustom = true }
            }
            .padding(.vertical, 4)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(selected ? Color.yellow : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
