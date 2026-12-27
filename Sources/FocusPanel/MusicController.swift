import AppKit
import ScriptingBridge
import SwiftUI
import ImageIO

// These selectors match the scripting dictionary shipped with Apple Music.
@objc private protocol MusicApplicationAPI {
    @objc optional var playerState: UInt32 { get }
    @objc optional var playerPosition: Double { get }
    @objc optional var shuffleEnabled: Bool { get }
    @objc optional var songRepeat: UInt32 { get }
    @objc optional func setShuffleEnabled(_ enabled: Bool)
    @objc optional func setPlayerPosition(_ position: Double)
    @objc optional func setSongRepeat(_ mode: UInt32)
    @objc optional var currentTrack: SBObject { get }
    @objc optional func playpause()
    @objc optional func previousTrack()
    @objc optional func sources() -> SBElementArray
    @objc optional func nextTrack()
}
extension SBApplication: MusicApplicationAPI {}

@objc private protocol MusicTrackAPI {
    @objc optional var favorited: Bool { get }
    @objc optional func setFavorited(_ favorite: Bool)
    @objc optional func duplicateTo(_ destination: SBObject) -> SBObject
    @objc optional var name: String { get }
    @objc optional var artist: String { get }
    @objc optional var album: String { get }
    @objc optional var persistentID: String { get }
    @objc optional var duration: Double { get }
    @objc optional var rawData: AnyObject { get }
    @objc optional var data: AnyObject { get }
    @objc optional func artworks() -> SBElementArray
}
extension SBObject: MusicTrackAPI {}

@objc private protocol MusicSourceAPI {
    @objc optional var kind: UInt32 { get }
    @objc optional func libraryPlaylists() -> SBElementArray
    @objc optional func tracks() -> SBElementArray
}
extension SBObject: MusicSourceAPI {}

enum MusicRepeatMode: UInt32 {
    case off = 0x6b52704f // kRpO
    case all = 0x6b416c6c // kAll
    case one = 0x6b527031 // kRp1

    var next: Self { self == .off ? .all : self == .all ? .one : .off }
    var label: String { self == .off ? "Off" : self == .all ? "All" : "One" }
}

enum MusicAction {
    case toggle, previous, next
    case favorite(Bool, trackID: String), addToLibrary(trackID: String)
    case shuffle(Bool), repeatMode(MusicRepeatMode), seek(Double)
}

private struct MusicSnapshot {
    var trackID = ""
    var favorited: Bool?
    var inLibrary: Bool?

    var playing = false
    var shuffleEnabled = false
    var repeatMode: MusicRepeatMode = .off
    var title = ""
    var artist = ""
    var album = ""
    var duration = 0.0
    var position = 0.0
    var artwork: CGImage?
    var errorCode: Int?
}

// All Apple events run on one serial queue, never on the UI thread. A slow or
// unresponsive Music process cannot interrupt the island's animation or timer.
private final class MusicWorker: NSObject, SBApplicationDelegate, @unchecked Sendable {
    private var bridge: SBApplication?
    private var processID: pid_t = 0
    private var lastError: NSError?
    private var trackKey = ""
    private var cached = MusicSnapshot()
    private var artworkRetry = 0
    private var metadataReads = 0
    private var lastLibraryCheck = Date.distantPast
    private var libraryAdds: [String: MusicLibraryConfirmation] = [:]
    private var libraryAliases: [String: String] = [:]

    func eventDidFail(_ event: UnsafePointer<AppleEvent>, withError error: Error) -> Any? {
        lastError = error as NSError
        return nil
    }

    private func application(processID: pid_t) -> SBApplication? {
        if bridge == nil || self.processID != processID {
            bridge?.delegate = nil
            bridge = SBApplication(processIdentifier: processID)
            bridge?.delegate = self
            bridge?.timeout = 120
            self.processID = processID
            libraryAdds.removeAll()
            libraryAliases.removeAll()
            trackKey = ""
            cached = MusicSnapshot()
            lastLibraryCheck = .distantPast
        }
        return bridge
    }

