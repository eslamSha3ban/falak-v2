import SwiftUI
import ImageIO

/// Decoded images kept in memory, so scrolling never re-downloads or re-decodes.
final class ImageStore {
    static let shared = ImageStore()

    private let cache = NSCache<NSString, ImageBox>()
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024,
                                   diskCapacity: 256 * 1024 * 1024,
                                   diskPath: "falak-images")
        session = URLSession(configuration: config)
        cache.countLimit = 400
    }

    func cached(_ url: String, width: CGFloat, scale: CGFloat) -> CGImage? {
        cache.object(forKey: key(url, width, scale))?.image
    }

    func image(_ url: String, width: CGFloat, scale: CGFloat) async -> CGImage? {
        let name = key(url, width, scale)
        if let hit = cache.object(forKey: name) { return hit.image }
        guard let link = URL(string: url), !url.isEmpty else { return nil }
        do {
            let (data, _) = try await session.data(from: link)
            guard let picture = ImageStore.downsample(data, to: width * scale) else { return nil }
            cache.setObject(ImageBox(picture), forKey: name)
            return picture
        } catch {
            return nil
        }
    }

    private func key(_ url: String, _ width: CGFloat, _ scale: CGFloat) -> NSString {
        "\(url)|\(Int(width))|\(Int(scale * 100))" as NSString
    }

    /// Decodes the picture straight to the size it will be drawn at, off the main thread.
    static func downsample(_ data: Data, to pixels: CGFloat) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbnail: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, pixels)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail as CFDictionary)
    }
}

final class ImageBox {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// A picture from the provider, cached and sized for where it is drawn.
struct RemoteImage: View {
    let url: String
    var fill = true
    var placeholder = "photo"
    /// The width in points it will be drawn at, so the picture is never decoded larger.
    var width: CGFloat = 160

    @Environment(\.displayScale) private var scale
    @State private var picture: CGImage?

    var body: some View {
        ZStack {
            if let picture = picture {
                Image(decorative: picture, scale: scale)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Image(systemName: placeholder)
                    .font(.title)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        if let ready = ImageStore.shared.cached(url, width: width, scale: scale) {
            picture = ready
            return
        }
        let loaded = await ImageStore.shared.image(url, width: width, scale: scale)
        if !Task.isCancelled { picture = loaded }
    }
}
