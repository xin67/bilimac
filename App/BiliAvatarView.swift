import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import BiliAPI

/// Thread-safe holder for the user's preferred CDN image quality percentage (`30...100`),
/// synced from `AppSettings.imageQualityPercent` so `BiliImageVariant` stays `Sendable`.
enum BiliImageQualityStore {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _qualityPercent: Int = 85

    static var currentQualityPercent: Int {
        lock.withLock { _qualityPercent }
    }

    static func update(_ percent: Int) {
        let clamped = max(30, min(100, percent))
        lock.withLock { _qualityPercent = clamped }
    }
}

/// Bilibili CDN (`hdslb.com` / `biliimg.com`) image compression presets.
/// Mirrors PiliPlus's `ImageUtils.thumbnailUrl` strategy: cached views always request
/// crisp compressed WebP bounded to display size instead of multi-megabyte originals;
/// raw originals are fetched only on explicit user download.
enum BiliImageVariant: Hashable, Sendable {
    /// Square cropped avatar (`@<px>w_<px>h_1c_70q.webp`).
    case avatar(px: Int = 160)
    /// Lightweight thumbnail for comment grids, emotes, and small tiles (`@280w_65q.webp`).
    case thumbnail
    /// Standard clear compressed image for video covers, posters, banners (`@480w_68q.webp`).
    case card
    /// Higher-clarity compressed preview when tapping an image (`@1280w_75q.webp`).
    /// Not persisted to disk to avoid bloating the local cache with transient previews.
    case preview
    /// Uncompressed raw image URL (used only for explicit "下载原图" saves).
    case original

