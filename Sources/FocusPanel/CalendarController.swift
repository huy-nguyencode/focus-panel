import AppKit
import SwiftUI
import EventKit

// Keep EventKit objects and predicates on one queue. Only plain snapshots leave it.
private final class CalendarWorker: @unchecked Sendable {
    private lazy var store = EKEventStore()

    func renewStore() { store = EKEventStore() }

    func requestAccess(_ completion: @escaping (Bool) -> Void) {
        store.requestFullAccessToEvents { granted, _ in completion(granted) }
    }

    func read(day: DateInterval) -> [CalendarItem] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let start = day.start
        let end = day.end
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter { $0.status != .canceled && $0.startDate < end && $0.endDate > start }
            .sorted { $0.startDate < $1.startDate }.prefix(200).map { event in
                let color = NSColor(cgColor: event.calendar.cgColor)?.usingColorSpace(.deviceRGB)
                return CalendarItem(id: (event.eventIdentifier ?? "event") + "-" + String(event.startDate.timeIntervalSinceReferenceDate),
                                    title: String((event.title ?? "Untitled event").prefix(256)),
                                    start: event.startDate, end: event.endDate, allDay: event.isAllDay,
                                    red: Double(color?.redComponent ?? 1), green: Double(color?.greenComponent ?? 0.29),
                                    blue: Double(color?.blueComponent ?? 0.32),
                                    location: String((event.location ?? "").prefix(256)),
                                    calendarName: String((event.calendar.title).prefix(128)))
            }
    }
}

@MainActor
final class CalendarController: ObservableObject {
    @Published private(set) var openingRevision = 0
    @Published private(set) var now = Date()
    private(set) lazy var day = CalendarTimeline.day(containing: now)
    private(set) var placements: [CalendarPlacement] = []
    private(set) var allDayEvents: [CalendarItem] = []
    @Published private(set) var events: [CalendarItem] = [] { didSet { updateLayout() } }
    @Published private(set) var authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    @Published private(set) var denied = EKEventStore.authorizationStatus(for: .event) == .denied || EKEventStore.authorizationStatus(for: .event) == .restricted
    @Published private(set) var loading = false
    // False until today's events have been read since Home was last opened.
    @Published private(set) var loaded = false
    @Published var selectedEventID: String?
    var selectedEvent: CalendarItem? { events.first { $0.id == selectedEventID } }
    private let worker = CalendarWorker()
    private let queue = DispatchQueue(label: "local.personal.calendar", qos: .utility)
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var changeWork: DispatchWorkItem?
    private var visible = false
    private(set) var requestingAccess = false
    private var refreshing = false
    private var refreshAgain = false
    private var visibilityRevision = 0
    private var lastFetch = Date.distantPast
    private var fetchedDay: DateInterval?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.storeChanged() }
        }
    }

    deinit {
        timer?.invalidate(); changeWork?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        visibilityRevision += 1
        lastFetch = .distantPast
        timer?.invalidate(); timer = nil
        if !visible {
            changeWork?.cancel()
            refreshAgain = false
            if !events.isEmpty { events = [] }
            if loading { loading = false }
            if loaded { loaded = false }
            if selectedEventID != nil { selectedEventID = nil }
        }
        if visible {
            refresh()
            openingRevision += 1
            let tick = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            tick.tolerance = 3
            timer = tick
            RunLoop.main.add(tick, forMode: .common)
        }
    }

    func connect() {
        guard !loading, !requestingAccess else { return }
        requestingAccess = true
        loading = true
        queue.async { [weak self, worker, queue] in
            worker.requestAccess { granted in
                queue.async {
                    if granted { worker.renewStore() }
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.requestingAccess = false
                        self.loading = false
                        self.lastFetch = .distantPast
                        self.authorized = granted
                        let status = EKEventStore.authorizationStatus(for: .event)
                        self.denied = status == .denied || status == .restricted
                        self.refresh()
                    }
                }
            }
        }
    }

    private func storeChanged() {
        guard visible else { return }
        changeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.lastFetch = .distantPast
            self?.refresh()
        }
        changeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func refresh() {
        guard visible else { return }
        now = Date()
        let currentDay = CalendarTimeline.day(containing: now)
        if currentDay != day {
            day = currentDay
            loaded = false
            updateLayout()
        }
        let status = EKEventStore.authorizationStatus(for: .event)
        let nextAuthorized = status == .fullAccess
        let nextDenied = status == .denied || status == .restricted
        if authorized != nextAuthorized { authorized = nextAuthorized }
        if denied != nextDenied { denied = nextDenied }
        guard authorized else { if !events.isEmpty { events = [] }; return }
        guard visible else { return }
        guard !refreshing else { refreshAgain = true; return }
        let day = self.day
        guard fetchedDay != day || now.timeIntervalSince(lastFetch) >= 120 else { return }
        let revision = visibilityRevision
        lastFetch = now
        fetchedDay = day
        refreshing = true
        if events.isEmpty && !loading { loading = true }
        queue.async { [weak self, worker] in
            let events = autoreleasepool { worker.read(day: day) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing = false
                if self.loading { self.loading = false }
                if self.visible && revision == self.visibilityRevision && self.day == day && EKEventStore.authorizationStatus(for: .event) == .fullAccess {
                    if self.events != events { self.events = events }
                    if !self.loaded {
                        self.loaded = true
                        self.openingRevision += 1 // Reposition now that events are known.
                    }
                } else {
                    if EKEventStore.authorizationStatus(for: .event) != .fullAccess { self.authorized = false }
                    if !self.events.isEmpty { self.events = [] }
                }
                if self.refreshAgain { self.refreshAgain = false; self.refresh() }
            }
        }
    }

    private func updateLayout() {
        placements = CalendarTimeline.placements(events, start: day.start, height: CalendarTimeline.dayHeight(day), window: day.duration)
        allDayEvents = events.filter(\.allDay)
    }

    func openCalendar() { openApp("com.apple.iCal") }
    func openSettings() { openApp("com.apple.systempreferences") }
    private func openApp(_ identifier: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return }
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