    // Commands return after the write, without waiting for metadata or artwork.
    func perform(processID: pid_t, action: MusicAction) -> Int? {
        autoreleasepool { () -> Int? in
            lastError = nil
            guard let bridge = application(processID: processID) else { return -600 }
            let api = bridge as MusicApplicationAPI
            switch action {
            case .toggle: api.playpause?()
            case .previous: api.previousTrack?()
            case .next: api.nextTrack?()
            case .shuffle(let enabled): api.setShuffleEnabled?(enabled)
            case .repeatMode(let mode): api.setSongRepeat?(mode.rawValue)
            case .seek(let position): api.setPlayerPosition?(position)
            case .favorite(let favorite, let expectedID):
                guard let track = api.currentTrack else { return -1728 }
                let trackAPI = track as MusicTrackAPI
                let actualID = (trackAPI.persistentID ?? "") + "\u{1f}" + (trackAPI.name ?? "")
                guard lastError == nil, actualID == expectedID else { return lastError?.code ?? -1728 }
                trackAPI.setFavorited?(favorite)
            case .addToLibrary(let expectedID):
                guard let track = api.currentTrack else { return -1728 }
                let trackAPI = track as MusicTrackAPI
                let actualID = (trackAPI.persistentID ?? "") + "\u{1f}" + (trackAPI.name ?? "")
                guard lastError == nil, actualID == expectedID else { return lastError?.code ?? -1728 }
                let persistentID = trackAPI.persistentID ?? ""
                guard let library = librarySource(api),
                      let present = membership(persistentID, source: library) else { return -1708 }
                if present {
                    cached.inLibrary = true
                    lastError = nil
                    return nil // Already added is success, never a duplicate request.
                }
                lastError = nil
                let result = trackAPI.duplicateTo?(library)
                let writeError = lastError?.code
                // A missing return object is not an Apple-event failure. Music
                // can accept the add before its library query catches up.
                if libraryAdds.count >= 32 {
                    libraryAdds.removeAll()
                    libraryAliases.removeAll()
                }
                if let result, let resultID = (result as MusicTrackAPI).persistentID, !resultID.isEmpty {
                    libraryAliases[persistentID] = resultID
                }
                lastError = nil
                libraryAdds[persistentID] = MusicLibraryConfirmation(
                    writeError: writeError, now: ProcessInfo.processInfo.systemUptime)
                lastLibraryCheck = .distantPast
                // Resolve asynchronously; never repeat the write or block this queue.
                return nil

            }
            return lastError?.code
        }
    }

    func confirmLibraryAdd(processID: pid_t, trackID: String) -> (pending: Bool, error: Int?) {
        guard let bridge = application(processID: processID),
              let id = trackID.split(separator: "\u{1f}", omittingEmptySubsequences: false).first.map(String.init),
              var confirmation = libraryAdds[id] else { return (false, nil) }
        let observed = librarySource(bridge).flatMap { membership(id, source: $0) }
        let resolution = confirmation.resolve(observed, now: ProcessInfo.processInfo.systemUptime)
        libraryAdds[id] = confirmation
        lastLibraryCheck = .distantPast
        return (resolution.pending, resolution.error)
    }

    private func librarySource(_ api: MusicApplicationAPI) -> SBObject? {
        guard let sources = api.sources?() else { return nil }
        return sources.prefix(16).compactMap { $0 as? SBObject }.first {
            ($0 as MusicSourceAPI).kind == 0x6b4c6962
        }
    }

    private func membership(_ persistentID: String, source: SBObject) -> Bool? {
        lastError = nil
        guard !persistentID.isEmpty,
              let library = (source as MusicSourceAPI).libraryPlaylists?().firstObject as? SBObject,
              let tracks = (library as MusicSourceAPI).tracks?() else { lastError = nil; return nil }
        // Scripting Bridge translates this equality predicate into a remote
        // whose-query; avoid fetching every track or matching ambiguous titles.
        let matches = tracks.filtered(using: NSPredicate(format: "persistentID == %@", persistentID))
        let failed = lastError != nil
        lastError = nil
        if !failed && !matches.isEmpty { return true }
        if let alias = libraryAliases[persistentID], alias != persistentID {
            let aliases = tracks.filtered(using: NSPredicate(format: "persistentID == %@", alias))
            let aliasFailed = lastError != nil
            lastError = nil
            if !aliasFailed && !aliases.isEmpty { return true }
        }
        return failed ? nil : false
    }

