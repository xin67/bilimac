import AppKit
import AVFoundation
import AVKit
import Darwin
import Foundation
import Observation
import SwiftUI
import BiliAPI
import BiliDesign
import BiliMedia

// MARK: - 离线缓存管理器（双轨音视频下载 + 有界并发队列 + 失败重试 + AVAssetExportSession 合成 MP4）

enum OfflineDownloadStatus: String, Codable, Sendable {
    case queued
    case downloading
    case muxing
    case completed
    case failed
}

struct OfflineDownloadTask: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let bvid: String
    let cid: Int64
    let title: String
    let ownerName: String
    let coverURL: String
    var qualityLabel: String
    var localFilePath: String
    var localDanmakuPath: String? = nil
    var localSubtitlePath: String? = nil
    var danmakuCount: Int? = nil
    var subtitleLanguage: String? = nil
    var aid: Int64? = nil
    var durationSeconds: Int? = nil
    var preferredQN: Int? = nil
    var tryLook: Bool? = nil
    var saveDanmaku: Bool? = nil
    var saveSubtitle: Bool? = nil
    var fileSizeBytes: Int64
    var progress: Double
    var status: OfflineDownloadStatus
    var errorMessage: String?
    let createdAt: Date
}

@MainActor
@Observable
final class DownloadManager {
    static let shared = DownloadManager()

    let maxConcurrentDownloads = 2
    var tasks: [OfflineDownloadTask] = []
    let toastCenter = BiliToastCenter()

    private struct PendingDownloadJob {
        let taskID: String
        let bvid: String
        let aid: Int64
        let cid: Int64
        let durationSeconds: Int
        let preferredQN: Int
        let tryLook: Bool
        let videoStreamURL: URL?
        let audioStreamURL: URL?
        let destURL: URL
        let saveDanmaku: Bool
        let saveSubtitle: Bool
        let client: BiliClient?
    }