struct HubPane: View {
    @ObservedObject var calendar: CalendarController
    private let accent = IslandPalette.homeAccent
    private var day: DateInterval { calendar.day }
    private var timelineHeight: CGFloat { CalendarTimeline.dayHeight(day) }

    private var headline: CalendarTimeline.Headline {
        CalendarTimeline.headline(events: calendar.events, now: calendar.now, loaded: calendar.loaded)
    }

    private var headlineRow: some View {
        let headline = self.headline
        let event = calendar.events.first { $0.id == headline.eventID }
        let color = event.map { eventColor(for: $0) } ?? accent
        return Button { calendar.selectedEventID = headline.eventID } label: {
            HStack(spacing: 8) {
                Capsule().fill(color).frame(width: 3, height: 22)
                Text(headline.title).font(IslandType.title).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(headline.detail).font(IslandType.time).foregroundStyle(event == nil ? IslandPalette.secondary : IslandPalette.text.opacity(0.85))
                    .lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 36)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
        .disabled(event == nil)
        .help(event == nil ? headline.detail : headline.title + " · Show details")
        .accessibilityLabel(headline.title + ", " + headline.detail)
    }

    private func eventDetails(_ event: CalendarItem) -> some View {
        let color = eventColor(for: event)
        let sameDay = Calendar.current.isDate(event.start, inSameDayAs: event.end)
        let start = event.start.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
        let end = event.end.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Capsule().fill(color).frame(width: 3, height: 18)
                Text(event.title).font(IslandType.title).lineLimit(3).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Label(start + " – " + end, systemImage: "clock")
            if !event.location.isEmpty {
                Label { Text(event.location).lineLimit(2).textSelection(.enabled) } icon: { Image(systemName: "mappin.and.ellipse") }
                    .help(event.location)
            }
            if !event.calendarName.isEmpty { Label(event.calendarName, systemImage: "calendar").lineLimit(1) }
            Spacer(minLength: 0)
            HStack {
                Button { calendar.selectedEventID = nil } label: {
                    Label("Back", systemImage: "chevron.left").frame(height: 28).padding(.trailing, 8)
                }.keyboardShortcut(.cancelAction).accessibilityLabel("Back to timeline")
                Spacer()
                Button { calendar.openCalendar() } label: {
                    Text("Open Calendar").foregroundStyle(accent).padding(.horizontal, 12).frame(height: 28)
                        .background(accent.opacity(0.14), in: Capsule())
                }
            }.font(IslandType.action)
        }
        .font(IslandType.body).foregroundStyle(IslandPalette.text)
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private func eventColor(for event: CalendarItem) -> Color {
        let nsColor = NSColor(calibratedRed: event.red, green: event.green, blue: event.blue, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        nsColor.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        let liftedV = min(1.0, max(0.72, v * 1.1))
        let liftedS = min(0.92, max(0.32, s))
        return Color(hue: Double(h), saturation: Double(liftedS), brightness: Double(liftedV))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(calendar.now, format: .dateTime.weekday(.wide)).foregroundStyle(accent.opacity(0.9)).fixedSize()
                        let allDay = calendar.allDayEvents.map(\.title)
                        if !allDay.isEmpty {
                            Text("· All day: " + allDay.joined(separator: ", ")).foregroundStyle(IslandPalette.secondary)
                                .lineLimit(1).help(allDay.joined(separator: "\n"))
                        }
                    }.font(IslandType.caption)
                    Text(calendar.now, format: .dateTime.month(.wide).day().year())
                        .font(IslandType.date).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer()
                if calendar.loading { ProgressView().controlSize(.mini) }
                BatteryStatusView().padding(.trailing, 4)
                Button { calendar.openCalendar() } label: {
                    Image(systemName: "calendar").font(.system(size: 14, weight: .medium)).foregroundStyle(accent).frame(width: 28, height: 32)
                        .background(accent.opacity(0.12), in: Circle())
                }.help("Open Apple Calendar").accessibilityLabel("Open Apple Calendar")
            }.frame(height: 40)
            if calendar.authorized {
                headlineRow
                ZStack {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        ZStack(alignment: .topLeading) {
                            timeline
                            // A real layout position is required for scrollTo;
                            // an offset on a painted overlay is not a scroll anchor.
                            VStack(spacing: 0) {
                                Color.clear.frame(height: CalendarTimeline.openingOffset(
                                    now: calendar.now, day: day, placements: calendar.placements))
                                Color.clear.frame(height: 14).id("opening-position")
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: CalendarTimeline.viewportHeight)
                    .task(id: calendar.openingRevision) {
                        // Wait for the opening layout before positioning. Also
                        // runs on reopen when SwiftUI keeps the Hub mounted.
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo("opening-position", anchor: .top)
                    }
                    .onChange(of: day.start) { _, _ in proxy.scrollTo("opening-position", anchor: .top) }
                    .accessibilityLabel("Today's calendar timeline, scroll through the day")
                }
                .opacity(calendar.selectedEvent == nil ? 1 : 0)
                .allowsHitTesting(calendar.selectedEvent == nil)
                .accessibilityHidden(calendar.selectedEvent != nil)
                if let event = calendar.selectedEvent { eventDetails(event).transition(.opacity) }
                }.frame(height: CalendarTimeline.viewportHeight)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.clock").font(.system(size: 26, weight: .regular)).foregroundStyle(accent)
                        .shadow(color: accent.opacity(0.35), radius: 8)
                    Text(calendar.denied ? "Calendar access is off" : "Your day, close by")
                        .font(IslandType.title)
                    Text(calendar.denied ? "Enable Focus Panel in System Settings → Privacy & Security → Calendars." : "Connect Apple Calendar to see upcoming events. macOS requests full calendar access; this panel only reads events.")
                        .font(IslandType.caption).foregroundStyle(IslandPalette.secondary).multilineTextAlignment(.center).lineSpacing(3)
                    Button(calendar.denied ? "Open Settings" : "Connect Calendar") {
                        if calendar.denied { calendar.openSettings() } else { calendar.connect() }
                    }.font(IslandType.action).foregroundStyle(accent)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(accent.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(accent.opacity(0.28), lineWidth: 0.6))
                        .disabled(calendar.loading)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(height: 280)
    }

    private var timeline: some View {
        GeometryReader { geometry in
            let placements = calendar.placements
            ZStack(alignment: .topLeading) {
                ForEach(0...Int(day.duration / 3600), id: \.self) { index in
                    let y = CGFloat(index) * CalendarTimeline.hourHeight
                    let time = day.start.addingTimeInterval(Double(index) * 3600)
                    HStack(spacing: 8) {
                        Text(time, format: .dateTime.hour().minute())
                            .font(IslandType.time).foregroundStyle(IslandPalette.secondary)
                            .lineLimit(1).frame(width: 56, alignment: .trailing)
                        Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
                    }.frame(height: 12).offset(y: max(0, min(timelineHeight - 12, y - 6)))
                }
                ForEach(placements) { item in
                    let available = max(0, geometry.size.width - 66)
                    let width = available / CGFloat(item.columns)
                    let color = eventColor(for: item.event)
                    Button { calendar.selectedEventID = item.id } label: {
                        HStack(spacing: 6) {
                            Capsule().fill(color).frame(width: 2.5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.event.title).font(IslandType.action).lineLimit(item.height >= 48 ? 2 : 1)
                                if item.height >= 48 {
                                    Text(item.event.start, format: .dateTime.hour().minute())
                                        .font(IslandType.time).foregroundStyle(IslandPalette.text.opacity(0.75))
                                }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }.padding(.horizontal, 6).padding(.vertical, 4)
                            .frame(width: max(1, width - 3), height: max(1, item.height - 2), alignment: .topLeading)
                            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.32), lineWidth: 0.6))
                            .clipped().contentShape(Rectangle())
                    }
                    .help(item.event.title + " · " + item.event.start.formatted(date: .abbreviated, time: .shortened) + " – " + item.event.end.formatted(date: .abbreviated, time: .shortened))
                    .accessibilityLabel(item.event.title + ", " + item.event.start.formatted(date: .abbreviated, time: .shortened) + " to " + item.event.end.formatted(date: .abbreviated, time: .shortened))
                    .offset(x: 64 + CGFloat(item.column) * width, y: item.top)
                }
                if calendar.loaded && placements.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(IslandPalette.focusGlow)
                            .shadow(color: IslandPalette.focusGlow.opacity(0.4), radius: 8)
                        Text("Nothing scheduled").font(IslandType.title)
                        Text("Today is wide open").font(IslandType.caption).foregroundStyle(IslandPalette.secondary)
                    }.frame(width: max(0, geometry.size.width - 64), height: 72)
                        .offset(x: 64, y: CalendarTimeline.emptyMessageTop(now: calendar.now, day: day, messageHeight: 72))
                }
                HStack(spacing: 4) {
                    Text(calendar.now, format: .dateTime.hour().minute())
                        .font(IslandType.time)
                        .lineLimit(1).frame(width: 56, alignment: .trailing)
                        .padding(.vertical, 1)
                        .background(Color(white: 0.06).opacity(0.9), in: Capsule())
                    Circle().fill(accent).frame(width: 6, height: 6)
                        .shadow(color: accent.opacity(0.7), radius: 4)
                    Rectangle().fill(accent.opacity(0.85)).frame(height: 1.2)
                }
                .foregroundStyle(accent)
                .frame(height: 14)
                .offset(y: max(0, min(timelineHeight - 14, CalendarTimeline.currentTimeOffset(calendar.now, day: day) - 7)))
                .allowsHitTesting(false)
                .accessibilityLabel("Current time, " + calendar.now.formatted(date: .omitted, time: .shortened))
            }
        }.frame(height: timelineHeight)
    }
}
