import SwiftUI

/// The last copied texts in one line, newest first. A click copies one again.
struct ClipboardRow: View {
    @MainActor
    static func height(for model: AppModel) -> CGFloat {
        guard model.asura.features.contains(.clipboard) else { return 0 }
        return model.extras.clipboard.texts.isEmpty && !model.extras.clipboard.needsPermission ? 0 : 44
    }

    let model: AppModel
    let sideInset: CGFloat
    @State private var copied: String?

    var body: some View {
        let clipboard = model.extras.clipboard, lang = model.lang
        if Self.height(for: model) > 0 {
            HStack(spacing: 14) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .accessibilityLabel(lang.t("extras.feature.clipboard"))
                if clipboard.needsPermission {
                    Button(lang.t("clipboard.allow")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(QuietButtonStyle(rest: 0.7))
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 18) {
                            ForEach(clipboard.texts, id: \.self) { text in
                                Button {
                                    clipboard.copy(text)
                                    copied = text
                                } label: {
                                    HStack(spacing: 5) {
                                        if copied == text {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(NotchDesignPalette.Status.completed)
                                        }
                                        // One line, without the indentation of copied code.
                                        Text(text.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " "))
                                            .truncationMode(.tail)
                                    }
                                    .frame(maxWidth: 170, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(QuietButtonStyle(rest: 0.72))
                                .help(String(text.prefix(600)))
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .scrollIndicators(.never)
                    Button { clipboard.clear() } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(QuietButtonStyle(rest: 0.5))
                    .help(lang.t("clipboard.clear"))
                    .accessibilityLabel(lang.t("clipboard.clear"))
                }
            }
            .font(.system(size: 12.5))
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
            .padding(.horizontal, sideInset)
            .frame(height: Self.height(for: model))
            .task(id: copied) {
                guard copied != nil, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
                copied = nil
            }
        }
    }
}