    static var defaultDownloadsDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("BiliMac/Downloads", isDirectory: true)
    }

    private(set) var baseDirectory: URL
    private var manifestURL: URL
    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var activeTaskTokens: [String: UUID] = [:]
    private var pendingQueue: [PendingDownloadJob] = []
    private var registeredClient: BiliClient?

    private init() {
        let initialDir = Self.resolveDirectory(from: UserDefaults.standard.string(forKey: "bilimac.pref.customDownloadDir") ?? "")
        self.baseDirectory = initialDir
        self.manifestURL = initialDir.appendingPathComponent("manifest.json")
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        loadManifest()
    }

    private static func resolveDirectory(from customPath: String) -> URL {
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return defaultDownloadsDirectory }
        let expanded = NSString(string: trimmed).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            if FileManager.default.isWritableFile(atPath: url.path) {
                return url
            }
        } catch {
            // Fall back to default directory if custom path is unavailable
        }
        return defaultDownloadsDirectory
    }

    func updateBaseDirectory(customPath: String) {
        let resolved = Self.resolveDirectory(from: customPath)
        guard resolved.standardizedFileURL != baseDirectory.standardizedFileURL else { return }
        baseDirectory = resolved
        manifestURL = resolved.appendingPathComponent("manifest.json")
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        tasks = []
        loadManifest()
    }

    func registerClient(_ client: BiliClient) {
        registeredClient = client
    }

    func enqueueDownload(
        bvid: String,
        cid: Int64,
        aid: Int64 = 0,
        durationSeconds: Int = 0,
        title: String,
        ownerName: String,
        coverURL: String,
        qualityLabel: String,
        videoStreamURL: URL,
        audioStreamURL: URL? = nil,
        preferredQN: Int = 80,
        tryLook: Bool = true,
        saveDanmaku: Bool = false,
        saveSubtitle: Bool = false,
        client: BiliClient? = nil
    ) {
        if let client {
            registeredClient = client
        }
        let taskID = "\(bvid)_\(cid)"
        if activeTasks[taskID] != nil || pendingQueue.contains(where: { $0.taskID == taskID }) {
            toastCenter.show("该视频已在缓存队列中", systemImage: "arrow.down.circle")
            return
        }

        let safeName = "\(bvid)_\(cid).mp4"
        let destURL = baseDirectory.appendingPathComponent(safeName)

        let record = OfflineDownloadTask(
            id: taskID,
            bvid: bvid,
            cid: cid,
            title: title,
            ownerName: ownerName,
            coverURL: coverURL,
            qualityLabel: qualityLabel,
            localFilePath: destURL.path,
            aid: aid > 0 ? aid : nil,
            durationSeconds: durationSeconds > 0 ? durationSeconds : nil,
            preferredQN: preferredQN,
            tryLook: tryLook,
            saveDanmaku: saveDanmaku,
            saveSubtitle: saveSubtitle,
            fileSizeBytes: 0,
            progress: 0,
            status: .queued,
            errorMessage: nil,
            createdAt: Date()
        )
        tasks.removeAll { $0.id == taskID }
        tasks.insert(record, at: 0)
        saveManifest()

        let job = PendingDownloadJob(
            taskID: taskID,
            bvid: bvid,
            aid: aid,
            cid: cid,
            durationSeconds: durationSeconds,
            preferredQN: preferredQN,
            tryLook: tryLook,
            videoStreamURL: videoStreamURL,
            audioStreamURL: audioStreamURL,
            destURL: destURL,
            saveDanmaku: saveDanmaku,
            saveSubtitle: saveSubtitle,
            client: client ?? registeredClient
        )
        pendingQueue.append(job)
        toastCenter.show("已加入缓存队列：\(title)", systemImage: "arrow.down.circle.fill")
        pumpQueue()
    }

    /// 批量解析并缓存多 P 分集（受 `maxConcurrentDownloads` 有界并发限流，在启动槽位时实时解析最新流地址）。
    func enqueueBatchDownload(
        bvid: String,
        aid: Int64,
        videoTitle: String,
        ownerName: String,
        coverURL: String,
        pages: [VideoPage],
        preferredQN: Int,
        tryLook: Bool,
        saveDanmaku: Bool,
        saveSubtitle: Bool,
        client: BiliClient
    ) {
        guard !pages.isEmpty else { return }
        registeredClient = client

        var addedCount = 0
        for page in pages {
            let taskID = "\(bvid)_\(page.cid)"
            if activeTasks[taskID] != nil || pendingQueue.contains(where: { $0.taskID == taskID }) {
                continue
            }

            let safeName = "\(bvid)_\(page.cid).mp4"
            let destURL = baseDirectory.appendingPathComponent(safeName)
            let itemTitle = pages.count > 1 ? "\(videoTitle) - P\(page.page) \(page.part)" : videoTitle
            let initialLabel = "P\(page.page)"

            let record = OfflineDownloadTask(
                id: taskID,
                bvid: bvid,
                cid: page.cid,
                title: itemTitle,
                ownerName: ownerName,
                coverURL: coverURL,
                qualityLabel: initialLabel,
                localFilePath: destURL.path,
                aid: aid > 0 ? aid : nil,
                durationSeconds: page.duration > 0 ? page.duration : nil,
                preferredQN: preferredQN,
                tryLook: tryLook,
                saveDanmaku: saveDanmaku,
                saveSubtitle: saveSubtitle,
                fileSizeBytes: 0,
                progress: 0,
                status: .queued,
                errorMessage: nil,
                createdAt: Date()
            )
            tasks.removeAll { $0.id == taskID }
            tasks.insert(record, at: 0)

            let job = PendingDownloadJob(
                taskID: taskID,
                bvid: bvid,
                aid: aid,
                cid: page.cid,
                durationSeconds: page.duration,
                preferredQN: preferredQN,
                tryLook: tryLook,
                videoStreamURL: nil,
                audioStreamURL: nil,
                destURL: destURL,
                saveDanmaku: saveDanmaku,
                saveSubtitle: saveSubtitle,
                client: client
            )
            pendingQueue.append(job)
            addedCount += 1
        }

        guard addedCount > 0 else {
            toastCenter.show("所选分 P 均已在缓存队列中", systemImage: "arrow.down.circle")
            return
        }

        saveManifest()
        toastCenter.show(
            "已加入 \(addedCount) 个分 P 到缓存队列（并发上限 \(maxConcurrentDownloads)）",
            systemImage: "arrow.down.circle.fill"
        )
        pumpQueue()
    }

    func retryTask(_ task: OfflineDownloadTask, client: BiliClient? = nil) {
        if let client {
            registeredClient = client
        }
        guard let effectiveClient = client ?? registeredClient else {
            toastCenter.show("客户端尚未就绪，请先返回主页后再重试", systemImage: "exclamationmark.triangle")
            return
        }
        guard activeTasks[task.id] == nil,
              !pendingQueue.contains(where: { $0.taskID == task.id }) else {
            return
        }

        if let idx = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[idx].status = .queued
            tasks[idx].progress = 0
            tasks[idx].errorMessage = nil
            saveManifest()
        }

        let job = PendingDownloadJob(
            taskID: task.id,
            bvid: task.bvid,
            aid: task.aid ?? 0,
            cid: task.cid,
            durationSeconds: task.durationSeconds ?? 0,
            preferredQN: task.preferredQN ?? 80,
            tryLook: task.tryLook ?? true,
            videoStreamURL: nil,
            audioStreamURL: nil,
            destURL: URL(fileURLWithPath: task.localFilePath),
            saveDanmaku: task.saveDanmaku ?? true,
            saveSubtitle: task.saveSubtitle ?? true,
            client: effectiveClient
        )
        pendingQueue.append(job)
        toastCenter.show("已重新加入缓存队列：\(task.title)", systemImage: "arrow.clockwise")
        pumpQueue()
    }

    func retryAllFailed(client: BiliClient? = nil) {
        if let client {
            registeredClient = client
        }
        guard let effectiveClient = client ?? registeredClient else {
            toastCenter.show("客户端尚未就绪，请先返回主页后再重试", systemImage: "exclamationmark.triangle")
            return
        }
        let failedTasks = tasks.filter { $0.status == .failed }
        guard !failedTasks.isEmpty else { return }

        var retried = 0
        for task in failedTasks {
            guard activeTasks[task.id] == nil,
                  !pendingQueue.contains(where: { $0.taskID == task.id }) else {
                continue
            }
            if let idx = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[idx].status = .queued
                tasks[idx].progress = 0
                tasks[idx].errorMessage = nil
            }
            let job = PendingDownloadJob(
                taskID: task.id,
                bvid: task.bvid,
                aid: task.aid ?? 0,
                cid: task.cid,
                durationSeconds: task.durationSeconds ?? 0,
                preferredQN: task.preferredQN ?? 80,
                tryLook: task.tryLook ?? true,
                videoStreamURL: nil,
                audioStreamURL: nil,
                destURL: URL(fileURLWithPath: task.localFilePath),
                saveDanmaku: task.saveDanmaku ?? true,
                saveSubtitle: task.saveSubtitle ?? true,
                client: effectiveClient
            )
            pendingQueue.append(job)
            retried += 1
        }
        if retried > 0 {
            saveManifest()
            toastCenter.show("已将 \(retried) 个失败任务重新加入队列", systemImage: "arrow.clockwise")
            pumpQueue()
        }
    }

    func clearCompleted() {
        let completed = tasks.filter { $0.status == .completed }
        guard !completed.isEmpty else { return }
        for task in completed {
            try? FileManager.default.removeItem(atPath: task.localFilePath)
            if let dmPath = task.localDanmakuPath {
                try? FileManager.default.removeItem(atPath: dmPath)
            }
            if let subPath = task.localSubtitlePath {
                try? FileManager.default.removeItem(atPath: subPath)
            }
        }
        tasks.removeAll { $0.status == .completed }
        saveManifest()
        toastCenter.show("已清理 \(completed.count) 条已完成缓存", systemImage: "trash")
    }

    func resetAllTasksForCacheClear() {
        pendingQueue.removeAll()
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        activeTaskTokens.removeAll()
        tasks.removeAll()
    }

    func cancelDownload(id: String) {
        pendingQueue.removeAll { $0.taskID == id }
        activeTasks[id]?.cancel()
        activeTasks[id] = nil
        activeTaskTokens[id] = nil
        if let idx = tasks.firstIndex(where: { $0.id == id }) {
            tasks[idx].status = .failed
            tasks[idx].errorMessage = "已取消下载"
            saveManifest()
        }
        pumpQueue()
    }

    func deleteTask(_ task: OfflineDownloadTask) {
        pendingQueue.removeAll { $0.taskID == task.id }
        activeTasks[task.id]?.cancel()
        activeTasks[task.id] = nil
        activeTaskTokens[task.id] = nil
        try? FileManager.default.removeItem(atPath: task.localFilePath)
        if let dmPath = task.localDanmakuPath {
            try? FileManager.default.removeItem(atPath: dmPath)
        }
        if let subPath = task.localSubtitlePath {
            try? FileManager.default.removeItem(atPath: subPath)
        }
        tasks.removeAll { $0.id == task.id }
        saveManifest()
        toastCenter.show("已删除缓存文件", systemImage: "trash")
        pumpQueue()
    }

    func revealInFinder(_ task: OfflineDownloadTask) {
        let url = URL(fileURLWithPath: task.localFilePath)
        if FileManager.default.fileExists(atPath: task.localFilePath) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(baseDirectory)
        }
    }

    private func pumpQueue() {
        while activeTasks.count < maxConcurrentDownloads, !pendingQueue.isEmpty {
            let job = pendingQueue.removeFirst()
            if let idx = tasks.firstIndex(where: { $0.id == job.taskID }) {
                tasks[idx].status = .downloading
                tasks[idx].progress = 0
                tasks[idx].errorMessage = nil
            }
            saveManifest()

            let runToken = UUID()
            activeTaskTokens[job.taskID] = runToken
            activeTasks[job.taskID] = Task { [weak self] in
                guard let self else { return }
                defer {
                    if self.activeTaskTokens[job.taskID] == runToken {
                        self.activeTaskTokens[job.taskID] = nil
                        self.activeTasks[job.taskID] = nil
                    }
                    self.pumpQueue()
                }
                await self.executeDownloadJob(job)
            }
        }
    }

    private func executeDownloadJob(_ job: PendingDownloadJob) async {
        var resolvedVideoURL = job.videoStreamURL
        var resolvedAudioURL = job.audioStreamURL
        let activeClient = job.client ?? registeredClient

        if resolvedVideoURL == nil {
            guard let activeClient else {
                if let idx = tasks.firstIndex(where: { $0.id == job.taskID }) {
                    tasks[idx].status = .failed
                    tasks[idx].errorMessage = "缺少网络客户端，无法重新解析播放流"
                    saveManifest()
                }
                return
            }

            do {
                let videoService = VideoService(client: activeClient)
                let streamInfo = try await videoService.fetchPlayURL(
                    bvid: job.bvid,
                    cid: job.cid,
                    qn: job.preferredQN,
                    tryLook: job.tryLook
                )
                try Task.checkCancellation()
                guard let dash = streamInfo.dash, !dash.video.isEmpty else {
                    throw BiliAPIError.decodingFailed("未返回可用的 DASH 视频流")
                }
                let chosenVideo = dash.video.first(where: { $0.id == job.preferredQN })
                    ?? dash.video.filter({ $0.id <= job.preferredQN }).max(by: { $0.id < $1.id })
                    ?? dash.video[0]
                let chosenAudio = dash.audio.max(by: { $0.bandwidth < $1.bandwidth })
                guard let vURL = URL(string: chosenVideo.baseURL) else {
                    throw BiliAPIError.invalidURL
                }
                resolvedVideoURL = vURL
                resolvedAudioURL = chosenAudio.flatMap { URL(string: $0.baseURL) }

                if let idx = tasks.firstIndex(where: { $0.id == job.taskID }) {
                    let currentLabel = tasks[idx].qualityLabel
                    if currentLabel.isEmpty {
                        tasks[idx].qualityLabel = "\(chosenVideo.height)P"
                    } else if !currentLabel.contains("P") || currentLabel.hasPrefix("P") && !currentLabel.contains("·") {
                        tasks[idx].qualityLabel = "\(currentLabel) · \(chosenVideo.height)P"
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                if let idx = tasks.firstIndex(where: { $0.id == job.taskID }) {
                    tasks[idx].status = .failed
                    tasks[idx].errorMessage = "解析播放流失败：\(error.localizedDescription)"
                    saveManifest()
                }
                return
            }
        }

        guard let videoURL = resolvedVideoURL else { return }
        await performDownloadAndMux(
            taskID: job.taskID,
            bvid: job.bvid,
            aid: job.aid,
            cid: job.cid,
            durationSeconds: job.durationSeconds,
            videoURL: videoURL,
            audioURL: resolvedAudioURL,
            destURL: job.destURL,
            saveDanmaku: job.saveDanmaku,
            saveSubtitle: job.saveSubtitle,
            client: activeClient
        )
    }

    private func performDownloadAndMux(
        taskID: String,
        bvid: String,
        aid: Int64,
        cid: Int64,
        durationSeconds: Int,
        videoURL: URL,
        audioURL: URL?,
        destURL: URL,
        saveDanmaku: Bool,
        saveSubtitle: Bool,
        client: BiliClient?
    ) async {
        let tempVideoURL = baseDirectory.appendingPathComponent("\(taskID)_video.tmp.mp4")
        let tempAudioURL = baseDirectory.appendingPathComponent("\(taskID)_audio.tmp.m4a")
        let tempMuxURL = baseDirectory.appendingPathComponent("\(taskID)_mux.tmp.mp4")
        defer {
            try? FileManager.default.removeItem(at: tempVideoURL)
            try? FileManager.default.removeItem(at: tempAudioURL)
            try? FileManager.default.removeItem(at: tempMuxURL)
        }

        do {
            // 1. 下载视频轨（0% -> 72%）
            let videoBytes = try await Self.streamDownloadToDisk(
                bvid: bvid,
                streamURL: videoURL,
                destURL: tempVideoURL
            ) { [weak self] written, expected in
                let ratio = Double(written) / Double(max(expected, written))
                await self?.updateProgress(
                    taskID: taskID,
                    bytes: written,
                    progress: min(0.72, ratio * 0.72)
                )
            }

            // 2. 下载音频轨（72% -> 88%）
            var hasAudio = false
            var audioBytes: Int64 = 0
            if let audioURL {
                audioBytes = try await Self.streamDownloadToDisk(
                    bvid: bvid,
                    streamURL: audioURL,
                    destURL: tempAudioURL
                ) { [weak self] written, expected in
                    let ratio = Double(written) / Double(max(expected, written))
                    await self?.updateProgress(
                        taskID: taskID,
                        bytes: videoBytes + written,
                        progress: min(0.88, 0.72 + ratio * 0.16)
                    )
                }
                hasAudio = audioBytes > 0
            }

            // 3. 无损封装为完整 MP4（88% -> 96%）
            if let idx = tasks.firstIndex(where: { $0.id == taskID }) {
                tasks[idx].status = .muxing
                tasks[idx].progress = 0.90
            }

            try? FileManager.default.removeItem(at: tempMuxURL)
            if hasAudio {
                do {
                    try await Self.muxAudioAndVideo(
                        videoURL: tempVideoURL,
                        audioURL: tempAudioURL,
                        outputURL: tempMuxURL
                    )
                } catch {
                    try Task.checkCancellation()
                    try? FileManager.default.removeItem(at: tempMuxURL)
                    // 若系统 AVAssetExportSession 不支持当前编码（如 AV1/FLAC），尝试本机 ffmpeg 无损混流
                    let muxed = await Self.muxWithLocalFFmpeg(
                        videoURL: tempVideoURL,
                        audioURL: tempAudioURL,
                        outputURL: tempMuxURL
                    )
                    try Task.checkCancellation()
                    if !muxed {
                        throw error
                    }
                }
                try Task.checkCancellation()
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.moveItem(at: tempMuxURL, to: destURL)
            } else {
                try Task.checkCancellation()
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.moveItem(at: tempVideoURL, to: destURL)
            }

            // 4. 可选：本地化保存弹幕 XML 与 WebVTT 字幕（96% -> 100%）
            var savedDanmakuPath: String?
            var savedDanmakuCount: Int?
            var savedSubtitlePath: String?
            var savedSubtitleLang: String?

            if let client, cid > 0 {
                if saveDanmaku {
                    let dmService = DanmakuService(client: client)
                    let segCount = max(1, Int64(ceil(Double(max(durationSeconds, 360)) / DanmakuService.segmentDurationSeconds)))
                    var allItems: [DanmakuItem] = []
                    for seg in 1...min(segCount, 20) {
                        if let page = try? await dmService.fetchSegment(cid: cid, aid: aid, segmentIndex: seg) {
                            if page.isClosed { break }
                            allItems.append(contentsOf: page.items)
                        }
                    }
                    if !allItems.isEmpty {
                        let xml = OfflineMediaAssetFormatter.formatDanmakuXML(allItems, cid: cid)
                        let dmURL = baseDirectory.appendingPathComponent("\(taskID).xml")
                        if (try? Data(xml.utf8).write(to: dmURL, options: .atomic)) != nil {
                            savedDanmakuPath = dmURL.path
                            savedDanmakuCount = allItems.count
                        }
                    }
                }

                if saveSubtitle {
                    let extrasService = PlayerExtrasService(client: client)
                    if let extras = try? await extrasService.fetchPlayerV2Extras(bvid: bvid, cid: cid),
                       let track = extras.subtitles.first,
                       let cues = try? await extrasService.fetchSubtitleCues(urlString: track.subtitleURL),
                       !cues.isEmpty {
                        let vtt = OfflineMediaAssetFormatter.formatWebVTT(cues)
                        let vttURL = baseDirectory.appendingPathComponent("\(taskID).vtt")
                        if (try? Data(vtt.utf8).write(to: vttURL, options: .atomic)) != nil {
                            savedSubtitlePath = vttURL.path
                            savedSubtitleLang = track.lanDoc.isEmpty ? track.lan : track.lanDoc
                        }
                    }
                }
            }

            let finalSize = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64)
                ?? (videoBytes + audioBytes)

            if let idx = tasks.firstIndex(where: { $0.id == taskID }) {
                tasks[idx].fileSizeBytes = finalSize
                tasks[idx].localDanmakuPath = savedDanmakuPath
                tasks[idx].danmakuCount = savedDanmakuCount
                tasks[idx].localSubtitlePath = savedSubtitlePath
                tasks[idx].subtitleLanguage = savedSubtitleLang
                tasks[idx].progress = 1.0
                tasks[idx].status = .completed
                tasks[idx].errorMessage = nil
                saveManifest()
            }
            toastCenter.show("缓存并封装完成（含音轨）", systemImage: "checkmark.circle.fill")
        } catch is CancellationError {
            return
        } catch {
            if let idx = tasks.firstIndex(where: { $0.id == taskID }) {
                tasks[idx].status = .failed
                tasks[idx].errorMessage = error.localizedDescription
                saveManifest()
            }
        }
    }

    private nonisolated static func muxAudioAndVideo(
        videoURL: URL,
        audioURL: URL,
        outputURL: URL
    ) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)

        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let videoDuration = try await videoAsset.load(.duration)
        guard let srcVideo = videoTracks.first,
              let dstVideo = composition.addMutableTrack(
                  withMediaType: .video,
                  preferredTrackID: kCMPersistentTrackID_Invalid
              ) else {
            throw BiliAPIError.decodingFailed("无法读取视频轨道进行封装")
        }
        try dstVideo.insertTimeRange(
            CMTimeRange(start: .zero, duration: videoDuration),
            of: srcVideo,
            at: .zero
        )

        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        let audioDuration = try await audioAsset.load(.duration)
        if let srcAudio = audioTracks.first,
           let dstAudio = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            let effectiveAudioDuration = min(audioDuration, videoDuration)
            try dstAudio.insertTimeRange(
                CMTimeRange(start: .zero, duration: effectiveAudioDuration),
                of: srcAudio,
                at: .zero
            )
        }

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw BiliAPIError.decodingFailed("无法创建 MP4 封装导出器")
        }
        exporter.shouldOptimizeForNetworkUse = true
        try await exporter.export(to: outputURL, as: .mp4)
    }

    private nonisolated static func muxWithLocalFFmpeg(
        videoURL: URL,
        audioURL: URL,
        outputURL: URL
    ) async -> Bool {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
        guard let ffmpegPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return false
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = [
            "-y",
            "-i", videoURL.path,
            "-i", audioURL.path,
            "-c", "copy",
            "-movflags", "+faststart",
            outputURL.path,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                final class OneShotFlag: @unchecked Sendable {
                    private let lock = NSLock()
                    private var fired = false
                    func claim() -> Bool {
                        lock.lock()
                        defer { lock.unlock() }
                        guard !fired else { return false }
                        fired = true
                        return true
                    }
                }
                let gate = OneShotFlag()
                let finish: @Sendable (Bool) -> Void = { ok in
                    if gate.claim() {
                        continuation.resume(returning: ok)
                    }
                }
                process.terminationHandler = { proc in
                    let ok = proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: outputURL.path)
                    finish(ok)
                }
                do {
                    try process.run()
                    if Task.isCancelled {
                        process.terminate()
                    }
                } catch {
                    finish(false)
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private final class EphemeralStreamDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let destURL: URL
        private let onProgress: @Sendable (Int64, Int64) async -> Void
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Int64, Error>?
        private var finished = false
        private var totalBytes: Int64 = 0
        private var lastReportBytes: Int64 = 0
        private var session: URLSession?
        private var downloadTask: URLSessionDownloadTask?

        init(destURL: URL, onProgress: @escaping @Sendable (Int64, Int64) async -> Void) {
            self.destURL = destURL
            self.onProgress = onProgress
        }

        func run(request: URLRequest) async throws -> Int64 {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { cont in
                    lock.lock()
                    if finished {
                        lock.unlock()
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    continuation = cont
                    let config = URLSessionConfiguration.ephemeral
                    config.httpCookieStorage = nil
                    config.httpShouldSetCookies = false
                    config.urlCache = nil
                    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
                    let task = session.downloadTask(with: request)
                    self.session = session
                    self.downloadTask = task
                    lock.unlock()
                    task.resume()
                }
            } onCancel: {
                cancel()
            }
        }

        func cancel() {
            lock.lock()
            let task = downloadTask
            let sess = session
            let cont = finished ? nil : continuation
            finished = true
            continuation = nil
            downloadTask = nil
            session = nil
            lock.unlock()
            task?.cancel()
            sess?.invalidateAndCancel()
            cont?.resume(throwing: CancellationError())
        }

        private func complete(with result: Result<Int64, Error>) {
            lock.lock()
            let cont = finished ? nil : continuation
            let sess = session
            finished = true
            continuation = nil
            downloadTask = nil
            session = nil
            lock.unlock()
            sess?.finishTasksAndInvalidate()
            cont?.resume(with: result)
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            lock.lock()
            totalBytes = totalBytesWritten
            let shouldReport = totalBytesWritten - lastReportBytes >= 256 * 1024
            if shouldReport {
                lastReportBytes = totalBytesWritten
            }
            lock.unlock()
            if shouldReport {
                let expected = max(totalBytesExpectedToWrite, 1)
                let callback = onProgress
                Task { await callback(totalBytesWritten, expected) }
            }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                complete(with: .failure(BiliAPIError.httpStatus(http.statusCode)))
                return
            }
            do {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.moveItem(at: location, to: destURL)
                let attrs = try? FileManager.default.attributesOfItem(atPath: destURL.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? totalBytes
                complete(with: .success(size))
            } catch {
                complete(with: .failure(error))
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                complete(with: .failure(error))
            }
        }
    }

    private nonisolated static func streamDownloadToDisk(
        bvid: String,
        streamURL: URL,
        destURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) async -> Void
    ) async throws -> Int64 {
        var request = URLRequest(url: streamURL)
        request.setValue("\(BiliHost.web)/video/\(bvid)/", forHTTPHeaderField: "Referer")
        request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")

        let downloader = EphemeralStreamDownloader(destURL: destURL, onProgress: onProgress)
        return try await downloader.run(request: request)
    }

    private func updateProgress(taskID: String, bytes: Int64, progress: Double) {
        if let idx = tasks.firstIndex(where: { $0.id == taskID }) {
            tasks[idx].fileSizeBytes = bytes
            tasks[idx].progress = min(0.99, max(0, progress))
        }
    }

    private func loadManifest() {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return }
        guard let data = try? Data(contentsOf: manifestURL), !data.isEmpty else { return }
        guard let decoded = try? JSONDecoder().decode([OfflineDownloadTask].self, from: data) else {
            let ts = Int(Date().timeIntervalSince1970)
            let backupURL = baseDirectory.appendingPathComponent("manifest.json.corrupted.\(ts)")
            try? FileManager.default.moveItem(at: manifestURL, to: backupURL)
            return
        }
        tasks = decoded.map { item in
            var copy = item
            if copy.status == .downloading || copy.status == .muxing || copy.status == .queued {
                copy.status = .failed
                copy.errorMessage = "上次下载未完成，点击重试可继续"
            }
            return copy
        }
    }

    private func saveManifest() {
        if let data = try? JSONEncoder().encode(tasks) {
            try? data.write(to: manifestURL, options: [.atomic])
        }
    }
}

