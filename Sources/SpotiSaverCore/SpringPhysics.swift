import AppKit
import CoreGraphics
import Foundation

/// Analytic damped harmonic oscillator spring matching Halbinsel's `NotchSpring` math.
/// Evaluates exact position and velocity at any elapsed time without Euler integration drift.
public struct SpringResponse: Equatable, Sendable {
    public let frequency: Double
    public let damping: Double

    public init(frequency: Double, damping: Double) {
        self.frequency = max(0.1, frequency)
        self.damping = max(0.05, damping)
    }

    /// Smooth, weighty Apple-style card flip: brisk launch with buttery near-critical deceleration.
    public static let tileFlip = SpringResponse(frequency: 6.4, damping: 0.94)
    /// Tactile spring lift during tile turn.
    public static let tileLift = SpringResponse(frequency: 10.5, damping: 0.88)
    /// Crisp Apple Music-esque scale pop on arrival.
    public static let tilePop = SpringResponse(frequency: 9.2, damping: 0.86)
    /// Critically damped settle for calm returns.
    public static let tileSettle = SpringResponse(frequency: 12.0, damping: 1.0)

    public struct Sample: Sendable {
        public let position: Double
        public let velocity: Double
    }

    /// Evaluates unit step response from 0 to 1 at `time >= 0`.
    public func unitStep(at time: Double) -> Sample {
        let t = max(0, time)
        let w0 = frequency
        let zeta = damping
        let decay = exp(-zeta * w0 * t)

        if abs(zeta - 1.0) < 1e-4 {
            // Critically damped
            let pos = 1.0 - decay * (1.0 + w0 * t)
            let vel = decay * w0 * w0 * t
            return Sample(position: pos, velocity: vel)
        } else if zeta < 1.0 {
            // Underdamped
            let wd = w0 * sqrt(1.0 - zeta * zeta)
            let cosT = cos(wd * t)
            let sinT = sin(wd * t)
            let ratio = (zeta * w0) / wd
            let pos = 1.0 - decay * (cosT + ratio * sinT)
            let vel = decay * ((w0 * w0) / wd) * sinT
            return Sample(position: pos, velocity: vel)
        } else {
            // Overdamped
            let root = w0 * sqrt(zeta * zeta - 1.0)
            let r1 = -zeta * w0 + root
            let r2 = -zeta * w0 - root
            let c1 = r2 / (r2 - r1)
            let c2 = -r1 / (r2 - r1)
            let e1 = exp(r1 * t)
            let e2 = exp(r2 * t)
            let pos = 1.0 - (c1 * e1 + c2 * e2)
            let vel = -(c1 * r1 * e1 + c2 * r2 * e2)
            return Sample(position: pos, velocity: vel)
        }
    }

    public func isSettled(at time: Double, sample: Sample) -> Bool {
        time >= 0.25 && abs(1.0 - sample.position) < 0.00025 && abs(sample.velocity) < 0.0025
    }
}

@MainActor
public enum MotionPreference {
    public static var reduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public static func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}

public extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
