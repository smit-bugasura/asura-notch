import Foundation

struct CodexRolloutDiscoveryDiagnostics: Equatable, Sendable {
    var bytesRead = 0
    var parsedFileCount = 0
    var cacheHitCount = 0
}

public final class CodexRolloutDiscovery: @unchecked Sendable {
    private struct Candidate {
        var fileURL: URL
        var modifiedAt: Date
        var fileSize: Int
    }

    /// Per-file incremental parse state. `snapshot`/`sessionMeta` only
    /// reflect bytes up to `consumedOffset` — always the end of the last
    /// complete line — so a partial trailing line is never folded in twice
    /// when a later append completes it.
    private struct ParseState {
        var consumedOffset: Int
        var snapshot: CodexRolloutSnapshot
        var sessionMeta: SessionMeta?
        var fileSize: Int
        var modifiedAt: Date
        var record: CodexTrackedSessionRecord?
    }

    private struct SessionMeta {
        var sessionID: String
        var cwd: String
        var timestamp: Date?
        var isInternalReview: Bool
        var originator: String?

        var isCodexDesktop: Bool {
            guard let originator else { return false }
            return ["codex desktop", "codex_work_desktop"].contains(originator.lowercased())
        }

        var workspaceName: String {
            let workspace = URL(fileURLWithPath: cwd).lastPathComponent
            return workspace.isEmpty ? "Workspace" : workspace
        }

        var sessionTitle: String {
            "Codex · \(workspaceName)"
        }

        var defaultSummary: String {
            "Started Codex session in \(workspaceName)."
        }
    }

