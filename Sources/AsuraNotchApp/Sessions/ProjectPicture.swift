import AppKit

/// A project's icon, ready to draw on its tile in the list.
struct ProjectPicture: Equatable, @unchecked Sendable { // `CGImage` never changes.
    /// What the user picked in Settings. Without a choice the project's own icon is used.
    enum Choice: String, Codable { case letter, custom }

    let image: CGImage
    /// An app icon covers the whole tile; a loose logo lies on it.
    let coversTile: Bool
    /// A dark logo would vanish on the dark notch.
    let isDark: Bool

    /// Where a picture the user picked for a project is kept.
    static func customFile(for project: String) -> URL {
        URL.applicationSupportDirectory
            .appending(path: "AsuraNotch/ProjectIcons", directoryHint: .isDirectory)
            .appending(path: project.replacing("/", with: ":") + ".png", directoryHint: .notDirectory)
    }

    /// Nil when the file holds no picture; an empty one stands for "this project has no icon".
    init?(contentsOf file: URL) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        // Icon files hold several sizes.
        let widths = (0..<CGImageSourceGetCount(source)).map { index in
            (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int ?? 0
        }
        let side = 128
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let largest = widths.max(),
              let index = widths.firstIndex(of: widths.filter { $0 >= side }.min() ?? largest),
              let full = CGImageSourceCreateThumbnailAtIndex(source, index, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        let scale = CGFloat(side) / CGFloat(max(full.width, full.height))
        let size = CGSize(width: CGFloat(full.width) * scale, height: CGFloat(full.height) * scale)
        context.draw(full, in: CGRect(
            x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height
        ))

        // Icons for the Dock have an empty margin with a shadow; only the icon itself counts.
        var rows = side...side, columns = side...side, solid = 0, light = 0.0
        for y in 0..<side {
            for x in 0..<side where pixels[(y * side + x) * 4 + 3] > 127 {
                let pixel = (y * side + x) * 4
                rows = min(rows.lowerBound, y)...(solid == 0 ? y : max(rows.upperBound, y))
                columns = min(columns.lowerBound, x)...(solid == 0 ? x : max(columns.upperBound, x))
                solid += 1
                light += 0.2126 * Double(pixels[pixel]) + 0.7152 * Double(pixels[pixel + 1]) + 0.0722 * Double(pixels[pixel + 2])
            }
        }
        guard solid > 0, let drawn = context.makeImage() else { return nil }
        let length = max(rows.count, columns.count)
        guard let image = drawn.cropping(to: CGRect(
            x: min(max(0, (columns.lowerBound + columns.upperBound + 1 - length) / 2), side - length),
            y: min(max(0, (rows.lowerBound + rows.upperBound + 1 - length) / 2), side - length),
            width: length, height: length
        )) else { return nil }
        self.image = image
        coversTile = Double(solid) > 0.88 * Double(length * length)
        isDark = light / Double(solid) < 50
    }
}