    private static let compressibleExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "avif",
    ]

    /// Stable cache key prefix separating decoded sizes even when CDN URLs cannot be rewritten.
    var cacheKeyTag: String {
        switch self {
        case let .avatar(px):
            return "av\(max(80, min(px, 240)))"
        case .thumbnail:
            return "thumb"
        case .card:
            return "card"
        case .preview:
            return "preview"
        case .original:
            return "orig"
        }
    }

    func cacheKey(forResolvedURL resolvedURL: String) -> String {
        resolvedURL.isEmpty ? "" : "\(cacheKeyTag)|\(resolvedURL)"
    }

    /// Whether this variant should be written to the on-disk image cache.
    var shouldPersistToDisk: Bool {
        switch self {
        case .avatar, .thumbnail, .card:
            return true
        case .preview, .original:
            return false
        }
    }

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

        let q = Self.effectiveQualityPercent(for: self, preferredQuality: BiliImageQualityStore.currentQualityPercent)
        switch self {
        case let .avatar(px):
            let clamped = max(80, min(px, 240))
            return "\(normalized)@\(clamped)w_\(clamped)h_1c_\(q)q.webp"
        case .thumbnail:
            return "\(normalized)@280w_\(q)q.webp"
        case .card:
            return "\(normalized)@480w_\(q)q.webp"
        case .preview:
            return "\(normalized)@1280w_\(q)q.webp"
        case .original:
            return normalized
        }
    }

    private static func effectiveQualityPercent(for variant: BiliImageVariant, preferredQuality: Int) -> Int {
        let base = max(30, min(100, preferredQuality))
        switch variant {
        case .thumbnail:
            return max(30, min(100, base - 5))
        case .avatar:
            return max(30, min(100, base - 3))
        case .card:
            return base
        case .preview:
            return max(30, min(100, base + 5))
        case .original:
            return 100
        }
    }

    /// Target maximum decoded pixel dimension for ImageIO downsampling.
    var maxDecodedPixelSize: Int {
        switch self {
        case let .avatar(px):
            return max(80, min(px, 240))
        case .thumbnail:
            return 280
        case .card:
            return 480
        case .preview:
            return 1280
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

/// Two-tier (RAM NSCache + bounded Disk) Referer-aware image cache for Bilibili CDN assets.
/// Mirrors PiliPlus's CachedNetworkImage + ImageUtils.thumbnailUrl on-demand behavior:
/// - No speculative prefetching of offscreen pages
/// - Tight RAM and disk budgets with 3-day TTL and automatic LRU eviction
/// - Transient previews/originals skip disk persistence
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

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool {
            lock.withLock { cancelled }
        }

        func cancel() {
            lock.withLock { cancelled = true }
        }
    }

    @MainActor
    private final class InFlightEntry {
        var task: Task<Void, Never>?
        let cancelFlag = CancelFlag()
        var waiters: [UUID: CheckedContinuation<NSImage?, Never>] = [:]
        var isCancelled = false
        var isCompleted = false
        var result: NSImage? = nil
    }

    private let memoryCache = NSCache<NSString, NSImage>()
    private let evictionTracker = BiliImageCacheEvictionTracker()
    private var inFlightTasks: [String: InFlightEntry] = [:]
    private var cacheGeneration: UInt64 = 0
    private let diskDirectory: URL
    private let session: URLSession
    private var diskBudgetBytes: Int64 = 48 * 1024 * 1024
    private var writesSinceLastPrune = 0
    private var isPruningDisk = false

    private init() {
        memoryCache.delegate = evictionTracker
        memoryCache.countLimit = 360
        memoryCache.totalCostLimit = 128 * 1024 * 1024 // 128 MB 解码位图缓存，减少滚动往返重复解码

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("com.bilimac.app/ImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        // 禁用 URLSession 内置 URLCache，彻底消除图片在 URLCache 与 ImageCache 的双重磁盘落盘
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config)
    }

    func updateDiskLimit(megabytes: Int) {
        let clampedMB = max(32, min(1024, megabytes))
        diskBudgetBytes = Int64(clampedMB) * 1024 * 1024
    }

    var estimatedMemoryCount: Int {
        evictionTracker.currentCount
    }

    var diskCacheURL: URL {
        diskDirectory
    }

    /// Synchronous RAM lookup by already-resolved cache key (zero redundant URL resolution).
    func memoryImage(forCacheKey key: String) -> NSImage? {
        guard !key.isEmpty else { return nil }
        return memoryCache.object(forKey: key as NSString)
    }

    /// Synchronous RAM lookup — called directly in SwiftUI `body` for zero-frame-flicker rendering.
    func memoryImage(for rawURL: String, variant: BiliImageVariant = .card) -> NSImage? {
        let resolvedURL = variant.resolvedURLString(from: rawURL)
        return memoryImage(forCacheKey: variant.cacheKey(forResolvedURL: resolvedURL))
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

    /// Async lookup: Memory -> Disk -> Network (with ref-counted in-flight cancellation & background SHA256/ImageIO decode).
    func loadImage(for rawURL: String, variant: BiliImageVariant = .card) async -> NSImage? {
        let resolvedURL = variant.resolvedURLString(from: rawURL)
        return await loadImage(forResolvedURL: resolvedURL, variant: variant)
    }

    private func completeEntry(_ entry: InFlightEntry, forKey key: String, result: NSImage?) {
        guard !entry.isCompleted else { return }
        entry.isCompleted = true
        entry.result = result
        if inFlightTasks[key] === entry {
            inFlightTasks[key] = nil
        }
        let pending = Array(entry.waiters.values)
        entry.waiters.removeAll()
        for continuation in pending {
            continuation.resume(returning: result)
        }
    }

    private func cancelWaiter(_ waiterID: UUID, on entry: InFlightEntry, forKey key: String) {
        if let continuation = entry.waiters.removeValue(forKey: waiterID) {
            continuation.resume(returning: nil)
        }
        if entry.waiters.isEmpty && !entry.isCompleted {
            entry.isCancelled = true
            entry.cancelFlag.cancel()
            entry.task?.cancel()
            if inFlightTasks[key] === entry {
                inFlightTasks[key] = nil
            }
        }
    }

    func loadImage(forResolvedURL resolvedURL: String, variant: BiliImageVariant = .card) async -> NSImage? {
        guard !resolvedURL.isEmpty, let url = URL(string: resolvedURL) else { return nil }
        guard !Task.isCancelled else { return nil }
        let key = variant.cacheKey(forResolvedURL: resolvedURL)

        if let mem = memoryCache.object(forKey: key as NSString) {
            return mem
        }

        let entry: InFlightEntry
        if let existing = inFlightTasks[key], !existing.isCancelled, !existing.isCompleted {
            entry = existing
        } else {
            let dir = self.diskDirectory
            let session = self.session
            let maxPx = variant.maxDecodedPixelSize
            let persistToDisk = variant.shouldPersistToDisk
            let gen = self.cacheGeneration
            let created = InFlightEntry()
            let cancelFlag = created.cancelFlag
            inFlightTasks[key] = created

            created.task = Task<Void, Never> { [weak self, weak created] in
                guard let self, let created else { return }
                var finalImage: NSImage? = nil
                defer {
                    self.completeEntry(created, forKey: key, result: finalImage)
                }

                guard !Task.isCancelled && !cancelFlag.isCancelled else { return }

                // 1. Hash disk path & check disk cache off main actor (only for disk-persisted variants)
                let fileURL: URL? = persistToDisk ? await Task.detached(priority: .userInitiated) {
                    guard !cancelFlag.isCancelled else { return nil }
                    return Self.diskFileURL(for: key, in: dir)
                }.value : nil

                if let fileURL {
                    guard !Task.isCancelled && !cancelFlag.isCancelled else { return }
                    let diskDecoded: (image: NSImage, decodedBytes: Int)? = await Task.detached(priority: .userInitiated) {
                        guard !cancelFlag.isCancelled, let data = try? Data(contentsOf: fileURL) else { return nil }
                        if let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]),
                           let modDate = values.contentModificationDate,
                           Date().timeIntervalSince(modDate) > 6 * 3600 {
                            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
                        }
                        guard !cancelFlag.isCancelled else { return nil }
                        return Self.decodeImageOffMainThread(from: data, maxPixelSize: maxPx)
                    }.value
                    if let diskDecoded, !Task.isCancelled, !cancelFlag.isCancelled {
                        if self.cacheGeneration == gen {
                            self.storeInMemory(diskDecoded.image, for: key, cost: diskDecoded.decodedBytes)
                        }
                        finalImage = diskDecoded.image
                        return
                    }
                }

                guard !Task.isCancelled && !cancelFlag.isCancelled else { return }

                // 2. Fetch compressed variant from network with Bilibili Referer + User-Agent
                var request = URLRequest(url: url)
                request.setValue(BiliHost.web, forHTTPHeaderField: "Referer")
                request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")

                do {
                    let (data, response) = try await session.data(for: request)
                    guard !Task.isCancelled && !cancelFlag.isCancelled else { return }
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        return
                    }
                    let decoded: (image: NSImage, decodedBytes: Int)? = await Task.detached(priority: .userInitiated) {
                        guard !cancelFlag.isCancelled else { return nil }
                        return Self.decodeImageOffMainThread(from: data, maxPixelSize: maxPx)
                    }.value
                    guard !Task.isCancelled, !cancelFlag.isCancelled, let decoded else { return }
                    if self.cacheGeneration == gen {
                        self.storeInMemory(decoded.image, for: key, cost: decoded.decodedBytes)

                        // 仅持久化常规缩略图/封面/头像，且单图超过 1 MB 不落盘，避免磁盘缓存膨胀
                        if let fileURL, persistToDisk && data.count <= 1024 * 1024 {
                            Task.detached(priority: .utility) {
                                try? data.write(to: fileURL, options: .atomic)
                            }
                            self.writesSinceLastPrune += 1
                            if self.writesSinceLastPrune >= 30 {
                                self.writesSinceLastPrune = 0
                                self.pruneDiskCacheInBackground(maxAgeDays: 3)
                            }
                        }
                    }
                    finalImage = decoded.image
                } catch {
                    finalImage = nil
                }
            }
            entry = created
        }

        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if entry.isCompleted {
                    continuation.resume(returning: entry.result)
                } else if Task.isCancelled || entry.isCancelled {
                    continuation.resume(returning: nil)
                    if entry.waiters.isEmpty && !entry.isCompleted {
                        cancelWaiter(waiterID, on: entry, forKey: key)
                    }
                } else {
                    entry.waiters[waiterID] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self, weak entry] in
                guard let self, let entry else { return }
                self.cancelWaiter(waiterID, on: entry, forKey: key)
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
        cacheGeneration &+= 1
        memoryCache.removeAllObjects()
        evictionTracker.reset()
    }

    /// 按过期时间（默认 3 天）与 LRU 容量上限自动裁剪磁盘缓存（超限时回落至 70% 水位）
    func pruneDiskCacheInBackground(maxAgeDays: Int = 3) {
        guard !isPruningDisk else { return }
        isPruningDisk = true
        let dir = diskDirectory
        let maxBytes = diskBudgetBytes
        Task.detached(priority: .utility) { [weak self] in
            Self.pruneDiskDirectory(at: dir, maxBytes: maxBytes, maxAgeDays: maxAgeDays)
            await MainActor.run { [weak self] in
                self?.isPruningDisk = false
            }
        }
    }

    nonisolated private static func pruneDiskDirectory(at dir: URL, maxBytes: Int64, maxAgeDays: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let cutoff = Date().addingTimeInterval(-Double(maxAgeDays) * 86400)
        struct Entry { let url: URL; let size: Int64; let modDate: Date }
        var kept: [Entry] = []
        var totalBytes: Int64 = 0

        for file in files {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            let modDate = values.contentModificationDate ?? .distantPast
            if modDate < cutoff {
                try? fm.removeItem(at: file)
            } else {
                kept.append(Entry(url: file, size: size, modDate: modDate))
                totalBytes += size
            }
        }

        guard totalBytes > maxBytes else { return }
        let targetBytes = Int64(Double(maxBytes) * 0.70)
        kept.sort { $0.modDate < $1.modDate }
        for entry in kept {
            guard totalBytes > targetBytes else { break }
            try? fm.removeItem(at: entry.url)
            totalBytes -= entry.size
        }
    }

    func clearAll() async {
        clearMemory()
        let pendingEntries = Array(inFlightTasks.values)
        inFlightTasks.removeAll()
        for entry in pendingEntries {
            entry.isCancelled = true
            entry.cancelFlag.cancel()
            entry.task?.cancel()
            if !entry.isCompleted {
                entry.isCompleted = true
                let waiters = Array(entry.waiters.values)
                entry.waiters.removeAll()
                for continuation in waiters {
                    continuation.resume(returning: nil)
                }
            }
        }
        let dir = diskDirectory
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            for item in items {
                try? fm.removeItem(at: item)
            }
        }.value
    }

    private nonisolated static func diskFileURL(for resolvedKey: String, in directory: URL) -> URL {
        let digest = SHA256.hash(data: Data(resolvedKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hex)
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

// MARK: - PiliPlus-Style Diagonal Shimmer Mask & Progressive Cover Placeholder

/// Diagonal shimmer sweep modifier modeled after PiliPlus's `Skeleton` `ShaderMask`
/// (`Offset(0, 0.35h)` -> `Offset(w, 0.95h)`, 1.0s loop, GPU-driven Core Animation).
struct BiliShimmerMaskModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    var isActive: Bool = true
    @State private var phase: CGFloat = -0.75

    func body(content: Content) -> some View {
        content
            .overlay {
                if isActive && !reduceMotion {
                    GeometryReader { geo in
                        let width = max(1, geo.size.width)
                        let highlight = colorScheme == .dark
                            ? Color.white.opacity(0.085)
                            : Color.white.opacity(0.45)
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.12),
                                .init(color: highlight, location: 0.35),
                                .init(color: highlight, location: 0.55),
                                .init(color: .clear, location: 0.78),
                            ],
                            startPoint: UnitPoint(x: 0, y: 0.32),
                            endPoint: UnitPoint(x: 1, y: 0.95)
                        )
                        .frame(width: width * 1.45, height: geo.size.height)
                        .offset(x: phase * width)
                    }
                    .clipped()
                    .allowsHitTesting(false)
                    .onAppear {
                        phase = -0.75
                        withAnimation(.linear(duration: 1.0).repeatForever(autoreverses: false)) {
                            phase = 1.45
                        }
                    }
                }
            }
    }
}

