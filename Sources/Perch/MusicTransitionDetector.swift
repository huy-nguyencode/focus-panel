import Foundation

// Detect observed track changes, including a brief empty snapshot between songs.
// This deliberately does not claim to detect AutoMix's audio-overlap interval.
struct MusicTransitionDetector {
    private var previousID = ""
    private var lastPlaying = -Double.infinity

    mutating func observe(trackID: String, playing: Bool, now: TimeInterval,
                          manualInteraction: TimeInterval) -> Bool {
        guard !trackID.isEmpty else { return false }
        let changed = !previousID.isEmpty && previousID != trackID
        let continuous = now - lastPlaying < 10
        previousID = trackID
        if playing { lastPlaying = now }
        return changed && playing && continuous && now - manualInteraction > 8
    }
}

// An estimate for the visual lead-in, not a signal from AutoMix.
enum MusicTransitionTiming {
    static let leadIn: TimeInterval = 5
    static let effectDuration: TimeInterval = leadIn + 2
    static func leadInDelay(duration: Double, position: Double) -> TimeInterval? {
        guard duration.isFinite, position.isFinite,
              (30...86_400).contains(duration), position >= 0, position < duration else { return nil }
        return max(0, duration - position - leadIn)
    }
}
