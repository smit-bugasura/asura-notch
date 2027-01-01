import AppKit
import Observation
import SwiftUI

struct NowPlaying: Equatable {
    let bundleID: String
    var title: String
    var artist: String
    var isPlaying: Bool
}

/// What Apple Music or Spotify plays, from the players' own notifications and scripting.
@MainActor
@Observable
final class MusicPlayer {
    static let musicBundleID = "com.apple.Music"
    static let spotifyBundleID = "com.spotify.client"

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    /// Counts up with every cover asked for, so a late one never replaces a newer one.
    @ObservationIgnored private var coverRequest = 0

    var nowPlaying: NowPlaying? {
        didSet {
            if nowPlaying?.title != oldValue?.title || nowPlaying?.artist != oldValue?.artist { readArtwork() }
        }
    }
    var artwork: NSImage?
    /// The strongest colour of the cover, for the glow around it.
    var artworkColor: Color?
    var error: String?

    private var isOn: Bool { model?.asura.features.contains(.music) == true }

    func featuresChanged(added: Set<NotchFeature>) {
        if isOn {
            if observers.isEmpty { observe() }
        } else {
            observers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
            observers = []
            nowPlaying = nil
        }
        if added.contains(.music) { readCurrentTrack() }
    }

    private func observe() {
        for (name, bundleID) in [
            ("com.apple.Music.playerInfo", Self.musicBundleID),
            ("com.spotify.client.PlaybackStateChanged", Self.spotifyBundleID),
        ] {
            observers.append(DistributedNotificationCenter.default().addObserver(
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
    func readCurrentTrack() {
        guard isOn, let bundleID = runningPlayer else { return }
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
        coverRequest += 1
        let request = coverRequest
        guard nowPlaying?.bundleID == Self.musicBundleID else { return }
        tell(Self.musicBundleID, "get raw data of artwork 1 of current track", reportsErrors: false) { [weak self] output in
            Task { [weak self] in
                // A cover is several megabytes of text, too much work for the main thread.
                let cover = await Task.detached(priority: .userInitiated) { Cover(output) }.value
                guard let self, self.coverRequest == request, let cover else { return }
                self.artwork = cover.image
                self.artworkColor = cover.color
            }
        }
    }

    private var runningPlayer: String? {
        [nowPlaying?.bundleID, Self.spotifyBundleID, Self.musicBundleID].compactMap { $0 }.first {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }
    }

    /// `command` is one of the players' own words: playpause, next track, previous track.
    func send(_ command: String) {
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
                await MainActor.run { self?.error = message }
                return
            }
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines)
            let problem = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            let status = process.terminationStatus
            await MainActor.run {
                guard let self else { return }
                if status == 0 {
                    self.error = nil
                    then(text)
                } else if reportsErrors {
                    // -1743: the user has not allowed this app to control the player.
                    self.error = problem.contains("-1743")
                        ? self.model?.lang.t("extras.music.notAllowed")
                        : problem.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
    }
}

/// Made on a background thread and then only handed over.
private struct Cover: @unchecked Sendable {
    let image: NSImage
    let color: Color?

    /// Printed as «data JPEGFFD8…»: a four-letter type, then hexadecimal bytes.
    init?(_ output: String) {
        guard let start = output.range(of: "«data ")?.upperBound, let end = output.lastIndex(of: "»") else { return nil }
        let hex = Array(output[start..<end].utf8.dropFirst(4))
        var data = Data(capacity: hex.count / 2)
        for index in stride(from: 0, to: hex.count - 1, by: 2) {
            guard let high = Character(Unicode.Scalar(hex[index])).hexDigitValue,
                  let low = Character(Unicode.Scalar(hex[index + 1])).hexDigitValue else { return nil }
            data.append(UInt8(high << 4 | low))
        }
        guard let image = NSImage(data: data) else { return nil }
        self.image = image
        color = image.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap(NotchExtras.strongestColor)
    }
}

extension NotchExtras {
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
}
