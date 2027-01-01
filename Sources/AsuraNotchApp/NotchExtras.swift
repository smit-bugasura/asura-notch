import AppKit
import EventKit
import Observation
import AsuraNotchCore
import SwiftUI

/// Optional features the user can switch on in Settings.
enum NotchFeature: String, CaseIterable, Codable {
    case todo, music, meeting, focus, usage, recap, outfits, icons
    case diff, plans, shortcuts, restart, usageAlerts, tasks, battery, headphones, shelf, clipboard, sameFile
    case crew, trail, branch, memory, fuse, treasure, film
    case messages, goals, changes, callAgain, confirm, glow, quiet

    /// Shown as their own group in Settings.
    static let requestFeatures: [NotchFeature] = [.diff, .plans, .shortcuts, .callAgain, .confirm, .glow, .restart]
    static let sessionFeatures: [NotchFeature] = [.messages, .goals, .changes, .crew, .trail, .branch, .memory, .icons, .outfits, .sameFile, .tasks]
    static let limitFeatures: [NotchFeature] = [.fuse, .treasure, .usageAlerts, .usage]

    /// A Mac without a battery has nothing to tell about it.
    @MainActor
    var isAvailable: Bool { self != .battery || LidAwake.battery() != nil }

    var color: Color {
        switch self {
        case .todo: .orange
        case .music: .pink
        case .meeting: .blue
        case .focus: .red
        case .usage: .yellow
        case .recap: .green
        case .outfits: .purple
        case .icons: .cyan
        case .diff: .green
        case .plans: .indigo
        case .shortcuts: .gray
        case .restart: .teal
        case .usageAlerts: .orange
        case .tasks: .brown
        case .battery: .green
        case .headphones: .blue
        case .shelf: .cyan
        case .clipboard: .indigo
        case .sameFile: .orange
        case .crew: .red
        case .trail: .blue
        case .branch: .green
        case .memory: .purple
        case .fuse: .orange
        case .treasure: .yellow
        case .film: .indigo
        case .messages: .blue
        case .goals: .teal
        case .changes: .green
        case .callAgain: .orange
        case .confirm: .green
        case .glow: .yellow
        case .quiet: .purple
        }
    }

    var icon: String {
        switch self {
        case .todo: "checklist"
        case .music: "music.note"
        case .meeting: "calendar"
        case .focus: "timer"
        case .usage: "gauge.with.dots.needle.67percent"
        case .recap: "chart.bar.fill"
        case .outfits: "paintpalette.fill"
        case .icons: "square.grid.2x2.fill"
        case .diff: "plus.forwardslash.minus"
        case .plans: "list.bullet.clipboard.fill"
        case .shortcuts: "command"
        case .restart: "arrow.clockwise"
        case .usageAlerts: "bell.badge.fill"
        case .tasks: "server.rack"
        case .battery: "battery.100percent.bolt"
        case .headphones: "headphones"
        case .shelf: "tray.full.fill"
        case .clipboard: "doc.on.clipboard"
        case .sameFile: "exclamationmark.triangle.fill"
        case .crew: "person.3.fill"
        case .trail: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .branch: "arrow.triangle.branch"
        case .memory: "brain"
        case .fuse: "flame.fill"
        case .treasure: "dollarsign.circle.fill"
        case .film: "film.fill"
        case .messages: "arrow.up.message.fill"
        case .goals: "checklist.checked"
        case .changes: "plus.forwardslash.minus"
        case .callAgain: "bell.and.waves.left.and.right.fill"
        case .confirm: "checkmark.circle.fill"
        case .glow: "light.max"
        case .quiet: "moon.fill"
        }
    }
}

struct TodoItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let due: Date?
    var isDone = false
}

struct UpcomingMeeting: Equatable {
    let title: String
    let start: Date
}

struct NowPlaying: Equatable {
    let bundleID: String
    var title: String
    var artist: String
    var isPlaying: Bool
}

struct FocusTimer: Equatable {
    var isBreak: Bool
    var start: Date
    var end: Date
}

/// What the user just did, shown in the card for a moment before it closes.
struct Confirmation: Equatable {
    enum Kind: String {
        case allowed, denied, answered, sent, queued
    }

