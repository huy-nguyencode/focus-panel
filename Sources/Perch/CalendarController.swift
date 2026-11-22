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

    func read(start: Date) -> [CalendarItem] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let day = CalendarTimeline.day(containing: start)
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
                                    blue: Double(color?.blueComponent ?? 0.32))
            }
    }
}

@MainActor
final class CalendarController: ObservableObject {
    @Published private(set) var openingRevision = 0
    @Published private(set) var now = Date() {
        didSet { if CalendarTimeline.day(containing: oldValue) != CalendarTimeline.day(containing: now) { updateLayout() } }
    }
    private(set) var placements: [CalendarPlacement] = []
    private(set) var allDayEvents: [CalendarItem] = []
    @Published private(set) var events: [CalendarItem] = [] { didSet { updateLayout() } }
    @Published private(set) var authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    @Published private(set) var denied = EKEventStore.authorizationStatus(for: .event) == .denied || EKEventStore.authorizationStatus(for: .event) == .restricted
    @Published private(set) var loading = false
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
        let status = EKEventStore.authorizationStatus(for: .event)
        let nextAuthorized = status == .fullAccess
        let nextDenied = status == .denied || status == .restricted
        if authorized != nextAuthorized { authorized = nextAuthorized }
        if denied != nextDenied { denied = nextDenied }
        guard authorized else { if !events.isEmpty { events = [] }; return }
        guard visible else { return }
        guard !refreshing else { refreshAgain = true; return }
        let day = CalendarTimeline.day(containing: now)
        guard fetchedDay != day || now.timeIntervalSince(lastFetch) >= 120 else { return }
        let revision = visibilityRevision
        lastFetch = now
        fetchedDay = day
        refreshing = true
        if events.isEmpty && !loading { loading = true }
        let start = now
        queue.async { [weak self, worker] in
            let events = autoreleasepool { worker.read(start: start) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing = false
                if self.loading { self.loading = false }
                if self.visible && revision == self.visibilityRevision && CalendarTimeline.day(containing: self.now) == day && EKEventStore.authorizationStatus(for: .event) == .fullAccess {
                    if self.events != events { self.events = events }
                } else {
                    if EKEventStore.authorizationStatus(for: .event) != .fullAccess { self.authorized = false }
                    if !self.events.isEmpty { self.events = [] }
                }
                if self.refreshAgain { self.refreshAgain = false; self.refresh() }
            }
        }
    }

    private func updateLayout() {
        let day = CalendarTimeline.day(containing: now)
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
    private let accent = IslandPalette.accent
    private var day: DateInterval { CalendarTimeline.day(containing: calendar.now) }
    private var timelineHeight: CGFloat { CalendarTimeline.dayHeight(day) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(calendar.now, format: .dateTime.weekday(.wide))
                        .font(.system(size: 10)).foregroundStyle(.gray)
                    Text(calendar.now, format: .dateTime.month(.wide).day().year())
                        .font(.system(size: 19, weight: .light)).lineLimit(1)
                }
                Spacer()
                if calendar.loading { ProgressView().controlSize(.mini) }
                Button { calendar.openCalendar() } label: {
                    Image(systemName: "calendar").font(.system(size: 14)).foregroundStyle(accent).frame(width: 28, height: 32)
                }.help("Open Apple Calendar").accessibilityLabel("Open Apple Calendar")
            }.frame(height: 36)
            if calendar.authorized {
                HStack(spacing: 6) {
                    Text("TODAY").font(.system(size: 8, weight: .semibold)).tracking(1).foregroundStyle(.gray)
                    Spacer(minLength: 0)
                    let allDay = calendar.allDayEvents
                    if !allDay.isEmpty {
                        Text("All day · " + allDay.map(\.title).joined(separator: ", "))
                            .font(.system(size: 9)).foregroundStyle(.gray).lineLimit(1)
                            .help(allDay.map(\.title).joined(separator: "\n"))
                    }
                }.frame(height: 16)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        ZStack(alignment: .topLeading) {
                            timeline
                            // A real layout position is required for scrollTo;
                            // an offset on a painted overlay is not a scroll anchor.
                            VStack(spacing: 0) {
                                Color.clear.frame(height: max(0, min(timelineHeight - 14,
                                    CalendarTimeline.currentTimeOffset(calendar.now, day: day) - 7)))
                                Color.clear.frame(height: 14).id("current-time")
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 204)
                    .task(id: calendar.openingRevision) {
                        // Wait for the opening layout before positioning. Also
                        // runs on reopen when SwiftUI keeps the Hub mounted.
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo("current-time", anchor: .top)
                    }
                    .onChange(of: day.start) { _, _ in proxy.scrollTo("current-time", anchor: .top) }
                    .accessibilityLabel("Today's calendar timeline, scroll through the day")
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.clock").font(.system(size: 25, weight: .ultraLight)).foregroundStyle(accent)
                    Text(calendar.denied ? "Calendar access is off" : "Your day, close by")
                        .font(.system(size: 13, weight: .medium))
                    Text(calendar.denied ? "Enable Focus Panel in System Settings → Privacy & Security → Calendars." : "Connect Apple Calendar to see upcoming events. macOS requests full calendar access; this panel only reads events.")
                        .font(.system(size: 10)).foregroundStyle(.gray).multilineTextAlignment(.center)
                    Button(calendar.denied ? "Open Settings" : "Connect Calendar") {
                        if calendar.denied { calendar.openSettings() } else { calendar.connect() }
                    }.font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(accent.opacity(0.1), in: Capsule()).disabled(calendar.loading)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(height: 280)
    }

    private var timeline: some View {
        GeometryReader { geometry in
            let placements = calendar.placements
            ZStack(alignment: .topLeading) {
                ForEach(0...Int(day.duration / 3600), id: \.self) { index in
                    let y = CGFloat(index) * 68
                    let time = day.start.addingTimeInterval(Double(index) * 3600)
                    HStack(spacing: 8) {
                        Text(time, format: .dateTime.hour().minute())
                            .font(.system(size: 9)).monospacedDigit().foregroundStyle(.gray)
                            .frame(width: 45, alignment: .trailing)
                        Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5)
                    }.frame(height: 12).offset(y: max(0, min(timelineHeight - 12, y - 6)))
                }
                ForEach(placements) { item in
                    let available = max(0, geometry.size.width - 59)
                    let width = available / CGFloat(item.columns)
                    let color = IslandPalette.silver
                    Button { calendar.openCalendar() } label: {
                        HStack(spacing: 6) {
                            Capsule().fill(color).frame(width: 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.event.title).font(.system(size: 10, weight: .medium)).lineLimit(item.height >= 48 ? 2 : 1)
                                if item.height >= 42 {
                                    Text(item.event.start, format: .dateTime.hour().minute())
                                        .font(.system(size: 8)).foregroundStyle(.gray)
                                }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }.padding(6)
                            .frame(width: max(1, width - 3), height: max(1, item.height - 2), alignment: .topLeading)
                            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(0.2), lineWidth: 0.5))
                            .clipped().contentShape(Rectangle())
                    }
                    .help(item.event.title + " · " + item.event.start.formatted(date: .abbreviated, time: .shortened) + " – " + item.event.end.formatted(date: .abbreviated, time: .shortened))
                    .accessibilityLabel(item.event.title + ", " + item.event.start.formatted(date: .abbreviated, time: .shortened) + " to " + item.event.end.formatted(date: .abbreviated, time: .shortened))
                    .offset(x: 57 + CGFloat(item.column) * width, y: item.top)
                }
                if placements.isEmpty {
                    VStack(spacing: 5) {
                        Text("Nothing scheduled").font(.system(size: 12))
                        Text("Today is clear").font(.system(size: 10)).foregroundStyle(.gray)
                    }.frame(width: max(0, geometry.size.width - 57), height: timelineHeight)
                        .offset(x: 57)
                }
                HStack(spacing: 4) {
                    Text(calendar.now, format: .dateTime.hour().minute())
                        .font(.system(size: 9, weight: .semibold)).monospacedDigit()
                        .frame(width: 49, alignment: .trailing)
                        .background(.black)
                    Circle().fill(accent).frame(width: 5, height: 5)
                    Rectangle().fill(accent.opacity(0.85)).frame(height: 1)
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
