@preconcurrency import MarkdownUI
import SwiftUI

/// Never load images referenced by agent messages: fetching an image URL can
/// leak private text placed in that URL by a prompt injection.
struct BlockedImageProvider: ImageProvider {
    func makeImage(url: URL?) -> some View {
        EmptyView()
    }
}

struct BlockedInlineImageProvider: InlineImageProvider {
    func image(with url: URL, label: String) async throws -> Image {
        throw URLError(.cancelled)
    }
}
