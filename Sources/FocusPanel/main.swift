import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum TimerPhase: String { case ready, running, paused, finished }

@MainActor
final class IslandModel: ObservableObject {
    @Published var expanded = false
    @Published var reveal: CGFloat = 0
    @Published var morphing = false
    @Published var presentationWidth: CGFloat = 380
    @Published var presentationHeight: CGFloat = 38
    @Published var presentationX: CGFloat = 0
    @Published var presentationY: CGFloat = 0
    var pointerInside: (() -> Bool)?
    var editingText: (() -> Bool)?
    @Published var pinned = UserDefaults.standard.bool(forKey: "pinned") {
        didSet { UserDefaults.standard.set(pinned, forKey: "pinned") }
    }
    @Published var tab = 4 { didSet { if tab != oldValue { updateListHeight(reset: true) } } }
    @Published private(set) var listHeight = PanelLayout.minimumListHeight
    @Published private(set) var tabOrder = TabOrder.normalized(UserDefaults.standard.array(forKey: "viewOrder") as? [Int] ?? [])
    @Published private(set) var draggedTab: Int?
    private var tabDragInitialIndex: Int?
    private var suppressTabClickUntil = Date.distantPast
    @Published var musicPlaying = false
    @Published var musicTint: Color = IslandPalette.musicAccent
    @Published var musicTransitionUntil = Date.distantPast
    @Published var musicTransitionActive = false
    @Published var musicTransitionDuration: TimeInterval = 5
    private var transitionEndWork: DispatchWorkItem?
    let music = MusicController()
    let clipboard = ClipboardController()
    let calendar = CalendarController()
    let camera = CameraController()
    @Published var duration = 15
    @Published var phase: TimerPhase = .ready {
        didSet { if phase != oldValue { configureTicker() } }
    }
    @Published var remaining: TimeInterval = 15 * 60
    private var sessionLength: TimeInterval = 15 * 60 {
        didSet { UserDefaults.standard.set(sessionLength, forKey: "sessionLength") }
    }
    @Published var celebrationStarted: Date?
    @Published var files: [URL] = [] { didSet { updateListHeight() } }
    @Published var dropTarget = false
    @Published var message: String?
    var resize: (() -> Void)?
    var deadline: Date?
    var ticker: Timer?
    var hideWork: DispatchWorkItem?
    var openWork: DispatchWorkItem?
    @Published var editingTimer = false
    private var fileIcons: [URL: NSImage] = [:]

    init() {
        let savedDuration = UserDefaults.standard.integer(forKey: "duration")
        duration = (1...1440).contains(savedDuration) ? savedDuration : 15
        UserDefaults.standard.set(duration, forKey: "duration")
        files = Array((UserDefaults.standard.stringArray(forKey: "shelf") ?? []).prefix(20)).map { URL(fileURLWithPath: $0) }
        remaining = Double(duration * 60)
        sessionLength = TimerSession.restoredLength(UserDefaults.standard.object(forKey: "sessionLength") as? Double, durationMinutes: duration)
        if let stored = UserDefaults.standard.object(forKey: "deadline") as? Date {
            deadline = stored
            remaining = max(0, stored.timeIntervalSinceNow)
            phase = remaining > 0 ? .running : .finished
            if phase == .finished { deadline = nil; UserDefaults.standard.removeObject(forKey: "deadline") }
        } else if let paused = UserDefaults.standard.object(forKey: "paused") as? Double {
            remaining = TimerSession.restoredPause(paused, length: sessionLength)
            phase = .paused
        }
        music.playbackChanged = { [weak self] playing in self?.musicPlaying = playing }
        music.themeChanged = { [weak self] tint in self?.musicTint = tint }
        music.trackTransition = { [weak self] duration in self?.showMusicTransition(duration: duration) }
        musicPlaying = music.playing
        musicTint = music.themeColor
        clipboard.entriesChanged = { [weak self] in self?.updateListHeight() }
        // Return to an unfinished or just-finished session after a relaunch.
        if phase != .ready { tab = 0 }
        configureTicker()
    }

