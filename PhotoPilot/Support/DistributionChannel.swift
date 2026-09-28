import Foundation
import StoreKit

/// Where this build came from. TestFlight builds get a Beta section in Settings so testers can
/// turn on features that stay hidden in App Store builds until they are signed off.
nonisolated enum DistributionChannel: Sendable, Equatable {
    case appStore, testFlight, development

    /// `AppTransaction.environment` is `.sandbox` for TestFlight and `.xcode` for local builds.
    static func current() async -> DistributionChannel {
        #if DEBUG
        return .development
        #else
        guard let result = try? await AppTransaction.shared else { return .appStore }
        switch result {
        case .verified(let transaction), .unverified(let transaction, _):
            switch transaction.environment {
            case .sandbox: return .testFlight
            case .xcode: return .development
            default: return .appStore
            }
        }
        #endif
    }
}
