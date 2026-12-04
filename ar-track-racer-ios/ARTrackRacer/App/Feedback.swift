import Foundation
#if os(iOS)
import CoreMotion
import UIKit
#endif

/// Vibration on the iPhone's Taptic Engine.
@MainActor final class Haptics {
    var enabled = true
    #if os(iOS)
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let note = UINotificationFeedbackGenerator()
    #endif
    func play(_ h: Haptic) {
        guard enabled else { return }
        #if os(iOS)
        switch h {
        case .light: light.impactOccurred()
        case .medium: medium.impactOccurred()
        case .heavy: heavy.impactOccurred()
        case .success: note.notificationOccurred(.success)
        case .error: note.notificationOccurred(.error)
        }
        #endif
    }
}

/// Tilt steering from the gyroscope / accelerometer.
@MainActor final class Tilt {
    #if os(iOS)
    private let mm = CMMotionManager()
    #endif
    private(set) var running = false
    var value: Float? {
        #if os(iOS)
        guard running, let g = mm.deviceMotion?.gravity else { return nil }
        let landscape = UIDevice.current.orientation.isLandscape
        let raw = landscape ? Float(g.y) * (UIDevice.current.orientation == .landscapeLeft ? 1 : -1) : Float(g.x)
        var v = clampf(-raw * 2.6, -1, 1)
        if abs(v) < 0.08 { v = 0 }
        return v
        #else
        return nil
        #endif
    }
    func start() {
        #if os(iOS)
        guard !running, mm.isDeviceMotionAvailable else { return }
        mm.deviceMotionUpdateInterval = 1 / 60
        mm.startDeviceMotionUpdates()
        running = true
        #endif
    }
    func stop() {
        #if os(iOS)
        mm.stopDeviceMotionUpdates()
        #endif
        running = false
    }
}