    let id = UUID()
    let kind: Kind
    let sessionID: String
    /// The command or the words it was about.
    let detail: String?
}

/// What finished while the user was focused.
struct FocusSummary: Equatable {
    let minutes: Int
    let sessionIDs: [String]
}

struct DailyRecap: Codable, Equatable {
    static let defaultsKey = "island.dailyRecap"
    var day: Date
    var finished = 0
    var seconds: TimeInterval = 0
}

/// Data behind the optional features. Everything stays on this Mac:
/// Reminders and Calendar through EventKit, music through the player's own
/// notifications and scripting.
@MainActor
@Observable
final class NotchExtras {
    static let musicBundleID = "com.apple.Music"
    static let spotifyBundleID = "com.spotify.client"

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private lazy var store = EKEventStore()
    @ObservationIgnored private var storeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var musicObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var minuteTask: Task<Void, Never>?
    @ObservationIgnored private var focusTask: Task<Void, Never>?
    /// Since when each session has been at work, as far as this app saw it.
    @ObservationIgnored private(set) var runStarts: [String: Date] = [:]

    var todoAccess = false
    var calendarAccess = false
    var todos: [TodoItem] = []
    var todoError: String?
    var meeting: UpcomingMeeting?
    var nowPlaying: NowPlaying? {
        didSet {
            if nowPlaying?.title != oldValue?.title || nowPlaying?.artist != oldValue?.artist { readArtwork() }
        }
    }
    var artwork: NSImage?
    /// The strongest colour of the cover, for the glow around it.
    var artworkColor: Color?
    var musicError: String?
    var focus: FocusTimer?
    var recap = DailyRecap(day: .now)
    /// Limit alerts waiting to be shown, first one first.
    var alerts: [UsageAlert] = []
    let shelf = FileShelf()
    let clipboard = ClipboardHistory()
    let logs = SessionLogs()
    let film = FilmTime()
    let messages = NotchMessages()
    private(set) var usageHistory = UsageHistory()
    /// The fuse is open and shows how the limit was used.
    var showsCurve = false
    private(set) var confirmation: Confirmation?
    /// Sessions that finished during the focus time, oldest first.
    private(set) var missed: [String] = []
    var focusSummary: FocusSummary?
    /// Since when each session waits for the user, and for which request.
    @ObservationIgnored private(set) var waits: [String: (request: UUID, since: Date)] = [:]
    @ObservationIgnored private var calls: [String: Task<Void, Never>] = [:]
    private(set) var sameFileEdits = SameFileEdits()
    var quickNotice: QuickNotice?
    @ObservationIgnored private var batteryWatch: BatteryWatch?
    @ObservationIgnored private var headphoneWatch: HeadphoneWatch?
    var tasks: [BackgroundTask] = []
    var stoppingTasks: Set<String> = []
    var taskError: String?
    @ObservationIgnored private var tasksLoop: Task<Void, Never>?
    @ObservationIgnored private var alertLog = UsageAlertLog()
    /// Icons that are ready to draw, by the file they were read from.
    private(set) var projectPictures: [URL: ProjectPicture] = [:]
    /// When each of those files was written, also for projects without an icon.
    @ObservationIgnored private var projectPictureDates: [URL: Date] = [:]
    /// Moves once a minute while a meeting countdown is on.
    var clock = Date.now

    private var features: Set<NotchFeature> { model?.asura.features ?? [] }

    // MARK: - Lifecycle

    func start(with model: AppModel) {
        self.model = model
        logs.model = model
        film.model = model
        messages.model = model
        messages.start()
        if let data = UserDefaults.standard.data(forKey: UsageHistory.defaultsKey) {
            do {
                usageHistory = try JSONDecoder().decode(UsageHistory.self, from: data)
            } catch {
                model.lastActionMessage = "Could not read how the limits were used: \(error.localizedDescription)"
            }
        }
        if let data = UserDefaults.standard.data(forKey: DailyRecap.defaultsKey) {
            do {
                recap = try JSONDecoder().decode(DailyRecap.self, from: data)
            } catch {
                model.lastActionMessage = "Could not read the daily recap: \(error.localizedDescription)"
            }
        }
        if let data = UserDefaults.standard.data(forKey: UsageAlertLog.defaultsKey) {
            do {
                alertLog = try JSONDecoder().decode(UsageAlertLog.self, from: data)
            } catch {
                model.lastActionMessage = "Could not read the limit alerts: \(error.localizedDescription)"
            }
        }
        featuresChanged(added: [])
    }

