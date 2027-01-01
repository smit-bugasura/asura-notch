import AppKit
import EventKit
import Observation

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

/// Today's reminders and the next meeting, read from Apple's apps through EventKit.
@MainActor
@Observable
final class Agenda {
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private lazy var store = EKEventStore()
    @ObservationIgnored private var storeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var minuteTask: Task<Void, Never>?

    var todoAccess = false
    var calendarAccess = false
    var todos: [TodoItem] = []
    var todoError: String?
    var meeting: UpcomingMeeting?
    /// Moves once a minute while a meeting countdown is on.
    var clock = Date.now

    private var features: Set<NotchFeature> { model?.asura.features ?? [] }

    /// `added` holds what the user just switched on; only that may ask macOS for permission.
    func featuresChanged(added: Set<NotchFeature>) {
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

        refreshTodos()
        refreshMeeting()
        if added.contains(.todo) { requestAccess(to: .reminder) }
        if added.contains(.meeting) { requestAccess(to: .event) }
    }

    func panelOpened() {
        if todos.contains(where: \.isDone) { todos.removeAll(where: \.isDone) }
        refreshTodos()
        refreshMeeting()
    }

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
        guard features.contains(.todo) else {
            if !todos.isEmpty { todos = [] }
            return
        }
        todoAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        guard todoAccess else {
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
        guard features.contains(.meeting) else {
            if meeting != nil { meeting = nil }
            return
        }
        clock = .now
        calendarAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard calendarAccess,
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
}
