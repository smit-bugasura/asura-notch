import Dispatch
import Foundation

public struct CodexRolloutWatchTarget: Equatable, Sendable {
    public var sessionID: String
    public var transcriptPath: String

    public init(sessionID: String, transcriptPath: String) {
        self.sessionID = sessionID
        self.transcriptPath = transcriptPath
    }
}

public final class CodexRolloutWatcher: @unchecked Sendable {
    private struct Observation {
        var target: CodexRolloutWatchTarget
        var offset: UInt64 = 0
        var pendingBuffer = Data()
        var snapshot = CodexRolloutSnapshot()
        var shouldTrimLeadingPartialLine = false
    }

    public var eventHandler: (@Sendable (AgentEvent) -> Void)?

    private let pollInterval: TimeInterval
    private let initialReadLimit: UInt64
    private let initialPromptBootstrapLimit: UInt64
    private let queue = DispatchQueue(label: "app.asuranotch.codex.rollout-watcher")
    private var timer: DispatchSourceTimer?
    private var observations: [String: Observation] = [:]

    public init(
        pollInterval: TimeInterval = 3.0,
        initialReadLimit: UInt64 = 128 * 1_024,
        initialPromptBootstrapLimit: UInt64 = 4 * 1_024 * 1_024
    ) {
        self.pollInterval = pollInterval
        self.initialReadLimit = initialReadLimit
        self.initialPromptBootstrapLimit = initialPromptBootstrapLimit
    }

    deinit {
        // Not `stop()`: the last reference can go away on `queue`, and waiting
        // for that queue there would hang.
        timer?.cancel()
    }

