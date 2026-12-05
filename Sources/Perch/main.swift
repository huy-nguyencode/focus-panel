import AppKit
import SwiftUI
import UniformTypeIdentifiers
import IOKit.ps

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
    @Published var pinned = UserDefaults.standard.bool(forKey: "pinned") {
        didSet { UserDefaults.standard.set(pinned, forKey: "pinned") }
    }
    @Published var tab = 4
    @Published private(set) var tabOrder = TabOrder.normalized(UserDefaults.standard.array(forKey: "viewOrder") as? [Int] ?? [])
    @Published private(set) var draggedTab: Int?
    private var tabDragInitialIndex: Int?
    private var suppressTabClickUntil = Date.distantPast
    @Published var musicPlaying = false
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
    @Published var battery: Int? = nil
    @Published var charging = false
    @Published var files: [URL] = []
    @Published var dropTarget = false
    @Published var message: String?
    var resize: (() -> Void)?
    var deadline: Date?
    var ticker: Timer?
    var hideWork: DispatchWorkItem?
    var openWork: DispatchWorkItem?
    @Published var editingTimer = false
    private var powerTimer: Timer?
    private var fileIcons: [URL: NSImage] = [:]

    init() {
        let savedDuration = UserDefaults.standard.integer(forKey: "duration")
        duration = (1...1440).contains(savedDuration) ? savedDuration : 15
        UserDefaults.standard.set(duration, forKey: "duration")
        files = Array((UserDefaults.standard.stringArray(forKey: "shelf") ?? []).prefix(20)).map { URL(fileURLWithPath: $0) }
        remaining = Double(duration * 60)
        if let stored = UserDefaults.standard.object(forKey: "deadline") as? Date {
            deadline = stored
            remaining = max(0, stored.timeIntervalSinceNow)
            phase = remaining > 0 ? .running : .finished
            if phase == .finished { deadline = nil; UserDefaults.standard.removeObject(forKey: "deadline") }
        } else if let paused = UserDefaults.standard.object(forKey: "paused") as? Double {
            remaining = paused.isFinite ? min(Double(duration * 60), max(0, paused)) : Double(duration * 60)
            phase = .paused
        }
        music.playbackChanged = { [weak self] playing in self?.musicPlaying = playing }
        music.trackTransition = { [weak self] duration in self?.showMusicTransition(duration: duration) }
        musicPlaying = music.playing
        updatePower()
        configureTicker()
        let power = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePower() }
        }
        power.tolerance = 3
        powerTimer = power
        RunLoop.main.add(power, forMode: .common)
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

    deinit { ticker?.invalidate(); powerTimer?.invalidate(); transitionEndWork?.cancel() }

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
    var progress: Double { 1 - remaining / Double(duration * 60) }
    var batterySymbol: String { charging ? "battery.100percent.bolt" : (battery ?? 0 > 70 ? "battery.100percent" : (battery ?? 0 > 30 ? "battery.50percent" : "battery.25percent")) }

    func setExpanded(_ value: Bool) {
        hideWork?.cancel()
        openWork?.cancel()
        guard expanded != value else { return }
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
                guard let self, !self.pinned, !self.dropTarget, !self.editingTimer, !(self.tab == 4 && self.calendar.requestingAccess), self.draggedTab == nil, !(self.pointerInside?() ?? false) else { return }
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
        if updated != tabOrder { tabOrder = updated }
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

    func chooseDuration(_ minutes: Int) {
        guard (1...1440).contains(minutes) else { return }
        duration = minutes
        UserDefaults.standard.set(minutes, forKey: "duration")
        reset()
    }
    func toggleTimer() {
        if phase == .running {
            remaining = max(0, deadline?.timeIntervalSinceNow ?? remaining)
            deadline = nil
            phase = .paused
            UserDefaults.standard.removeObject(forKey: "deadline")
            UserDefaults.standard.set(remaining, forKey: "paused")
        } else {
            if phase == .finished { remaining = Double(duration * 60) }
            deadline = Date().addingTimeInterval(remaining)
            phase = .running
            UserDefaults.standard.set(deadline, forKey: "deadline")
            UserDefaults.standard.removeObject(forKey: "paused")
        }
    }
    func reset() {
        deadline = nil; phase = .ready; remaining = Double(duration * 60)
        UserDefaults.standard.removeObject(forKey: "deadline")
        UserDefaults.standard.removeObject(forKey: "paused")
    }
    func tick() {
        if phase == .running, let deadline {
            remaining = max(0, deadline.timeIntervalSinceNow)
            if remaining <= 0 {
                phase = .finished; self.deadline = nil
                UserDefaults.standard.removeObject(forKey: "deadline")
                NSSound(named: "Glass")?.play()
                tab = 0; setExpanded(true)
            }
        }
    }
    func updatePower() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        var nextBattery: Int?
        var nextCharging = false
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let capacity = d[kIOPSCurrentCapacityKey] as? Int,
                  let maxCapacity = d[kIOPSMaxCapacityKey] as? Int, maxCapacity > 0 else { continue }
            nextBattery = Int(Double(capacity) / Double(maxCapacity) * 100)
            nextCharging = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            break
        }
        if battery != nextBattery { battery = nextBattery }
        if charging != nextCharging { charging = nextCharging }
    }
    func addFiles(_ urls: [URL]) {
        for url in urls where url.isFileURL && !files.contains(url) {
            if files.count >= 20 { message = "Your shelf holds up to 20 files."; break }
            files.append(url)
        }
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

private enum PerchTheme {
    static let accent = IslandPalette.accent
    static let text = IslandPalette.text
    static let muted = IslandPalette.secondary
    static let width: CGFloat = 380
    static let focusHeight: CGFloat = 92
    static func contentHeight(for tab: Int) -> CGFloat { tab == 4 ? 280 : tab == 5 ? 210 : tab == 0 ? focusHeight : 138 }
    static func bodyHeight(for tab: Int) -> CGFloat { contentHeight(for: tab) + 74 }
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
    private let accent = PerchTheme.accent
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78) }

    var body: some View {
        GeometryReader { _ in
            surface.offset(x: model.presentationX, y: model.presentationY)
        }
        .foregroundStyle(PerchTheme.text)
        .buttonStyle(QuietButtonStyle())
        .preferredColorScheme(.dark)
        .animation(motion, value: model.tab)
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
                        Text(model.timeText).font(.system(size: 11, weight: .medium)).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                    }
                    .foregroundStyle(accent.opacity(model.phase == .paused ? 0.6 : 0.85))
                    .opacity(Double(pow(1 - model.reveal, 2)))
                    .frame(width: 64, height: topHeight)
                    .accessibilityHidden(true)
                }
                if model.musicPlaying {
                    PlaybackEqualizer(isPlaying: model.musicPlaying && !model.expanded)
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
                HStack(spacing: 4) {
                    HStack(spacing: 4) {
                        ForEach(model.tabOrder, id: \.self) { id in
                            if let view = IslandTab(rawValue: id) {
                                tabButton(view.title, index: id)
                            }
                        }
                    }
                    .coordinateSpace(name: "viewTabs")
                    .animation(motion, value: model.tabOrder)
                    Spacer(minLength: 0)
                    batteryStatus
                    Spacer(minLength: 0)
                    Button { model.pinned.toggle() } label: {
                        Image(systemName: model.pinned ? "pin.fill" : "pin")
                            .foregroundStyle(model.pinned ? accent : PerchTheme.muted)
                            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                            .frame(width: 26, height: 28)
                    }.help(model.pinned ? "Unpin panel" : "Keep panel open")
                    Button { model.setExpanded(false) } label: {
                        Image(systemName: "chevron.up").foregroundStyle(PerchTheme.muted).frame(width: 24, height: 28)
                    }.help("Collapse")
                }.font(.system(size: 11, weight: .medium)).frame(height: 28)
                    .opacity(revealOpacity(from: 0.28, through: 0.82))
                ZStack {
                    if model.tab == 5 {
                        CameraPane(camera: model.camera).transition(.opacity)
                    } else if model.tab == 4 {
                        HubPane(calendar: model.calendar).transition(.opacity)
                    } else if model.tab == 0 {
                        focus.transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 5)))
                    } else if model.tab == 3 {
                        ClipboardPane(clipboard: model.clipboard).transition(.opacity)
                    } else if model.tab == 2 {
                        MusicPane(music: model.music).transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 5)))
                    } else {
                        shelf.transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 5)))
                    }
                }.frame(height: PerchTheme.contentHeight(for: model.tab)).clipped()
                    .opacity(contentOpacity)
                    .blur(radius: reduceMotion ? 0 : 1.5 * (1 - model.reveal))

            }
            .padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 18)
            .frame(width: PerchTheme.width, height: PerchTheme.bodyHeight(for: model.tab))
            .scaleEffect(reduceMotion ? 1 : 0.985 + 0.015 * model.reveal, anchor: .top)
            .offset(y: reduceMotion ? 0 : -4 * (1 - model.reveal))
            .allowsHitTesting(model.expanded && model.reveal > 0.8)
            .accessibilityHidden(!model.expanded)
            }
        }
        .frame(width: model.presentationWidth, height: model.presentationHeight, alignment: .top)
        .background {
            Color.black.opacity(model.hasCompactActivity || model.expanded || model.morphing ? 1 : 0)
        }
        .overlay(alignment: .bottom) {
            if model.musicTransitionActive {
                MusicTransitionGlow(until: model.musicTransitionUntil, duration: model.musicTransitionDuration)
                    .frame(height: 12)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .clipShape(LiquidIslandShape(reveal: reduceMotion ? (model.expanded ? 1 : 0) : model.reveal))
        .overlay {
            LiquidIslandShape(reveal: reduceMotion ? (model.expanded ? 1 : 0) : model.reveal)
                .stroke(model.dropTarget ? accent.opacity(0.75) : Color.white.opacity(0.07 * Double(model.reveal)), lineWidth: 0.5)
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
            for provider in providers.prefix(max(0, 20 - model.files.count)) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { model.addFiles([url]) } }
                }
            }
            return !providers.isEmpty
        }
        .alert("File shelf", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }
    private func revealOpacity(from start: CGFloat, through end: CGFloat) -> Double {
        let value = Double(min(1, max(0, (model.reveal - start) / (end - start))))
        return value * value * (3 - 2 * value)
    }

    private var contentOpacity: Double { revealOpacity(from: 0.48, through: 0.97) }

    private func batteryGradient(_ level: Int) -> LinearGradient {
        let fraction = Double(min(100, max(0, level))) / 100
        let hue = fraction * 0.34
        return LinearGradient(colors: [
            Color(hue: hue, saturation: 0.8, brightness: 0.95),
            Color(hue: min(0.38, hue + 0.025), saturation: 0.4, brightness: 1)
        ], startPoint: .leading, endPoint: .trailing)
    }

    private var batteryStatus: some View {
        HStack(spacing: 6) {
            if let level = model.battery {
                HStack(spacing: 1.5) {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2.5).strokeBorder(PerchTheme.muted.opacity(0.65), lineWidth: 0.8)
                        RoundedRectangle(cornerRadius: 1.3)
                            .fill(batteryGradient(level))
                            .frame(width: 20 * CGFloat(min(100, max(0, level))) / 100, height: 8)
                            .padding(.leading, 2)
                        if model.charging {
                            Image(systemName: "bolt.fill").font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 1).frame(maxWidth: .infinity)
                        }
                    }.frame(width: 24, height: 12)
                    Capsule().fill(PerchTheme.muted.opacity(0.5)).frame(width: 1.5, height: 4)
                }
                Text("\(level)%").font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(batteryGradient(level))
            } else {
                Image(systemName: "powerplug.fill").font(.system(size: 10))
                Text("AC").font(.system(size: 10, weight: .medium))
            }
        }
        .foregroundStyle(PerchTheme.muted)
        .padding(.horizontal, 8).frame(height: 22)
        .background(.white.opacity(0.035), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.045), lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.battery.map { "Battery \($0) percent, \(model.charging ? "connected to power" : "on battery")" } ?? "External power")
        .help(model.battery.map { "\($0)% · \(model.charging ? "Connected to power" : "On battery")" } ?? "External power")
    }

    func tabButton(_ title: String, index: Int) -> some View {
        Button { model.selectTab(index) } label: {
            Image(systemName: index == 5 ? "camera" : index == 4 ? "house" : index == 0 ? "timer" : index == 1 ? "tray" : index == 2 ? "music.note" : "doc.on.clipboard")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(model.tab == index ? PerchTheme.text : PerchTheme.muted)
                .frame(width: 26, height: 28)
                .background {
                    if model.tab == index {
                        Capsule().fill(.white.opacity(0.07)).matchedGeometryEffect(id: "tab", in: selection)
                    }
                }
                .overlay {
                    if model.draggedTab == index {
                        Capsule().strokeBorder(accent.opacity(0.65), lineWidth: 0.8)
                    }
                }
                .opacity(model.draggedTab == index ? 0.7 : 1)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .named("viewTabs"))
                .updating($tabDragActive) { _, active, _ in active = true }
                .onChanged { value in model.dragTab(index, translation: value.translation.width) }
                .onEnded { _ in model.finishTabDrag() }
        )
        .help(title + " · Drag to reorder").accessibilityLabel(title)
    }
    var focus: some View {
        VStack(alignment: .leading, spacing: 9) {
            if model.editingTimer {
                VStack(alignment: .leading, spacing: 3) {
                    Text(validMinutes == nil ? "Enter 1–1,440 whole minutes" : "Custom duration")
                        .font(IslandType.caption).foregroundStyle(PerchTheme.muted)
                    HStack(spacing: 6) {
                        TextField("15", text: $customMinutes)
                            .textFieldStyle(.plain).font(IslandType.countdown).tracking(-0.5)
                            .frame(width: 96).focused($minutesFocused)
                            .accessibilityLabel("Duration in minutes").onSubmit { saveMinutes() }
                        Text("min").font(IslandType.caption).foregroundStyle(PerchTheme.muted)
                        Spacer()
                        Button { model.editingTimer = false } label: {
                            Image(systemName: "xmark").frame(width: 28, height: 30)
                        }.accessibilityLabel("Cancel").keyboardShortcut(.cancelAction)
                        Button { saveMinutes() } label: {
                            Image(systemName: "checkmark").frame(width: 34, height: 34)
                                .background(accent.opacity(0.12), in: Circle())
                        }.disabled(validMinutes == nil).accessibilityLabel("Set timer")
                    }
                }.frame(height: 58)
                .task { await Task.yield(); minutesFocused = true }
            } else {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.phase == .finished ? "Complete" : model.phase == .running ? "Focusing" : model.phase == .paused ? "Paused" : "Focus timer")
                        .font(IslandType.caption).foregroundStyle(PerchTheme.muted)
                        .lineLimit(1).fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                    Button { customMinutes = String(model.duration); model.editTimer() } label: {
                        Text(model.timeText).font(IslandType.countdown).tracking(-0.5)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: model.timeText)
                    }
                    .help("Set a custom timer")
                    .accessibilityLabel("Set custom timer, " + model.timeText)
                }
                Spacer(minLength: 0)
                Button { model.reset() } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 11)).foregroundStyle(PerchTheme.muted).frame(width: 26, height: 32)
                }.help("Reset timer")
                Button { model.toggleTimer() } label: {
                    ZStack {
                        Circle().fill(accent.opacity(0.12)).frame(width: 34, height: 34)
                        Circle().stroke(accent.opacity(0.15), lineWidth: 1).frame(width: 34, height: 34)
                        Circle().trim(from: 0, to: min(1, max(0, model.progress)))
                            .stroke(accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: 34, height: 34)
                            .animation(reduceMotion ? nil : .linear(duration: 0.5), value: model.progress)
                        Image(systemName: model.phase == .running ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    }
                }.help(model.phase == .running ? "Pause timer" : "Start timer")
            }.frame(height: 58)
            }
            HStack(spacing: 6) {
                ForEach([15, 30, 60], id: \.self) { minutes in
                    Button { model.chooseDuration(minutes); model.editingTimer = false } label: {
                        Text(minutes == 60 ? "1 hour" : "\(minutes) min").font(IslandType.action)
                            .foregroundStyle(model.duration == minutes ? accent : PerchTheme.muted)
                            .frame(maxWidth: .infinity).frame(height: 25)
                            .background {
                                if model.duration == minutes {
                                    Capsule().fill(accent.opacity(0.09)).matchedGeometryEffect(id: "duration", in: selection)
                                }
                            }
                    }.disabled(model.phase == .running || model.phase == .paused)
                }
            }
        }.frame(height: PerchTheme.focusHeight)
    }
    var shelf: some View {
        VStack(spacing: 9) {
            HStack {
                Text(model.files.isEmpty ? "File shelf" : "\(model.files.count) on your shelf")
                    .font(IslandType.caption).foregroundStyle(PerchTheme.muted)
                Spacer()
                Button { model.pickFiles() } label: {
                    Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(accent).frame(width: 24, height: 22)
                }.help("Add files or folders")
            }
            if model.files.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "tray").font(.system(size: 22, weight: .ultraLight)).foregroundStyle(accent.opacity(0.8))
                    Text("Drop files here").font(IslandType.title)
                    Text("Originals stay where they are.").font(IslandType.caption).foregroundStyle(PerchTheme.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.02), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.045), style: StrokeStyle(lineWidth: 0.5, dash: [3, 4])))
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(model.files, id: \.self) { url in
                            HStack(spacing: 8) {
                                Image(nsImage: model.fileIcon(for: url)).resizable().frame(width: 22, height: 22)
                                Button { model.openFile(url) } label: {
                                    Text(url.lastPathComponent).font(IslandType.body).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                                }.help(url.path)
                                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                                    Image(systemName: "folder").foregroundStyle(PerchTheme.muted).frame(width: 20, height: 24)
                                }.help("Reveal in Finder")
                                Button { model.remove(url) } label: {
                                    Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(PerchTheme.muted).frame(width: 20, height: 24)
                                }.help("Remove from shelf")
                            }.padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 8))
                                .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 4)))
                                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
        }.frame(height: 138)
    }
}

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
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
        menu.addItem(withTitle: "Open panel", action: #selector(show), keyEquivalent: "o").target = self
        menu.addItem(withTitle: "Toggle Pin", action: #selector(pin), keyEquivalent: "p").target = self
        menu.addItem(withTitle: "Preview music transition", action: #selector(previewMusicTransition), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Running version " + (runningRelease?.label ?? "unknown"), action: nil, keyEquivalent: "")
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
        let width: CGFloat = model.expanded ? PerchTheme.width : notchWidth + model.compactIndicatorWidth
        let height: CGFloat = model.expanded ? topHeight + PerchTheme.bodyHeight(for: model.tab) : (model.hasCompactActivity ? topHeight : idleHeight) + (model.musicTransitionActive ? 12 : 0)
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
    @objc func show() { model.setExpanded(true); panel.orderFrontRegardless() }
    @objc func pin() { model.pinned.toggle(); show() }
    @objc func previewMusicTransition() { model.showMusicTransition() }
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
