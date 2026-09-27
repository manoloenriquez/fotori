import SwiftUI
import UIKit

/// How the phone is physically mounted. The UI stays portrait-locked, but distance status
/// (countdown, shot count, done) rotates to read upright on a landscape tripod.
nonisolated enum MountOrientation: Equatable, Sendable {
    case portrait, portraitUpsideDown, landscapeLeft, landscapeRight

    /// Rotation that makes content upright for a viewer when the device is mounted this way.
    /// `landscapeLeft` = device top pointing left (home side right): content turns clockwise.
    var contentRotation: Angle {
        switch self {
        case .portrait: .zero
        case .portraitUpsideDown: .degrees(180)
        case .landscapeLeft: .degrees(90)
        case .landscapeRight: .degrees(-90)
        }
    }

    var isLandscape: Bool { self == .landscapeLeft || self == .landscapeRight }

    /// Face up / face down / unknown keep the previous value (a phone lying flat is still
    /// "however it was last held").
    static func from(_ device: UIDeviceOrientation) -> MountOrientation? {
        switch device {
        case .portrait: .portrait
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: nil
        }
    }
}

extension EnvironmentValues {
    /// Rotation that keeps camera glyphs and short labels upright on a landscape tripod.
    @Entry var mountRotation: Angle = .zero
}

@Observable
final class MountOrientationObserver {
    private(set) var orientation: MountOrientation = .portrait
    @ObservationIgnored private var token: NSObjectProtocol?

    func start() {
        guard token == nil else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        update(UIDevice.current.orientation)
        token = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(UIDevice.current.orientation) }
        }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }

    private func update(_ device: UIDeviceOrientation) {
        if let next = MountOrientation.from(device), next != orientation { orientation = next }
    }
}
