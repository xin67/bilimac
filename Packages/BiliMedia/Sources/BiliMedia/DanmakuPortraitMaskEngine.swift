import AppKit
import AVFoundation
import CoreImage
import Foundation
import SwiftUI
import Vision
import zlib

// MARK: - Bilibili .webmask Binary Archive Parser

/// Parses Bilibili's official `.webmask` binary container (`MASK` header + big-endian index table + gzipped SVG frames).
final class BiliWebmaskArchive: @unchecked Sendable {
    struct SegmentEntry: Sendable {
        let startMs: Int64
        let offset: Int
        let length: Int
    }

    let fps: Int
    private let rawData: Data
    private let segments: [SegmentEntry]
    private let lock = NSLock()
    private var decodedCache: [Int: [Data]] = [:]
    private var cacheOrder: [Int] = []
    private let maxCachedSegments = 3

    init?(data: Data, fps: Int) {
        guard data.count >= 16 else { return nil }
        // Magic: "MASK"
        guard data[0] == 0x4D, data[1] == 0x41, data[2] == 0x53, data[3] == 0x4B else {
            return nil
        }
        let version = Self.readInt32BE(data, at: 4)
        guard version == 1 else { return nil }
        let count = Int(Self.readInt32BE(data, at: 12))
        guard count > 0, count <= 100_000, data.count >= 16 + count * 16 else {
            return nil
        }

        var times: [Int64] = []
        var offsets: [Int] = []
        times.reserveCapacity(count)
        offsets.reserveCapacity(count)

        for i in 0..<count {
            let base = 16 + i * 16
            let t = Self.readInt64BE(data, at: base)
            let off = Int(Self.readInt64BE(data, at: base + 8))
            guard off >= 16 + count * 16, off <= data.count else { return nil }
            times.append(t)
            offsets.append(off)
        }

        var built: [SegmentEntry] = []
        built.reserveCapacity(count)
        for i in 0..<count {
            let start = offsets[i]
            let end = (i + 1 < count) ? offsets[i + 1] : data.count
            guard end > start else { continue }
            built.append(SegmentEntry(startMs: times[i], offset: start, length: end - start))
        }
        guard !built.isEmpty else { return nil }

        self.fps = max(1, fps)
        self.rawData = data
        self.segments = built
    }

    /// Returns the SVG XML `Data` for the frame corresponding to `timeSeconds`, if available.
    func svgFrameData(at timeSeconds: Double) -> Data? {
        let timeMs = Int64(max(0, timeSeconds) * 1000.0)
        guard let segIdx = findSegmentIndex(for: timeMs) else { return nil }
        let frames = loadSegmentFrames(at: segIdx)
        guard !frames.isEmpty else { return nil }

        let segStart = segments[segIdx].startMs
        let segDurationMs: Double
        if segIdx + 1 < segments.count {
            segDurationMs = max(1.0, Double(segments[segIdx + 1].startMs - segStart))
        } else {
            segDurationMs = max(1.0, Double(frames.count) / Double(fps) * 1000.0)
        }

        let elapsed = max(0.0, Double(timeMs - segStart))
        let ratio = min(0.9999, elapsed / segDurationMs)
        let frameIndex = max(0, min(frames.count - 1, Int(ratio * Double(frames.count))))
        return frames[frameIndex]
    }

