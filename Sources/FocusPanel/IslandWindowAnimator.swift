import AppKit
import QuartzCore
import SwiftUI

// Exact critically damped integration: frame-rate independent, with velocity
// retained when the user reverses a hover midway through the animation.
struct DampedScalar {
    var value: Double
    var velocity = 0.0
    var target: Double

    mutating func step(_ delta: Double, frequency: Double = 20, damping: Double = 1) {
        if damping < 1 {
            let rate = frequency * max(0.1, damping)
            let oscillation = sqrt(frequency * frequency - rate * rate)
            let displacement = value - target
            let coefficient = (velocity + rate * displacement) / oscillation
            let angle = oscillation * delta
            let decay = exp(-rate * delta)
            let position = displacement * cos(angle) + coefficient * sin(angle)
            value = target + decay * position
            velocity = decay * (-rate * position + oscillation * (-displacement * sin(angle) + coefficient * cos(angle)))
            return
        }
        let displacement = value - target
        let impulse = velocity + frequency * displacement
        let decay = exp(-frequency * delta)
        value = target + (displacement + impulse * delta) * decay
        velocity = (velocity - frequency * impulse * delta) * decay
    }
}

// A velocity-aware cubic reaches its exact endpoint in finite time. Unlike
// exponential settling it cannot leave a subpixel closing tail behind the notch.
struct FiniteClosingMotion {
    static let duration = 0.28
    let start: Double
    let target: Double
    let velocity: Double

    init(_ state: DampedScalar) {
        start = state.value; target = state.target
        let limit = 3 * abs(target - start) / Self.duration
        velocity = min(limit, max(-limit, state.velocity))
    }

    func sample(_ elapsed: Double) -> DampedScalar {
        guard elapsed < Self.duration else { return DampedScalar(value: target, velocity: 0, target: target) }
        let t = max(0, elapsed / Self.duration)
        let t2 = t * t
        let t3 = t2 * t
        let tangent = velocity * Self.duration
        let value = (2 * t3 - 3 * t2 + 1) * start + (t3 - 2 * t2 + t) * tangent + (-2 * t3 + 3 * t2) * target
        let speed = ((6 * t2 - 6 * t) * start + (3 * t2 - 4 * t + 1) * tangent + (-6 * t2 + 6 * t) * target) / Self.duration
        return DampedScalar(value: value, velocity: speed, target: target)
    }
}

@MainActor
final class IslandWindowAnimator: NSObject {
    private weak var panel: NSPanel?
    private var link: CADisplayLink?
    private var lastTime = 0.0
    private var opening = false
    private var closingMotions: [FiniteClosingMotion] = []
    private var closingStarted = 0.0
    private var compactHeight: CGFloat = 38
    private var values: [DampedScalar] = []
    private var updatePresentation: ((NSRect, CGFloat, Bool) -> Void)?
    private(set) var presentationFrame: NSRect = .zero

    func move(panel: NSPanel, to frame: NSRect, reveal: CGFloat, animated: Bool,
              updatePresentation: @escaping (NSRect, CGFloat, Bool) -> Void) {
        self.panel = panel
        self.updatePresentation = updatePresentation
        opening = reveal > 0.5
        if !opening { compactHeight = frame.height }
        let targets = [frame.midX, frame.maxY, frame.width, frame.height, reveal].map(Double.init)
        if values.isEmpty {
            values = [panel.frame.midX, panel.frame.maxY, panel.frame.width, panel.frame.height, 0].map {
                DampedScalar(value: Double($0), target: Double($0))
            }
        }
        for index in values.indices { values[index].target = targets[index] }
        guard animated else {
            stop()
            for index in values.indices { values[index].value = targets[index]; values[index].velocity = 0 }
            presentationFrame = frame
            panel.setFrame(frame, display: false)
            updatePresentation(frame, reveal, true)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            return
        }
        closingMotions = opening ? [] : values.map(FiniteClosingMotion.init)
        closingStarted = CACurrentMediaTime()
        // Keep the native window stable while the visible island morphs inside
        // it. Resizing NSHostingView on every display frame causes close stutter.
        // Reserve room below the target for the opening spring's small overshoot.
        // The top edge remains anchored to the menu bar and camera band.
        let allowance: CGFloat = 40
        let padded = NSRect(x: frame.minX - 12, y: frame.minY - allowance,
                            width: frame.width + 24, height: frame.height + allowance)
        let canvas = panel.frame.union(padded)
        if panel.frame != canvas { panel.setFrame(canvas, display: false) }
        let current = NSRect(x: values[0].value - values[2].value / 2, y: values[1].value - max(Double(compactHeight), values[3].value),
                             width: values[2].value, height: max(Double(compactHeight), values[3].value))
        presentationFrame = current
        updatePresentation(current, CGFloat(min(1, max(0, values[4].value))), false)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        if link == nil {
            lastTime = CACurrentMediaTime()
            let displayLink = panel.displayLink(target: self, selector: #selector(tick(_:)))
            displayLink.add(to: .main, forMode: .common)
            link = displayLink
        }
    }

    @objc private func tick(_ sender: CADisplayLink) {
        guard panel != nil else { stop(); return }
        let now = CACurrentMediaTime()
        let delta = min(0.05, max(1.0 / 240, now - lastTime))
        lastTime = now
        let closingElapsed = now - closingStarted
        if opening {
            for index in values.indices {
                values[index].step(delta, frequency: 23, damping: index == 2 || index == 3 ? 0.73 : 1)
            }
        } else {
            for index in values.indices { values[index] = closingMotions[index].sample(closingElapsed) }
        }
        let settled = opening ? values.enumerated().allSatisfy { index, state in
            abs(state.value - state.target) < (index == 4 ? 0.001 : 0.1)
                && abs(state.velocity) < (index == 4 ? 0.01 : 1)
        } : closingElapsed >= FiniteClosingMotion.duration
        if settled {
            for index in values.indices { values[index].value = values[index].target; values[index].velocity = 0 }
        }
        let frame = NSRect(x: values[0].value - values[2].value / 2, y: values[1].value - max(Double(compactHeight), values[3].value),
                           width: values[2].value, height: max(Double(compactHeight), values[3].value))
        presentationFrame = frame
        // Shrink the transparent native canvas only after the visible island has
        // reached its endpoint. Until then, all geometry changes stay in SwiftUI.
        if settled {
            // Do not paint the smaller hosting view using the old canvas offset.
            // Publish the rebased geometry and complete layout before displaying.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel?.setFrame(frame, display: false)
            updatePresentation?(frame, CGFloat(min(1, max(0, values[4].value))), true)
            panel?.contentView?.layoutSubtreeIfNeeded()
            panel?.displayIfNeeded()
            CATransaction.commit()
            stop()
        } else {
            updatePresentation?(frame, CGFloat(min(1, max(0, values[4].value))), false)
        }
    }

    private func stop() { link?.invalidate(); link = nil }
}

struct PlaybackEqualizer: View {
    let isPlaying: Bool
    var tint: Color = IslandPalette.musicAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying || reduceMotion)) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                for index in 0..<4 {
                    let wave = 0.5 + 0.5 * sin(time * (4.2 + Double(index) * 0.45) + Double(index) * 1.7)
                    let height = reduceMotion || !isPlaying ? [5.0, 10, 13, 7][index] : 3 + 10 * wave
                    let rect = CGRect(x: Double(index) * 3.7, y: (size.height - height) / 2, width: 2, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(tint.opacity(0.92)))
                }
            }
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