struct DownloadsScreen: View {
    var client: BiliClient? = nil
    @Bindable var manager: DownloadManager = .shared
    @State private var playingTask: OfflineDownloadTask?

    private var activeCount: Int {
        manager.tasks.filter { $0.status == .downloading || $0.status == .muxing }.count
    }

    private var queuedCount: Int {
        manager.tasks.filter { $0.status == .queued }.count
    }

    private var completedCount: Int {
        manager.tasks.filter { $0.status == .completed }.count
    }

    private var failedCount: Int {
        manager.tasks.filter { $0.status == .failed }.count
    }

    var body: some View {
        Group {
            if manager.tasks.isEmpty {
                ContentUnavailableView(
                    "暂无离线缓存",
                    systemImage: "arrow.down.circle",
                    description: Text("在任意视频详情页点击「缓存」按钮即可将完整音视频合成 MP4 保存到本地。")
                )
            } else {
                List {
                    Section {
                        summaryBar
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(manager.tasks) { task in
                        downloadTaskRow(task)
                            .padding(.vertical, 4)
                    }
                }
                .biliScrollEdgeEffect(.soft, for: .top)
            }
        }
        .onAppear {
            if let client {
                manager.registerClient(client)
            }
        }
        .biliToastHost(center: manager.toastCenter)
        .sheet(item: $playingTask) { task in
            LocalVideoPlayerSheet(task: task) {
                playingTask = nil
            }
        }
    }

    private var summaryBar: some View {
        HStack(spacing: BiliSpacing.md) {
            HStack(spacing: BiliSpacing.sm) {
                Label("进行中 \(activeCount)/\(manager.maxConcurrentDownloads)", systemImage: "arrow.down.circle")
                    .foregroundStyle(activeCount > 0 ? Color.biliThemeAccent : Color.secondary)
                if queuedCount > 0 {
                    Label("排队中 \(queuedCount)", systemImage: "clock")
                        .foregroundStyle(.orange)
                }
                Label("已完成 \(completedCount)", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
                if failedCount > 0 {
                    Label("失败 \(failedCount)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            .biliFont(.metric)

            Spacer()

            HStack(spacing: BiliSpacing.sm) {
                if failedCount > 0 {
                    Button {
                        manager.retryAllFailed(client: client)
                    } label: {
                        Label("重试全部失败 (\(failedCount))", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if completedCount > 0 {
                    Button(role: .destructive) {
                        manager.clearCompleted()
                    } label: {
                        Label("清理已完成", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, BiliSpacing.md)
        .padding(.vertical, 10)
    }

    private func downloadTaskRow(_ task: OfflineDownloadTask) -> some View {
        HStack(spacing: BiliSpacing.md) {
            BiliCachedImage(urlString: task.coverURL)
                .frame(width: 96, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .biliFont(.rowTitle)
                    .lineLimit(1)
                HStack(spacing: BiliSpacing.sm) {
                    Text(task.bvid)
                        .biliFont(.technicalCode)
                    if !task.qualityLabel.isEmpty {
                        Text(task.qualityLabel)
                    }
                    Text(ByteCountFormatter.string(fromByteCount: task.fileSizeBytes, countStyle: .file))
                    if let dmCount = task.danmakuCount, dmCount > 0 {
                        Text("弹幕 \(dmCount) 条")
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.biliThemeAccent.opacity(0.12), in: Capsule())
                    }
                    if let subLang = task.subtitleLanguage, !subLang.isEmpty {
                        Text("字幕 · \(subLang)")
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    }
                }
                .biliFont(.metric)
                .foregroundStyle(.secondary)

                if task.status == .queued {
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .foregroundStyle(.orange)
                        Text("排队等待下载槽位…")
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                    }
                } else if task.status == .downloading {
                    ProgressView(value: task.progress)
                        .progressViewStyle(.linear)
                } else if task.status == .muxing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在无损封装音视频为 MP4…")
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                    }
                } else if task.status == .failed, let err = task.errorMessage {
                    Text(err)
                        .biliFont(.meta)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }

            Spacer()

            HStack(spacing: BiliSpacing.sm) {
                if task.status == .completed {
                    Button {
                        playingTask = task
                    } label: {
                        Label("播放", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        manager.revealInFinder(task)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .help("在访达中显示")
                    .accessibilityLabel("在访达中显示")
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else if task.status == .queued || task.status == .downloading || task.status == .muxing {
                    Button("取消") {
                        manager.cancelDownload(id: task.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else if task.status == .failed {
                    Button {
                        manager.retryTask(task, client: client)
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Button(role: .destructive) {
                    manager.deleteTask(task)
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("删除缓存")
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }
}

private struct LocalVideoPlayerSheet: View {
    let task: OfflineDownloadTask
    let onClose: () -> Void
    @State private var player: AVPlayer?
    @State private var danmakuController = DanmakuOverlayController()
    @State private var hasLocalDanmaku = false
    @State private var showDanmaku = true
    @State private var isPlayerPlaying = false
    @State private var localSubtitleCues: [SubtitleCue] = []
    @State private var activeSubtitleText: String = ""
    @State private var showSubtitles = true
    @State private var syncTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: BiliSpacing.sm) {
                BiliSheetHeader(
                    title: task.title,
                    onClose: {
                        syncTask?.cancel()
                        danmakuController.clear()
                        player?.pause()
                        onClose()
                    }
                )
                if hasLocalDanmaku {
                    Toggle("离线弹幕", isOn: $showDanmaku)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                if !localSubtitleCues.isEmpty {
                    Toggle("离线字幕", isOn: $showSubtitles)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            .padding(.trailing, (hasLocalDanmaku || !localSubtitleCues.isEmpty) ? BiliSpacing.md : 0)

            Divider()

            if let player {
                ZStack(alignment: .bottom) {
                    VideoPlayer(player: player)
                        .frame(minWidth: 760, minHeight: 430)

                    if hasLocalDanmaku {
                        DanmakuOverlayView(
                            controller: danmakuController,
                            config: DanmakuRenderConfig(isEnabled: showDanmaku),
                            isPlaying: isPlayerPlaying
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    if showSubtitles && !activeSubtitleText.isEmpty {
                        Text(activeSubtitleText)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(.bottom, 54)
                            .allowsHitTesting(false)
                    }
                }
            } else {
                ContentUnavailableView("无法打开本地缓存文件", systemImage: "exclamationmark.triangle")
                    .frame(minWidth: 760, minHeight: 430)
            }
        }
        .onAppear {
            if let dmPath = task.localDanmakuPath,
               let rawXML = try? String(contentsOfFile: dmPath, encoding: .utf8) {
                let parsedItems = OfflineMediaAssetFormatter.parseDanmakuXML(rawXML)
                let entries: [DanmakuEntry] = parsedItems.compactMap { item in
                    let style: DanmakuStyle
                    switch item.mode {
                    case .scroll, .reverse:
                        style = .scroll
                    case .top:
                        style = .top
                    case .bottom:
                        style = .bottom
                    case .other:
                        return nil
                    }
                    return DanmakuEntry(
                        id: item.id,
                        time: item.progressSeconds,
                        text: item.content,
                        style: style,
                        colorRGB: item.colorRGB,
                        fontSize: Double(item.fontSize)
                    )
                }
                if !entries.isEmpty {
                    danmakuController.loadEntries(entries)
                    hasLocalDanmaku = true
                }
            }

            if let subPath = task.localSubtitlePath,
               let raw = try? String(contentsOfFile: subPath, encoding: .utf8) {
                localSubtitleCues = OfflineMediaAssetFormatter.parseWebVTT(raw)
            }

            let url = URL(fileURLWithPath: task.localFilePath)
            if FileManager.default.fileExists(atPath: task.localFilePath) {
                let p = AVPlayer(url: url)
                player = p
                p.play()
                isPlayerPlaying = true

                if hasLocalDanmaku || !localSubtitleCues.isEmpty {
                    syncTask = Task { @MainActor in
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .milliseconds(150))
                            let sec = CMTimeGetSeconds(p.currentTime())
                            let rate = p.rate
                            let playing = rate > 0.01
                            isPlayerPlaying = playing
                            if sec.isFinite {
                                if hasLocalDanmaku {
                                    danmakuController.syncClock(
                                        currentTime: sec,
                                        isPlaying: playing,
                                        playbackRate: max(0.25, rate)
                                    )
                                }
                                if !localSubtitleCues.isEmpty {
                                    activeSubtitleText = localSubtitleCues.first(where: { $0.isActive(at: sec) })?.content ?? ""
                                }
                            }
                        }
                    }
                }
            }
        }
        .onDisappear {
            syncTask?.cancel()
            syncTask = nil
            danmakuController.clear()
            isPlayerPlaying = false
            player?.pause()
            player = nil
        }
    }
}

// MARK: - 多 P 批量离线缓存选择器

struct BatchDownloadSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let bvid: String
    let aid: Int64
    let videoTitle: String
    let ownerName: String
    let coverURL: String
    let pages: [VideoPage]
    let preferredQN: Int
    let tryLook: Bool
    let client: BiliClient

    @State private var selectedCIDs: Set<Int64>
    @State private var saveDanmaku = true
    @State private var saveSubtitle = true

    init(
        bvid: String,
        aid: Int64,
        videoTitle: String,
        ownerName: String,
        coverURL: String,
        pages: [VideoPage],
        preferredQN: Int,
        tryLook: Bool,
        client: BiliClient
    ) {
        self.bvid = bvid
        self.aid = aid
        self.videoTitle = videoTitle
        self.ownerName = ownerName
        self.coverURL = coverURL
        self.pages = pages
        self.preferredQN = preferredQN
        self.tryLook = tryLook
        self.client = client
        _selectedCIDs = State(initialValue: Set(pages.map(\.cid)))
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(
                title: "多 P 批量离线缓存（共 \(pages.count) 集）",
                onClose: { dismiss() }
            )
            Divider()

            HStack(spacing: BiliSpacing.md) {
                Button("全选") {
                    selectedCIDs = Set(pages.map(\.cid))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("取消全选") {
                    selectedCIDs.removeAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Toggle("保存弹幕 (.xml)", isOn: $saveDanmaku)
                    .controlSize(.small)
                Toggle("保存字幕 (.vtt)", isOn: $saveSubtitle)
                    .controlSize(.small)
            }
            .padding(.horizontal, BiliSpacing.md)
            .padding(.vertical, 10)

            Divider()

            List {
                ForEach(pages) { page in
                    let isSelected = selectedCIDs.contains(page.cid)
                    Button {
                        if isSelected {
                            selectedCIDs.remove(page.cid)
                        } else {
                            selectedCIDs.insert(page.cid)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.biliThemeAccent : Color.secondary)
                            Text("P\(page.page)")
                                .biliFont(.technicalCode)
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .leading)
                            Text(page.part)
                                .biliFont(.body)
                                .lineLimit(1)
                            Spacer()
                            Text(BiliDurationParser.format(page.duration))
                                .biliFont(.metric)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack {
                Text("已选择 \(selectedCIDs.count) / \(pages.count) 个分 P")
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                Button("开始批量缓存 (\(selectedCIDs.count))") {
                    let chosen = pages.filter { selectedCIDs.contains($0.cid) }
                    DownloadManager.shared.enqueueBatchDownload(
                        bvid: bvid,
                        aid: aid,
                        videoTitle: videoTitle,
                        ownerName: ownerName,
                        coverURL: coverURL,
                        pages: chosen,
                        preferredQN: preferredQN,
                        tryLook: tryLook,
                        saveDanmaku: saveDanmaku,
                        saveSubtitle: saveSubtitle,
                        client: client
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedCIDs.isEmpty)
            }
            .padding(BiliSpacing.md)
        }
        .frame(width: 560, height: 500)
    }
}

// MARK: - AirPlay 与局域网 DLNA 自动发现与投屏

struct AirPlayRoutePickerView: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.isRoutePickerButtonBordered = false
        return picker
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {}
}

struct DLNADiscoveredDevice: Identifiable, Hashable, Sendable {
    var id: String { controlURL }
    let friendlyName: String
    let host: String
    let controlURL: String
}

enum SSDPDeviceDiscovery {
    /// Sends SSDP M-SEARCH multicast packets to 239.255.255.250:1900 and resolves AVTransport devices.
    static func discover(timeoutSeconds: Double = 2.5) async -> [DLNADiscoveredDevice] {
        let locations = await Task.detached(priority: .utility) {
            probeSSDP(timeoutSeconds: timeoutSeconds)
        }.value

        guard !locations.isEmpty else { return [] }

        return await withTaskGroup(of: DLNADiscoveredDevice?.self) { group in
            for location in locations {
                group.addTask {
                    await fetchDeviceDescriptor(locationURLString: location)
                }
            }
            var seenControlURLs = Set<String>()
            var devices: [DLNADiscoveredDevice] = []
            for await device in group {
                if let device, seenControlURLs.insert(device.controlURL).inserted {
                    devices.append(device)
                }
            }
            return devices.sorted { $0.friendlyName.localizedStandardCompare($1.friendlyName) == .orderedAscending }
        }
    }

    private static func probeSSDP(timeoutSeconds: Double) -> [String] {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { Darwin.close(fd) }

        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 0, tv_usec: 350_000)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = CFSwapInt16HostToBig(1900)
        inet_pton(AF_INET, "239.255.255.250", &addr.sin_addr)

        let mSearch = [
            "M-SEARCH * HTTP/1.1",
            "HOST: 239.255.255.250:1900",
            "MAN: \"ssdp:discover\"",
            "MX: 2",
            "ST: urn:schemas-upnp-org:service:AVTransport:1",
            "",
            "",
        ].joined(separator: "\r\n")

        let payload = Array(mSearch.utf8)
        _ = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                sendto(fd, payload, payload.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        var locations = Set<String>()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        while Date() < deadline {
            let received = recv(fd, &buffer, buffer.count, 0)
            if received <= 0 {
                continue
            }
            if let text = String(bytes: buffer[0..<received], encoding: .utf8) {
                for line in text.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("location:") {
                        let value = line.dropFirst("location:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !value.isEmpty {
                            locations.insert(value)
                        }
                    }
                }
            }
        }

        return Array(locations)
    }

    private static func fetchDeviceDescriptor(locationURLString: String) async -> DLNADiscoveredDevice? {
        guard let locationURL = URL(string: locationURLString) else { return nil }
        var req = URLRequest(url: locationURL)
        req.timeoutInterval = 2.5
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let xml = String(data: data, encoding: .utf8) else {
            return nil
        }

        let friendlyName = extractXMLTag("friendlyName", from: xml) ?? locationURL.host ?? "DLNA 设备"
        guard let rawControlPath = extractAVTransportControlURL(from: xml) else {
            return nil
        }
        // Legacy Lebo (乐播) devices emit controlURL starting with `_urn:schemas-upnp-org:service:`
        // without a leading `/` or `./`, which URL(string:relativeTo:) misinterprets as a URI scheme.
        let normalizedControlPath = rawControlPath.hasPrefix("_urn:schemas-upnp-org:service:")
            ? "./\(rawControlPath)"
            : rawControlPath
        guard let resolvedControlURL = URL(string: normalizedControlPath, relativeTo: locationURL)?.absoluteURL else {
            return nil
        }

        return DLNADiscoveredDevice(
            friendlyName: friendlyName,
            host: locationURL.host ?? "",
            controlURL: resolvedControlURL.absoluteString
        )
    }

    private static func extractXMLTag(_ tag: String, from xml: String) -> String? {
        let pattern = "<\(tag)[^>]*>([^<]+)</\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let range = Range(match.range(at: 1), in: xml) else {
            return nil
        }
        return String(xml[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractAVTransportControlURL(from xml: String) -> String? {
        let servicePattern = "<service[^>]*>[\\s\\S]*?</service>"
        guard let regex = try? NSRegularExpression(pattern: servicePattern, options: [.caseInsensitive]) else {
            return nil
        }
        let matches = regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml))
        for match in matches {
            guard let range = Range(match.range, in: xml) else { continue }
            let block = String(xml[range])
            if block.localizedCaseInsensitiveContains("AVTransport") {
                if let control = extractXMLTag("controlURL", from: block), !control.isEmpty {
                    return control
                }
            }
        }
        return nil
    }
}

struct DLNACastService: Sendable {
    private static let soapEnvelopeNS = ["http", "schemas.xmlsoap.org/soap/envelope/"].joined(separator: "://")
    private static let soapEncodingNS = ["http", "schemas.xmlsoap.org/soap/encoding/"].joined(separator: "://")

    func castMedia(controlURLString: String, mediaURL: String, title: String) async throws {
        guard let controlURL = URL(string: controlURLString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw BiliAPIError.invalidURL
        }

        let escapedURL = escapeXML(mediaURL)
        let escapedTitle = escapeXML(title)
        let setURIBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="\(Self.soapEnvelopeNS)" s:encodingStyle="\(Self.soapEncodingNS)">
          <s:Body>
            <u:SetAVTransportURI xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <InstanceID>0</InstanceID>
              <CurrentURI>\(escapedURL)</CurrentURI>
              <CurrentURIMetaData>\(escapedTitle)</CurrentURIMetaData>
            </u:SetAVTransportURI>
          </s:Body>
        </s:Envelope>
        """

        try await sendSOAP(
            to: controlURL,
            action: "\"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI\"",
            body: setURIBody
        )

        let playBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="\(Self.soapEnvelopeNS)" s:encodingStyle="\(Self.soapEncodingNS)">
          <s:Body>
            <u:Play xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <InstanceID>0</InstanceID>
              <Speed>1</Speed>
            </u:Play>
          </s:Body>
        </s:Envelope>
        """

        try await sendSOAP(
            to: controlURL,
            action: "\"urn:schemas-upnp-org:service:AVTransport:1#Play\"",
            body: playBody
        )
    }

    private func sendSOAP(to url: URL, action: String, body: String) async throws {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue(action, forHTTPHeaderField: "SOAPACTION")
        req.httpBody = Data(body.utf8)

        let (_, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw BiliAPIError.httpStatus(code)
        }
    }

    private func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

struct CastSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let fallbackStreamURLString: String
    var resolveCastableURL: (() async -> String)? = nil

    @AppStorage("bilimac.dlna.controlURL") private var dlnaControlURL = ""
    @State private var resolvedStreamURL = ""
    @State private var isResolvingStream = false
    @State private var discoveredDevices: [DLNADiscoveredDevice] = []
    @State private var isScanningDevices = false
    @State private var isCasting = false
    @State private var statusMessage: String?

    private let dlnaService = DLNACastService()

    private var activeMediaURL: String {
        resolvedStreamURL.isEmpty ? fallbackStreamURLString : resolvedStreamURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliSheetHeader(
                title: "投屏播放",
                onClose: { dismiss() }
            )

            GroupBox("Apple AirPlay 隔空播放") {
                HStack {
                    Text("选择局域网内的 Apple TV 或支持 AirPlay 的电视设备")
                        .biliFont(.body)
                        .foregroundStyle(.secondary)
                    Spacer()
                    AirPlayRoutePickerView()
                        .frame(width: 28, height: 28)
                }
                .padding(6)
            }

            GroupBox("局域网 DLNA / UPnP 投屏") {
                VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                    HStack {
                        Text("局域网可用设备")
                            .biliFont(.controlLabel)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            Task { await scanDevices() }
                        } label: {
                            if isScanningDevices {
                                ProgressView().controlSize(.mini)
                            } else {
                                Label("重新扫描", systemImage: "dot.radiowaves.left.and.right")
                                    .biliFont(.meta)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isScanningDevices)
                    }

                    if !discoveredDevices.isEmpty {
                        VStack(spacing: 4) {
                            ForEach(discoveredDevices) { device in
                                Button {
                                    dlnaControlURL = device.controlURL
                                } label: {
                                    HStack {
                                        Image(systemName: "tv")
                                            .foregroundStyle(dlnaControlURL == device.controlURL ? Color.biliThemeAccent : Color.secondary)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(device.friendlyName)
                                                .biliFont(.rowTitle)
                                                .foregroundStyle(.primary)
                                            Text(device.host)
                                                .biliFont(.meta)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if dlnaControlURL == device.controlURL {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.biliThemeAccent)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        dlnaControlURL == device.controlURL
                                            ? Color.biliThemeAccent.opacity(0.12)
                                            : Color.primary.opacity(0.04),
                                        in: RoundedRectangle(cornerRadius: BiliRadius.control, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if !isScanningDevices {
                        Text("未发现支持 DLNA 的电视/盒子，可手动填写 Control URL。")
                            .biliFont(.meta)
                            .foregroundStyle(.tertiary)
                    }

                    TextField("手动输入 AVTransport Control URL（可选）", text: $dlnaControlURL)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        Button {
                            Task { await performDLNACast() }
                        } label: {
                            if isCasting || isResolvingStream {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("推送到 DLNA 设备", systemImage: "tv.and.mediabox")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(
                            dlnaControlURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || activeMediaURL.isEmpty
                                || isCasting
                                || isResolvingStream
                        )

                        if let statusMessage {
                            Text(statusMessage)
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(6)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 500)
        .task {
            await prepareCastResources()
        }
    }

    private func prepareCastResources() async {
        async let scanTask: Void = scanDevices()
        if let resolveCastableURL {
            isResolvingStream = true
            resolvedStreamURL = await resolveCastableURL()
            isResolvingStream = false
        }
        await scanTask
    }

    private func scanDevices() async {
        guard !isScanningDevices else { return }
        isScanningDevices = true
        defer { isScanningDevices = false }
        let found = await SSDPDeviceDiscovery.discover(timeoutSeconds: 2.2)
        discoveredDevices = found
        if dlnaControlURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let first = found.first {
            dlnaControlURL = first.controlURL
        }
    }

    private func performDLNACast() async {
        isCasting = true
        statusMessage = nil
        defer { isCasting = false }

        do {
            try await dlnaService.castMedia(
                controlURLString: dlnaControlURL,
                mediaURL: activeMediaURL,
                title: title
            )
            statusMessage = "已成功推送至 DLNA 设备"
        } catch {
            statusMessage = "推送失败：\(error.localizedDescription)"
        }
    }
}