    private func findSegmentIndex(for timeMs: Int64) -> Int? {
        guard !segments.isEmpty else { return nil }
        var lo = 0
        var hi = segments.count - 1
        var best = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if segments[mid].startMs <= timeMs {
                best = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return best
    }

    private func loadSegmentFrames(at index: Int) -> [Data] {
        lock.lock()
        if let cached = decodedCache[index] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let seg = segments[index]
        let slice = rawData.subdata(in: seg.offset..<(seg.offset + seg.length))
        guard let decompressed = Self.gunzip(slice), decompressed.count > 16 else {
            return []
        }

        // First 16 bytes are segment metadata (`left` + `right`); remaining bytes contain
        // concatenated `data:image/svg+xml;base64,<b64>` strings.
        let payload = decompressed.subdata(in: 16..<decompressed.count)
        let delimiter = Data("data:image/svg+xml;base64,".utf8)
        let frames = Self.extractBase64SVGFrames(from: payload, delimiter: delimiter)

        lock.lock()
        decodedCache[index] = frames
        cacheOrder.removeAll { $0 == index }
        cacheOrder.append(index)
        while cacheOrder.count > maxCachedSegments {
            let evicted = cacheOrder.removeFirst()
            decodedCache.removeValue(forKey: evicted)
        }
        lock.unlock()

        return frames
    }

    private static func extractBase64SVGFrames(from payload: Data, delimiter: Data) -> [Data] {
        var results: [Data] = []
        var searchStart = payload.startIndex
        var ranges: [Range<Data.Index>] = []

        while searchStart < payload.endIndex,
              let found = payload.range(of: delimiter, options: [], in: searchStart..<payload.endIndex) {
            ranges.append(found)
            searchStart = found.upperBound
        }

        for i in 0..<ranges.count {
            let contentStart = ranges[i].upperBound
            let contentEnd = (i + 1 < ranges.count) ? ranges[i + 1].lowerBound : payload.endIndex
            guard contentEnd > contentStart else { continue }
            let rawSlice = payload[contentStart..<contentEnd]
            // Trim trailing non-base64 bytes (e.g., frame headers between entries)
            let cleaned = rawSlice.prefix(while: { byte in
                (byte >= 0x41 && byte <= 0x5A) // A-Z
                    || (byte >= 0x61 && byte <= 0x7A) // a-z
                    || (byte >= 0x30 && byte <= 0x39) // 0-9
                    || byte == 0x2B // +
                    || byte == 0x2F // /
                    || byte == 0x3D // =
                    || byte == 0x0A || byte == 0x0D || byte == 0x20
            })
            if let decoded = Data(base64Encoded: Data(cleaned), options: .ignoreUnknownCharacters),
               !decoded.isEmpty {
                results.append(decoded)
            }
        }
        return results
    }

    private static let maxDecompressedSegmentBytes = 32 * 1024 * 1024

    private static func gunzip(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            15 + 32, // Enable gzip + zlib auto-detection
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 32_768
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var exceededLimit = false

        let result: Int32 = data.withUnsafeBytes { rawBuf in
            guard let baseAddress = rawBuf.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer(mutating: baseAddress)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            while status == Z_OK {
                buffer.withUnsafeMutableBytes { outBuf in
                    stream.next_out = outBuf.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > maxDecompressedSegmentBytes {
                        exceededLimit = true
                        return Z_BUF_ERROR
                    }
                    output.append(contentsOf: buffer[0..<produced])
                }
            }
            return status
        }

        guard !exceededLimit else { return nil }
        return (result == Z_STREAM_END || !output.isEmpty) ? output : nil
    }

    private static func readInt32BE(_ data: Data, at offset: Int) -> Int32 {
        let b0 = UInt32(data[offset]) << 24
        let b1 = UInt32(data[offset + 1]) << 16
        let b2 = UInt32(data[offset + 2]) << 8
        let b3 = UInt32(data[offset + 3])
        return Int32(bitPattern: b0 | b1 | b2 | b3)
    }

    private static func readInt64BE(_ data: Data, at offset: Int) -> Int64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value = (value << 8) | UInt64(data[offset + i])
        }
        return Int64(bitPattern: value)
    }
}

// MARK: - Dual-Engine Danmaku Portrait Mask Controller

private struct SendablePixelBufferBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

/// Real-time portrait mask controller for smart anti-blocking danmaku (智能防挡弹幕 / 人像避让).
///
/// Uses a dual-engine pipeline:
/// 1. **Bilibili `.webmask`** (when provided by `/x/player/wbi/v2`): decodes gzipped SVG masks synced to playback time.
/// 2. **Apple Vision (`VNGeneratePersonSegmentationRequest`)** (universal fallback on AVPlayer): runs real-time
///    on-device person segmentation on the Apple Neural Engine at ~12 fps so portrait avoidance works on *every* video.
@MainActor
@Observable
public final class DanmakuPortraitMaskController {
    public enum MaskSource: Equatable, Sendable {
        case inactive
        case webmask(fps: Int)
        case appleVision
    }

    @ObservationIgnored public private(set) var currentMaskImage: CGImage? = nil
    public private(set) var maskVersion: UInt64 = 0
    public private(set) var activeSource: MaskSource = .inactive

