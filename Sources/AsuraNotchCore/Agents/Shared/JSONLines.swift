import Foundation

/// Reads the transcript files of the agents, which hold one JSON record per line.
enum JSONLines {
    /// Calls `body` with one record (a line of JSON) after the other, starting at either
    /// end of the file, until it returns false. Reads in chunks to keep memory small.
    ///
    /// With `marker`, lines without that text are skipped before they are parsed.
    static func forEachRecord(
        in file: FileHandle,
        fromEnd: Bool,
        containing marker: String? = nil,
        _ body: ([String: Any]) -> Bool
    ) {
        let marker = marker.map { Data($0.utf8) }
        let chunkSize: UInt64 = 256 * 1_024
        let newline = UInt8(ascii: "\n")
        var position = fromEnd ? (try? file.seekToEnd()) ?? 0 : 0
        var cutLine = Data() // The part of a line that was in the chunk before.
        var isReading = true

        while isReading {
            autoreleasepool {
                let size = fromEnd ? min(chunkSize, position) : chunkSize
                if fromEnd { position -= size }
                try? file.seek(toOffset: position)
                let chunk = (size > 0 ? try? file.read(upToCount: Int(size)) : nil) ?? Data()
                if !fromEnd { position += UInt64(chunk.count) }

                var lines: [Data] = []
                if chunk.isEmpty {
                    lines = [cutLine]
                    isReading = false
                } else {
                    var start = 0
                    let newlines = chunk.withUnsafeBytes { bytes in bytes.indices.filter { bytes[$0] == newline } }
                    for end in newlines + [chunk.count] {
                        lines.append(chunk[start..<end])
                        start = end + 1
                    }
                    if fromEnd { lines.reverse() }
                    // Joined in new memory: on macOS 26, growing a slice of a chunk with `+` can crash.
                    var whole = Data(capacity: lines[0].count + cutLine.count)
                    for part in fromEnd ? [lines[0], cutLine] : [cutLine, lines[0]] { whole.append(part) }
                    lines[0] = whole
                    cutLine = lines.removeLast()
                }

                for line in lines where !line.isEmpty {
                    if let marker, line.range(of: marker) == nil { continue }
                    guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                    guard body(record) else {
                        isReading = false
                        return
                    }
                }
            }
        }
    }

    /// Takes all finished lines out of `buffer` and leaves the unfinished last one.
    static func takeCompleteLines(from buffer: inout Data) -> [String] {
        var lines: [String] = []
        var start = buffer.startIndex
        while let end = buffer[start...].firstIndex(of: UInt8(ascii: "\n")) {
            if end > start {
                lines.append(String(decoding: buffer[start..<end], as: UTF8.self))
            }
            start = end + 1
        }
        // Removed once at the end: doing it per line copies the whole buffer each time.
        if start > buffer.startIndex {
            buffer = Data(buffer[start...])
        }
        return lines
    }
}