    func showMusicTransition(duration: TimeInterval = 5) {
        transitionEndWork?.cancel()
        guard duration > 0 else {
            guard musicTransitionActive else { return }
            musicTransitionActive = false
            resize?()
            return
        }
        musicTransitionDuration = duration
        musicTransitionUntil = Date().addingTimeInterval(duration)
        musicTransitionActive = true
        resize?()
        let work = DispatchWorkItem { [weak self] in
            self?.musicTransitionActive = false
            self?.resize?()
        }
        transitionEndWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func configureTicker() {
        ticker?.invalidate()
        ticker = nil
        guard phase == .running else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    deinit { ticker?.invalidate(); timerUndoWork?.cancel(); transitionEndWork?.cancel() }

    func fileIcon(for url: URL) -> NSImage {
        if let icon = fileIcons[url] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        fileIcons[url] = icon
        return icon
    }

    var timeText: String { let s = Int(ceil(min(315_360_000, max(0, remaining.isFinite ? remaining : 0)))); return String(format: "%02d:%02d", s / 60, s % 60) }
    var hasActiveTimer: Bool { phase == .running || phase == .paused }
    var hasCompactActivity: Bool { hasActiveTimer || musicPlaying || musicTransitionActive }
    var compactLeftWidth: CGFloat { 0 }
    var compactIndicatorWidth: CGFloat { compactLeftWidth + (hasActiveTimer ? 64 : 0) + (musicPlaying ? 32 : 0) }
    var progress: Double { TimerSession.progress(remaining: remaining, length: sessionLength) }

    var contentHeight: CGFloat {
        switch tab {
        case 4: return 280
        case 5: return 210
        case 0: return PanelLayout.focusHeight
        case 1, 3: return listHeight
        default: return 138
        }
    }
    var bodyHeight: CGFloat { contentHeight + 78 }

    // While open, a list only grows. Shrinking could pull the panel out from
    // under the pointer and close it just after removing an item.
    private func updateListHeight(reset: Bool = false) {
        let rows = tab == 1 ? files.count : tab == 3 ? clipboard.entries.count : 0
        let ideal = PanelLayout.listHeight(rows: rows)
        let next = reset || !expanded ? ideal : max(listHeight, ideal)
        guard next != listHeight else { return }
        listHeight = next
        if expanded && !reset { resize?() }
    }

    func setExpanded(_ value: Bool) {
        hideWork?.cancel()
        openWork?.cancel()
        guard expanded != value else { return }
        if value { updateListHeight(reset: true) }
        expanded = value
        music.setVisible(value && tab == 2)
        calendar.setVisible(value && tab == 4)
        camera.setVisible(value && tab == 5)
        resize?()
    }
    func hover(_ inside: Bool) {
        hideWork?.cancel()
        openWork?.cancel()
        if inside && !expanded {
            let work = DispatchWorkItem { [weak self] in self?.setExpanded(true) }
            openWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
        } else if !inside && !pinned && !dropTarget && draggedTab == nil && !editingTimer {
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.pinned, !self.dropTarget, !self.editingTimer, self.message == nil, !(self.editingText?() ?? false), !(self.tab == 4 && self.calendar.requestingAccess), self.draggedTab == nil, !(self.pointerInside?() ?? false) else { return }
                self.setExpanded(false)
            }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
        }
    }
    func selectTab(_ id: Int) {
        guard Date() >= suppressTabClickUntil, draggedTab == nil else { return }
        tab = id
    }

    func dragTab(_ id: Int, translation: Double) {
        if draggedTab == nil {
            guard let index = tabOrder.firstIndex(of: id) else { return }
            draggedTab = id
            tabDragInitialIndex = index
            hideWork?.cancel()
            openWork?.cancel()
        }
        guard draggedTab == id, let initialIndex = tabDragInitialIndex else { return }
        suppressTabClickUntil = Date().addingTimeInterval(0.25)
        let target = TabOrder.destination(initialIndex: initialIndex, translation: translation)
        let updated = TabOrder.moving(id, to: target, in: tabOrder)
        if updated != tabOrder {
            tabOrder = updated
            IslandHaptics.perform(.alignment)
        }
    }

    func finishTabDrag() {
        guard draggedTab != nil else { return }
        draggedTab = nil
        tabDragInitialIndex = nil
        suppressTabClickUntil = Date().addingTimeInterval(0.2)
        UserDefaults.standard.set(tabOrder, forKey: "viewOrder")
        hover(false)
    }

    func editTimer() {
        guard !editingTimer else { return }
        editingTimer = true
        hideWork?.cancel()
        openWork?.cancel()
        NSApp.windows.first(where: { $0 is IslandPanel })?.makeKey()
    }

    private struct TimerSnapshot {
        let duration: Int
        let remaining: TimeInterval
        let length: TimeInterval
        let deadline: Date?
    }
    private var timerSnapshot: TimerSnapshot?
    private var timerUndoWork: DispatchWorkItem?
    @Published private(set) var canUndoReset = false

    private func offerTimerUndo() {
        clearTimerUndo()
        guard hasActiveTimer else { return }
        timerSnapshot = TimerSnapshot(duration: duration, remaining: remaining, length: sessionLength, deadline: deadline)
        canUndoReset = true
        let work = DispatchWorkItem { [weak self] in self?.clearTimerUndo() }
        timerUndoWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }
    private func clearTimerUndo() {
        timerUndoWork?.cancel()
        timerUndoWork = nil
        timerSnapshot = nil
        if canUndoReset { canUndoReset = false }
    }
    // A running session continues as if it had never been interrupted.
    func undoReset() {
        guard let saved = timerSnapshot else { return }
        clearTimerUndo()
        duration = saved.duration
        UserDefaults.standard.set(duration, forKey: "duration")
        sessionLength = saved.length
        deadline = saved.deadline
        if let deadline = saved.deadline {
            remaining = max(0, deadline.timeIntervalSinceNow)
            UserDefaults.standard.set(deadline, forKey: "deadline")
            phase = .running
        } else {
            remaining = saved.remaining
            UserDefaults.standard.set(remaining, forKey: "paused")
            phase = .paused
        }
        IslandHaptics.perform()
    }

    func chooseDuration(_ minutes: Int) {
        guard (1...1440).contains(minutes) else { return }
        offerTimerUndo()
        duration = minutes
        UserDefaults.standard.set(minutes, forKey: "duration")
        IslandHaptics.perform()
        restartCountdown()
    }
    func extendTimer(minutes: Int) {
        guard minutes > 0 else { return }
        clearTimerUndo()
        celebrationStarted = nil
        remaining = Double(minutes * 60)
        sessionLength = remaining
        deadline = Date().addingTimeInterval(remaining)
        phase = .running
        UserDefaults.standard.set(deadline, forKey: "deadline")
        UserDefaults.standard.removeObject(forKey: "paused")
        IslandHaptics.perform()
    }
    func toggleTimer() {
        clearTimerUndo()
        celebrationStarted = nil
        IslandHaptics.perform()
        if phase == .running {
            remaining = max(0, deadline?.timeIntervalSinceNow ?? remaining)
            deadline = nil
            phase = .paused
            UserDefaults.standard.removeObject(forKey: "deadline")
            UserDefaults.standard.set(remaining, forKey: "paused")
        } else {
            if phase == .finished { remaining = Double(duration * 60); sessionLength = remaining }
            deadline = Date().addingTimeInterval(remaining)
            phase = .running
            UserDefaults.standard.set(deadline, forKey: "deadline")
            UserDefaults.standard.removeObject(forKey: "paused")
        }
    }
    func reset() {
        offerTimerUndo()
        restartCountdown()
    }
    private func restartCountdown() {
        celebrationStarted = nil
        deadline = nil; phase = .ready; remaining = Double(duration * 60); sessionLength = remaining
        UserDefaults.standard.removeObject(forKey: "deadline")
        UserDefaults.standard.removeObject(forKey: "paused")
    }
    func tick() {
        if phase == .running, let deadline {
            remaining = max(0, deadline.timeIntervalSinceNow)
            if remaining <= 0 {
                phase = .finished; self.deadline = nil
                UserDefaults.standard.removeObject(forKey: "deadline")
                celebrationStarted = Date()
                NSSound(named: "Glass")?.play()
                IslandHaptics.perform(.levelChange)
                tab = 0; setExpanded(true)
            }
        }
    }
    func addFiles(_ urls: [URL]) {
        let result = ShelfRules.adding(urls, to: files)
        files = result.files
        if result.overflowed { message = "Your shelf holds up to \(ShelfRules.limit) files." }
        saveFiles()
    }
    func saveFiles() { UserDefaults.standard.set(files.map(\.path), forKey: "shelf") }
    func remove(_ url: URL) { fileIcons.removeValue(forKey: url); files.removeAll { $0 == url }; saveFiles() }
    func openFile(_ url: URL) {
        if !NSWorkspace.shared.open(url) { message = "This file is unavailable. It may have moved." }
    }
    func pickFiles() {
        hideWork?.cancel()
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if picker.runModal() == .OK { addFiles(picker.urls) }
        setExpanded(true)
    }
}

private enum PanelTheme {
    static let accent = IslandPalette.accent
    static let text = IslandPalette.text
    static let muted = IslandPalette.secondary
}

// Name the property wrapper explicitly to avoid newer SDK State macro lookup.
private typealias ViewState<Value> = SwiftUI.State<Value>
private typealias TabGestureState<Value> = SwiftUI.GestureState<Value>

struct QuietButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : hovered ? 1 : 0.88)
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.91 : hovered ? 1.04 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.66), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.76), value: hovered)
            .onHover { hovered = $0 }
    }
}