    public var statusDescription: String {
        switch activeSource {
        case .inactive:
            return "已关闭"
        case .webmask(let fps):
            return "B 站 AI 蒙版已生效 (\(fps) fps)"
        case .appleVision:
            return "macOS Vision 实时人像避让已生效"
        }
    }

    @ObservationIgnored private var generation: UInt64 = 0
    private var isEnabled: Bool = false
    private weak var observedPlayer: AVPlayer?
    private weak var attachedItem: AVPlayerItem?
    private var videoOutput: AVPlayerItemVideoOutput?

    private var webmaskURLString: String?
    private var webmaskArchive: BiliWebmaskArchive?
    private var webmaskDownloadTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var isProcessingFrame = false
    private var lastSampledMediaTime: Double = -1

    private nonisolated static let sharedCIContext = CIContext(options: [
        .cacheIntermediates: false,
        .useSoftwareRenderer: false,
    ])

    public init() {}

    /// Configures or updates the mask engine. Safe to call repeatedly when toggles or CID change.
    public func configure(
        isEnabled: Bool,
        player: AVPlayer?,
        webmaskURL: String? = nil,
        webmaskFPS: Int = 10
    ) {
        let playerChanged = (observedPlayer !== player)
        self.isEnabled = isEnabled
        self.observedPlayer = player

        if !isEnabled {
            stop()
            return
        }

        let normalizedURL = webmaskURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlChanged = (normalizedURL != webmaskURLString)
        if playerChanged || urlChanged {
            generation &+= 1
            let hadMask = currentMaskImage != nil
            currentMaskImage = nil
            if hadMask {
                maskVersion &+= 1
            }
            lastSampledMediaTime = -1
            if playerChanged {
                detachOutput()
            }
        }

        // Start downloading Bilibili .webmask if URL changed
        if urlChanged {
            webmaskURLString = normalizedURL
            webmaskArchive = nil
            webmaskDownloadTask?.cancel()
            webmaskDownloadTask = nil

            if let urlStr = normalizedURL, !urlStr.isEmpty, let url = URL(string: urlStr) {
                let gen = generation
                webmaskDownloadTask = Task { [weak self] in
                    let archive: BiliWebmaskArchive? = await Task.detached(priority: .utility) {
                        let maxDownloadBytes = 16 * 1024 * 1024
                        var request = URLRequest(url: url)
                        request.timeoutInterval = 15
                        guard let (data, response) = try? await URLSession.shared.data(for: request) else {
                            return nil
                        }
                        if let http = response as? HTTPURLResponse {
                            guard (200...299).contains(http.statusCode) else { return nil }
                            if http.expectedContentLength > Int64(maxDownloadBytes) { return nil }
                        }
                        guard data.count <= maxDownloadBytes else { return nil }
                        return BiliWebmaskArchive(data: data, fps: webmaskFPS)
                    }.value
                    guard !Task.isCancelled, let self, self.isEnabled, self.generation == gen else { return }
                    if let archive {
                        self.webmaskArchive = archive
                        self.activeSource = .webmask(fps: archive.fps)
                    }
                }
            }
        }

        if pollTask == nil {
            startPolling()
        }
    }

    /// Resets per-video state when switching CID / episode.
    public func reset() {
        generation &+= 1
        webmaskDownloadTask?.cancel()
        webmaskDownloadTask = nil
        webmaskURLString = nil
        webmaskArchive = nil
        let hadMask = currentMaskImage != nil
        currentMaskImage = nil
        if hadMask {
            maskVersion &+= 1
        }
        lastSampledMediaTime = -1
        if !isEnabled {
            activeSource = .inactive
        }
        detachOutput()
    }

    /// Stops all background tasks and releases video output.
    public func stop() {
        generation &+= 1
        pollTask?.cancel()
        pollTask = nil
        webmaskDownloadTask?.cancel()
        webmaskDownloadTask = nil
        detachOutput()
        let hadMask = currentMaskImage != nil
        currentMaskImage = nil
        if hadMask {
            maskVersion &+= 1
        }
        activeSource = .inactive
        lastSampledMediaTime = -1
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func detachOutput() {
        if let item = attachedItem, let output = videoOutput {
            item.remove(output)
        }
        attachedItem = nil
        videoOutput = nil
    }

    private func ensureOutputAttached(to item: AVPlayerItem) -> AVPlayerItemVideoOutput {
        if attachedItem === item, let existing = videoOutput {
            return existing
        }
        detachOutput()
        let output = AVPlayerItemVideoOutput(outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        ])
        output.suppressesPlayerRendering = false
        item.add(output)
        attachedItem = item
        videoOutput = output
        return output
    }

