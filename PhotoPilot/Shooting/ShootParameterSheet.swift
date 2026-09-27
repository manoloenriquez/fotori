import SwiftUI

/// Compact bottom sheet for one shoot value. Tapping an option applies it and
/// dismisses; "Custom" reveals a stepper.
struct ShootParameterSheet: View {
    @Environment(\.dismiss) private var dismiss
    let parameter: ShootParameter
    @Binding var configuration: ShootConfiguration

    @State private var isCustom = false

    private struct Option: Identifiable {
        let id = UUID()
        let title: String
        let apply: (inout ShootConfiguration) -> Void
        let isSelected: (ShootConfiguration) -> Bool
    }

    private var options: [Option] {
        switch parameter {
        case .delay:
            return ShootConfiguration.delayPresets.map { value in
                Option(title: value == .zero ? "Off" : value.shortLabel,
                       apply: { $0.startDelay = value }, isSelected: { $0.startDelay == value })
            }
        case .interval:
            return ShootConfiguration.intervalPresets.map { value in
                Option(title: value == .zero ? "Fast" : value.shortLabel,
                       apply: { $0.interval = value }, isSelected: { $0.interval == value })
            }
        case .shots:
            return ShootConfiguration.countPresets.map { value in
                Option(title: value.map { "\($0)" } ?? "Unlimited",
                       apply: { $0.shotCount = value }, isSelected: { $0.shotCount == value })
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(options) { option in
                        Button {
                            withAnimation(Theme.quick) {
                                option.apply(&configuration)
                                isCustom = false
                            }
                            Haptics.selection()
                            dismiss()
                        } label: {
                            HStack {
                                Text(option.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                if !isCustom, option.isSelected(configuration) {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Theme.brandAccent)
                                }
                            }
                            .frame(minHeight: Theme.touchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(!isCustom && option.isSelected(configuration) ? .isSelected : [])
                    }
                    Button {
                        withAnimation(Theme.quick) { isCustom = true }
                    } label: {
                        HStack {
                            Text("Custom").font(.body.weight(.medium)).foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if isCustom {
                                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.brandAccent)
                            }
                        }
                        .frame(minHeight: Theme.touchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Custom")
                    if isCustom {
                        customRow
                    }
                } footer: {
                    Text(parameter.footer)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.backgroundElevated)
            .navigationTitle(parameter.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("shoot.configure.done")
                }
            }
        }
        .presentationDetents([.height(parameter == .interval ? 520 : 440)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.backgroundElevated)
        .onAppear {
            isCustom = !options.contains { $0.isSelected(configuration) }
        }
    }

    @ViewBuilder
    private var customRow: some View {
        switch parameter {
        case .delay:
            Stepper(value: delaySeconds, in: ShootConfiguration.customDelayRange) {
                LabeledContent("Delay", value: configuration.startDelay.shortLabel)
            }
        case .interval:
            Stepper(value: intervalSeconds, in: ShootConfiguration.customIntervalRange, step: 0.5) {
                LabeledContent("Interval", value: configuration.interval.shortLabel)
            }
        case .shots:
            Stepper(value: shotCount, in: ShootConfiguration.customCountRange, step: 5) {
                LabeledContent("Shots", value: "\(configuration.shotCount ?? 10)")
            }
        }
    }

    private var delaySeconds: Binding<Int> {
        Binding(get: { max(1, Int(configuration.startDelay.totalSeconds.rounded())) },
                set: { configuration.startDelay = .seconds($0) })
    }

    private var intervalSeconds: Binding<Double> {
        Binding(get: { max(0.5, configuration.interval.totalSeconds) },
                set: { configuration.interval = .milliseconds(Int(($0 * 1000).rounded())) })
    }

    private var shotCount: Binding<Int> {
        Binding(get: { configuration.shotCount ?? 10 }, set: { configuration.shotCount = $0 })
    }
}