extension View {
    func biliShimmer(active: Bool = true) -> some View {
        modifier(BiliShimmerMaskModifier(isActive: active))
    }
}

/// PiliPlus `NetworkImgLayer`-style progressive cover placeholder:
/// subtle adaptive surface + centered Bilibili TV/symbol silhouette + diagonal shimmer sweep.
struct BiliCoverPlaceholderView: View {
    @Environment(\.colorScheme) private var colorScheme
    var systemImage: String = "tv"
    var showShimmer: Bool = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(
                    colorScheme == .dark
                        ? Color.white.opacity(0.055)
                        : Color.black.opacity(0.048)
                )
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(
                    colorScheme == .dark
                        ? Color.white.opacity(0.18)
                        : Color.black.opacity(0.16)
                )
        }
    }
}

/// Drop-in replacement for SwiftUI `AsyncImage` backed by `BiliImageCache` (RAM + Disk + CDN WebP).
/// Mirrors PiliPlus's `NetworkImgLayer`:
/// - Synchronous RAM cache hits render immediately on frame 1 with zero flicker.
/// - Async disk/network loads show a progressive shimmer placeholder mask and cross-fade in over 120ms.
struct BiliCachedImage<Placeholder: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let urlString: String
    var contentMode: ContentMode = .fill
    var variant: BiliImageVariant = .card
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: NSImage?
    @State private var loadedKey: String = ""
    @State private var didFadeIn = false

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
        let resolvedURL = resolvedKey
        let cacheKey = variant.cacheKey(forResolvedURL: resolvedURL)
        let syncMemImage = BiliImageCache.shared.memoryImage(forCacheKey: cacheKey)
        let retainedImage = (loadedKey == cacheKey) ? loadedImage : nil
        let resolvedImage = syncMemImage ?? retainedImage
        let isImmediateHit = (syncMemImage != nil) || (retainedImage != nil && didFadeIn)

        ZStack {
            if resolvedImage == nil || (!isImmediateHit && !didFadeIn) {
                placeholder()
            }
            if let image = resolvedImage {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .opacity((isImmediateHit || didFadeIn || reduceMotion) ? 1.0 : 0.0)
            }
        }
        .task(id: cacheKey) {
            guard !cacheKey.isEmpty else {
                if loadedImage != nil { loadedImage = nil }
                if !loadedKey.isEmpty { loadedKey = "" }
                if didFadeIn { didFadeIn = false }
                return
            }
            if let mem = BiliImageCache.shared.memoryImage(forCacheKey: cacheKey) {
                if loadedKey != cacheKey || loadedImage !== mem {
                    loadedKey = cacheKey
                    loadedImage = mem
                }
                if !didFadeIn { didFadeIn = true }
                return
            }
            if loadedKey == cacheKey, loadedImage != nil {
                if !didFadeIn { didFadeIn = true }
                return
            }
            if loadedImage != nil { loadedImage = nil }
            if !loadedKey.isEmpty { loadedKey = "" }
            if didFadeIn { didFadeIn = false }
            let fetched = await BiliImageCache.shared.loadImage(forResolvedURL: resolvedURL, variant: variant)
            guard !Task.isCancelled else { return }
            loadedKey = cacheKey
            loadedImage = fetched
            if fetched != nil {
                if reduceMotion {
                    didFadeIn = true
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        didFadeIn = true
                    }
                }
            }
        }
    }
}