    private func tick() async {
        guard isEnabled, !isProcessingFrame else { return }

        // 1. Primary path: Bilibili server .webmask
        if let archive = webmaskArchive, let player = observedPlayer {
            let mediaTime = player.currentTime().seconds
            guard mediaTime.isFinite, mediaTime >= 0 else { return }
            if abs(mediaTime - lastSampledMediaTime) < 0.04, currentMaskImage != nil {
                return
            }
            lastSampledMediaTime = mediaTime
            let gen = generation
            isProcessingFrame = true
            defer { isProcessingFrame = false }

            let rendered: CGImage? = await Task.detached(priority: .userInitiated) {
                guard let svgData = archive.svgFrameData(at: mediaTime) else { return nil }
                return Self.renderSVGMask(from: svgData)
            }.value

            guard !Task.isCancelled, isEnabled, self.generation == gen else { return }
            if let rendered {
                let wasNil = currentMaskImage == nil
                currentMaskImage = rendered
                if wasNil || observedPlayer?.timeControlStatus == .paused {
                    maskVersion &+= 1
                }
                activeSource = .webmask(fps: archive.fps)
            } else if currentMaskImage != nil {
                currentMaskImage = nil
                maskVersion &+= 1
            }
            return
        }

        // 2. Universal fallback: macOS Vision on-device person segmentation (works on every AVPlayer video)
        guard let player = observedPlayer,
              let item = player.currentItem,
              item.status == .readyToPlay else {
            return
        }

        let isPaused = player.timeControlStatus == .paused
        let itemSeconds = item.currentTime().seconds
        if isPaused, currentMaskImage != nil, abs(itemSeconds - lastSampledMediaTime) < 0.15 {
            return
        }

        let output = ensureOutputAttached(to: item)
        let hostTime = CACurrentMediaTime()
        let hostItemTime = output.itemTime(forHostTime: hostTime)
        let primaryTime = hostItemTime.isValid ? hostItemTime : item.currentTime()
        let fallbackTime = item.currentTime()

        let pixelBuffer: CVPixelBuffer? = {
            if primaryTime.isValid,
               (output.hasNewPixelBuffer(forItemTime: primaryTime) || currentMaskImage == nil),
               let buf = output.copyPixelBuffer(forItemTime: primaryTime, itemTimeForDisplay: nil) {
                return buf
            }
            if fallbackTime.isValid,
               (output.hasNewPixelBuffer(forItemTime: fallbackTime) || currentMaskImage == nil),
               let buf = output.copyPixelBuffer(forItemTime: fallbackTime, itemTimeForDisplay: nil) {
                return buf
            }
            return nil
        }()
        guard let pixelBuffer else { return }

        lastSampledMediaTime = itemSeconds
        let gen = generation
        isProcessingFrame = true
        defer { isProcessingFrame = false }

        let boxed = SendablePixelBufferBox(buffer: pixelBuffer)
        let rendered: CGImage? = await Task.detached(priority: .userInitiated) {
            Self.generateVisionInvertedAlphaMask(from: boxed.buffer)
        }.value

        guard !Task.isCancelled, isEnabled, self.generation == gen else { return }
        if let rendered {
            let wasNil = currentMaskImage == nil
            currentMaskImage = rendered
            if wasNil || isPaused {
                maskVersion &+= 1
            }
            activeSource = .appleVision
        } else if currentMaskImage != nil {
            currentMaskImage = nil
            maskVersion &+= 1
        }
    }

