import Foundation

enum CacheCategory: String, CaseIterable, Identifiable, Sendable {
    case imageAndNetwork = "图片与网络缓存"
    case avatarMemory = "头像内存缓存"
    case offlineDownloads = "离线视频缓存"
    case searchHistory = "搜索历史记录"
    case tempFiles = "临时文件与日志"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .imageAndNetwork:
            return "视频封面、预览雪碧图与 URLCache 磁盘缓存"
        case .avatarMemory:
            return "UP 主与当前账号的头像内存缓存"
        case .offlineDownloads:
            return "已下载到本地的离线视频文件"
        case .searchHistory:
            return "本地保存的搜索关键词历史"
        case .tempFiles:
            return "播放器临时分段与系统 Caches 残留文件"
        }
    }

    var systemImage: String {
        switch self {
        case .imageAndNetwork: return "photo.stack"
        case .avatarMemory: return "person.crop.circle"
        case .offlineDownloads: return "arrow.down.circle"
        case .searchHistory: return "clock.arrow.circlepath"
        case .tempFiles: return "trash"
        }
    }
}

struct CacheCategoryStats: Identifiable, Sendable {
    let category: CacheCategory
    let bytes: Int64
    let itemCount: Int

    var id: CacheCategory { category }

    var formattedSize: String {
        if category == .searchHistory {
            return "\(itemCount) 条记录"
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

@MainActor
enum BiliCacheManager {
    private static let searchHistoryKey = "biliMac.searchHistory"

    static func computeAllStats() async -> [CacheCategoryStats] {
        let avatarCount = BiliAvatarImageCache.shared.estimatedCount
        let urlCacheBytes = Int64(URLCache.shared.currentDiskUsage + URLCache.shared.currentMemoryUsage)
        let searchCount = UserDefaults.standard.stringArray(forKey: searchHistoryKey)?.count ?? 0

        let imageCacheDir = BiliImageCache.shared.diskCacheURL
        let imageCacheDirName = imageCacheDir.lastPathComponent
        let downloadsDir = offlineDownloadsDirectory()
        let tempDir = appTempDirectory()

        async let imageDiskSize = Task.detached(priority: .utility) {
            Self.directoryStats(at: imageCacheDir)
        }.value
        async let downloadsSize = Task.detached(priority: .utility) {
            Self.directoryStats(at: downloadsDir)
        }.value
        async let tempSize = Task.detached(priority: .utility) {
            Self.directoryStats(at: tempDir, excluding: [imageCacheDirName])
        }.value

        let img = await imageDiskSize
        let dl = await downloadsSize
        let tmp = await tempSize
        let combinedImageBytes = urlCacheBytes + img.bytes

        return [
            CacheCategoryStats(
                category: .imageAndNetwork,
                bytes: combinedImageBytes,
                itemCount: img.count + (urlCacheBytes > 0 ? 1 : 0)
            ),
            CacheCategoryStats(
                category: .avatarMemory,
                bytes: Int64(avatarCount) * 32 * 1024,
                itemCount: avatarCount
            ),
            CacheCategoryStats(
                category: .offlineDownloads,
                bytes: dl.bytes,
                itemCount: dl.count
            ),
            CacheCategoryStats(
                category: .searchHistory,
                bytes: Int64(searchCount) * 64,
                itemCount: searchCount
            ),
            CacheCategoryStats(
                category: .tempFiles,
                bytes: tmp.bytes,
                itemCount: tmp.count
            ),
        ]
    }

    static func clear(category: CacheCategory) async {
        switch category {
        case .imageAndNetwork:
            URLCache.shared.removeAllCachedResponses()
            await BiliImageCache.shared.clearAll()
        case .avatarMemory:
            BiliAvatarImageCache.shared.clearAll()
        case .offlineDownloads:
            DownloadManager.shared.resetAllTasksForCacheClear()
            let dir = offlineDownloadsDirectory()
            await Task.detached(priority: .utility) {
                Self.clearDirectoryContents(at: dir)
            }.value
        case .searchHistory:
            UserDefaults.standard.removeObject(forKey: searchHistoryKey)
        case .tempFiles:
            let dir = appTempDirectory()
            let excluded = Set([BiliImageCache.shared.diskCacheURL.lastPathComponent])
            await Task.detached(priority: .utility) {
                Self.clearDirectoryContents(at: dir, excluding: excluded)
            }.value
        }
    }

    static func clearAll(includeOfflineDownloads: Bool = false) async {
        await clear(category: .imageAndNetwork)
        await clear(category: .avatarMemory)
        await clear(category: .searchHistory)
        await clear(category: .tempFiles)
        if includeOfflineDownloads {
            await clear(category: .offlineDownloads)
        }
    }

    /// 启动后在后台静默维护缓存：按 LRU+TTL 裁剪图片磁盘缓存，并清理超过 3 天的临时残留文件。
    static func performStartupMaintenance(maxCacheSizeMB: Int) {
        BiliImageCache.shared.updateDiskLimit(megabytes: maxCacheSizeMB)
        BiliImageCache.shared.pruneDiskCacheInBackground(maxAgeDays: 3)

        let tempDir = appTempDirectory()
        let imageDirName = BiliImageCache.shared.diskCacheURL.lastPathComponent
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard fm.fileExists(atPath: tempDir.path),
                  let items = try? fm.contentsOfDirectory(
                    at: tempDir,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                    options: [.skipsHiddenFiles]
                  ) else { return }
            let cutoff = Date().addingTimeInterval(-3 * 86400)
            for item in items where item.lastPathComponent != imageDirName {
                if let values = try? item.resourceValues(forKeys: [.contentModificationDateKey]),
                   let modDate = values.contentModificationDate,
                   modDate < cutoff {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }

    private static func offlineDownloadsDirectory() -> URL {
        DownloadManager.shared.baseDirectory
    }

    private static func appTempDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("com.bilimac.app", isDirectory: true)
    }

    nonisolated private static func directoryStats(at url: URL, excluding: Set<String> = []) -> (bytes: Int64, count: Int) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return (0, 0) }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return (0, 0)
        }
        var totalBytes: Int64 = 0
        var fileCount = 0
        for case let fileURL as URL in enumerator {
            if excluding.contains(fileURL.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else {
                continue
            }
            totalBytes += Int64(values.fileSize ?? 0)
            fileCount += 1
        }
        return (totalBytes, fileCount)
    }

    nonisolated private static func clearDirectoryContents(at url: URL, excluding: Set<String> = []) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let contents = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else {
            return
        }
        for item in contents where !excluding.contains(item.lastPathComponent) {
            try? fm.removeItem(at: item)
        }
    }
}
