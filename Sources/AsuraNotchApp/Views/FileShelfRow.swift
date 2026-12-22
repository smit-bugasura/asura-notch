import AppKit
import SwiftUI

/// The parked files in one line. Drag one out, click it to open it, or drop more on the notch.
struct FileShelfRow: View {
    @MainActor
    static func height(for model: AppModel) -> CGFloat {
        guard model.asura.features.contains(.shelf) else { return 0 }
        return model.extras.shelf.files.isEmpty && !model.extras.shelf.isReceiving ? 0 : 92
    }

    let model: AppModel
    let sideInset: CGFloat
    /// The pointer holds files over the notch.
    let isTargeted: Bool

    var body: some View {
        let shelf = model.extras.shelf, lang = model.lang
        if Self.height(for: model) > 0 {
            Group {
                if shelf.files.isEmpty {
                    Label(lang.t("shelf.drop"), systemImage: "tray.and.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(isTargeted ? 0.96 : 0.55))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 12) {
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) {
                                ForEach(shelf.files, id: \.self) { file in
                                    ShelfItem(file: file, lang: lang) { withAnimation(.smooth(duration: 0.2)) { shelf.remove(file) } }
                                }
                            }
                        }
                        .scrollIndicators(.never)
                        Button { shelf.files = [] } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(QuietButtonStyle(rest: 0.5))
                        .help(lang.t("shelf.clear"))
                        .accessibilityLabel(lang.t("shelf.clear"))
                    }
                }
            }
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
            .padding(.horizontal, sideInset)
            .frame(height: Self.height(for: model))
        }
    }
}

private struct ShelfItem: View {
    let file: URL
    let lang: LanguageManager
    let onRemove: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 38, height: 38)
            Text(file.lastPathComponent)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(isHovered ? 0.96 : 0.62))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(width: 84, height: 74)
        .overlay { ShelfDragSource(file: file, lang: lang, onRemove: onRemove) }
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black, .white.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lang.t("shelf.remove"))
            }
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}

/// SwiftUI doesn't say whether a drag arrived, so AppKit runs it: only a file that arrived leaves the shelf.
private struct ShelfDragSource: NSViewRepresentable {
    let file: URL
    let lang: LanguageManager
    let onRemove: () -> Void

    func makeNSView(context: Context) -> SourceView { SourceView() }

    func updateNSView(_ view: SourceView, context: Context) {
        view.file = file
        view.onRemove = onRemove
        view.toolTip = file.path
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(file.lastPathComponent)
        let menu = NSMenu()
        for (key, action) in [
            ("shelf.open", #selector(SourceView.open)), ("shelf.reveal", #selector(SourceView.reveal)), ("shelf.remove", #selector(SourceView.remove)),
        ] {
            menu.addItem(withTitle: lang.t(key), action: action, keyEquivalent: "").target = view
        }
        view.menu = menu
    }

    final class SourceView: NSView, NSDraggingSource {
        var file: URL?
        var onRemove: (() -> Void)?
        private var isDragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { isDragging = false }

        override func mouseDragged(with event: NSEvent) {
            guard !isDragging, let file else { return }
            isDragging = true
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            item.setDraggingFrame(
                NSRect(x: bounds.midX - 19, y: bounds.maxY - 38, width: 38, height: 38), contents: NSWorkspace.shared.icon(forFile: file.path)
            )
            beginDraggingSession(with: [item], event: event, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            if !isDragging, bounds.contains(convert(event.locationInWindow, from: nil)) { open() }
        }

        /// Copy only, so no app can take the original away.
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            if operation != [] { onRemove?() }
        }

        override func accessibilityPerformPress() -> Bool {
            open()
            return true
        }

        @objc func open() { if let file { NSWorkspace.shared.open(file) } }
        @objc func reveal() { if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        @objc func remove() { onRemove?() }
    }
}
