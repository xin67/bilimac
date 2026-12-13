import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import BiliAPI

/// Bilibili CDN (`hdslb.com` / `biliimg.com`) image compression presets.
/// Mirrors PiliPlus's `ImageUtils.thumbnailUrl` strategy: cached views always request
/// crisp compressed WebP instead of multi-megabyte originals; raw originals are fetched
/// only on explicit user download.
enum BiliImageVariant: Hashable, Sendable {
    /// Square cropped avatar (`@<px>w_<px>h_1c_75q.webp`).
    case avatar(px: Int = 160)
    /// Lightweight thumbnail for comment grids and small tiles (`@320w_70q.webp`).
    case thumbnail
    /// Standard clear compressed image for video covers, posters, banners (`@720w_75q.webp`).
    case card
    /// Higher-clarity compressed preview when tapping an image (`@1280w_80q.webp`).
    case preview
    /// Uncompressed raw image URL (used only for explicit "下载原图" saves).
    case original

    private static let compressibleExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "avif",
    ]

    /// Transforms a raw Bilibili image URL into its compressed CDN WebP URL when eligible.
    /// Fast string-based path avoids allocating `URLComponents` on every SwiftUI scroll frame.
    func resolvedURLString(from rawURL: String) -> String {
        let normalized = BiliURLNormalizer.normalizeImageURL(rawURL)
        guard !normalized.isEmpty else { return "" }
        if case .original = self {
            return Self.stripProcessingSuffix(from: normalized)
        }

        if normalized.contains("?") {
            return normalized
        }
        guard normalized.contains("hdslb.com/") || normalized.contains("biliimg.com/") else {
            return normalized
        }
        guard let lastSlash = normalized.lastIndex(of: "/") else {
            return normalized
        }
        let filename = normalized[normalized.index(after: lastSlash)...]
        if filename.contains("@") {
            return normalized
        }
        guard let dotIndex = filename.lastIndex(of: ".") else {
            return normalized
        }
        let ext = filename[filename.index(after: dotIndex)...].lowercased()
        guard Self.compressibleExtensions.contains(ext) else {
            return normalized
        }

        switch self {
        case let .avatar(px):
            let clamped = max(80, min(px, 320))
            return "\(normalized)@\(clamped)w_\(clamped)h_1c_75q.webp"
        case .thumbnail:
            return "\(normalized)@320w_70q.webp"
        case .card:
            return "\(normalized)@720w_75q.webp"
        case .preview:
            return "\(normalized)@1280w_80q.webp"
        case .original:
            return normalized
        }
    }

    /// Target maximum decoded pixel dimension for ImageIO downsampling.
    var maxDecodedPixelSize: Int {
        switch self {
        case let .avatar(px):
            return max(80, min(px, 320))
        case .thumbnail:
            return 360
        case .card:
            return 720
        case .preview:
            return 1440
        case .original:
            return 2560
        }
    }

    /// Strips any Bilibili CDN `@...` processing suffix to recover the original image URL.
    static func stripProcessingSuffix(from normalizedURL: String) -> String {
        guard let atIndex = normalizedURL.lastIndex(of: "@"),
              let slashIndex = normalizedURL.lastIndex(of: "/"),
              atIndex > slashIndex else {
            return normalizedURL
        }
        return String(normalizedURL[..<atIndex])
    }
}

/// Two-tier (RAM NSCache + Disk) Referer-aware image cache for Bilibili CDN assets.
/// Mirrors PiliPlus's CachedNetworkImage + ImageUtils.thumbnailUrl behavior so switching tabs
/// or scrolling never flashes placeholders and never caches multi-MB uncompressed originals.
private final class BiliImageCacheEvictionTracker: NSObject, NSCacheDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int = 0

    var currentCount: Int {
        lock.withLock { count }
    }

    func increment() {
        lock.withLock { count += 1 }
    }

    func reset() {
        lock.withLock { count = 0 }
    }

    func cache(_ cache: NSCache<AnyObject, AnyObject>, willEvictObject obj: Any) {
        lock.withLock { count = max(0, count - 1) }
    }
}

@MainActor
final class BiliImageCache {
    static let shared = BiliImageCache()

    private let memoryCache = NSCache<NSString, NSImage>()
    private let evictionTracker = BiliImageCacheEvictionTracker()
    private var inFlightTasks: [String: Task<NSImage?, Never>] = [:]
    private let diskDirectory: URL
    private let session: URLSession

