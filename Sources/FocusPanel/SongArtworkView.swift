import AppKit
import SwiftUI

private typealias ArtworkState<Value> = SwiftUI.State<Value>

// Only track identity starts a flip. Artwork loading and playback polling do not.
struct SongArtworkView: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.trackID == rhs.trackID && lhs.artwork === rhs.artwork && lhs.isPlaying == rhs.isPlaying
    }
    let trackID: String
    let artwork: NSImage?
    var isPlaying: Bool = true
    var tint: Color = IslandPalette.musicAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ArtworkState private var displayed: NSImage?
    @ArtworkState private var outgoing: NSImage?
    @ArtworkState private var incoming: NSImage?
    @ArtworkState private var started: Date?
    @ArtworkState private var finishWork: DispatchWorkItem?
    private let duration = 0.56

    var body: some View {
        Group {
            if started == nil || reduceMotion {
                cover(displayed)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.16), lineWidth: 0.6))
                    .shadow(color: tint.opacity(isPlaying ? 0.34 : 0.10), radius: isPlaying ? 8 : 3, y: 3)
            } else {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
            let elapsed = started.map { timeline.date.timeIntervalSince($0) } ?? duration
            let t = min(1, max(0, elapsed / duration))
            let phase = t * t * (3 - 2 * t)
            let firstHalf = phase < 0.5
            let angle = started == nil || reduceMotion ? 0 : firstHalf ? -180 * phase : 180 * (1 - phase)
            cover(started == nil ? displayed : firstHalf ? outgoing : incoming)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.16), lineWidth: 0.6))
                .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                .scaleEffect(reduceMotion ? 1 : 1 - 0.04 * sin(.pi * phase))
                .shadow(color: tint.opacity(0.32), radius: 6, y: 3)
        }
            }
        }
        .scaleEffect(reduceMotion ? 1 : (isPlaying ? 1.0 : 0.91))
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.68), value: isPlaying)
        .frame(width: 48, height: 48)
        .accessibilityLabel("Album artwork")
        .onAppear { displayed = artwork; incoming = artwork }
        .onChange(of: trackID) { old, new in
            guard !old.isEmpty, !new.isEmpty, !reduceMotion else { incoming = artwork; settle(); return }
            finishWork?.cancel()
            // A fast skip starts from whichever face was actually visible.
            if let started {
                outgoing = Date().timeIntervalSince(started) < duration / 2 ? outgoing : incoming
            } else { outgoing = displayed }
            incoming = artwork
            started = Date()
            let work = DispatchWorkItem { settle() }
            finishWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
        .onChange(of: artwork) { _, new in
            incoming = new
            if started == nil { displayed = new }
        }
        .onChange(of: reduceMotion) { _, reduced in if reduced { incoming = artwork; settle() } }
        .onDisappear {
            finishWork?.cancel(); finishWork = nil; started = nil
            displayed = nil; outgoing = nil; incoming = nil
        }
    }

    private func settle() {
        finishWork?.cancel(); finishWork = nil
        displayed = incoming; outgoing = nil; started = nil
    }

    @ViewBuilder private func cover(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                LinearGradient(colors: [tint.opacity(0.28), IslandPalette.inset], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: 20, weight: .medium, design: .rounded))
                    .foregroundStyle(tint.opacity(0.95))
            }
        }
    }
}
