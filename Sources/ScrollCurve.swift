// ScrollCurve.swift — Velocity-based acceleration for raw HID tick counts.
//
// Each HID report feeds `scale(ticks:, now:)` which returns a fractional
// pixel delta. Velocity is measured over a trailing time window (see
// `windowSec`). Slow input (≤ `threshold` ticks/sec) is passed through 1:1;
// faster input gets amplified by a power curve, capped at `maxMultiplier`.
//
// To tune feel: edit the stored-property defaults, or tweak whichever
// `ScrollCurve` instance the call site owns. To try a different curve
// shape entirely, replace the body of `multiplier(for:)`.

import Foundation

struct ScrollCurve {
    enum Mode {
        case velocity
        case linear
    }

    // Scaling mode. Velocity (default) runs the full acceleration curve.
    // Linear returns `ticks * linearGain` with no velocity tracking.
    var mode: Mode = .velocity

    // Multiplier applied in linear mode. 1.0 = 1 tick per pixel (100%).
    // Range is clamped by the UI to 0.01..5.0 (1%..500%).
    var linearGain: Double = 1.0

    // Ticks/sec at or below this are treated as 1:1. Raising the threshold
    // widens the "slow = precise" zone; lowering it makes the curve kick
    // in sooner.
    var threshold: Double = 40.0

    // Curve steepness above threshold. 1.0 = linear, 2.0 = quadratic.
    // Higher values make a small speed increase produce a big amplification.
    var exponent: Double = 1.5

    // Hard ceiling on amplification so a fast spin doesn't teleport the view.
    var maxMultiplier: Double = 12.0

    // Velocity is total ticks seen in the trailing window, divided by the
    // window length. Unlike a per-report |ticks|/dt estimate, this can't be
    // spiked by two reports arriving close together (BLE batching, encoder
    // jitter against USB polling): the estimate is bounded by the ticks that
    // actually happened. Longer = steadier but slower to ramp up and down;
    // shorter = more responsive but noisier. Samples older than the window
    // drop out, so an idle gap resets velocity to zero on its own.
    // 150 ms: at slow speeds (~30 ticks/s) the window holds ~4–5 ticks, so
    // one early tick barely moves the estimate; a fast spin still reaches
    // 5× within ~85 ms. 80 ms left a visible 1.4× bump per jittered tick.
    var windowSec: Double = 0.15

    private struct Sample {
        let time: TimeInterval
        let ticks: Int
    }
    private var samples: [Sample] = []

    // Returns a fractional pixel delta for this report's tick count.
    // `now` is a monotonic timestamp in seconds — ideally the HID report's
    // own arrival time, not the time the callback ran.
    // The caller owns sub-pixel accumulation and rounding.
    mutating func scale(ticks: Int, now: TimeInterval) -> Double {
        if ticks == 0 { return 0 }

        if mode == .linear {
            return Double(ticks) * linearGain
        }

        // Clock went backwards (shouldn't happen with a monotonic source):
        // drop history rather than compute a nonsense window.
        if let last = samples.last, now < last.time {
            samples.removeAll()
        }

        samples.append(Sample(time: now, ticks: abs(ticks)))
        let cutoff = now - windowSec
        while let first = samples.first, first.time <= cutoff {
            samples.removeFirst()
        }

        let windowTicks = samples.reduce(0) { $0 + $1.ticks }
        let velocity = Double(windowTicks) / windowSec

        return Double(ticks) * multiplier(for: velocity)
    }

    // Clear velocity state — call on device attach / transport switch so
    // stale timing from a previous session can't leak into the first tick.
    mutating func reset() {
        samples.removeAll()
    }

    // The curve. Replace the body to change feel.
    private func multiplier(for velocity: Double) -> Double {
        if velocity <= threshold { return 1.0 }
        let m = pow(velocity / threshold, exponent)
        return min(m, maxMultiplier)
    }
}
