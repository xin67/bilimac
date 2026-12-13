import SwiftUI

@MainActor
public final class DanmakuOverlayController {
    private var scheduler = DanmakuTrackScheduler()
    private var anchorTime: Double = 0
    private var anchorWallClock: Date = Date()
    private var playbackRate: Double = 1.0
    private var isPlaying: Bool = false

    public var totalEntryCount: Int {
        scheduler.totalEntryCount
    }

    public init() {}

    public func loadEntries(_ entries: [DanmakuEntry]) {
        scheduler.loadEntries(entries)
    }

    public func mergeEntries(_ entries: [DanmakuEntry], currentTime: Double) {
        scheduler.mergeEntries(entries, currentTime: currentTime)
    }

    public func syncClock(currentTime: Double, isPlaying: Bool, playbackRate: Float) {
        let now = Date()
        if abs(currentTime - interpolatedTime(at: now)) > 1.2 {
            scheduler.reset(to: currentTime)
        }
        self.anchorTime = max(0, currentTime)
        self.anchorWallClock = now
        self.isPlaying = isPlaying
        self.playbackRate = Double(max(0.25, playbackRate))
    }

    public func reset(to time: Double) {
        let clamped = max(0, time)
        anchorTime = clamped
        anchorWallClock = Date()
        scheduler.reset(to: clamped)
    }

    public func clear() {
        anchorTime = 0
        anchorWallClock = Date()
        isPlaying = false
        scheduler.clear()
    }

    fileprivate func interpolatedTime(at date: Date) -> Double {
        guard isPlaying else { return anchorTime }
        let elapsed = max(0, date.timeIntervalSince(anchorWallClock))
        return anchorTime + elapsed * playbackRate
    }

    fileprivate func step(
        at date: Date,
        viewportSize: CGSize,
        config: DanmakuRenderConfig
    ) -> (time: Double, items: [ActiveDanmaku]) {
        let time = interpolatedTime(at: date)
        let items = scheduler.advance(to: time, viewportSize: viewportSize, config: config)
        return (time, items)
    }
}

public struct DanmakuOverlayView: View {
    public let controller: DanmakuOverlayController
    public let config: DanmakuRenderConfig
    public let isPlaying: Bool
    public let maskController: DanmakuPortraitMaskController?
    public let isVideoAspectFill: Bool

    public init(
        controller: DanmakuOverlayController,
        config: DanmakuRenderConfig,
        isPlaying: Bool,
        maskController: DanmakuPortraitMaskController? = nil,
        isVideoAspectFill: Bool = false
    ) {
        self.controller = controller
        self.config = config
        self.isPlaying = isPlaying
        self.maskController = maskController
        self.isVideoAspectFill = isVideoAspectFill
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying || !config.isEnabled)) { timeline in
            Canvas { context, size in
                guard config.isEnabled, size.width > 0, size.height > 0 else { return }

                let snapshot = controller.step(at: timeline.date, viewportSize: size, config: config)
                guard !snapshot.items.isEmpty else { return }

                context.opacity = config.opacity

                let viewportWidth = Double(size.width)
                let shadowColor = Color.black.opacity(0.75)
                for item in snapshot.items {
                    let x = item.xPosition(at: snapshot.time, viewportWidth: viewportWidth)
                    let y = item.yPosition
                    let font = Font.system(size: item.fontSize, weight: .semibold)
                    let shadowText = Text(item.entry.text)
                        .font(font)
                        .foregroundColor(shadowColor)
                    context.draw(context.resolve(shadowText), at: CGPoint(x: x + 1, y: y + 1), anchor: .topLeading)

                    let mainText = Text(item.entry.text)
                        .font(font)
                        .foregroundColor(Self.color(fromRGB: item.entry.colorRGB))
                    context.draw(context.resolve(mainText), at: CGPoint(x: x, y: y), anchor: .topLeading)
                }
            }
        }
        .mask {
            if let maskImage = maskController?.currentMaskImage {
                DanmakuPortraitMaskCanvas(
                    maskImage: maskImage,
                    isAspectFill: isVideoAspectFill
                )
            } else {
                Color.white
            }
        }
        .allowsHitTesting(false)
    }

    private static func color(fromRGB rgb: UInt32) -> Color {
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
