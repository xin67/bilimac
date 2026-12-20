import AVFoundation
import AVKit
import Foundation

// MARK: - 原生系统画中画控制器（AVPictureInPictureController）

@MainActor
public final class NativePiPController: NSObject, AVPictureInPictureControllerDelegate {
    private var pipController: AVPictureInPictureController?
    public private(set) var isActive: Bool = false
    public var onStateChanged: ((Bool) -> Void)?

    public var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported()
    }

    public func attach(playerLayer: AVPlayerLayer) {
        guard isSupported else { return }
        if pipController?.playerLayer === playerLayer { return }
        pipController?.delegate = nil
        if let controller = AVPictureInPictureController(playerLayer: playerLayer) {
            controller.delegate = self
            self.pipController = controller
        }
    }

    public func detach() {
        if isActive {
            pipController?.stopPictureInPicture()
        }
        pipController?.delegate = nil
        pipController = nil
        isActive = false
    }

    public func togglePiP() -> Bool {
        guard let pipController, pipController.isPictureInPicturePossible else {
            return false
        }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            pipController.startPictureInPicture()
        }
        return true
    }

    nonisolated public func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor in
            self.isActive = true
            self.onStateChanged?(true)
        }
    }

    nonisolated public func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor in
            self.isActive = false
            self.onStateChanged?(false)
        }
    }
}

// MARK: - 外挂字幕解析器（SRT / WebVTT / ASS）与双语字幕合并

public struct ExternalSubtitleCue: Identifiable, Equatable, Sendable {
    public let id: Int
    public let startTime: Double
    public let endTime: Double
    public let text: String
    public let secondaryText: String?

    public init(
        id: Int,
        startTime: Double,
        endTime: Double,
        text: String,
        secondaryText: String? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
        self.secondaryText = secondaryText
    }
}

public enum ExternalSubtitleParser {
    public static func parse(fileURL: URL) throws -> [ExternalSubtitleCue] {
        let data = try Data(contentsOf: fileURL)
        let content = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(decoding: data, as: UTF8.self)
        let ext = fileURL.pathExtension.lowercased()
        switch ext {
        case "ass", "ssa":
            return parseASS(content)
        case "vtt":
            return parseSRTOrVTT(content)
        default:
            return parseSRTOrVTT(content)
        }
    }

    public static func parseSRTOrVTT(_ raw: String) -> [ExternalSubtitleCue] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var result: [ExternalSubtitleCue] = []
        var nextID = 1

        for block in blocks {
            let lines = block
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeIndex].components(separatedBy: "-->")
            guard parts.count >= 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(parts[1].components(separatedBy: " ").first ?? parts[1]) else {
                continue
            }
            let textLines = lines.dropFirst(timeIndex + 1)
            let cleaned = textLines
                .joined(separator: "\n")
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            result.append(ExternalSubtitleCue(id: nextID, startTime: start, endTime: end, text: cleaned))
            nextID += 1
        }
        return result.sorted { $0.startTime < $1.startTime }
    }

    public static func parseASS(_ raw: String) -> [ExternalSubtitleCue] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var result: [ExternalSubtitleCue] = []
        var nextID = 1
        for line in normalized.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("Dialogue:") else { continue }
            let body = trimmed.dropFirst("Dialogue:".count)
            let fields = body.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
            guard fields.count >= 10,
                  let start = parseTimestamp(String(fields[1])),
                  let end = parseTimestamp(String(fields[2])) else {
                continue
            }
            let rawText = String(fields[9])
                .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawText.isEmpty else { continue }
            result.append(ExternalSubtitleCue(id: nextID, startTime: start, endTime: end, text: rawText))
            nextID += 1
        }
        return result.sorted { $0.startTime < $1.startTime }
    }

    /// 合并主字幕与副字幕为双语同屏字幕轨
    public static func mergeBilingual(
        primary: [ExternalSubtitleCue],
        secondary: [ExternalSubtitleCue],
        toleranceSeconds: Double = 0.6
    ) -> [ExternalSubtitleCue] {
        guard !secondary.isEmpty else { return primary }
        return primary.enumerated().map { idx, cue in
            let mid = (cue.startTime + cue.endTime) / 2.0
            let matched = secondary.first { sec in
                (mid >= sec.startTime - toleranceSeconds && mid <= sec.endTime + toleranceSeconds)
                    || abs(cue.startTime - sec.startTime) <= toleranceSeconds
            }
            return ExternalSubtitleCue(
                id: idx + 1,
                startTime: cue.startTime,
                endTime: cue.endTime,
                text: cue.text,
                secondaryText: matched?.text
            )
        }
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        let comps = cleaned.split(separator: ":").compactMap { Double($0) }
        switch comps.count {
        case 3:
            return comps[0] * 3600 + comps[1] * 60 + comps[2]
        case 2:
            return comps[0] * 60 + comps[1]
        default:
            return nil
        }
    }
}

// MARK: - libmpv 调优参数构造器

public struct MpvTuningOptions: Sendable, Equatable {
    public var loudnormFilter: String?
    public var maxVolumePercent: Int
    public var demuxerMaxBytesMB: Int
    public var cacheSeconds: Int
    public var videoSync: String
    public var autosync: Int
    public var hwdec: String

    public init(
        loudnormFilter: String? = nil,
        maxVolumePercent: Int = 100,
        demuxerMaxBytesMB: Int = 128,
        cacheSeconds: Int = 60,
        videoSync: String = "audio",
        autosync: Int = 30,
        hwdec: String = "auto-safe"
    ) {
        self.loudnormFilter = loudnormFilter
        self.maxVolumePercent = max(100, min(200, maxVolumePercent))
        self.demuxerMaxBytesMB = max(8, min(512, demuxerMaxBytesMB))
        self.cacheSeconds = max(5, min(600, cacheSeconds))
        self.videoSync = videoSync
        self.autosync = max(0, min(120, autosync))
        self.hwdec = hwdec
    }

    public func toMpvOptions() -> [(String, String)] {
        let backBytesMB = max(16, min(64, demuxerMaxBytesMB / 4))
        let hysteresisSecs = max(5, min(30, Int((Double(cacheSeconds) / 1.5).rounded())))
        var opts: [(String, String)] = [
            ("volume-max", String(maxVolumePercent)),
            ("demuxer-max-bytes", "\(demuxerMaxBytesMB)MiB"),
            ("demuxer-max-back-bytes", "\(backBytesMB)MiB"),
            ("cache-secs", String(cacheSeconds)),
            ("demuxer-hysteresis-secs", String(hysteresisSecs)),
            ("video-sync", videoSync),
            ("autosync", String(autosync)),
            ("hwdec", hwdec),
        ]
        if let loudnorm = loudnormFilter?.trimmingCharacters(in: .whitespacesAndNewlines), !loudnorm.isEmpty {
            opts.append(("af", "lavfi=[loudnorm=\(loudnorm)]"))
        }
        return opts
    }
}
