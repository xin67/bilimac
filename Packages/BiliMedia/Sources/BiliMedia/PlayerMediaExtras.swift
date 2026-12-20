import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - 视频画面比例 / 填充模式

public enum VideoFitMode: String, CaseIterable, Identifiable, Sendable {
    case contain
    case cover
    case fill
    case ratio16x9
    case ratio4x3

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .contain: return "适应窗口"
        case .cover: return "铺满裁剪"
        case .fill: return "拉伸填充"
        case .ratio16x9: return "强制 16:9"
        case .ratio4x3: return "强制 4:3"
        }
    }

    public var avLayerVideoGravity: AVLayerVideoGravity {
        switch self {
        case .contain, .ratio16x9, .ratio4x3:
            return .resizeAspect
        case .cover:
            return .resizeAspectFill
        case .fill:
            return .resize
        }
    }

    public var mpvAspectOverride: String {
        switch self {
        case .contain, .cover, .fill: return "-1"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        }
    }

    public var mpvPanscan: String {
        self == .cover ? "1.0" : "0.0"
    }

    public var mpvKeepAspect: String {
        self == .fill ? "no" : "yes"
    }
}

// MARK: - 高级弹幕（Mode 7 定位 / 动画弹幕）解析模型

public struct AdvancedDanmakuSpec: Sendable, Equatable, Hashable {
    public let startX: Double
    public let startY: Double
    public let endX: Double
    public let endY: Double
    public let startAlpha: Double
    public let endAlpha: Double
    public let duration: Double
    public let text: String
    public let rotationZ: Double
    public let rotationY: Double
    public let moveDurationMs: Double
    public let delayMs: Double

    /// Parses Bilibili mode-7 JSON array:
    /// `[startX, startY, "startAlpha-endAlpha", duration, "text", rotZ, rotY, endX, endY, moveDurationMs, delayMs]`
    public static func parse(from rawContent: String) -> AdvancedDanmakuSpec? {
        let trimmed = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["),
              let data = trimmed.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
              arr.count >= 5 else {
            return nil
        }

        func toDouble(_ val: Any?, default fallback: Double) -> Double {
            if let d = val as? Double { return d }
            if let i = val as? Int { return Double(i) }
            if let s = val as? String, let d = Double(s) { return d }
            return fallback
        }

        let startX = toDouble(arr[0], default: 0.5)
        let startY = toDouble(arr[1], default: 0.5)
        let alphaStr = (arr[2] as? String) ?? "1-1"
        let alphaParts = alphaStr.split(separator: "-").compactMap { Double($0) }
        let startAlpha = alphaParts.first ?? 1.0
        let endAlpha = alphaParts.count > 1 ? alphaParts[1] : startAlpha
        let duration = max(0.5, toDouble(arr[3], default: 3.0))
        let text = (arr[4] as? String) ?? ""
        guard !text.isEmpty else { return nil }

        let rotZ = arr.count > 5 ? toDouble(arr[5], default: 0) : 0
        let rotY = arr.count > 6 ? toDouble(arr[6], default: 0) : 0
        let endX = arr.count > 7 ? toDouble(arr[7], default: startX) : startX
        let endY = arr.count > 8 ? toDouble(arr[8], default: startY) : startY
        let moveDurationMs = arr.count > 9 ? toDouble(arr[9], default: duration * 1000) : duration * 1000
        let delayMs = arr.count > 10 ? toDouble(arr[10], default: 0) : 0

        return AdvancedDanmakuSpec(
            startX: startX,
            startY: startY,
            endX: endX,
            endY: endY,
            startAlpha: startAlpha,
            endAlpha: endAlpha,
            duration: duration,
            text: text,
            rotationZ: rotZ,
            rotationY: rotY,
            moveDurationMs: moveDurationMs,
            delayMs: delayMs
        )
    }

    public func interpolatedPosition(
        elapsed: Double,
        viewportSize: CGSize
    ) -> (point: CGPoint, alpha: Double) {
        let clampedElapsed = max(0, min(elapsed, duration))
        let alphaProgress = clampedElapsed / max(duration, 0.001)
        let alpha = startAlpha + (endAlpha - startAlpha) * alphaProgress

        let delaySec = delayMs / 1000.0
        let moveSec = max(0.001, moveDurationMs / 1000.0)
        let moveProgress = max(0, min(1, (clampedElapsed - delaySec) / moveSec))

        let normX = startX + (endX - startX) * moveProgress
        let normY = startY + (endY - startY) * moveProgress

        let px = normX <= 1.0 ? normX * Double(viewportSize.width) : normX
        let py = normY <= 1.0 ? normY * Double(viewportSize.height) : normY
        return (CGPoint(x: px, y: py), max(0, min(1, alpha)))
    }
}

// MARK: - 原生视频片段导出 GIF 工具（ImageIO）

public enum AnimatedGifExporter {
    public static func exportGIF(
        asset: AVAsset,
        startSeconds: Double,
        durationSeconds: Double,
        fps: Int = 10,
        maxWidth: CGFloat = 480,
        outputURL: URL
    ) async throws {
        let clampedDuration = max(0.5, min(durationSeconds, 15.0))
        let clampedFPS = max(4, min(fps, 20))
        let totalFrames = Int(clampedDuration * Double(clampedFPS))
        guard totalFrames > 0 else {
            throw BiliMediaError.invalidSource("导出时长过短")
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.gif.identifier as CFString,
            totalFrames,
            nil
        ) else {
            throw BiliMediaError.upstreamFailed("无法创建 GIF 输出文件")
        }

        let gifProps = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0,
            ]
        ] as CFDictionary
        CGImageDestinationSetProperties(destination, gifProps)

        let frameDelay = 1.0 / Double(clampedFPS)
        let frameProps = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: frameDelay,
            ]
        ] as CFDictionary

        for idx in 0..<totalFrames {
            let t = CMTime(seconds: max(0, startSeconds) + Double(idx) * frameDelay, preferredTimescale: 600)
            if let cgImage = try? await generator.image(at: t).image {
                CGImageDestinationAddImage(destination, cgImage, frameProps)
            }
        }

        guard CGImageDestinationFinalize(destination) else {
            throw BiliMediaError.upstreamFailed("GIF 编码保存失败")
        }
    }
}
