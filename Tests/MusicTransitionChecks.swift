import Foundation

@main struct MusicTransitionChecks {
    static func main() {
        var detector = MusicTransitionDetector()
        precondition(!detector.observe(trackID: "A", playing: true, now: 0, manualInteraction: -100))
        precondition(!detector.observe(trackID: "", playing: false, now: 2, manualInteraction: -100))
        precondition(detector.observe(trackID: "B", playing: true, now: 3, manualInteraction: -100), "A transient empty snapshot must not hide a transition")
        precondition(!detector.observe(trackID: "B", playing: true, now: 4, manualInteraction: -100), "Repeated metadata must not restart the animation")
        precondition(!detector.observe(trackID: "C", playing: true, now: 5, manualInteraction: 4), "Local skips should not pretend to be automatic transitions")
        precondition(!detector.observe(trackID: "D", playing: true, now: 30, manualInteraction: -100), "A later playback session must not animate as continuous playback")
        precondition(detector.observe(trackID: "E", playing: true, now: 33, manualInteraction: -100))
        precondition(MusicTransitionTiming.leadInDelay(duration: 200, position: 190) == 5,
                     "Visual should begin five seconds before the reported end")
        precondition(MusicTransitionTiming.leadInDelay(duration: 200, position: 195) == 0,
                     "Entering the lead-in window should start immediately")
        precondition(MusicTransitionTiming.leadInDelay(duration: 0, position: 0) == nil)
        precondition(MusicTransitionTiming.leadInDelay(duration: .infinity, position: 0) == nil)
        precondition(MusicTransitionTiming.leadInDelay(duration: 200, position: 200) == nil,
                     "Ended/live/invalid tracks must not schedule a prediction")
        print("Music transition checks passed: first launch, empty snapshots, deduplication, manual skips and playback gaps.")
    }
}