    func read(processID: pid_t, includeTrackActions: Bool) -> MusicSnapshot {
        autoreleasepool {
            lastError = nil
            guard let bridge = application(processID: processID) else { return MusicSnapshot(errorCode: -600) }
            let api = bridge as MusicApplicationAPI
            // Read the actual Music settings so changes made in Music stay in sync.
            let shuffle = includeTrackActions ? (api.shuffleEnabled ?? false) : cached.shuffleEnabled
            let repeatMode = MusicRepeatMode(rawValue: api.songRepeat ?? 0) ?? .off
            let state = api.playerState ?? 0
            if let lastError { return MusicSnapshot(errorCode: lastError.code) }
            // kPSS = stopped, kPSP = playing, kPSp = paused.
            guard state != 0x6b505353, state != 0 else {
                trackKey = ""
                cached = MusicSnapshot(shuffleEnabled: shuffle, repeatMode: repeatMode)
                return cached
            }
            guard let trackObject = api.currentTrack else { return MusicSnapshot() }
            let track = trackObject as MusicTrackAPI
            let title = track.name ?? ""
            if let lastError {
                return MusicSnapshot(errorCode: lastError.code == -1728 ? nil : lastError.code)
            }
            guard !title.isEmpty else { return MusicSnapshot() }
            let key = (track.persistentID ?? "") + "\u{1f}" + title
            metadataReads += 1
            let refreshMetadata = key != trackKey || metadataReads % 30 == 0
            let artist = refreshMetadata ? (track.artist ?? "") : cached.artist
            let album = refreshMetadata ? (track.album ?? "") : cached.album
            let changed = key != trackKey
            if changed {
                cached = MusicSnapshot()
                trackKey = key
                artworkRetry = 0
                lastLibraryCheck = .distantPast
            }
            cached.trackID = key
            cached.shuffleEnabled = shuffle
            cached.repeatMode = repeatMode
            cached.title = title
            cached.artist = artist
            cached.album = album
            cached.playing = state == 0x6b505350 || state == 0x6b505346 || state == 0x6b505352
            let duration = refreshMetadata ? (track.duration ?? 0) : cached.duration
            let position = api.playerPosition ?? 0
            if let lastError { return MusicSnapshot(errorCode: lastError.code) }
            // Some radio/stream tracks cannot expose favorite state. Do not let
            // that optional property turn a valid playback read into an error.
            if includeTrackActions {
                cached.favorited = track.favorited
                lastError = nil
            }
            if includeTrackActions && Date().timeIntervalSince(lastLibraryCheck) >= (cached.inLibrary == true ? 10 : 3) {
                lastLibraryCheck = Date()
                if let source = librarySource(api) { cached.inLibrary = membership(track.persistentID ?? "", source: source) }
                else { cached.inLibrary = nil }
                let id = track.persistentID ?? ""
                if var confirmation = libraryAdds[id] {
                    let resolution = confirmation.resolve(cached.inLibrary, now: ProcessInfo.processInfo.systemUptime)
                    libraryAdds[id] = confirmation
                    if resolution.accepted { cached.inLibrary = true }
                }
                lastError = nil
            }
            cached.duration = duration.isFinite ? max(0, duration) : 0
            cached.position = position.isFinite ? max(0, position) : 0
            if includeTrackActions && (changed || (cached.artwork == nil && artworkRetry % 10 == 0)) {
                if let art = track.artworks?().firstObject as? SBObject {
                    let artwork = art as MusicTrackAPI
                    // rawData can be an unevaluated SBObject, while data can be
                    // an NSImage or Apple-event descriptor. Decode all three.
                    cached.artwork = ArtworkDecoder.decode(artwork.rawData) ?? ArtworkDecoder.decode(artwork.data)
                }
                lastError = nil
            }
            if includeTrackActions { artworkRetry += 1 }
            return cached
        }
    }
    func releaseArtwork() {
        cached.artwork = nil
        artworkRetry = 0
    }

}

