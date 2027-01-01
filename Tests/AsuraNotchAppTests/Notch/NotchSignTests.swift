import AppKit
import SwiftUI
import Testing
@testable import AsuraNotchApp
import AsuraNotchCore

@MainActor
struct NotchSignTests {
    private func sign(_ sessions: [(phase: SessionPhase, age: TimeInterval, failed: Bool)]) -> NotchSign? {
        let model = AppModel()
        for profile in NotchAppearanceDisplayProfile.allCases {
            model.updateAppearancePreferences(for: profile) { $0.rightSlot = .sign }
        }
        model.state = SessionState(sessions: sessions.enumerated().map { index, item in
            var session = AgentSession(
                id: "s\(index)", title: "s\(index)", tool: .claudeCode, phase: item.phase, summary: "",
                updatedAt: .now.addingTimeInterval(-item.age)
            )
            session.isProcessAlive = true
            session.isHookManaged = true
            session.lastTurnFailed = item.failed
            return session
        })
        guard case let .sign(sign)? = model.notchClosedRightSlotContent() else { return nil }
        return sign
    }

    @Test
    func whatNeedsYouComesFirstThenWorkThenTheLastResult() {
        #expect(sign([]) == nil)
        #expect(sign([(.completed, 5, false), (.running, 0, false), (.waitingForApproval, 0, false)]) == .needsYou(1))
        #expect(sign([(.running, 0, false), (.completed, 5, true), (.running, 0, false)]) == .working(2))
        #expect(sign([(.completed, 5, false), (.completed, 20, true)]) == .done)
        #expect(sign([(.completed, 5, true), (.completed, 20, false)]) == .failed)
        #expect(sign([(.completed, AsuraMood.finishedDuration + 5, true)]) == .resting)
    }

    /// 100 × 100 pixels, drawn by `draw`.
    private func picture(_ draw: (CGContext) -> Void) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        draw(context)
        return try #require(context.makeImage())
    }

    private func projectPicture(_ draw: (CGContext) -> Void) throws -> ProjectPicture? {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try NSBitmapImageRep(cgImage: picture(draw)).representation(using: .png, properties: [:])?.write(to: file)
        return ProjectPicture(contentsOf: file)
    }

    @Test
    func appIconsFillTheirTileAndLogosLieOnIt() throws {
        let appIcon = try #require(try projectPicture { context in
            // As in the Dock: rounded, with an empty margin.
            context.setFillColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.2, alpha: 1))
            context.addPath(CGPath(roundedRect: CGRect(x: 10, y: 10, width: 80, height: 80), cornerWidth: 18, cornerHeight: 18, transform: nil))
            context.fillPath()
        })
        #expect(appIcon.coversTile && !appIcon.isDark)
        #expect((100...105).contains(appIcon.image.width)) // 80% of 128: the margin is gone.

        let logo = try #require(try projectPicture { context in
            context.setFillColor(CGColor(gray: 0.02, alpha: 1))
            context.fillEllipse(in: CGRect(x: 20, y: 40, width: 60, height: 20))
        })
        #expect(!logo.coversTile && logo.isDark)
        #expect(logo.image.width == logo.image.height)

        #expect(try projectPicture { _ in } == nil)
    }

    @Test
    func theGlowTakesTheStrongestColourOfTheCover() throws {
        let cover = try picture { context in
            context.setFillColor(CGColor(gray: 0.6, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            context.setFillColor(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.8, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 30))
        }
        let color = try #require(NotchExtras.strongestColor(of: cover)).resolve(in: EnvironmentValues())
        #expect(color.blue > 0.95 && color.red < 0.3 && color.green < 0.4)

        let blackAndWhite = try picture { context in
            context.setFillColor(CGColor(gray: 0.6, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
        }
        #expect(NotchExtras.strongestColor(of: blackAndWhite) == nil)
    }
}