struct FocusCelebrationBurst: View {
    let started: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let duration = 2.4

    var body: some View {
        if !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                let elapsed = timeline.date.timeIntervalSince(started)
                if elapsed >= 0 && elapsed <= duration {
                    Canvas { context, size in
                        let progress = elapsed / duration
                        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.45)
                        let colors: [Color] = [
                            IslandPalette.focusAccent,
                            IslandPalette.focusGlow,
                            IslandPalette.favoriteGold,
                            IslandPalette.homeAccent,
                            IslandPalette.clipboardAccent,
                            IslandPalette.musicAccent
                        ]
                        for i in 0..<18 {
                            let angle = (Double(i) / 18.0) * .pi * 2 + Double(i % 3) * 0.22
                            let speed = 42.0 + Double((i * 19) % 45)
                            let ease = 1 - pow(1 - progress, 3)
                            let x = center.x + cos(angle) * speed * ease
                            let y = center.y + sin(angle) * speed * ease * 0.6 + progress * progress * 14
                            let fade = max(0, 1 - pow(progress, 1.8))
                            let radius = max(1.2, (3.2 - Double(i % 3) * 0.6) * (1 - progress * 0.4))
                            let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                            var particle = context
                            particle.opacity = fade * 0.9
                            particle.fill(Path(ellipseIn: rect), with: .color(colors[i % colors.count]))
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }
}

struct IslandView: View {
    @ViewState private var customMinutes = ""
    @FocusState private var minutesFocused: Bool
    private var validMinutes: Int? {
        guard let minutes = Int(customMinutes.trimmingCharacters(in: .whitespaces)), (1...1440).contains(minutes) else { return nil }
        return minutes
    }
    private func saveMinutes() {
        guard let validMinutes else { return }
        model.chooseDuration(validMinutes)
        model.editingTimer = false
    }
    @ObservedObject var model: IslandModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection
    @TabGestureState private var tabDragActive = false
    let notchWidth: CGFloat
    let topHeight: CGFloat
    let idleHeight: CGFloat
    let pixelSize: CGFloat
    private let accent = PanelTheme.accent
    private var activeAccent: Color { IslandPalette.tabAccent(for: model.tab, musicTint: model.musicTint) }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78) }