    public static var defaultRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/sessions", isDirectory: true)
    }

    private let rootURL: URL
    private let fileManager: FileManager
    private let maxAge: TimeInterval
    private let maxFiles: Int

    private let stateLock = NSLock()
    private var parseStates: [String: ParseState] = [:]
    private var scanInProgress = false
    private var _lastScanDiagnostics = CodexRolloutDiscoveryDiagnostics()

    var lastScanDiagnostics: CodexRolloutDiscoveryDiagnostics {
        stateLock.withLock { _lastScanDiagnostics }
    }

    public init(
        rootURL: URL = CodexRolloutDiscovery.defaultRootURL,
        fileManager: FileManager = .default,
        maxAge: TimeInterval = 86_400,
        maxFiles: Int = 40
    ) {
        self.rootURL = rootURL
        self.fileManager = fileManager
        self.maxAge = maxAge
        self.maxFiles = maxFiles
    }

    public func discoverRecentSessions(now: Date = .now) -> [CodexTrackedSessionRecord] {
        // Re-entrancy guard: with a large active rollout a scan can outlast
        // the caller's 10s rediscover throttle, and overlapping scans parse
        // the same files on multiple threads at once.
        stateLock.lock()
        if scanInProgress {
            stateLock.unlock()
            return []
        }
        scanInProgress = true
        stateLock.unlock()
        var diagnostics = CodexRolloutDiscoveryDiagnostics()
        defer {
            stateLock.withLock {
                _lastScanDiagnostics = diagnostics
                scanInProgress = false
            }
        }

        guard fileManager.fileExists(atPath: rootURL.path),
              let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        let cutoff = now.addingTimeInterval(-maxAge)
        var candidates: [Candidate] = []

        for case let fileURL as URL in enumerator {
            guard fileURL.lastPathComponent.hasPrefix("rollout-"),
                  fileURL.pathExtension == "jsonl" else {
                continue
            }

            guard let resourceValues = try? fileURL.resourceValues(
                forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
            ),
            resourceValues.isRegularFile == true else {
                continue
            }

            let modifiedAt = resourceValues.contentModificationDate ?? .distantPast
            guard modifiedAt >= cutoff else {
                continue
            }

            candidates.append(Candidate(
                fileURL: fileURL,
                modifiedAt: modifiedAt,
                fileSize: resourceValues.fileSize ?? 0
            ))
        }

        let recentCandidates = candidates
            .sorted { lhs, rhs in
                if lhs.modifiedAt == rhs.modifiedAt {
                    return lhs.fileURL.lastPathComponent.localizedStandardCompare(rhs.fileURL.lastPathComponent) == .orderedDescending
                }

                return lhs.modifiedAt > rhs.modifiedAt
            }
            .prefix(maxFiles)

        // Drop parse state for files that fell out of the scan window so
        // the cache stays bounded by `maxFiles`.
        let candidatePaths = Set(recentCandidates.map { $0.fileURL.path })
        stateLock.lock()
        parseStates = parseStates.filter { candidatePaths.contains($0.key) }
        stateLock.unlock()

        var recordsByID: [String: CodexTrackedSessionRecord] = [:]
        for candidate in recentCandidates {
            guard let record = discoverRecord(
                fileURL: candidate.fileURL,
                modifiedAt: candidate.modifiedAt,
                fileSize: candidate.fileSize,
                diagnostics: &diagnostics
            ) else {
                continue
            }

            if let existing = recordsByID[record.sessionID], existing.updatedAt >= record.updatedAt {
                continue
            }

            recordsByID[record.sessionID] = record
        }

        return recordsByID.values.sorted { lhs, rhs in
            if lhs.updatedAt == rhs.updatedAt {
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }

            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func discoverRecord(
        fileURL: URL,
        modifiedAt: Date,
        fileSize: Int,
        diagnostics: inout CodexRolloutDiscoveryDiagnostics
    ) -> CodexTrackedSessionRecord? {
        // Rollouts are append-only folds, so parse them incrementally:
        // cache the accumulated snapshot per file and only reduce bytes
        // past `consumedOffset`. Re-reducing every recent rollout from
        // byte 0 on each 10s rediscover pass pinned a core for hours once
        // an active session's file grew past a few tens of MB (a single
        // 80 MB rollout takes ~the whole 10s window to fold), and the
        // resulting overlap stacked concurrent full parses on top.
        let path = fileURL.path

        stateLock.lock()
        var state = parseStates[path]
        stateLock.unlock()

        if let cached = state, cached.fileSize == fileSize, cached.modifiedAt == modifiedAt {
            diagnostics.cacheHitCount += 1
            return cached.record
        }
        if let cached = state,
           fileSize < cached.consumedOffset
               || (fileSize == cached.fileSize && modifiedAt != cached.modifiedAt) {
            // Truncated or rewritten in place — the cached fold no longer
            // matches the bytes on disk. A same-size rewrite has no appended
            // suffix to parse, so its changed modification date must also
            // invalidate the snapshot.
            state = nil
        }

        guard let fileHandle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? fileHandle.close() }
        diagnostics.parsedFileCount += 1

        var snapshot = state?.snapshot ?? CodexRolloutSnapshot()
        var sessionMeta = state?.sessionMeta
        var startOffset = state?.consumedOffset ?? 0

        if startOffset > 0 {
            do {
                try fileHandle.seek(toOffset: UInt64(startOffset))
            } catch {
                snapshot = CodexRolloutSnapshot()
                sessionMeta = nil
                startOffset = 0
            }
        }

        var buffer = Data()
        var bytesRead = 0

        while let chunk = try? fileHandle.read(upToCount: Self.streamingChunkSize),
              !chunk.isEmpty {
            buffer.append(chunk)
            bytesRead += chunk.count
            diagnostics.bytesRead += chunk.count
            for line in JSONLines.takeCompleteLines(from: &buffer) {
                CodexRolloutReducer.apply(line: line, to: &snapshot)
                if sessionMeta == nil {
                    sessionMeta = parseSessionMeta(fromLine: line)
                }
            }
        }

        // Cache only the fold over complete lines; the leftover partial
        // line is folded into a throwaway copy below so it can't be
        // applied twice once a later append completes it.
        let consumedOffset = startOffset + bytesRead - buffer.count

        var recordSnapshot = snapshot
        var recordMeta = sessionMeta

        // A trailing line without a final newline should still count.
        if !buffer.isEmpty {
            let trailing = String(decoding: buffer, as: UTF8.self)
            if !trailing.isEmpty {
                CodexRolloutReducer.apply(line: trailing, to: &recordSnapshot)
                if recordMeta == nil {
                    recordMeta = parseSessionMeta(fromLine: trailing)
                }
            }
        }

        let record = makeRecord(
            fileURL: fileURL,
            modifiedAt: modifiedAt,
            snapshot: recordSnapshot,
            sessionMeta: recordMeta
        )

        stateLock.lock()
        parseStates[path] = ParseState(
            consumedOffset: consumedOffset,
            snapshot: snapshot,
            sessionMeta: sessionMeta,
            fileSize: fileSize,
            modifiedAt: modifiedAt,
            record: record
        )
        stateLock.unlock()

        return record
    }

    private func makeRecord(
        fileURL: URL,
        modifiedAt: Date,
        snapshot: CodexRolloutSnapshot,
        sessionMeta: SessionMeta?
    ) -> CodexTrackedSessionRecord? {
        guard let sessionMeta, !sessionMeta.isInternalReview else { return nil }

        let summary = snapshot.summary ?? sessionMeta.defaultSummary
        let updatedAt = snapshot.updatedAt ?? sessionMeta.timestamp ?? modifiedAt
        let metadata = CodexSessionMetadata(
            transcriptPath: fileURL.path,
            initialUserPrompt: snapshot.initialUserPrompt,
            lastUserPrompt: snapshot.lastUserPrompt,
            lastAssistantMessage: snapshot.lastAssistantMessage,
            currentTool: snapshot.currentTool,
            currentCommandPreview: snapshot.currentCommandPreview
        )
        let jumpTarget = sessionMeta.isCodexDesktop
            ? JumpTarget(
                terminalApp: "Codex.app",
                workspaceName: sessionMeta.workspaceName,
                paneTitle: sessionMeta.sessionTitle,
                workingDirectory: sessionMeta.cwd,
                codexThreadID: sessionMeta.sessionID
            )
            : nil

        return CodexTrackedSessionRecord(
            sessionID: sessionMeta.sessionID,
            title: sessionMeta.sessionTitle,
            origin: .live,
            attachmentState: .stale,
            summary: summary,
            phase: snapshot.phase,
            updatedAt: updatedAt,
            jumpTarget: jumpTarget,
            codexMetadata: metadata
        )
    }

    private static let streamingChunkSize = 64 * 1_024

    private func parseSessionMeta(fromLine line: String) -> SessionMeta? {
        guard let object = CodexRolloutReducer.jsonObject(for: line),
              object["type"] as? String == "session_meta" else {
            return nil
        }

        let payload = object["payload"] as? [String: Any] ?? [:]
        guard let sessionID = payload["id"] as? String,
              !sessionID.isEmpty,
              let cwd = payload["cwd"] as? String,
              !cwd.isEmpty else {
            return nil
        }

        return SessionMeta(
            sessionID: sessionID,
            cwd: cwd,
            timestamp: CodexRolloutReducer.parseTimestamp(
                (payload["timestamp"] as? String) ?? (object["timestamp"] as? String)
            ),
            isInternalReview: CodexInternalSessionFilter.isInternalReview(metadata: payload),
            originator: payload["originator"] as? String
        )
    }
}
