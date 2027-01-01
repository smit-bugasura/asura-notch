import AppKit
import AsuraNotchCore
import Observation
import SwiftUI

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

/// Data behind the optional features. Everything stays on this Mac.
@MainActor
@Observable
final class NotchExtras {
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var focusTask: Task<Void, Never>?
    /// Since when each session has been at work, as far as this app saw it.
    @ObservationIgnored private(set) var runStarts: [String: Date] = [:]

    var focus: FocusTimer?
    var recap = DailyRecap(day: .now)
    /// Limit alerts waiting to be shown, first one first.
    var alerts: [UsageAlert] = []
    let shelf = FileShelf()
    let clipboard = ClipboardHistory()
    let agenda = Agenda()
    let music = MusicPlayer()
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
    /// Where the icon of each folder is kept. Every row asks on every redraw, and finding out reads the disk.
    @ObservationIgnored private var projectIconFiles: [String: URL] = [:]

    private var features: Set<NotchFeature> { model?.asura.features ?? [] }

    // MARK: - Lifecycle

    func start(with model: AppModel) {
        self.model = model
        logs.model = model
        film.model = model
        agenda.model = model
        music.model = model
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
        agenda.featuresChanged(added: added)
        music.featuresChanged(added: added)
    }

    func panelOpened() {
        agenda.panelOpened()
        if features.contains(.shelf) { shelf.refresh() }
        if features.contains(.clipboard) { clipboard.check() }
        if music.nowPlaying == nil { music.readCurrentTrack() }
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
        case nil:
            guard let directory else { return nil }
            if let file = projectIconFiles[directory] { return file }
            let file = ProjectIcon.file(for: directory)
            projectIconFiles[directory] = file
            return file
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
            // No date: the helper writes the file with the project's next hook. A URL may remember an old date.
            guard let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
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
            meetingSoon: agenda.meeting.map { $0.start.timeIntervalSince(agenda.clock) <= 5 * 60 } ?? false,
            nearLimit: nearLimitPercent != nil,
            musicPlaying: music.nowPlaying?.isPlaying == true
        )
    }
}