    /// `added` holds what the user just switched on; only that may ask macOS for permission.
    func featuresChanged(added: Set<NotchFeature>) {
        logs.featuresChanged()
        film.featuresChanged()
        if features.contains(.todo) || features.contains(.meeting) {
            if storeObserver == nil {
                storeObserver = NotificationCenter.default.addObserver(
                    forName: .EKEventStoreChanged, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.refreshTodos()
                        self?.refreshMeeting()
                    }
                }
            }
        } else if let storeObserver {
            NotificationCenter.default.removeObserver(storeObserver)
            self.storeObserver = nil
        }

        if features.contains(.meeting) {
            if minuteTask == nil {
                minuteTask = Task { [weak self] in
                    while (try? await Task.sleep(for: .seconds(60))) != nil {
                        self?.refreshMeeting()
                    }
                }
            }
        } else {
            minuteTask?.cancel()
            minuteTask = nil
        }

        if features.contains(.music) {
            if musicObservers.isEmpty { observeMusic() }
        } else {
            musicObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
            musicObservers = []
            nowPlaying = nil
        }

        do {
            // The hook helper looks for icons only while this folder exists.
            if features.contains(.icons) {
                try FileManager.default.createDirectory(at: ProjectIcon.folder, withIntermediateDirectories: true)
                refreshProjectPictures()
            } else if FileManager.default.fileExists(atPath: ProjectIcon.folder.path) {
                try FileManager.default.removeItem(at: ProjectIcon.folder)
                projectPictures = [:]
                projectPictureDates = [:]
            }
        } catch {
            model?.lastActionMessage = "Could not prepare the project icons: \(error.localizedDescription)"
        }