    /// Returns at once. Reading the transcripts can take a while, so it happens
    /// on the watcher's own queue.
    public func sync(targets: [CodexRolloutWatchTarget]) {
        queue.async { [weak self] in
            self?.syncLocked(targets: targets)
        }
    }

    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            observations.removeAll()
        }
    }

    private func syncLocked(targets: [CodexRolloutWatchTarget]) {
        let targetMap = Dictionary(uniqueKeysWithValues: targets.map { ($0.sessionID, $0) })

        observations = observations.reduce(into: [:]) { partialResult, pair in
            guard let updatedTarget = targetMap[pair.key] else {
                return
            }

            if pair.value.target == updatedTarget {
                partialResult[pair.key] = pair.value
            } else {
                partialResult[pair.key] = makeObservation(for: updatedTarget)
            }
        }

        for target in targets where observations[target.sessionID] == nil {
            observations[target.sessionID] = makeObservation(for: target)
        }

        if observations.isEmpty {
            timer?.cancel()
            timer = nil
            return
        }

        if timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + pollInterval, repeating: pollInterval)
            timer.setEventHandler { [weak self] in
                self?.pollLocked()
            }
            self.timer = timer
            timer.resume()
        }

        pollLocked()
    }

    private func pollLocked() {
        let sessionIDs = Array(observations.keys)

        for sessionID in sessionIDs {
            guard var observation = observations[sessionID] else {
                continue
            }

            let events = refresh(observation: &observation)
            observations[sessionID] = observation
            events.forEach { eventHandler?($0) }
        }
    }

    private func refresh(observation: inout Observation) -> [AgentEvent] {
        let fileURL = URL(fileURLWithPath: observation.target.transcriptPath)
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let fileHandle = try? FileHandle(forReadingFrom: fileURL) else {
            return []
        }

        defer {
            try? fileHandle.close()
        }

        let fileSize = (try? fileHandle.seekToEnd()) ?? 0
        if fileSize < observation.offset {
            observation.offset = 0
            observation.pendingBuffer.removeAll(keepingCapacity: false)
            observation.snapshot = CodexRolloutSnapshot()
        }

        do {
            try fileHandle.seek(toOffset: observation.offset)
            let data = try fileHandle.readToEnd() ?? Data()
            guard !data.isEmpty else {
                return []
            }

            observation.offset += UInt64(data.count)
            observation.pendingBuffer.append(data)

            if observation.shouldTrimLeadingPartialLine {
                trimLeadingPartialLine(from: &observation.pendingBuffer)
                observation.shouldTrimLeadingPartialLine = false
            }

            let lines = JSONLines.takeCompleteLines(from: &observation.pendingBuffer)
            guard !lines.isEmpty else {
                return []
            }

            let oldSnapshot = observation.snapshot
            lines.forEach { CodexRolloutReducer.apply(line: $0, to: &observation.snapshot) }

            return CodexRolloutReducer.events(
                from: oldSnapshot,
                to: observation.snapshot,
                sessionID: observation.target.sessionID,
                transcriptPath: observation.target.transcriptPath
            )
        } catch {
            return []
        }
    }

    private func makeObservation(for target: CodexRolloutWatchTarget) -> Observation {
        let fileURL = URL(fileURLWithPath: target.transcriptPath)
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let fileHandle = try? FileHandle(forReadingFrom: fileURL) else {
            return Observation(target: target)
        }

        defer {
            try? fileHandle.close()
        }

        let fileSize = (try? fileHandle.seekToEnd()) ?? 0
        guard fileSize > initialReadLimit else {
            return Observation(target: target)
        }

        let bootstrapSnapshot = bootstrapPromptSnapshot(
            fileHandle: fileHandle,
            fileSize: fileSize
        )

        return Observation(
            target: target,
            offset: fileSize - initialReadLimit,
            pendingBuffer: Data(),
            snapshot: bootstrapSnapshot,
            shouldTrimLeadingPartialLine: true
        )
    }

    private func bootstrapPromptSnapshot(
        fileHandle: FileHandle,
        fileSize: UInt64
    ) -> CodexRolloutSnapshot {
        let readLimit = min(fileSize, initialPromptBootstrapLimit)
        guard readLimit > 0 else {
            return CodexRolloutSnapshot()
        }

        let initialPrompt = bootstrapInitialPrompt(
            fileHandle: fileHandle,
            readLimit: readLimit
        )
        let lastPrompt = bootstrapLastPrompt(
            fileHandle: fileHandle,
            fileSize: fileSize,
            readLimit: readLimit
        )
        return CodexRolloutSnapshot(
            initialUserPrompt: initialPrompt,
            lastUserPrompt: lastPrompt ?? initialPrompt
        )
    }

    private func bootstrapInitialPrompt(
        fileHandle: FileHandle,
        readLimit: UInt64
    ) -> String? {
        do {
            try fileHandle.seek(toOffset: 0)
            var buffer = Data()
            var snapshot = CodexRolloutSnapshot()
            var bytesRemaining = readLimit

            while bytesRemaining > 0, snapshot.initialUserPrompt == nil {
                let chunkSize = Int(min(bytesRemaining, 64 * 1_024))
                guard let data = try fileHandle.read(upToCount: chunkSize), !data.isEmpty else {
                    break
                }

                buffer.append(data)
                bytesRemaining -= UInt64(data.count)

                let lines = JSONLines.takeCompleteLines(from: &buffer)
                guard !lines.isEmpty else {
                    continue
                }

                lines.forEach { CodexRolloutReducer.apply(line: $0, to: &snapshot) }
            }

            return snapshot.initialUserPrompt
        } catch {
            return nil
        }
    }

    private func bootstrapLastPrompt(
        fileHandle: FileHandle,
        fileSize: UInt64,
        readLimit: UInt64
    ) -> String? {
        do {
            let startOffset = fileSize > readLimit ? fileSize - readLimit : 0
            try fileHandle.seek(toOffset: startOffset)
            var buffer = try fileHandle.readToEnd() ?? Data()
            guard !buffer.isEmpty else {
                return nil
            }

            if startOffset > 0 {
                trimLeadingPartialLine(from: &buffer)
            }

            let tailSnapshot = CodexRolloutReducer.snapshot(for: JSONLines.takeCompleteLines(from: &buffer))
            return tailSnapshot.lastUserPrompt
        } catch {
            return nil
        }
    }

    private func trimLeadingPartialLine(from buffer: inout Data) {
        let newline = UInt8(ascii: "\n")

        guard let newlineIndex = buffer.firstIndex(of: newline) else {
            buffer.removeAll(keepingCapacity: false)
            return
        }

        buffer.removeSubrange(...newlineIndex)
    }
}