    /// Renders a Bilibili `.webmask` SVG frame into a `CGImage` alpha mask.
    private nonisolated static func renderSVGMask(from svgData: Data) -> CGImage? {
        guard let nsImage = NSImage(data: svgData) else { return nil }
        var rect = NSRect(origin: .zero, size: nsImage.size)
        if rect.width <= 0 || rect.height <= 0 {
            rect = NSRect(x: 0, y: 0, width: 320, height: 180)
        } else {
            let maxDim: CGFloat = 1024
            let longest = max(rect.width, rect.height)
            if longest > maxDim {
                let scale = maxDim / longest
                rect = NSRect(x: 0, y: 0, width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
            }
        }
        return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// Runs `VNGeneratePersonSegmentationRequest` on the Apple Neural Engine and produces an
    /// inverted alpha mask (`alpha = 1` for background where danmaku is visible, `alpha = 0` for
    /// foreground portraits where danmaku should pass behind the person).
    private nonisolated static func generateVisionInvertedAlphaMask(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .fast
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first else { return nil }
        let maskBuffer = observation.pixelBuffer

        let rawMask = CIImage(cvPixelBuffer: maskBuffer)
        let extent = rawMask.extent
        guard extent.width > 0, extent.height > 0 else { return nil }

        // Soft feather around portrait edges so danmaku smoothly passes behind hair/shoulders
        let feathered = rawMask
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.8])
            .cropped(to: extent)

        // Invert: background (0 -> 1 white) becomes opaque; person (1 -> 0 black) becomes transparent
        let inverted = feathered.applyingFilter("CIColorInvert")

        // Convert grayscale luminance to alpha channel for SwiftUI `.mask`
        let alphaMask = inverted.applyingFilter("CIMaskToAlpha")

        return sharedCIContext.createCGImage(alphaMask, from: extent)
    }
}

// MARK: - Aspect-Aligned SwiftUI Mask View

/// Renders the portrait alpha mask aligned to the exact video display rectangle inside the player stage,
/// keeping letterbox/pillarbox margins fully opaque so danmaku remains visible outside the video frame.
struct DanmakuPortraitMaskCanvas: View {
    let maskImage: CGImage
    let isAspectFill: Bool

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let imgW = CGFloat(maskImage.width)
            let imgH = CGFloat(maskImage.height)
            guard imgW > 0, imgH > 0 else {
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                return
            }

            let videoRect = Self.fittedVideoRect(
                containerSize: size,
                contentAspect: imgW / imgH,
                isAspectFill: isAspectFill
            )

            // Keep letterbox / pillarbox margins outside the video frame opaque white
            if !isAspectFill {
                if videoRect.minX > 0 {
                    context.fill(
                        Path(CGRect(x: 0, y: 0, width: videoRect.minX, height: size.height)),
                        with: .color(.white)
                    )
                }
                if videoRect.maxX < size.width {
                    context.fill(
                        Path(CGRect(x: videoRect.maxX, y: 0, width: size.width - videoRect.maxX, height: size.height)),
                        with: .color(.white)
                    )
                }
                if videoRect.minY > 0 {
                    context.fill(
                        Path(CGRect(x: 0, y: 0, width: size.width, height: videoRect.minY)),
                        with: .color(.white)
                    )
                }
                if videoRect.maxY < size.height {
                    context.fill(
                        Path(CGRect(x: 0, y: videoRect.maxY, width: size.width, height: size.height - videoRect.maxY)),
                        with: .color(.white)
                    )
                }
            }

            let resolved = context.resolve(Image(decorative: maskImage, scale: 1.0))
            context.draw(resolved, in: videoRect)
        }
        .allowsHitTesting(false)
    }

    static func fittedVideoRect(
        containerSize: CGSize,
        contentAspect: CGFloat,
        isAspectFill: Bool
    ) -> CGRect {
        let containerAspect = containerSize.width / containerSize.height
        let targetWidth: CGFloat
        let targetHeight: CGFloat

        if isAspectFill {
            if containerAspect > contentAspect {
                targetWidth = containerSize.width
                targetHeight = targetWidth / contentAspect
            } else {
                targetHeight = containerSize.height
                targetWidth = targetHeight * contentAspect
            }
        } else {
            if containerAspect > contentAspect {
                targetHeight = containerSize.height
                targetWidth = targetHeight * contentAspect
            } else {
                targetWidth = containerSize.width
                targetHeight = targetWidth / contentAspect
            }
        }

        let originX = (containerSize.width - targetWidth) / 2.0
        let originY = (containerSize.height - targetHeight) / 2.0
        return CGRect(x: originX, y: originY, width: targetWidth, height: targetHeight)
    }
}