        if !features.contains(.focus) { stopFocus() }
        if !features.contains(.usageAlerts) { alerts = [] }
        if !features.contains(.battery) {
            batteryWatch = nil
        } else if batteryWatch == nil {
            batteryWatch = BatteryWatch { [weak self] news, percent in
                guard let self, let lang = self.model?.lang else { return }
                self.quickNotice = switch news {
                case .pluggedIn: QuickNotice(icon: "bolt.fill", tint: .green, title: lang.t("notice.battery.pluggedIn"), value: "\(percent)%")
                case .unplugged: QuickNotice(icon: "battery.75percent", tint: .white, title: lang.t("notice.battery.unplugged"), value: "\(percent)%")
                case .low: QuickNotice(icon: "battery.25percent", tint: percent <= 10 ? .red : .orange, title: lang.t("notice.battery.low"), value: "\(percent)%")
                }
            }
        }
        if features.contains(.shelf) {
            shelf.refresh()
            shelf.watchDrags { [weak self] point in
                guard let model = self?.model, model.overlay.overlayPanelController.isPointNearNotch(point) else { return false }
                // Read by the panel's size, so it has to be up to date before the notch opens.
                Task { @MainActor in
                    if model.notchStatus == .opened { model.refreshOverlayPlacement() } else { model.notchOpen(reason: .hover) }
                }
                return true
            } onEnd: { [weak self] in
                self?.model?.refreshOverlayPlacement()
            }
        } else {
            shelf.stopWatching()
        }
        if !features.contains(.sameFile) { sameFileEdits = SameFileEdits() }
        if features.contains(.clipboard) { clipboard.start() } else { clipboard.stop() }
        if features.contains(.headphones), headphoneWatch == nil {
            headphoneWatch = HeadphoneWatch { [weak self] name in
                guard let self, self.features.contains(.headphones), let lang = self.model?.lang else { return }
                self.quickNotice = QuickNotice(
                    icon: HeadphoneWatch.icon(for: name), tint: .white, title: lang.t("notice.headphones.connected"), value: name
                )
            }
        }
        if !features.contains(.tasks) {
            tasksLoop?.cancel()
            tasksLoop = nil
            tasks = []
        }
        refreshTodos()
        refreshMeeting()
        if added.contains(.todo) { requestAccess(to: .reminder) }
        if added.contains(.meeting) { requestAccess(to: .event) }
        if added.contains(.music) { readCurrentTrack() }
    }

    func panelOpened() {
        todos.removeAll(where: \.isDone)
        shelf.refresh()
        if features.contains(.clipboard) { clipboard.check() }
        refreshTodos()
        refreshMeeting()
        if nowPlaying == nil { readCurrentTrack() }
        watchTasks()
        logs.showsTreasure = false
        showsCurve = false
        logs.watch()
        logs.readCosts()
    }

    // MARK: - Project icons

    /// The icon of a project; nil shows its first letter.
    func projectPicture(for project: String, in directory: String?) -> ProjectPicture? {
        projectPictureFile(for: project, in: directory).flatMap { projectPictures[$0] }
    }

    private func projectPictureFile(for project: String, in directory: String?) -> URL? {
        guard features.contains(.icons) else { return nil }
        switch model?.asura.projectPictures[project] {
        case .letter: return nil
        case .custom: return ProjectPicture.customFile(for: project)
        case nil: return directory.map { ProjectIcon.file(for: $0) }
        }
    }

    /// Reads the icons that are new since the last time.
    func refreshProjectPictures() {
        guard let model else { return }
        var files = Set(model.asura.projectPictures.filter { $0.value == .custom }.keys.map(ProjectPicture.customFile))
        for session in model.surfacedSessions {
            if let file = projectPictureFile(for: model.projectGroupName(for: session), in: session.jumpTarget?.workingDirectory) {
                files.insert(file)
            }
        }
        for file in files {
            // Not there yet: the helper writes it with the project's next hook.
            guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  projectPictureDates[file] != date else { continue }
            projectPictureDates[file] = date
            Task {
                projectPictures[file] = await Task.detached(priority: .utility) { ProjectPicture(contentsOf: file) }.value
            }
        }
    }

    // MARK: - Background tasks

    /// Looks only while the notch is open, so it costs nothing the rest of the time.
    private func watchTasks() {
        guard features.contains(.tasks) else { return }
        tasksLoop?.cancel()
        tasksLoop = Task { [weak self] in
            while !Task.isCancelled {
                let result = await Task.detached(priority: .userInitiated) { Result { try BackgroundTaskFinder.find() } }.value
                guard let self, !Task.isCancelled else { return }
                switch result {
                case let .success(found):
                    if self.tasks != found {
                        self.tasks = found
                        self.model?.refreshOverlayPlacement()
                    }
                case let .failure(error):
                    self.model?.lastActionMessage = "Could not look for background tasks: \(error.localizedDescription)"
                }
                guard self.model?.notchStatus == .opened, (try? await Task.sleep(for: .seconds(5))) != nil,
                      self.model?.notchStatus == .opened else { return }
            }
        }
    }

    /// Commands that outlived the step that started them.
    func tasks(for session: AgentSession, now: Date = .now) -> [BackgroundTask] {
        tasks.filter { task in
            guard task.sessionID == session.id, now.timeIntervalSince(task.started) > 20 else { return false }
            // The step Claude is waiting for right now is not in the background.
            guard session.phase == .running, session.currentToolName == "Bash",
                  let current = session.currentCommandPreviewText?.filter({ !$0.isWhitespace }).prefix(30) else { return true }
            return !task.command.filter { !$0.isWhitespace }.hasPrefix(current)
        }
    }

    func open(_ task: BackgroundTask) {
        if let port = task.port, let url = URL(string: "http://localhost:\(port)") {
            NSWorkspace.shared.open(url)
        } else if let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open(
                [URL(fileURLWithPath: task.outputPath)], withApplicationAt: editor,
                configuration: NSWorkspace.OpenConfiguration()
            )
        }
    }

    func stop(_ task: BackgroundTask) {
        guard stoppingTasks.insert(task.id).inserted else { return }
        taskError = nil
        Task { [weak self] in
            do {
                try await Task.detached { try await BackgroundTaskFinder.stop(task) }.value
            } catch {
                self?.taskError = error.localizedDescription
            }
            self?.stoppingTasks.remove(task.id)
            self?.watchTasks()
        }
    }

    // MARK: - Limit alerts

    /// Runs after every usage reading, about twice a minute.
    func checkLimits(now: Date = .now) {
        if features.contains(.fuse), let limits = model?.usageLimits, usageHistory.add(limits, now: now) {
            do {
                UserDefaults.standard.set(try JSONEncoder().encode(usageHistory), forKey: UsageHistory.defaultsKey)
            } catch {
                model?.lastActionMessage = "Could not save how the limits were used: \(error.localizedDescription)"
            }
        }
        guard features.contains(.usageAlerts), let model else { return }
        var log = alertLog
        let new = log.check(model.usageLimits, levels: model.asura.alertLevels, warnsEarly: features.contains(.fuse), now: now)
        guard log != alertLog else { return }
        alertLog = log
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(log), forKey: UsageAlertLog.defaultsKey)
        } catch {
            model.lastActionMessage = "Could not save the limit alerts: \(error.localizedDescription)"
        }
        show(new)
    }

    /// The limit that ends first, if it ends too early.
    func fuse(at now: Date = .now) -> LimitFuse? {
        guard features.contains(.fuse), let model else { return nil }
        return model.usageLimits.compactMap { LimitFuse($0, now: now) }.min { $0.runsOutAt < $1.runsOutAt }
    }

    func show(_ new: [UsageAlert]) {
        guard !new.isEmpty, let model else { return }
        alerts += new
        NotificationSoundService.playNotification(isMuted: model.isSoundMuted || film.isOn)
    }

    // MARK: - Reminders and Calendar

    func requestAccess(to type: EKEntityType) {
        let key = type == .reminder ? "NSRemindersFullAccessUsageDescription" : "NSCalendarsFullAccessUsageDescription"
        // macOS ends the process if it asks without a usage text, as in `swift run`.
        guard Bundle.main.object(forInfoDictionaryKey: key) != nil else { return }

        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess:
            break
        case .notDetermined:
            let finished: @Sendable (Bool, (any Error)?) -> Void = { [weak self] _, error in
                let message = error?.localizedDescription
                Task { @MainActor in
                    if let message { self?.model?.lastActionMessage = message }
                    self?.refreshTodos()
                    self?.refreshMeeting()
                }
            }
            if type == .reminder {
                store.requestFullAccessToReminders(completion: finished)
            } else {
                store.requestFullAccessToEvents(completion: finished)
            }
        default:
            // Already answered: only System Settings can change it.
            let pane = type == .reminder ? "Privacy_Reminders" : "Privacy_Calendars"
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func refreshTodos() {
        todoAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        guard features.contains(.todo), todoAccess else {
            todos = []
            return
        }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        store.fetchReminders(matching: predicate) { @Sendable [weak self] reminders in
            let items = reminders?.map { reminder in
                TodoItem(
                    id: reminder.calendarItemIdentifier,
                    title: reminder.title ?? "",
                    due: reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                )
            }
            Task { @MainActor in
                guard let self else { return }
                guard let items else {
                    self.todoError = self.model?.lang.t("extras.todo.readError")
                    return
                }
                self.todoError = nil
                let done = self.todos.filter { todo in todo.isDone && !items.contains { $0.id == todo.id } }
                self.todos = Self.today(items, now: .now) + done
            }
        }
    }

    /// Due or overdue first, then undated ones. Later dates stay out.
    static func today(_ items: [TodoItem], now: Date) -> [TodoItem] {
        let due = items
            .filter { $0.due.map { $0 < now || Calendar.current.isDate($0, inSameDayAs: now) } ?? false }
            .sorted { $0.due! < $1.due! }
        return due + items.filter { $0.due == nil }
    }

    func toggle(_ todo: TodoItem) {
        guard let reminder = store.calendarItem(withIdentifier: todo.id) as? EKReminder else {
            refreshTodos()
            return
        }
        reminder.isCompleted = !todo.isDone
        do {
            try store.save(reminder, commit: true)
            todoError = nil
            if let index = todos.firstIndex(where: { $0.id == todo.id }) { todos[index].isDone.toggle() }
        } catch {
            store.reset()
            todoError = error.localizedDescription
        }
    }

    func refreshMeeting() {
        clock = .now
        calendarAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard features.contains(.meeting), calendarAccess,
              let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: clock)) else {
            meeting = nil
            return
        }
        let predicate = store.predicateForEvents(withStart: clock, end: tomorrow, calendars: nil)
        meeting = store.events(matching: predicate)
            .filter { event in
                !event.isAllDay && event.startDate > clock && event.status != .canceled
                    && event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true
            }
            .min { $0.startDate < $1.startDate }
            .map { UpcomingMeeting(title: $0.title ?? "", start: $0.startDate) }
    }

    // MARK: - Music

    private func observeMusic() {
        for (name, bundleID) in [
            ("com.apple.Music.playerInfo", Self.musicBundleID),
            ("com.spotify.client.PlaybackStateChanged", Self.spotifyBundleID),
        ] {
            musicObservers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] notification in
                let state = notification.userInfo?["Player State"] as? String
                let title = notification.userInfo?["Name"] as? String
                let artist = notification.userInfo?["Artist"] as? String
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if state == "Stopped" || title == nil {
                        if self.nowPlaying?.bundleID == bundleID { self.nowPlaying = nil }
                    } else {
                        self.nowPlaying = NowPlaying(
                            bundleID: bundleID, title: title ?? "", artist: artist ?? "", isPlaying: state == "Playing"
                        )
                    }
                }
            })
        }
    }

    /// Players only announce changes, so ask once for a song that is already on.
    private func readCurrentTrack() {
        guard features.contains(.music), let bundleID = runningPlayer else { return }
        tell(bundleID, """
        if player state is stopped then return ""
        return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track)
        """) { [weak self] output in
            let lines = output.components(separatedBy: "\n")
            guard let self, self.nowPlaying == nil, lines.count >= 3 else { return }
            self.nowPlaying = NowPlaying(
                bundleID: bundleID, title: lines[1], artist: lines[2], isPlaying: lines[0] == "playing"
            )
        }
    }

    /// Apple Music hands over the cover it already has. Spotify only offers a
    /// web address, and this app does not download pictures.
    private func readArtwork() {
        artwork = nil
        artworkColor = nil
        guard let track = nowPlaying, track.bundleID == Self.musicBundleID else { return }
        tell(Self.musicBundleID, "get raw data of artwork 1 of current track", reportsErrors: false) { [weak self] output in
            // Printed as «data JPEGFFD8…»: a four-letter type, then hexadecimal bytes.
            guard let self, self.nowPlaying?.title == track.title,
                  let start = output.range(of: "«data ")?.upperBound, let end = output.lastIndex(of: "»") else { return }
            let hex = Array(output[start..<end].utf8.dropFirst(4))
            var data = Data(capacity: hex.count / 2)
            for index in stride(from: 0, to: hex.count - 1, by: 2) {
                guard let byte = UInt8(String(decoding: hex[index...index + 1], as: UTF8.self), radix: 16) else { return }
                data.append(byte)
            }
            self.artwork = NSImage(data: data)
            self.artworkColor = self.artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap(Self.strongestColor)
        }
    }

    /// The colour a cover is remembered by. An average of all its colours is mostly a muddy brown.
    nonisolated static func strongestColor(of cover: CGImage) -> Color? {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(cover, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Twelve groups around the colour wheel; bright, strong colours count most.
        var groups = [SIMD4<Double>](repeating: .zero, count: 12)
        for pixel in stride(from: 0, to: pixels.count, by: 4) {
            let color = SIMD3(Double(pixels[pixel]), Double(pixels[pixel + 1]), Double(pixels[pixel + 2])) / 255
            let high = color.max(), chroma = high - color.min()
            guard chroma > 0.1 else { continue }
            let sector = high == color.x ? (color.y - color.z) / chroma
                : high == color.y ? 2 + (color.z - color.x) / chroma : 4 + (color.x - color.y) / chroma
            groups[(Int((sector * 2).rounded()) + 12) % 12] += SIMD4(color, 1) * chroma * high
        }
        guard let strongest = groups.max(by: { $0.w < $1.w }), strongest.w > Double(side * side) * 0.01 else {
            return nil // Black and white.
        }
        let highest = max(strongest.x, strongest.y, strongest.z)
        return Color(.sRGB, red: strongest.x / highest, green: strongest.y / highest, blue: strongest.z / highest)
    }

    private var runningPlayer: String? {
        [nowPlaying?.bundleID, Self.spotifyBundleID, Self.musicBundleID].compactMap { $0 }.first {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }
    }

    /// `command` is one of the players' own words: playpause, next track, previous track.
    func music(_ command: String) {
        if let bundleID = runningPlayer {
            tell(bundleID, command) { _ in }
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.spotifyBundleID)
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.musicBundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func tell(_ bundleID: String, _ command: String, reportsErrors: Bool = true, then: @escaping @MainActor (String) -> Void) {
        let script = "tell application id \"\(bundleID)\"\n\(command)\nend tell"
        // Off the main thread: the first call waits for the user's answer to macOS's permission question.
        Task.detached { [weak self] in
            let process = Process()
            let output = Pipe(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = output
            process.standardError = errors
            do {
                try process.run()
            } catch {
                let message = error.localizedDescription
                await MainActor.run { self?.musicError = message }
                return
            }
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            let status = process.terminationStatus
            await MainActor.run {
                guard let self else { return }
                if status == 0 {
                    self.musicError = nil
                    then(text.trimmingCharacters(in: .newlines))
                } else if reportsErrors {
                    // -1743: the user has not allowed this app to control the player.
                    self.musicError = problem.contains("-1743")
                        ? self.model?.lang.t("extras.music.notAllowed")
                        : problem.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
    }

    // MARK: - Focus timer

    func startFocus(isBreak: Bool = false) {
        guard let model else { return }
        let minutes = isBreak ? model.asura.breakMinutes : model.asura.focusMinutes
        let timer = FocusTimer(isBreak: isBreak, start: .now, end: .now.addingTimeInterval(Double(minutes) * 60))
        focus = timer
        if !isBreak { missed = [] }
        focusTask?.cancel()
        focusTask = Task { [weak self] in
            guard (try? await Task.sleep(until: .now + .seconds(minutes * 60), clock: .continuous)) != nil,
                  let self, let model = self.model else { return }
            NotificationSoundService.playNotification(isMuted: model.isSoundMuted)
            if isBreak {
                self.stopFocus()
            } else {
                let ids = self.missed
                self.startFocus(isBreak: true)
                self.showSummary(FocusSummary(minutes: minutes, sessionIDs: ids))
            }
        }
    }

    /// Keeps the news that a session is done until the focus time ends. Requests still come
    /// through, because an agent stands still until they are answered.
    func holdsBack(_ session: AgentSession) -> Bool {
        guard features.contains(.quiet), let focus, !focus.isBreak, session.phase == .completed else { return false }
        missed.removeAll { $0 == session.id }
        missed.append(session.id)
        return true
    }

    private func showSummary(_ summary: FocusSummary) {
        guard let model, !film.isOn, model.notchStatus == .closed, !summary.sessionIDs.isEmpty else { return }
        focusSummary = summary
        // Unlike a click, this leaves the keyboard with the app the user works in.
        model.notchOpen(reason: .boot)
    }

    func stopFocus() {
        missed = []
        focusTask?.cancel()
        focusTask = nil
        focus = nil
    }

    // MARK: - Daily recap

    var today: DailyRecap {
        Calendar.current.isDateInToday(recap.day) ? recap : DailyRecap(day: .now)
    }

    /// Call after an event was applied. Counts turns this app saw working.
    func track(_ event: AgentEvent, sessions: [AgentSession], now: Date = .now) {
        if case let .sessionCompleted(payload) = event, let start = runStarts[payload.sessionID],
           sessions.first(where: { $0.id == payload.sessionID })?.phase == .completed,
           payload.isInterrupt != true, payload.isFailure != true, payload.isSessionEnd != true {
            var next = today
            next.finished += 1
            next.seconds += max(0, now.timeIntervalSince(start))
            recap = next
            do {
                UserDefaults.standard.set(try JSONEncoder().encode(next), forKey: DailyRecap.defaultsKey)
            } catch {
                model?.lastActionMessage = "Could not save the daily recap: \(error.localizedDescription)"
            }
        }
        var starts: [String: Date] = [:]
        for session in sessions where session.phase != .completed {
            starts[session.id] = runStarts[session.id] ?? now
        }
        runStarts = starts
        trackWaits(sessions, now: now)
        messages.sessionsChanged()
        if features.contains(.sameFile) { trackEdits(event, sessions: sessions) }
        logs.findParents()
    }

    // MARK: - Requests

    /// Asks once more when a request still waits after this time.
    static let callAgainDelay: TimeInterval = 120

    private func trackWaits(_ sessions: [AgentSession], now: Date) {
        var next: [String: (request: UUID, since: Date)] = [:]
        for session in sessions where session.phase.requiresAttention {
            guard let request = session.permissionRequest?.id ?? session.questionPrompt?.id else { continue }
            if let known = waits[session.id], known.request == request {
                next[session.id] = known
                continue
            }
            next[session.id] = (request, now)
            calls[session.id]?.cancel()
            calls[session.id] = Task { [weak self] in
                guard (try? await Task.sleep(for: .seconds(Self.callAgainDelay))) != nil else { return }
                self?.callAgain(for: session.id, request: request)
            }
        }
        for id in calls.keys where next[id] == nil { calls.removeValue(forKey: id)?.cancel() }
        waits = next
    }

    func callAgain(for sessionID: String, request: UUID) {
        guard features.contains(.callAgain), waits[sessionID]?.request == request, let model, model.notchStatus == .closed,
              model.surfacedSessions.contains(where: { $0.id == sessionID }) else { return }
        model.overlay.presentNotificationSurface(.sessionList(actionableSessionID: sessionID))
    }

    /// Shows that a click worked, then closes the card. Without a card on screen there is nothing to show.
    func confirm(_ kind: Confirmation.Kind, for sessionID: String, detail: String? = nil) {
        guard let model, model.notchSurface.sessionID == sessionID, model.notchOpenReason == .notification else { return }
        guard features.contains(.confirm) else {
            model.notchClose()
            return
        }
        let new = Confirmation(kind: kind, sessionID: sessionID, detail: detail)
        confirmation = new
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, self.confirmation?.id == new.id else { return }
            self.model?.notchClose()
        }
    }

    /// Call when the notch closes or shows something else.
    func surfaceChanged(isClosed: Bool) {
        if confirmation != nil { confirmation = nil }
        if isClosed, focusSummary != nil { focusSummary = nil }
    }

    private func trackEdits(_ event: AgentEvent, sessions: [AgentSession]) {
        let edit: (sessionID: String, path: String?)? = switch event {
        case let .claudeSessionMetadataUpdated(update): (update.sessionID, update.claudeMetadata.editedFile)
        case let .cursorSessionMetadataUpdated(update): (update.sessionID, update.cursorMetadata.editedFile)
        default: nil
        }
        var next = sameFileEdits
        // Files on another computer only look the same.
        let local = sessions.filter { !$0.isRemote }
        next.keep(Set(local.filter { $0.phase != .completed || $0.id == edit?.sessionID }.map(\.id)))
        if let edit, let path = edit.path, local.contains(where: { $0.id == edit.sessionID }),
           next.edited(path, by: edit.sessionID) != nil, let model {
            quickNotice = QuickNotice(
                icon: "exclamationmark.triangle.fill", tint: .orange,
                title: model.lang.t("notice.sameFile"), value: URL(filePath: path).lastPathComponent
            )
            NotificationSoundService.playNotification(isMuted: model.isSoundMuted)
        }
        // Setting an observed value redraws the notch, even when it is the same.
        if next != sameFileEdits { sameFileEdits = next }
    }

    // MARK: - Asura's reactions

    /// Percent of the Claude 5-hour limit, once it is nearly used up.
    var nearLimitPercent: Int? {
        guard features.contains(.usage), let window = model?.claudeUsageSnapshot?.fiveHour,
              window.usedPercentage >= 85, window.resetsAt.map({ $0 > .now }) ?? true else { return nil }
        return window.roundedUsedPercentage
    }

    func reaction(to mood: AsuraMood) -> AsuraMood {
        mood.reacting(
            onBreak: focus?.isBreak == true,
            meetingSoon: meeting.map { $0.start.timeIntervalSince(clock) <= 5 * 60 } ?? false,
            nearLimit: nearLimitPercent != nil,
            musicPlaying: nowPlaying?.isPlaying == true
        )
    }
}