// Mounted only during a transition; there is no idle animation timer.
struct MusicTransitionGlow: View {
    let until: Date
    var duration: TimeInterval = 5
    var tint: Color = IslandPalette.musicAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let remaining = until.timeIntervalSince(timeline.date)
                let elapsed = duration - remaining
                func smooth(_ value: Double) -> Double {
                    let t = max(0, min(1, value))
                    return t * t * (3 - 2 * t)
                }
                let fade = reduceMotion ? 0.75 : smooth(elapsed / 0.5) * smooth(remaining / 1)
                let phase = reduceMotion ? 0 : elapsed * 2.4
                let edgeTint = tint
                let white = IslandPalette.accent
                let left: CGFloat = 12
                let span = max(0, size.width - 2 * left)
                let centerY = size.height * 0.53
                let start = CGPoint(x: left, y: centerY)
                let end = CGPoint(x: left + span, y: centerY)
                let gradient = Gradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: edgeTint, location: 0.14),
                    .init(color: white, location: 0.5),
                    .init(color: edgeTint, location: 0.86),
                    .init(color: .clear, location: 1)
                ])
                let shading = GraphicsContext.Shading.linearGradient(gradient, startPoint: start, endPoint: end)
                var paths: [Path] = []
                var contours: [[CGPoint]] = []
                for strand in 0..<2 {
                    var path = Path()
                    var points: [CGPoint] = []
                    for step in 0...80 {
                        let u = Double(step) / 80
                        // Both strands meet smoothly at the ends: no chopped
                        // line caps or visible discontinuity along the ribbon.
                        let taper = pow(sin(.pi * u), 2)
                        let y = centerY + sin(u * .pi * 3 - phase + Double(strand) * .pi) * 2.3 * taper
                        let point = CGPoint(x: left + span * u, y: y)
                        points.append(point)
                        if step == 0 { path.move(to: point) }
                        else { path.addLine(to: point) }
                    }
                    paths.append(path)
                    contours.append(points)
                }
                var base = context
                base.opacity = fade
                var ribbon = Path()
                ribbon.addLines(contours[0] + contours[1].reversed())
                ribbon.closeSubpath()
                var fill = base
                fill.opacity *= 0.16
                fill.fill(ribbon, with: shading)
                var glow = base
                glow.opacity *= 0.28
                glow.addFilter(.blur(radius: 2))
                for path in paths {
                    glow.stroke(path, with: shading, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    base.stroke(path, with: shading, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

// The bottom edge stretches through a shallow arc while the shoulders round.
// Its top edge is always straight and stays anchored to the camera band.
struct LiquidIslandShape: Shape {
    var reveal: CGFloat
    var animatableData: CGFloat {
        get { reveal }
        set { reveal = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let progress = min(1, max(0, reveal))
        let radius = min(9 + 21 * progress, min(rect.width / 2, rect.height / 2))
        let sag = min(5, rect.height * 0.08) * sin(.pi * progress)
        let bottom = rect.maxY - sag
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: bottom - radius))
        path.addCurve(to: CGPoint(x: rect.maxX - radius, y: bottom),
                      control1: CGPoint(x: rect.maxX, y: bottom - radius * 0.4),
                      control2: CGPoint(x: rect.maxX - radius * 0.4, y: bottom))
        path.addCurve(to: CGPoint(x: rect.minX + radius, y: bottom),
                      control1: CGPoint(x: rect.midX + rect.width * 0.15, y: bottom + sag * 1.3333),
                      control2: CGPoint(x: rect.midX - rect.width * 0.15, y: bottom + sag * 1.3333))
        path.addCurve(to: CGPoint(x: rect.minX, y: bottom - radius),
                      control1: CGPoint(x: rect.minX + radius * 0.4, y: bottom),
                      control2: CGPoint(x: rect.minX, y: bottom - radius * 0.4))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