    var body: some View {
        GeometryReader { _ in
            surface.offset(x: model.presentationX, y: model.presentationY)
        }
        .foregroundStyle(PanelTheme.text)
        .buttonStyle(QuietButtonStyle())
        .preferredColorScheme(.dark)
        .animation(motion, value: model.tab)
        .animation(motion, value: model.listHeight)
        .onChange(of: model.tab) { _, _ in
            model.editingTimer = false
            model.music.setVisible(model.expanded && model.tab == 2)
            model.calendar.setVisible(model.expanded && model.tab == 4)
            model.camera.setVisible(model.expanded && model.tab == 5)
            model.resize?()
        }
        .onChange(of: tabDragActive) { _, active in if !active { model.finishTabDrag() } }
        .onAppear { model.calendar.setVisible(model.expanded && model.tab == 4) }
        .onChange(of: model.expanded) { _, expanded in
            if !expanded { model.editingTimer = false }
            model.calendar.setVisible(expanded && model.tab == 4)
            model.camera.setVisible(expanded && model.tab == 5)
        }
        .animation(motion, value: model.pinned)
        .animation(motion, value: model.duration)
        .onChange(of: model.phase) { _, _ in if !model.expanded { model.resize?() } }
        .onChange(of: model.musicPlaying) { _, _ in if !model.expanded { model.resize?() } }
    }

    private var surface: some View {
        VStack(spacing: 0) {
            Button { model.setExpanded(true) } label: {
            HStack(spacing: 0) {
                Spacer(minLength: notchWidth)
                if model.hasActiveTimer {
                    HStack(spacing: 4) {
                        if model.phase == .paused {
                            Image(systemName: "pause.fill").font(.system(size: 7, weight: .medium))
                        }
                        Text(model.timeText).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                    }
                    .foregroundStyle(model.phase == .paused ? accent.opacity(0.6) : IslandPalette.focusGlow.opacity(0.95))
                    .frame(width: 64, height: topHeight)
                    .overlay(alignment: .bottom) {
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.16))
                            Capsule().fill(IslandPalette.focusAccent.opacity(model.phase == .paused ? 0.5 : 1))
                                .frame(width: 44 * model.progress)
                        }.frame(width: 44, height: 2).padding(.bottom, 5)
                    }
                    .opacity(Double(pow(1 - model.reveal, 2)))
                    .accessibilityHidden(true)
                }
                if model.musicPlaying {
                    PlaybackEqualizer(isPlaying: model.musicPlaying && !model.expanded, tint: model.musicTint)
                        .opacity(Double(pow(1 - model.reveal, 2)))
                        .frame(width: 32, height: topHeight)
                }
            }
            .frame(width: model.presentationWidth, height: topHeight)
            .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open panel")
            .accessibilityValue(model.hasActiveTimer ? "\(model.phase == .running ? "Running" : "Paused"), \(model.timeText) remaining\(model.musicPlaying ? ", Music playing" : "")" : model.musicPlaying ? "Music playing" : "Panel available")
            .help("Open panel")

