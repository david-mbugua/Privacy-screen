import Foundation
import CoreMotion
import Combine

/// View model that reads device motion and produces a smoothed privacy intensity (0...1)
/// based on how far the device is tilted away from head-on (pitch/roll).
final class MotionViewModel: ObservableObject {
    // Raw angles (radians)
    @Published var pitch: Double = 0
    @Published var roll: Double = 0

    /// Smoothed intensity 0...1 used by the UI to dim/blur the card
    @Published var intensity: Double = 0

    /// Whether device motion is available on this hardware
    @Published var isAvailable: Bool = false

    /// Whether the privacy effect is enabled by the user
    @Published var isEnabled: Bool = true

    /// Sensitivity multiplier (recommended range 0.5...2.5)
    @Published var sensitivity: Double = 1.0

    private let motionManager = CMMotionManager()
    private let queue = OperationQueue()

    // Tunables
    private let updateInterval: TimeInterval = 1.0 / 60.0 // ~60 Hz
    private let deadZone: Double = 0.15 // radians; small tilts ignored
    private let maxTilt: Double = 0.8   // radians; beyond this maps to full intensity
    private let lowPassAlpha: Double = 0.85 // higher -> more smoothing

    private var previousIntensity: Double = 0

    init() {
        queue.name = "MotionViewModel.DeviceMotionQueue"
        queue.qualityOfService = .userInteractive
        isAvailable = motionManager.isDeviceMotionAvailable
        motionManager.deviceMotionUpdateInterval = updateInterval
    }

    /// Start device motion updates.
    func start() {
        guard isAvailable else { return }
        // Avoid starting twice
        if motionManager.isDeviceMotionActive { return }

        motionManager.deviceMotionUpdateInterval = updateInterval
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] motion, error in
            guard let self = self else { return }
            if let motion = motion {
                // CoreMotion attitude: pitch (x-axis rotation), roll (y-axis rotation)
                let newPitch = motion.attitude.pitch // radians
                let newRoll = motion.attitude.roll   // radians

                // Compute a combined magnitude of tilt using Euclidean norm.
                let p = abs(newPitch)
                let r = abs(newRoll)
                let mag = sqrt(p*p + r*r)

                // Dead-zone: ignore very small tilts so device feels steady near head-on.
                var raw = (mag - self.deadZone) * self.sensitivity

                // Normalize and clamp to 0...1 relative to maxTilt.
                let clamped = min(max(raw / self.maxTilt, 0), 1)

                // Smoothstep easing to make the ramp-in/out feel natural.
                let eased = clamped * clamped * (3 - 2 * clamped)

                // Low-pass filter to reduce jitter; alpha closer to 1 means heavier smoothing.
                let filtered = self.lowPassAlpha * self.previousIntensity + (1 - self.lowPassAlpha) * eased
                self.previousIntensity = filtered

                DispatchQueue.main.async {
                    // Update published values on main thread for SwiftUI
                    self.pitch = newPitch
                    self.roll = newRoll
                    self.intensity = self.isEnabled ? filtered : 0
                }
            } else if let error = error {
                // If we encounter an error, stop updates to be safe.
                print("DeviceMotion error: \(error)")
                self.stop()
            }
        }
    }

    /// Stop device motion updates.
    func stop() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
    }

    /// Enable/disable effect (does not stop motion; just publishes zero intensity when disabled)
    func setEnabled(_ enabled: Bool) {
        DispatchQueue.main.async {
            self.isEnabled = enabled
            if !enabled {
                self.intensity = 0
            }
        }
    }
}