extension BiliCachedImage where Placeholder == BiliCoverPlaceholderView {
    init(urlString: String, contentMode: ContentMode = .fill, variant: BiliImageVariant = .card) {
        self.init(urlString: urlString, contentMode: contentMode, variant: variant) {
            BiliCoverPlaceholderView()
        }
    }
}

struct BiliSymbolPlaceholderView: View {
    let systemImage: String

    var body: some View {
        BiliCoverPlaceholderView(systemImage: systemImage)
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
/// Uses compressed square WebP (`@<px>w_<px>h_1c_70q.webp`) with progressive 120ms cross-fade.
struct BiliAvatarView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let urlString: String
    var size: CGFloat = 36

    @State private var loadedImage: NSImage?
    @State private var loadedKey: String = ""
    @State private var didFadeIn = false

    private var avatarVariant: BiliImageVariant {
        .avatar(px: Int(max(96, (size * 2).rounded())))
    }

    private var resolvedKey: String {
        avatarVariant.resolvedURLString(from: urlString)
    }

    var body: some View {
        let variant = avatarVariant
        let resolvedURL = variant.resolvedURLString(from: urlString)
        let cacheKey = variant.cacheKey(forResolvedURL: resolvedURL)
        let syncMemImage = BiliImageCache.shared.memoryImage(forCacheKey: cacheKey)
        let retainedImage = (loadedKey == cacheKey) ? loadedImage : nil
        let resolvedImage = syncMemImage ?? retainedImage
        let isImmediateHit = (syncMemImage != nil) || (retainedImage != nil && didFadeIn)

        ZStack {
            if resolvedImage == nil || (!isImmediateHit && !didFadeIn) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.secondary.opacity(0.65))
                }
            }
            if let image = resolvedImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .opacity((isImmediateHit || didFadeIn || reduceMotion) ? 1.0 : 0.0)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle()
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
        }
        .task(id: cacheKey) {
            guard !cacheKey.isEmpty else {
                if loadedImage != nil { loadedImage = nil }
                if !loadedKey.isEmpty { loadedKey = "" }
                if didFadeIn { didFadeIn = false }
                return
            }
            if let mem = BiliImageCache.shared.memoryImage(forCacheKey: cacheKey) {
                if loadedKey != cacheKey || loadedImage !== mem {
                    loadedKey = cacheKey
                    loadedImage = mem
                }
                if !didFadeIn { didFadeIn = true }
                return
            }
            if loadedKey == cacheKey, loadedImage != nil {
                if !didFadeIn { didFadeIn = true }
                return
            }
            if loadedImage != nil { loadedImage = nil }
            if !loadedKey.isEmpty { loadedKey = "" }
            if didFadeIn { didFadeIn = false }
            let fetched = await BiliImageCache.shared.loadImage(forResolvedURL: resolvedURL, variant: variant)
            guard !Task.isCancelled else { return }
            loadedKey = cacheKey
            loadedImage = fetched
            if fetched != nil {
                if reduceMotion {
                    didFadeIn = true
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        didFadeIn = true
                    }
                }
            }
        }
    }
}
