import Foundation

@main struct MotionChecks {
    static func main() {
        for rate in [30.0, 60, 120] {
            var opening = DampedScalar(value: 0, target: 1)
            var previous = opening.value
            for _ in 0..<Int(rate) {
                opening.step(1 / rate)
                precondition(opening.value >= previous && opening.value <= 1, "Opening must settle without bounce")
                previous = opening.value
            }
            precondition(abs(opening.value - 1) < 0.000001, "Frame-rate independent opening")
            var reversal = DampedScalar(value: 0, target: 1)
            for _ in 0..<Int(rate / 10) { reversal.step(1 / rate) }
            let velocity = reversal.velocity
            reversal.target = 0
            precondition(reversal.velocity == velocity, "Retargeting must retain momentum")
            for _ in 0..<Int(rate) { reversal.step(1 / rate) }
            precondition(reversal.value.isFinite && abs(reversal.value) < 0.000001, "Reversal must settle")
            var resizing = DampedScalar(value: 42, target: 254)
            for _ in 0..<Int(rate) { resizing.step(1 / rate) }
            precondition(abs(resizing.value - 254) < 0.001, "Window endpoint must be exact within tolerance")
        }
        for rate in [30.0, 60, 120] {
            var spring = DampedScalar(value: 38, target: 392)
            var maximum = spring.value
            for _ in 0..<Int(rate) {
                spring.step(1 / rate, frequency: 23, damping: 0.78)
                maximum = max(maximum, spring.value)
            }
            precondition(maximum > 392 && maximum < 404, "Opening bounce must be subtle and fit the reserved canvas")
            precondition(abs(spring.value - 392) < 0.001)
            spring.target = 38
            for _ in 0..<Int(rate) { spring.step(1 / rate, frequency: 25) }
            precondition(abs(spring.value - 38) < 0.001, "Closing must settle cleanly after a bouncy open")
            var interrupted = DampedScalar(value: 38, target: 392)
            for _ in 0..<Int(rate / 10) { interrupted.step(1 / rate, frequency: 23, damping: 0.78) }
            interrupted.target = 38
            for _ in 0..<Int(rate) { interrupted.step(1 / rate, frequency: 25) }
            precondition(interrupted.value.isFinite && abs(interrupted.value - 38) < 0.001)
        }
        for rate in [30.0, 60, 120] {
            var liquid = DampedScalar(value: 38, target: 392)
            var peak = 38.0
            for _ in 0..<Int(rate) {
                liquid.step(1 / rate, frequency: 21, damping: 0.73)
                peak = max(peak, liquid.value)
            }
            precondition(peak > 392 && peak < 432, "Liquid opening must fit the reserved canvas")
            precondition(abs(liquid.value - 392) < 0.001)
            liquid.target = 38
            for _ in 0..<Int(rate) { liquid.step(1 / rate, frequency: 24, damping: 0.9) }
            precondition(abs(liquid.value - 38) < 0.001, "Liquid close must settle")
        }
        for rate in [30.0, 60, 120] {
            var width = DampedScalar(value: 240, target: 380)
            var peak = 240.0
            for _ in 0..<Int(rate) {
                width.step(1 / rate, frequency: 26, damping: 0.86)
                peak = max(peak, width.value)
            }
            precondition(peak > 380 && peak < 392, "Centered width bounce must stay within the horizontal canvas allowance")
            precondition(abs(width.value - 380) < 0.001)
        }
        for rate in [30.0, 60, 120] {
            for endpoints in [(208.0, 380.0), (38.0, 392.0)] {
                var axis = DampedScalar(value: endpoints.0, target: endpoints.1)
                var peak = axis.value
                for _ in 0..<Int(rate) {
                    axis.step(1 / rate, frequency: 23, damping: 0.73)
                    peak = max(peak, axis.value)
                }
                precondition(peak > endpoints.1 && peak < endpoints.1 + 20, "Both axes need visible, bounded opening bounce")
                axis.target = endpoints.0
                for _ in 0..<Int(rate) { axis.step(1 / rate, frequency: 25, damping: 0.82) }
                precondition(abs(axis.value - endpoints.0) < 0.001, "Both axes must settle after elastic closing")
            }
        }
        for rate in [30.0, 60, 120] {
            var closing = DampedScalar(value: 392, target: 38)
            var previous = closing.value
            for _ in 0..<Int(rate) {
                closing.step(1 / rate, frequency: 25, damping: 1)
                precondition(closing.value <= previous && closing.value >= 38,
                             "Closing must not cross the notch-height floor and rebound")
                previous = closing.value
            }
            precondition(abs(closing.value - 38) < 0.001)
        }
        for rate in [30.0, 60, 120] {
            let close = FiniteClosingMotion(DampedScalar(value: 392, target: 37.5))
            var previous = 392.0
            for frame in 0...Int(ceil(rate * FiniteClosingMotion.duration)) {
                let state = close.sample(Double(frame) / rate)
                precondition(state.value <= previous && state.value >= 37.5)
                previous = state.value
            }
            let end = close.sample(FiniteClosingMotion.duration)
            precondition(end.value == 37.5 && end.velocity == 0, "Close must finish exactly with no spring tail")
            let interrupted = FiniteClosingMotion(DampedScalar(value: 180, velocity: 500, target: 37.5))
            precondition(abs(interrupted.sample(0).velocity - 500) < 0.000001, "A reversed opening retains safe initial momentum")
            precondition(interrupted.sample(0.28).value == 37.5)
        }
        print("Spring checks passed at 30, 60, and 120 Hz, including mid-animation reversal.")
    }
}