@MainActor
final class MusicController: ObservableObject {
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "musicEnabled")
    @Published private(set) var running = false
    @Published private(set) var trackID = ""
    @Published private(set) var playing = false
    @Published private(set) var favorited: Bool?
    @Published private(set) var inLibrary: Bool?
    @Published private(set) var libraryActionPending = false
    @Published var actionMessage: String?
    private var favoriteFeedback = MusicControlFeedback<Bool>()
    @Published private(set) var shuffleEnabled = false
    @Published private(set) var repeatMode: MusicRepeatMode = .off
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var duration = 0.0
    @Published private(set) var position = 0.0
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accentColor: Color? {
        didSet { themeChanged?(themeColor) }
    }
    var themeColor: Color { accentColor ?? IslandPalette.musicAccent }
    var themeChanged: ((Color) -> Void)?
    @Published private(set) var error: String?
    @Published private(set) var permissionDenied = false
    @Published private(set) var commandPending = false
    var trackTransition: ((TimeInterval) -> Void)?
    private var leadInWork: DispatchWorkItem?
    private var scheduledTrackID = ""
    private var scheduledEnd = Date.distantPast
    private var anticipatedTrackID = ""
    private var transitionVisibleUntil = Date.distantPast
    private var shuffleFeedback = MusicControlFeedback<Bool>()
    private var repeatFeedback = MusicControlFeedback<MusicRepeatMode>()
    private var revision = 0
    private var pendingCommands = 0
    private var lastManualTransport = Date.distantPast
    private var transitionDetector = MusicTransitionDetector()
    private var playerObservers: [NSObjectProtocol] = []
    private var applicationObservers: [NSObjectProtocol] = []
    private var playerNotificationWork: DispatchWorkItem?
    private var refreshAfterCurrent = false
    var playbackChanged: ((Bool) -> Void)?
    private let worker = MusicWorker()
    private let queue = DispatchQueue(label: "local.personal.music-events", qos: .userInitiated)
    private var polling: Timer?
    private var refreshing = false
    private var lastArtwork: CGImage?
    private var artworkReleaseWork: DispatchWorkItem?
    private var paneVisible = false

    init() {
        // Notifications are refresh hints only; all displayed values still come
        // from the Music process. Polling remains the compatibility fallback.
        for name in ["com.apple.Music.playerInfo", "com.apple.iTunes.playerInfo"] {
            let token = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                DispatchQueue.main.async { self?.playerChanged() }
            }
            playerObservers.append(token)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            applicationObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == "com.apple.Music" else { return }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.revision += 1
                    self.configurePolling()
                    self.refresh()
                }
            })
        }
        configurePolling()
        refresh()
    }

    deinit {
        polling?.invalidate()
        artworkReleaseWork?.cancel()
        playerNotificationWork?.cancel()
        leadInWork?.cancel()
        for token in playerObservers { DistributedNotificationCenter.default().removeObserver(token) }
        for token in applicationObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }

    private func playerChanged() {
        playerNotificationWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.enabled, !self.permissionDenied else { return }
            if self.refreshing { self.refreshAfterCurrent = true }
            else { self.refresh() }
        }
        playerNotificationWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func configurePolling() {
        polling?.invalidate()
        polling = nil
        guard enabled, !permissionDenied,
              !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty else { return }
        let timer = Timer(timeInterval: paneVisible ? 1 : 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = paneVisible ? 0.2 : 0.5
        polling = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func setVisible(_ visible: Bool) {
        guard paneVisible != visible else { return }
        paneVisible = visible
        artworkReleaseWork?.cancel()
        artworkReleaseWork = nil
        configurePolling()
        if visible { refresh() }
        else {
            // Keep artwork through the closing animation and quick tab changes.
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.paneVisible else { return }
                self.artwork = nil
                self.lastArtwork = nil
                self.artworkReleaseWork = nil
                self.queue.async { [worker = self.worker] in worker.releaseArtwork() }
            }
            artworkReleaseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        }
    }

    var hasTrack: Bool { !title.isEmpty }
    var progress: Double { duration > 0 ? min(1, max(0, position / duration)) : 0 }
    var elapsedText: String { Self.clock(position) }
    var durationText: String { duration > 0 ? Self.clock(duration) : "Live" }
    private static func clock(_ value: Double) -> String {
        let seconds = Int(min(315_360_000, max(0, value.isFinite ? value : 0)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    func connect() {
        enabled = true
        permissionDenied = false
        configurePolling()
        error = nil
        UserDefaults.standard.set(true, forKey: "musicEnabled")
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty {
            openMusic()
        } else {
            refresh()
        }
    }

    func openMusic() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") else {
            error = "Apple Music could not be found."
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    func refresh() {
        guard enabled, !refreshing, !commandPending, !permissionDenied else { return }
        guard let application = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first else {
            if running { running = false }
            apply(MusicSnapshot())
            return
        }
        if !running { running = true }
        refreshing = true
        let pid = application.processIdentifier
        let revision = self.revision
        let includeTrackActions = paneVisible
        queue.async { [weak self, worker] in
            let snapshot = worker.read(processID: pid, includeTrackActions: includeTrackActions)
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing = false
                guard revision == self.revision, !self.commandPending else {
                    self.refresh()
                    return
                }
                self.apply(snapshot)
                if self.refreshAfterCurrent {
                    self.refreshAfterCurrent = false
                    self.refresh()
                }
            }
        }
    }

    func command(_ command: String) {
        let action: MusicAction
        switch command {
        case "favorite":
            guard let favorited, !trackID.isEmpty else { return }
            action = .favorite(!favorited, trackID: trackID)
        case "library":
            guard !libraryActionPending, inLibrary == false, !trackID.isEmpty else { return }
            action = .addToLibrary(trackID: trackID)
        case "shuffle": action = .shuffle(!shuffleEnabled)
        case "repeat": action = .repeatMode(repeatMode.next)
        case "toggle": action = .toggle
        case "previous": action = .previous
        case "next": action = .next
        default: return
        }
        IslandHaptics.perform()
        send(action)
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, duration > 0 else { return }
        send(.seek(min(duration, max(0, seconds))))
    }

    private func send(_ action: MusicAction) {
        guard enabled, !permissionDenied, pendingCommands < 16,
              let application = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first else { return }
        revision += 1
        let commandID = revision
        pendingCommands += 1
        commandPending = true
        switch action {
        case .favorite(let value, _):
            favoriteFeedback.request(value, commandID: commandID)
            favorited = value
        case .addToLibrary: libraryActionPending = true; actionMessage = nil
        case .shuffle(let value):
            shuffleFeedback.request(value, commandID: commandID)
            shuffleEnabled = value
        case .repeatMode(let value):
            repeatFeedback.request(value, commandID: commandID)
            repeatMode = value
        case .seek(let value):
            cancelLeadIn()
            position = value; lastManualTransport = Date()
        case .previous, .next: cancelLeadIn(); lastManualTransport = Date()
        case .toggle:
            cancelLeadIn()
            playing.toggle()
            playbackChanged?(playing)
            lastManualTransport = Date()
        }
        let pid = application.processIdentifier
        queue.async { [weak self, worker] in
            let code = worker.perform(processID: pid, action: action)
            DispatchQueue.main.async {
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if case .addToLibrary(let id) = action {
                    if code == nil { self.finishLibraryAdd(processID: pid, trackID: id) }
                    else { self.libraryActionPending = false }
                }
                self.favoriteFeedback.completed(commandID: commandID, succeeded: code == nil, now: now)
                self.shuffleFeedback.completed(commandID: commandID, succeeded: code == nil, now: now)
                self.repeatFeedback.completed(commandID: commandID, succeeded: code == nil, now: now)
                self.pendingCommands -= 1
                self.commandPending = self.pendingCommands > 0
                if let code {
                    switch action {
                    case .favorite, .addToLibrary:
                        self.actionMessage = code == -1728
                            ? "The song changed or is unavailable. Try again on the current song."
                            : "Music couldn't update this song. You can try adding or favoriting it in Apple Music."
                    default: self.apply(MusicSnapshot(errorCode: code))
                    }
                }
                if !self.commandPending { self.refresh() }
            }
        }
    }

    private func finishLibraryAdd(processID: pid_t, trackID: String) {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
            .contains(where: { $0.processIdentifier == processID }) else {
            libraryActionPending = false
            return
        }
        queue.asyncAfter(deadline: .now() + 0.75) { [weak self, worker] in
            let result = worker.confirmLibraryAdd(processID: processID, trackID: trackID)
            DispatchQueue.main.async {
                guard let self else { return }
                if result.pending {
                    self.finishLibraryAdd(processID: processID, trackID: trackID)
                    return
                }
                self.libraryActionPending = false
                if self.trackID == trackID {
                    if result.error != nil {
                        self.actionMessage = "Music couldn't confirm this add. Check your library in Apple Music before trying again."
                    }
                }
                self.refresh()
            }
        }
    }

    private func apply(_ snapshot: MusicSnapshot) {
        if let code = snapshot.errorCode {
            let denied = code == -1743
            if permissionDenied != denied {
                permissionDenied = denied
                configurePolling()
            }
            error = permissionDenied
                ? "Allow Focus Panel to control Music in System Settings → Privacy & Security → Automation, then try again."
                : "Music isn't responding. Try again in a moment."
            return // An error snapshot contains no authoritative playback values.
        } else if error != nil { error = nil }
        if transitionDetector.observe(trackID: snapshot.trackID, playing: snapshot.playing,
                                      now: Date().timeIntervalSinceReferenceDate,
                                      manualInteraction: lastManualTransport.timeIntervalSinceReferenceDate) {
            if Date() >= transitionVisibleUntil {
                transitionVisibleUntil = Date().addingTimeInterval(5)
                trackTransition?(5)
            }
        }
        if trackID != snapshot.trackID {
            trackID = snapshot.trackID
            favoriteFeedback = MusicControlFeedback<Bool>()
        }
        let confirmedFavorite = snapshot.favorited.map {
            favoriteFeedback.reconcile($0, now: ProcessInfo.processInfo.systemUptime)
        }
        if favorited != confirmedFavorite { favorited = confirmedFavorite }
        if inLibrary != snapshot.inLibrary { inLibrary = snapshot.inLibrary }
        let wasPlaying = playing
        let now = ProcessInfo.processInfo.systemUptime
        let confirmedShuffle = shuffleFeedback.reconcile(snapshot.shuffleEnabled, now: now)
        let confirmedRepeat = repeatFeedback.reconcile(snapshot.repeatMode, now: now)
        if shuffleEnabled != confirmedShuffle { shuffleEnabled = confirmedShuffle }
        if repeatMode != confirmedRepeat { repeatMode = confirmedRepeat }
        if playing != snapshot.playing { playing = snapshot.playing }
        if title != snapshot.title { title = snapshot.title }
        if artist != snapshot.artist { artist = snapshot.artist }
        if album != snapshot.album { album = snapshot.album }
        if duration != snapshot.duration { duration = snapshot.duration }
        if position != snapshot.position { position = snapshot.position }
        if paneVisible && lastArtwork !== snapshot.artwork {
            lastArtwork = snapshot.artwork
            artwork = snapshot.artwork.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            accentColor = snapshot.artwork.flatMap(ArtworkColorExtractor.dominantColor(from:))
        } else if snapshot.title.isEmpty && accentColor != nil {
            accentColor = nil
        }
        if playing != wasPlaying { playbackChanged?(playing) }
        if !playing {
            leadInWork?.cancel()
            leadInWork = nil
            if wasPlaying { cancelLeadIn() }
        } else { scheduleLeadIn() }
    }

    private func cancelLeadIn() {
        leadInWork?.cancel()
        leadInWork = nil
        transitionVisibleUntil = .distantPast
        trackTransition?(0)
    }

    private func scheduleLeadIn() {
        guard playing, !trackID.isEmpty, repeatMode != .one,
              Date().timeIntervalSince(lastManualTransport) > 8,
              anticipatedTrackID != trackID,
              let delay = MusicTransitionTiming.leadInDelay(duration: duration, position: position) else {
            leadInWork?.cancel()
            leadInWork = nil
            return
        }
        let expectedID = trackID
        let expectedEnd = Date().addingTimeInterval(max(0, duration - position))
        if leadInWork != nil, scheduledTrackID == trackID,
           abs(expectedEnd.timeIntervalSince(scheduledEnd)) < 0.5 { return }
        leadInWork?.cancel()
        scheduledTrackID = trackID
        scheduledEnd = expectedEnd
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.playing, self.trackID == expectedID,
                  Date() < expectedEnd.addingTimeInterval(2),
                  Date().timeIntervalSince(self.lastManualTransport) > 8 else { return }
            self.anticipatedTrackID = expectedID
            self.transitionVisibleUntil = Date().addingTimeInterval(MusicTransitionTiming.effectDuration)
            self.trackTransition?(MusicTransitionTiming.effectDuration)
        }
        leadInWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

struct MusicPane: View {
    @ObservedObject var music: MusicController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var tint: Color { music.themeColor }

    var body: some View {
        Group {
            if !music.enabled {
                emptyState("Your music, close by", detail: "Connect Apple Music to show what's playing.", action: "Connect Apple Music") { music.connect() }
            } else if let error = music.error {
                emptyState("Apple Music", detail: error, action: "Try again") { music.connect() }
            } else if !music.running || !music.hasTrack {
                emptyState("Nothing playing", detail: "Choose a song in Apple Music.", action: "Open Apple Music") { music.openMusic() }
            } else {
                player
            }
        }.frame(height: 138)
        .alert("Apple Music", isPresented: Binding(get: { music.actionMessage != nil }, set: { if !$0 { music.actionMessage = nil } })) {
            Button("OK") { music.actionMessage = nil }
            Button("Open Music") { music.openMusic(); music.actionMessage = nil }
        } message: { Text(music.actionMessage ?? "") }
    }

    private var player: some View {
        VStack(spacing: 11) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(music.playing ? 0.28 : 0.10))
                        .frame(width: 56, height: 56)
                        .blur(radius: 14)
                        .allowsHitTesting(false)
                    SongArtworkView(trackID: music.trackID, artwork: music.artwork, isPlaying: music.playing, tint: tint).equatable()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(music.title).font(IslandType.title).lineLimit(1).help(music.title)
                    Text(music.artist.isEmpty ? music.album : music.artist)
                        .font(IslandType.caption).foregroundStyle(IslandPalette.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 1) {
                    Button { music.command("favorite") } label: {
                        Image(systemName: music.favorited == true ? "star.fill" : "star")
                            .font(.system(size: 12.5))
                            .foregroundStyle(music.favorited == true ? IslandPalette.favoriteGold : IslandPalette.secondary)
                            .symbolEffect(.bounce, value: (music.favorited == true) && !reduceMotion)
                            .frame(width: 24, height: 30)
                    }.disabled(music.favorited == nil)
                        .help(music.favorited == true ? "Remove favorite" : "Favorite song")
                        .accessibilityLabel("Favorite song").accessibilityValue(music.favorited == true ? "On" : "Off")
                    Button { music.command("library") } label: {
                        Group {
                            if music.libraryActionPending || music.inLibrary == nil {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: music.inLibrary == true ? "checkmark" : "plus")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(music.inLibrary == true ? IslandPalette.successMint : IslandPalette.secondary)
                                    .symbolEffect(.bounce, value: (music.inLibrary == true) && !reduceMotion)
                            }
                        }.frame(width: 24, height: 30)
                    }.disabled(music.libraryActionPending || music.inLibrary != false)
                        .help(music.inLibrary == true ? "In your library" : "Add to library")
                        .accessibilityLabel(music.inLibrary == true ? "In your library" : "Add to library")
                }
                Button { music.openMusic() } label: {
                    Image(systemName: "arrow.up.right").font(.system(size: 11)).foregroundStyle(IslandPalette.secondary).frame(width: 24, height: 32)
                }.help("Open Apple Music").accessibilityLabel("Open Apple Music")
            }
            HStack(spacing: 20) {
                Button { music.command("shuffle") } label: {
                    Image(systemName: "shuffle").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(music.shuffleEnabled ? tint : IslandPalette.secondary)
                        .frame(width: 28, height: 28)
                        .background(music.shuffleEnabled ? tint.opacity(0.16) : .clear, in: Circle())
                }.help(music.shuffleEnabled ? "Turn shuffle off" : "Turn shuffle on")
                    .accessibilityLabel("Shuffle").accessibilityValue(music.shuffleEnabled ? "On" : "Off")
                Button { music.command("previous") } label: {
                    Image(systemName: "backward.end.fill").font(.system(size: 14)).frame(width: 30, height: 32)
                }.help("Previous track").accessibilityLabel("Previous track")
                Button { music.command("toggle") } label: {
                    Image(systemName: music.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(IslandPalette.accent)
                        .frame(width: 38, height: 38)
                        .background(
                            LinearGradient(colors: [tint.opacity(0.36), tint.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: Circle()
                        )
                        .overlay(Circle().strokeBorder(tint.opacity(0.45), lineWidth: 0.8))
                        .shadow(color: tint.opacity(music.playing ? 0.28 : 0.08), radius: 8, y: 2)
                        .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                }.help(music.playing ? "Pause music" : "Play music").accessibilityLabel(music.playing ? "Pause music" : "Play music")
                Button { music.command("next") } label: {
                    Image(systemName: "forward.end.fill").font(.system(size: 14)).frame(width: 30, height: 32)
                }.help("Next track").accessibilityLabel("Next track")
                Button { music.command("repeat") } label: {
                    Image(systemName: music.repeatMode == .one ? "repeat.1" : "repeat")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(music.repeatMode == .off ? IslandPalette.secondary : tint)
                        .frame(width: 28, height: 28)
                        .background(music.repeatMode == .off ? .clear : tint.opacity(0.16), in: Circle())
                }.help("Repeat: \(music.repeatMode.label). Click for \(music.repeatMode.next.label.lowercased()).")
                    .accessibilityLabel("Repeat").accessibilityValue(music.repeatMode.label)
            }
            HStack(spacing: 8) {
                Text(music.elapsedText).frame(minWidth: 34, alignment: .leading)
                MusicSeekBar(music: music, tint: tint)
                Text(music.durationText).frame(minWidth: 34, alignment: .trailing)
            }.font(IslandType.time).foregroundStyle(IslandPalette.secondary)
        }.frame(height: 138)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: tint)
    }

    private func emptyState(_ title: String, detail: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note.list")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(tint)
                .shadow(color: tint.opacity(0.35), radius: 8)
            Text(title).font(IslandType.title)
            Text(detail).font(IslandType.caption).foregroundStyle(IslandPalette.secondary).multilineTextAlignment(.center).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform)
                .font(IslandType.action).foregroundStyle(tint)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(tint.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 0.6))
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private typealias MusicViewState<Value> = SwiftUI.State<Value>

// Keep dragging local; send a single Apple event on release, never per pixel.
private struct MusicSeekBar: View {
    @ObservedObject var music: MusicController
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @MusicViewState private var dragging = false
    @MusicViewState private var hovering = false
    @MusicViewState private var draft = 0.0

    private var activeFraction: Double {
        guard music.duration > 0 else { return 0 }
        let value = dragging ? draft : music.position
        return min(1, max(0, value / music.duration))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let barHeight: CGFloat = (dragging || hovering) && music.duration > 0 ? 6 : 3.5
            let fillWidth = max(0, min(width, width * CGFloat(activeFraction)))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.12))
                    .frame(height: barHeight)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.85), tint, .white.opacity(0.95)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: fillWidth, height: barHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard music.duration > 0 else { return }
                        if !dragging { dragging = true }
                        let fraction = min(1, max(0, Double(value.location.x / width)))
                        draft = fraction * music.duration
                    }
                    .onEnded { value in
                        guard music.duration > 0 else { dragging = false; return }
                        let fraction = min(1, max(0, Double(value.location.x / width)))
                        let target = fraction * music.duration
                        dragging = false
                        IslandHaptics.perform(.generic)
                        music.seek(to: target)
                    }
            )
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: dragging || hovering)
        }
        .frame(height: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(music.elapsedText) of \(music.durationText)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: music.seek(to: music.position + 10)
            case .decrement: music.seek(to: music.position - 10)
            @unknown default: break
            }
        }
        .help(music.duration > 0 ? "Click or drag to seek" : "Seeking unavailable for live playback")
        .onChange(of: music.trackID) { _, _ in dragging = false }
    }
}
