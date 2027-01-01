import AppKit
import AsuraNotchCore
import Observation

/// What the user wrote in the notch: being written, waiting for a limit, or on its way.
@MainActor
@Observable
final class NotchMessages {
    struct Message: Codable, Equatable {
        var text: String
        /// When it goes out by itself; nil while it is being sent.
        var sendsAt: Date?
        /// Why it did not go out.
        var error: String?
    }

    static let defaultsKey = "messages.waiting"
    /// Limits open again a moment after the time they name.
    private static let margin: TimeInterval = 30
    /// After this the user has moved on, so an old message asks first.
    private static let lifetime: TimeInterval = 6 * 3_600

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored var deliver: @Sendable (String, AgentSession, MessageSender.Route) async throws -> Void = MessageSender.send
    @ObservationIgnored private var clock: Task<Void, Never>?
    var drafts: [String: String] = [:]
    private(set) var messages: [String: Message] = [:]

    func start() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey) {
            do {
                messages = try JSONDecoder().decode([String: Message].self, from: data)
            } catch {
                model?.lastActionMessage = "Could not read the waiting messages: \(error.localizedDescription)"
            }
        }
        sendDue()
    }

    /// The reset of the limit that stops this session right now.
    func blockedUntil(_ session: AgentSession, now: Date = .now) -> Date? {
        let agent = [AgentTool.claudeCode: "Claude", .codex: "Codex"][session.tool]
        return model?.usageLimits
            .filter { $0.agent == agent && $0.currentPercent(at: now) >= 99.5 }
            .compactMap(\.resetsAt).max()
    }

    func submit(_ text: String, to session: AgentSession, now: Date = .now) {
        drafts[session.id] = nil
        if let reset = blockedUntil(session, now: now) {
            messages[session.id] = Message(text: text, sendsAt: reset.addingTimeInterval(Self.margin))
            save()
            sendDue(now: now)
        } else {
            send(text, to: session)
        }
    }

    func cancel(_ sessionID: String) {
        messages[sessionID] = nil
        save()
    }

    func edit(_ sessionID: String) {
        drafts[sessionID] = messages[sessionID]?.text
        cancel(sessionID)
    }

    func sendNow(_ session: AgentSession) {
        if let message = messages[session.id] { send(message.text, to: session) }
    }

    /// Call when sessions changed: one may have just become ready for its message.
    func sessionsChanged() {
        guard !messages.isEmpty else { return }
        for session in model?.sessions ?? [] where session.phase != .completed {
            // At work again, so the message has arrived.
            if let message = messages[session.id], message.sendsAt == nil, message.error == nil { messages[session.id] = nil }
        }
        sendDue()
    }

    func sendDue(now: Date = .now) {
        clock?.cancel()
        let before = messages
        for (id, message) in messages {
            guard let date = message.sendsAt, date <= now, message.error == nil,
                  let session = model?.sessions.first(where: { $0.id == id }), session.phase == .completed else { continue }
            if let reset = blockedUntil(session, now: now) {
                messages[id]?.sendsAt = reset.addingTimeInterval(Self.margin)
            } else if now.timeIntervalSince(date) > Self.lifetime {
                messages[id]?.error = model?.lang.t("message.late")
            } else {
                send(message.text, to: session)
            }
        }
        if messages != before { save() }
        guard let next = messages.values.filter({ $0.error == nil }).compactMap(\.sendsAt).filter({ $0 > now }).min() else { return }
        clock = Task { [weak self] in
            // Also counts while the Mac sleeps.
            guard (try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)), clock: .continuous)) != nil else { return }
            self?.sendDue()
        }
    }

    private func send(_ text: String, to session: AgentSession) {
        messages[session.id] = Message(text: text)
        save()
        Task { [weak self, deliver] in
            do {
                let isOpen = session.tool == .claudeCode
                    ? try await Task.detached { try MessageSender.isOpenInClaude(session.id) }.value
                    : session.isProcessAlive
                let route = MessageSender.route(for: session, isOpen: isOpen)
                if route == .paste {
                    guard let self, let model = self.model else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    self.messages[session.id] = nil
                    model.jumpToSession(session)
                    model.extras.quickNotice = QuickNotice(
                        icon: "doc.on.clipboard", tint: .white, title: model.lang.t("message.copied"), value: model.lang.t("message.paste")
                    )
                    return
                }
                try await deliver(text, session, route)
                self?.messages[session.id] = nil
            } catch {
                // Once Claude is at work again, its own row tells what went wrong.
                guard let self, self.messages[session.id] != nil else { return }
                self.messages[session.id]?.error = error.localizedDescription
                self.save()
                if let model = self.model {
                    model.extras.quickNotice = QuickNotice(
                        icon: "exclamationmark.triangle.fill", tint: .orange, title: model.lang.t("message.failed"), value: model.lang.t("message.failed.note")
                    )
                }
            }
        }
    }

    private func save() {
        // One on its way is not sent a second time after a restart.
        let waiting = messages.filter { $0.value.sendsAt != nil || $0.value.error != nil }
        do {
            UserDefaults.standard.set(waiting.isEmpty ? nil : try JSONEncoder().encode(waiting), forKey: Self.defaultsKey)
        } catch {
            model?.lastActionMessage = "Could not save the waiting messages: \(error.localizedDescription)"
        }
    }
}