    private init() {
        memoryCache.delegate = evictionTracker
        memoryCache.countLimit = 220
        memoryCache.totalCostLimit = 96 * 1024 * 1024 // 96 MB real decoded bitmap budget

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("com.bilimac.app/ImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config)
    }

    var estimatedMemoryCount: Int {
        evictionTracker.currentCount
    }

    var diskCacheURL: URL {
        diskDirectory
    }

    /// Synchronous RAM lookup — called directly in SwiftUI `body` for zero-frame-flicker rendering.
    func memoryImage(for rawURL: String, variant: BiliImageVariant = .card) -> NSImage? {
        let key = variant.resolvedURLString(from: rawURL)
        guard !key.isEmpty else { return nil }
        return memoryCache.object(forKey: key as NSString)
    }

    func storeInMemory(_ image: NSImage, for resolvedKey: String, cost: Int? = nil) {
        if memoryCache.object(forKey: resolvedKey as NSString) == nil {
            evictionTracker.increment()
        }
        if let cost {
            memoryCache.setObject(image, forKey: resolvedKey as NSString, cost: cost)
        } else {
            memoryCache.setObject(image, forKey: resolvedKey as NSString)
        }
    }

    /// Decodes and downsamples image bytes off the main thread using Apple's ImageIO
    /// so scroll frames never stall on lazy bitmap decompression and RAM stays bounded.
    private nonisolated static func decodeImageOffMainThread(
        from data: Data,
        maxPixelSize: Int
    ) -> (image: NSImage, decodedBytes: Int)? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                let decodedBytes = max(1, cgImage.bytesPerRow * cgImage.height)
                let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                return (image, decodedBytes)
            }
        }
        guard let fallback = NSImage(data: data) else { return nil }
        let approxBytes = max(data.count, Int(fallback.size.width * fallback.size.height * 4))
        return (fallback, approxBytes)
    }

    /// Async lookup: Memory -> Disk -> Network (with in-flight request coalescing & background ImageIO decode).
    func loadImage(for rawURL: String, variant: BiliImageVariant = .card) async -> NSImage? {
        let key = variant.resolvedURLString(from: rawURL)
        guard !key.isEmpty, let url = URL(string: key) else { return nil }

        if let mem = memoryCache.object(forKey: key as NSString) {
            return mem
        }

        if let existing = inFlightTasks[key] {
            return await existing.value
        }

        let fileURL = diskFileURL(for: key)
        let session = self.session
        let maxPx = variant.maxDecodedPixelSize

        let task = Task<NSImage?, Never> {
            // 1. Check disk cache & decode off main actor
            let diskDecoded: (image: NSImage, decodedBytes: Int)? = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: fileURL) else { return nil }
                return Self.decodeImageOffMainThread(from: data, maxPixelSize: maxPx)
            }.value
            if let diskDecoded {
                self.storeInMemory(diskDecoded.image, for: key, cost: diskDecoded.decodedBytes)
                return diskDecoded.image
            }

            // 2. Fetch compressed variant from network with Bilibili Referer + User-Agent
            var request = URLRequest(url: url)
            request.setValue(BiliHost.web, forHTTPHeaderField: "Referer")
            request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return nil
                }
                let decoded = await Task.detached(priority: .userInitiated) {
                    Self.decodeImageOffMainThread(from: data, maxPixelSize: maxPx)
                }.value
                guard let decoded else { return nil }
                self.storeInMemory(decoded.image, for: key, cost: decoded.decodedBytes)

                Task.detached(priority: .utility) {
                    try? data.write(to: fileURL, options: .atomic)
                }
                return decoded.image
            } catch {
                return nil
            }
        }

        inFlightTasks[key] = task
        let result = await task.value
        inFlightTasks[key] = nil
        return result
    }

    /// Lightly prefetches upcoming image URLs ahead of the scroll viewport without blocking UI.
    func prefetch(urls: [String], variant: BiliImageVariant = .card, maxCount: Int = 8) {
        var queued = 0
        for rawURL in urls {
            guard queued < maxCount else { break }
            let key = variant.resolvedURLString(from: rawURL)
            guard !key.isEmpty,
                  memoryCache.object(forKey: key as NSString) == nil,
                  inFlightTasks[key] == nil else {
                continue
            }
            queued += 1
            Task(priority: .utility) { [weak self] in
                _ = await self?.loadImage(for: rawURL, variant: variant)
            }
        }
    }

    /// Downloads the raw uncompressed original image bytes without polluting the thumbnail/preview cache.
    func downloadOriginalImageData(for rawURL: String) async throws -> (data: Data, suggestedFilename: String) {
        let originalURLString = BiliImageVariant.original.resolvedURLString(from: rawURL)
        guard !originalURLString.isEmpty, let url = URL(string: originalURLString) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.setValue(BiliHost.web, forHTTPHeaderField: "Referer")
        request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let rawName = url.lastPathComponent
        let suggested = rawName.isEmpty ? "bilibili_original.jpg" : rawName
        return (data, suggested)
    }

    func clearMemory() {
        memoryCache.removeAllObjects()
        evictionTracker.reset()
    }

    func clearAll() async {
        clearMemory()
        let dir = diskDirectory
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            for item in items {
                try? fm.removeItem(at: item)
            }
        }.value
    }

    private func diskFileURL(for resolvedKey: String) -> URL {
        let digest = SHA256.hash(data: Data(resolvedKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(hex)
    }
}

/// Backwards-compatible wrapper used by BiliCacheManager.
@MainActor
final class BiliAvatarImageCache {
    static let shared = BiliAvatarImageCache()

    private init() {}

    var estimatedCount: Int {
        BiliImageCache.shared.estimatedMemoryCount
    }

    func clearAll() {
        BiliImageCache.shared.clearMemory()
    }
}

/// Drop-in replacement for SwiftUI `AsyncImage` backed by `BiliImageCache` (RAM + Disk + CDN WebP).
/// Synchronously renders cached images on the very first frame to prevent flicker on tab switches.
struct BiliCachedImage<Placeholder: View>: View {
    let urlString: String
    var contentMode: ContentMode = .fill
    var variant: BiliImageVariant = .card
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: NSImage?

    private var resolvedKey: String {
        variant.resolvedURLString(from: urlString)
    }

    init(
        urlString: String,
        contentMode: ContentMode = .fill,
        variant: BiliImageVariant = .card,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.urlString = urlString
        self.contentMode = contentMode
        self.variant = variant
        self.placeholder = placeholder
    }

    init(
        url: URL?,
        contentMode: ContentMode = .fill,
        variant: BiliImageVariant = .card,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.urlString = url?.absoluteString ?? ""
        self.contentMode = contentMode
        self.variant = variant
        self.placeholder = placeholder
    }

    var body: some View {
        let resolvedImage = loadedImage ?? BiliImageCache.shared.memoryImage(for: urlString, variant: variant)
        Group {
            if let image = resolvedImage {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: resolvedKey) {
            guard !resolvedKey.isEmpty else {
                loadedImage = nil
                return
            }
            if let mem = BiliImageCache.shared.memoryImage(for: urlString, variant: variant) {
                loadedImage = mem
                return
            }
            let fetched = await BiliImageCache.shared.loadImage(for: urlString, variant: variant)
            if !Task.isCancelled {
                loadedImage = fetched
            }
        }
    }
}

extension BiliCachedImage where Placeholder == Color {
    init(urlString: String, contentMode: ContentMode = .fill, variant: BiliImageVariant = .card) {
        self.init(urlString: urlString, contentMode: contentMode, variant: variant) {
            Color.secondary.opacity(0.14)
        }
    }
}

struct BiliSymbolPlaceholderView: View {
    let systemImage: String

    var body: some View {
        ZStack {
            Rectangle().fill(Color.secondary.opacity(0.14))
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(.secondary.opacity(0.6))
        }
    }
}

extension BiliCachedImage where Placeholder == BiliSymbolPlaceholderView {
    init(
        urlString: String,
        contentMode: ContentMode = .fill,
        variant: BiliImageVariant = .card,
        placeholderSymbol: String
    ) {
        self.init(urlString: urlString, contentMode: contentMode, variant: variant) {
            BiliSymbolPlaceholderView(systemImage: placeholderSymbol)
        }
    }
}

/// Referer-aware, two-tier cached circular avatar view for Bilibili CDN images (`hdslb.com`).
/// Uses compressed square WebP (`@160w_160h_1c_75q.webp`) instead of raw original avatars.
struct BiliAvatarView: View {
    let urlString: String
    var size: CGFloat = 36

    @State private var loadedImage: NSImage?

    private var avatarVariant: BiliImageVariant {
        .avatar(px: Int(max(120, (size * 2).rounded())))
    }

    private var resolvedKey: String {
        avatarVariant.resolvedURLString(from: urlString)
    }

    var body: some View {
        let resolvedImage = loadedImage ?? BiliImageCache.shared.memoryImage(for: urlString, variant: avatarVariant)
        Group {
            if let image = resolvedImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.secondary.opacity(0.75))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle()
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
        }
        .task(id: resolvedKey) {
            guard !resolvedKey.isEmpty else {
                loadedImage = nil
                return
            }
            if let cached = BiliImageCache.shared.memoryImage(for: urlString, variant: avatarVariant) {
                loadedImage = cached
                return
            }
            let fetched = await BiliImageCache.shared.loadImage(for: urlString, variant: avatarVariant)
            if !Task.isCancelled {
                loadedImage = fetched
            }
        }
    }
}