            // Keep the body at its final width while AppKit animates the window.
            // This prevents text reflow, button jumps, and view recreation mid-morph.
            if model.expanded || model.morphing || model.reveal > 0 {
            VStack(spacing: 16) {
                HStack(spacing: 3) {
                    HStack(spacing: 3) {
                        ForEach(model.tabOrder, id: \.self) { id in
                            if let view = IslandTab(rawValue: id) {
                                tabButton(view.title, index: id)
                            }
                        }
                    }
                    .coordinateSpace(name: "viewTabs")
                    .animation(motion, value: model.tabOrder)
                    Spacer(minLength: 0)
                    Button {
                        model.pinned.toggle()
                        IslandHaptics.perform()
                    } label: {
                        Image(systemName: model.pinned ? "pin.fill" : "pin")
                            .foregroundStyle(model.pinned ? activeAccent : PanelTheme.muted)
                            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                            .frame(width: 30, height: 32)
                    }.help(model.pinned ? "Unpin panel" : "Keep panel open")
                        .accessibilityLabel("Keep panel open").accessibilityValue(model.pinned ? "On" : "Off")
                    Button { model.setExpanded(false) } label: {
                        Image(systemName: "chevron.up").foregroundStyle(PanelTheme.muted).frame(width: 30, height: 32)
                    }.help("Collapse").accessibilityLabel("Collapse panel")
                }.font(.system(size: 12, weight: .medium)).frame(height: 32)
                    .opacity(revealOpacity(from: 0.28, through: 0.82))
                ZStack {
                    if model.tab == 5 {
                        CameraPane(camera: model.camera).transition(.opacity)
                    } else if model.tab == 4 {
                        HubPane(calendar: model.calendar).transition(.opacity)
                    } else if model.tab == 0 {
                        focus.transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 5)))
                    } else if model.tab == 3 {
                        ClipboardPane(clipboard: model.clipboard, height: model.listHeight).transition(.opacity)
                    } else if model.tab == 2 {
                        MusicPane(music: model.music).transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 5)))
                    } else {
                        shelf.transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 5)))
                    }
                }.frame(height: model.contentHeight).clipped()
                    .opacity(contentOpacity)
                    .blur(radius: reduceMotion ? 0 : 1.5 * (1 - model.reveal))

            }
            .padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 18)
            .frame(width: PanelLayout.width, height: model.bodyHeight)
            .scaleEffect(reduceMotion ? 1 : 0.985 + 0.015 * model.reveal, anchor: .top)
            .offset(y: reduceMotion ? 0 : -4 * (1 - model.reveal))
            .allowsHitTesting(model.expanded && model.reveal > 0.8)
            .accessibilityHidden(!model.expanded)
            }
        }
        .frame(width: model.presentationWidth, height: model.presentationHeight, alignment: .top)
        .background {
            ZStack {
                // Keep pure black at the top notch seam, then lift into a softer obsidian-glass body.
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.14),
                        .init(color: Color(white: 0.085), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                RadialGradient(
                    colors: [
                        activeAccent.opacity(0.14 * Double(model.reveal)),
                        activeAccent.opacity(0.04 * Double(model.reveal)),
                        .clear
                    ],
                    center: .bottom,
                    startRadius: 8,
                    endRadius: 230
                )
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: activeAccent)
            }
            .opacity(model.hasCompactActivity || model.expanded || model.morphing ? 1 : 0)
        }
        .overlay(alignment: .bottom) {
            if model.musicTransitionActive {
                MusicTransitionGlow(until: model.musicTransitionUntil, duration: model.musicTransitionDuration, tint: model.musicTint)
                    .frame(height: 12)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .clipShape(LiquidIslandShape(reveal: reduceMotion ? (model.expanded ? 1 : 0) : model.reveal))
        .overlay {
            LiquidIslandShape(reveal: reduceMotion ? (model.expanded ? 1 : 0) : model.reveal)
                .stroke(
                    model.dropTarget
                        ? AnyShapeStyle(IslandPalette.shelfAccent.opacity(0.85))
                        : AnyShapeStyle(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .white.opacity(0.10 * Double(model.reveal)), location: 0.45),
                                    .init(color: activeAccent.opacity(0.28 * Double(model.reveal)), location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        ),
                    lineWidth: model.dropTarget ? 1.2 : 0.75
                )
                .mask { Rectangle().padding(.top, 1) }
                .allowsHitTesting(false)
        }
        // The final physical pixel can disappear behind the camera immediately;
        // do not leave it visible while the spring's invisible tail settles.
        .opacity(!model.expanded && !model.hasCompactActivity
                 && model.presentationWidth <= notchWidth + pixelSize
                 && model.presentationHeight <= idleHeight + pixelSize ? 0 : 1)
        .onHover { model.hover($0) }
        .onChange(of: model.dropTarget) { _, targeted in
            if targeted {
                model.hideWork?.cancel()
                model.openWork?.cancel()
                model.tab = 1
                model.setExpanded(true)
            } else {
                model.hover(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $model.dropTarget) { providers in
            model.setExpanded(true); model.tab = 1
            for provider in providers.prefix(ShelfRules.maximumDropLoads) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { model.addFiles([url]) } }
                }
            }
            return !providers.isEmpty
        }
        .alert("File shelf", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil; model.hover(false) }
        } message: { Text(model.message ?? "") }
    }
    private func revealOpacity(from start: CGFloat, through end: CGFloat) -> Double {
        let value = Double(min(1, max(0, (model.reveal - start) / (end - start))))
        return value * value * (3 - 2 * value)
    }

    private var contentOpacity: Double { revealOpacity(from: 0.48, through: 0.97) }

    func tabButton(_ title: String, index: Int) -> some View {
        let tint = IslandPalette.tabAccent(for: index, musicTint: model.musicTint)
        let selected = model.tab == index
        let dragging = model.draggedTab == index
        return Button { model.selectTab(index) } label: {
            HStack(spacing: 5) {
                Image(systemName: index == 5 ? "camera" : index == 4 ? "house" : index == 0 ? "timer" : index == 1 ? "tray" : index == 2 ? "music.note" : "doc.on.clipboard")
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                // Hidden while reordering so every icon keeps the same width.
                if selected && model.draggedTab == nil {
                    Text(title).font(IslandType.action).lineLimit(1).fixedSize()
                }
            }
                .foregroundStyle(selected ? tint : PanelTheme.muted)
                .padding(.horizontal, selected && model.draggedTab == nil ? 9 : 0)
                .frame(minWidth: 32).frame(height: 32)
                .background {
                    if selected {
                        Capsule()
                            .fill(tint.opacity(0.16))
                            .overlay(Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.6))
                            .matchedGeometryEffect(id: "tab", in: selection)
                    }
                }
                .overlay {
                    if dragging {
                        Capsule().strokeBorder(tint.opacity(0.85), lineWidth: 1)
                    }
                }
                .scaleEffect(reduceMotion ? 1 : (dragging ? 1.14 : 1))
                .shadow(color: dragging ? tint.opacity(0.4) : .clear, radius: 6)
                .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.68), value: dragging)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .named("viewTabs"))
                .updating($tabDragActive) { _, active, _ in active = true }
                .onChanged { value in model.dragTab(index, translation: value.translation.width) }
                .onEnded { _ in model.finishTabDrag() }
        )
        .keyboardShortcut(KeyEquivalent(Character(String((model.tabOrder.firstIndex(of: index) ?? 0) + 1))), modifiers: .command)
        .help(title + " · ⌘\((model.tabOrder.firstIndex(of: index) ?? 0) + 1) · Drag to reorder")
        .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }

    var focus: some View {
        let focusTint = IslandPalette.focusAccent
        let focusGlow = IslandPalette.focusGlow
        return ZStack {
            VStack(alignment: .leading, spacing: 9) {
                if model.editingTimer {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(validMinutes == nil ? "Enter 1–1,440 whole minutes" : "Custom duration")
                            .font(IslandType.caption).foregroundStyle(PanelTheme.muted)
                        HStack(spacing: 6) {
                            TextField("15", text: $customMinutes)
                                .textFieldStyle(.plain).font(IslandType.countdown).tracking(-0.5)
                                .frame(width: 96).focused($minutesFocused)
                                .accessibilityLabel("Duration in minutes").onSubmit { saveMinutes() }
                            Text("min").font(IslandType.caption).foregroundStyle(PanelTheme.muted)
                            Spacer()
                            Button { model.editingTimer = false } label: {
                                Image(systemName: "xmark").frame(width: 28, height: 30)
                            }.accessibilityLabel("Cancel").keyboardShortcut(.cancelAction)
                            Button { saveMinutes() } label: {
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(focusTint)
                                    .frame(width: 34, height: 34)
                                    .background(focusTint.opacity(0.18), in: Circle())
                            }.disabled(validMinutes == nil).accessibilityLabel("Set timer")
                        }
                    }.frame(height: 58)
                    .task { await Task.yield(); minutesFocused = true }
                } else if model.phase == .finished {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(focusGlow)
                                Text("Session complete!")
                                    .font(IslandType.title)
                                    .foregroundStyle(IslandPalette.text)
                            }
                            Text("Nice work — take a breath or keep going.")
                                .font(IslandType.caption)
                                .foregroundStyle(PanelTheme.muted)
                        }
                        Spacer(minLength: 0)
                        Button { model.extendTimer(minutes: 5) } label: {
                            Text("+5m")
                                .font(IslandType.action)
                                .foregroundStyle(focusGlow)
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(focusGlow.opacity(0.16), in: Capsule())
                        }.help("Add 5 more minutes")
                        Button { model.toggleTimer() } label: {
                            Text("Again")
                                .font(IslandType.action)
                                .foregroundStyle(focusTint)
                                .padding(.horizontal, 11).frame(height: 28)
                                .background(focusTint.opacity(0.18), in: Capsule())
                                .overlay(Capsule().strokeBorder(focusTint.opacity(0.35), lineWidth: 0.6))
                        }.help("Restart \(model.duration)-minute focus session")
                    }.frame(height: 58)
                } else {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                if model.phase == .running {
                                    Circle()
                                        .fill(focusTint)
                                        .frame(width: 5, height: 5)
                                        .shadow(color: focusTint.opacity(0.8), radius: 3)
                                }
                                Text(model.phase == .running ? "Focusing" : model.phase == .paused ? "Paused" : "Focus timer")
                                    .font(IslandType.caption)
                                    .foregroundStyle(model.phase == .running ? focusGlow : PanelTheme.muted)
                                    .lineLimit(1).fixedSize(horizontal: false, vertical: true)
                                    .contentTransition(.opacity)
                            }
                            Button { customMinutes = String(model.duration); model.editTimer() } label: {
                                Text(model.timeText)
                                    .font(IslandType.countdown).tracking(-0.5)
                                    .foregroundStyle(
                                        model.phase == .running
                                            ? AnyShapeStyle(LinearGradient(colors: [IslandPalette.text, focusGlow], startPoint: .leading, endPoint: .trailing))
                                            : AnyShapeStyle(IslandPalette.text)
                                    )
                                    .contentTransition(.numericText(countsDown: true))
                                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: model.timeText)
                            }
                            .help("Set a custom timer")
                            .accessibilityLabel("Set custom timer, " + model.timeText)
                        }
                        Spacer(minLength: 0)
                        if model.hasActiveTimer {
                            Button { IslandHaptics.perform(); model.reset() } label: {
                                Image(systemName: "arrow.counterclockwise").font(.system(size: 12, weight: .medium)).foregroundStyle(PanelTheme.muted).frame(width: 32, height: 36)
                            }.help("Reset timer").accessibilityLabel("Reset timer")
                        } else if model.canUndoReset {
                            Button { model.undoReset() } label: {
                                Label("Undo", systemImage: "arrow.uturn.backward").font(IslandType.action).foregroundStyle(focusGlow)
                                    .padding(.horizontal, 10).frame(height: 28)
                                    .background(focusGlow.opacity(0.16), in: Capsule())
                            }.help("Bring back the session you reset").accessibilityLabel("Undo timer reset")
                        }
                        Button { model.toggleTimer() } label: {
                            ZStack {
                                Circle().fill(focusTint.opacity(0.16)).frame(width: 36, height: 36)
                                Circle().stroke(focusTint.opacity(0.22), lineWidth: 1.5).frame(width: 36, height: 36)
                                Circle().trim(from: 0, to: min(1, max(0, model.progress)))
                                    .stroke(
                                        LinearGradient(colors: [focusTint, focusGlow], startPoint: .topLeading, endPoint: .bottomTrailing),
                                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                                    )
                                    .rotationEffect(.degrees(-90)).frame(width: 36, height: 36)
                                    .animation(reduceMotion ? nil : .linear(duration: 0.5), value: model.progress)
                                Image(systemName: model.phase == .running ? "pause.fill" : "play.fill")
                                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(focusGlow)
                                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                            }
                        }.help(model.phase == .running ? "Pause timer" : "Start timer")
                            .accessibilityLabel(model.phase == .running ? "Pause timer" : model.phase == .paused ? "Resume timer" : "Start timer")
                    }.frame(height: 58)
                }
                if model.hasActiveTimer && !model.editingTimer {
                    HStack(spacing: 6) {
                        Image(systemName: model.phase == .running ? "bell" : "pause.circle").font(.system(size: 11, weight: .medium))
                        if model.phase == .running, let deadline = model.deadline {
                            Text("Ends at " + deadline.formatted(date: .omitted, time: .shortened))
                        } else {
                            Text("Press play to continue")
                        }
                        Spacer(minLength: 0)
                    }.font(IslandType.caption).foregroundStyle(PanelTheme.muted).frame(height: 25)
                } else if !model.hasActiveTimer {
                    HStack(spacing: 6) {
                        ForEach([15, 30, 60], id: \.self) { minutes in
                            durationButton(minutes == 60 ? "1 hour" : "\(minutes) min", active: model.duration == minutes) {
                                model.chooseDuration(minutes); model.editingTimer = false
                            }
                        }
                        let custom = ![15, 30, 60].contains(model.duration)
                        durationButton(custom ? "\(model.duration) min" : "Custom", icon: custom ? "pencil" : nil, active: custom) {
                            customMinutes = String(model.duration); model.editTimer()
                        }.help("Set a custom timer")
                            .accessibilityLabel("Custom duration").accessibilityValue(custom ? "\(model.duration) minutes" : "")
                    }
                }
            }
            if let celebrationStarted = model.celebrationStarted {
                FocusCelebrationBurst(started: celebrationStarted)
            }
        }.frame(height: PanelLayout.focusHeight)
    }

    private func durationButton(_ title: String, icon: String? = nil, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
                if let icon { Image(systemName: icon) }
            }.font(IslandType.action)
                .foregroundStyle(active ? IslandPalette.focusGlow : PanelTheme.muted)
                .frame(maxWidth: .infinity).frame(height: 25)
                .background {
                    if active {
                        Capsule().fill(IslandPalette.focusAccent.opacity(0.16))
                            .overlay(Capsule().strokeBorder(IslandPalette.focusAccent.opacity(0.28), lineWidth: 0.5))
                            .matchedGeometryEffect(id: "duration", in: selection)
                    }
                }
        }.accessibilityAddTraits(active ? .isSelected : [])
    }

    var shelf: some View {
        let shelfTint = IslandPalette.shelfAccent
        let shelfScrolls = PanelLayout.listScrolls(rows: model.files.count, in: model.listHeight)
        return VStack(spacing: PanelLayout.listHeaderSpacing) {
            HStack {
                Text(model.files.isEmpty ? "File shelf" : "\(model.files.count) on your shelf")
                    .font(IslandType.caption).foregroundStyle(PanelTheme.muted)
                Spacer()
                Button { model.pickFiles() } label: {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(shelfTint).frame(width: 28, height: 28)
                        .background(shelfTint.opacity(0.14), in: Circle())
                }.help("Add files or folders").accessibilityLabel("Add files or folders")
            }.frame(height: PanelLayout.listHeaderHeight)
            if model.files.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: model.dropTarget ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(shelfTint.opacity(model.dropTarget ? 1 : 0.88))
                        .scaleEffect(reduceMotion ? 1 : (model.dropTarget ? 1.16 : 1))
                        .shadow(color: shelfTint.opacity(model.dropTarget ? 0.5 : 0.2), radius: 8)
                        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.62), value: model.dropTarget)
                    Text(model.dropTarget ? "Release to pin here" : "Drop files here")
                        .font(IslandType.title)
                    Text("Originals stay right where they are.")
                        .font(IslandType.caption).foregroundStyle(PanelTheme.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(model.dropTarget ? shelfTint.opacity(0.10) : .white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(
                                model.dropTarget ? shelfTint.opacity(0.75) : shelfTint.opacity(0.22),
                                style: StrokeStyle(lineWidth: model.dropTarget ? 1.2 : 0.7, dash: [4, 4])
                            )
                    )
            } else {
                ScrollView {
                    VStack(spacing: PanelLayout.rowSpacing) {
                        ForEach(model.files, id: \.self) { url in
                            HStack(spacing: 8) {
                                Image(nsImage: model.fileIcon(for: url)).resizable().frame(width: 22, height: 22)
                                Button { model.openFile(url) } label: {
                                    Text(url.lastPathComponent).font(IslandType.body).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                                }.help(url.path)
                                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                                    Image(systemName: "folder").foregroundStyle(shelfTint.opacity(0.85)).frame(width: 26, height: 28)
                                }.help("Reveal in Finder").accessibilityLabel("Reveal \(url.lastPathComponent) in Finder")
                                Button { model.remove(url) } label: {
                                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(PanelTheme.muted).frame(width: 26, height: 28)
                                }.help("Remove from shelf").accessibilityLabel("Remove \(url.lastPathComponent) from shelf")
                            }.padding(.horizontal, 8).frame(height: PanelLayout.rowHeight)
                                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.05), lineWidth: 0.5))
                                .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 4)))
                                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                        }
                    }.padding(.bottom, shelfScrolls ? 16 : 0)
                }.scrollIndicators(shelfScrolls ? .automatic : .hidden).fadingBottomEdge(shelfScrolls)
            }
        }.frame(height: model.listHeight)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let runningRelease = ReleaseVersion(Bundle.main.infoDictionary)
    let model = IslandModel()
    var panel: IslandPanel!
    private let windowAnimator = IslandWindowAnimator()
    var statusItem: NSStatusItem!
    var screen: NSScreen { NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first! }
    var notchWidth: CGFloat {
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return right.minX - left.maxX
        }
        return 140
    }
    var notchCenterX: CGFloat {
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return (left.maxX + right.minX) / 2
        }
        return screen.frame.midX
    }
    var topHeight: CGFloat {
        let cameraHeight = screen.safeAreaInsets.top
        let menuHeight = screen.frame.maxY - screen.visibleFrame.maxY
        // On the M2 Air, the camera band can be half a point shorter than the
        // visible menu bar. Match the actual bar, without extending below it.
        let height = max(cameraHeight, menuHeight > 0 ? menuHeight : NSStatusBar.system.thickness)
        return (height * screen.backingScaleFactor).rounded() / screen.backingScaleFactor
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Focus panel")
        let menu = NSMenu()
        menu.addItem(withTitle: "Version " + (runningRelease?.label ?? "unknown"), action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "q").target = self
        statusItem.menu = menu
        panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.animationBehavior = .none
        model.resize = { [weak self] in self?.layout(animated: true) }
        model.pointerInside = { [weak self] in
            self?.windowAnimator.presentationFrame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) ?? false
        }
        model.editingText = { [weak self] in self?.panel.isEditingText ?? false }
        // The pointer may already be outside, so no hover event would follow.
        panel.textEntryEnded = { [weak self] in
            guard let self, self.model.expanded else { return }
            self.model.hover(false)
        }
        refreshView()
        model.expanded = model.pinned
        layout(animated: false)
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    func refreshView() {
        let host = NSHostingView(rootView: IslandView(model: model, notchWidth: notchWidth, topHeight: topHeight, idleHeight: idleHeight, pixelSize: 1 / screen.backingScaleFactor))
        host.sizingOptions = []
        panel.contentView = host
    }
    var idleHeight: CGFloat {
        // The physical camera band is half a point shorter than the menu bar on
        // this M2 Air. Only active wings should use the taller menu-bar height.
        screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : topHeight
    }
    func layout(animated: Bool) {
        let width: CGFloat = model.expanded ? PanelLayout.width : notchWidth + model.compactIndicatorWidth
        let height: CGFloat = model.expanded ? topHeight + model.bodyHeight : (model.hasCompactActivity ? topHeight : idleHeight) + (model.musicTransitionActive ? 12 : 0)
        // Idle geometry matches the physical notch. Active indicators extend to its sides.
        let x = model.expanded ? notchCenterX - width / 2 : notchCenterX - notchWidth / 2 - model.compactLeftWidth
        let scale = screen.backingScaleFactor
        let alignedX = (x * scale).rounded() / scale
        let alignedY = ((screen.frame.maxY - height) * scale).rounded() / scale
        let frame = NSRect(x: alignedX, y: alignedY, width: width, height: height)
        windowAnimator.move(panel: panel, to: frame, reveal: model.expanded ? 1 : 0,
                            animated: animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) { [weak self] visibleFrame, reveal, settled in
            guard let self else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if self.model.morphing != !settled { self.model.morphing = !settled }
                if self.model.reveal != reveal { self.model.reveal = reveal }
                if self.model.presentationWidth != visibleFrame.width { self.model.presentationWidth = visibleFrame.width }
                if self.model.presentationHeight != visibleFrame.height { self.model.presentationHeight = visibleFrame.height }
                if self.model.presentationX != visibleFrame.minX - self.panel.frame.minX { self.model.presentationX = visibleFrame.minX - self.panel.frame.minX }
                if self.model.presentationY != self.panel.frame.maxY - visibleFrame.maxY { self.model.presentationY = self.panel.frame.maxY - visibleFrame.maxY }
            }
        }
    }
    @objc func screenChanged() { refreshView(); layout(animated: false) }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func checkForUpdates() {
        let alert = NSAlert()
        alert.messageText = "Running version " + (runningRelease?.label ?? "unknown")
        alert.informativeText = runningRelease?.status(onDisk: Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist"))
            ?? "Couldn’t read the running version."
        alert.addButton(withTitle: "Done")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

}

import QuartzCore
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
