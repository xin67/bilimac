import SwiftUI

public struct DanmakuHitResult: Equatable, Sendable {
    public let entry: DanmakuEntry
    public let frame: CGRect

    public init(entry: DanmakuEntry, frame: CGRect) {
        self.entry = entry
        self.frame = frame
    }
}

@MainActor
public final class DanmakuOverlayController {
    private var scheduler = DanmakuTrackScheduler()
    private var anchorTime: Double = 0
    private var anchorWallClock: Date = Date()
    private var playbackRate: Double = 1.0
    private var isPlaying: Bool = false
    private var lastSyncedTime: Double = -1
    private var lastSyncedChangeDate: Date = .distantPast
    private var lastViewportSize: CGSize = .zero
    private var lastRenderedItems: [ActiveDanmaku] = []

    public var totalEntryCount: Int {
        scheduler.totalEntryCount
    }

    public init() {}

    public func loadEntries(_ entries: [DanmakuEntry]) {
        scheduler.loadEntries(entries)
        lastRenderedItems.removeAll()
    }

    public func mergeEntries(_ entries: [DanmakuEntry], currentTime: Double) {
        scheduler.mergeEntries(entries, currentTime: currentTime)
    }

    public func syncClock(currentTime: Double, isPlaying: Bool, playbackRate: Float) {
        let now = Date()
        let clampedTime = max(0, currentTime)
        self.playbackRate = Double(max(0.25, playbackRate))

        if !isPlaying {
            if abs(clampedTime - anchorTime) > 1.2 {
                scheduler.reset(to: clampedTime)
                lastRenderedItems.removeAll()
            }
            self.anchorTime = clampedTime
            self.anchorWallClock = now
            self.isPlaying = false
            self.lastSyncedTime = clampedTime
            self.lastSyncedChangeDate = now
            return
        }

        let timeMoved = abs(clampedTime - lastSyncedTime) > 0.005
        if timeMoved {
            if abs(clampedTime - interpolatedTime(at: now)) > 1.2 {
                scheduler.reset(to: clampedTime)
                lastRenderedItems.removeAll()
            }
            self.anchorTime = clampedTime
            self.anchorWallClock = now
            self.isPlaying = true
            self.lastSyncedTime = clampedTime
            self.lastSyncedChangeDate = now
        } else {
            if now.timeIntervalSince(lastSyncedChangeDate) > 0.35 || clampedTime <= 0.005 {
                self.isPlaying = false
                self.anchorTime = clampedTime
                self.anchorWallClock = now
            }
        }
    }

    public func reset(to time: Double) {
        let clamped = max(0, time)
        anchorTime = clamped
        anchorWallClock = Date()
        lastSyncedTime = clamped
        lastSyncedChangeDate = anchorWallClock
        scheduler.reset(to: clamped)
        lastRenderedItems.removeAll()
    }

    public func clear() {
        anchorTime = 0
        anchorWallClock = Date()
        isPlaying = false
        lastSyncedTime = -1
        lastSyncedChangeDate = .distantPast
        scheduler.clear()
        lastViewportSize = .zero
        lastRenderedItems.removeAll()
    }

    /// Hit-tests currently visible danmaku at `point` (in the overlay's local coordinate space).
    public func hitTest(at point: CGPoint, in viewportSize: CGSize) -> DanmakuHitResult? {
        let items = lastRenderedItems
        guard !items.isEmpty else { return nil }
        let width = Double(viewportSize.width > 0 ? viewportSize.width : lastViewportSize.width)
        let height = Double(viewportSize.height > 0 ? viewportSize.height : lastViewportSize.height)
        guard width > 0 else { return nil }

        let currentTime = interpolatedTime(at: Date())
        for item in items.reversed() {
            guard !item.isExpired(at: currentTime) else { continue }
            let x = item.xPosition(at: currentTime, viewportWidth: width)
            let y = item.resolvedYPosition(at: currentTime, viewportHeight: max(1, height))
            let badgeExtra = item.repeatCount > 1 ? 30.0 : 0.0
            let rect = CGRect(
                x: x,
                y: y,
                width: item.estimatedWidth + badgeExtra,
                height: max(24.0, item.fontSize * 1.35)
            )
            if rect.insetBy(dx: -8, dy: -6).contains(point) {
                return DanmakuHitResult(entry: item.entry, frame: rect)
            }
        }
        return nil
    }

    fileprivate func interpolatedTime(at date: Date) -> Double {
        guard isPlaying else { return anchorTime }
        let elapsed = max(0, date.timeIntervalSince(anchorWallClock))
        return anchorTime + elapsed * playbackRate
    }

    fileprivate func step(
        at date: Date,
        viewportSize: CGSize,
        config: DanmakuRenderConfig,
        pausedDanmakuID: Int64?
    ) -> (time: Double, items: [ActiveDanmaku]) {
        let time = interpolatedTime(at: date)
        let items = scheduler.advance(
            to: time,
            viewportSize: viewportSize,
            config: config,
            pausedDanmakuID: pausedDanmakuID
        )
        lastViewportSize = viewportSize
        lastRenderedItems = items
        return (time, items)
    }
}

public struct DanmakuOverlayView: View {
    public let controller: DanmakuOverlayController
    public let config: DanmakuRenderConfig
    public let isPlaying: Bool
    public let maskController: DanmakuPortraitMaskController?
    public let isVideoAspectFill: Bool
    public let selectedDanmakuID: Int64?

    public init(
        controller: DanmakuOverlayController,
        config: DanmakuRenderConfig,
        isPlaying: Bool,
        maskController: DanmakuPortraitMaskController? = nil,
        isVideoAspectFill: Bool = false,
        selectedDanmakuID: Int64? = nil
    ) {
        self.controller = controller
        self.config = config
        self.isPlaying = isPlaying
        self.maskController = maskController
        self.isVideoAspectFill = isVideoAspectFill
        self.selectedDanmakuID = selectedDanmakuID
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying || !config.isEnabled)) { timeline in
            Canvas { context, size in
                guard config.isEnabled, size.width > 0, size.height > 0 else { return }

                let snapshot = controller.step(
                    at: timeline.date,
                    viewportSize: size,
                    config: config,
                    pausedDanmakuID: selectedDanmakuID
                )
                guard !snapshot.items.isEmpty else { return }

                let viewportWidth = Double(size.width)
                let viewportHeight = Double(size.height)
                let shadowColor = Color.black.opacity(0.75)

                for item in snapshot.items {
                    let x = item.xPosition(at: snapshot.time, viewportWidth: viewportWidth)
                    let y = item.resolvedYPosition(at: snapshot.time, viewportHeight: viewportHeight)
                    let alpha = item.resolvedAlpha(at: snapshot.time)
                    let font = Font.system(size: item.fontSize, weight: .semibold)
                    let displayText = item.repeatCount > 1
                        ? "\(item.entry.text) ×\(item.repeatCount)"
                        : item.entry.text
                    let extraWidth = item.repeatCount > 1 ? 30.0 : 0.0

                    context.drawLayer { layerCtx in
                        layerCtx.opacity = config.opacity * alpha

                        if let spec = item.entry.advancedSpec, abs(spec.rotationZ) > 0.01 {
                            layerCtx.translateBy(x: x, y: y)
                            layerCtx.rotate(by: .degrees(spec.rotationZ))
                            layerCtx.translateBy(x: -x, y: -y)
                        }

                        if let selectedID = selectedDanmakuID, item.entry.id == selectedID {
                            let pillRect = CGRect(
                                x: x - 6,
                                y: y - 3,
                                width: item.estimatedWidth + extraWidth + 12,
                                height: max(24.0, item.fontSize * 1.35) + 4
                            )
                            let pillPath = Path(roundedRect: pillRect, cornerRadius: 8)
                            layerCtx.fill(pillPath, with: .color(Color.accentColor.opacity(0.28)))
                            layerCtx.stroke(pillPath, with: .color(Color.accentColor.opacity(0.95)), lineWidth: 1.4)
                        }

                        let shadowText = Text(displayText)
                            .font(font)
                            .foregroundColor(shadowColor)
                        layerCtx.draw(layerCtx.resolve(shadowText), at: CGPoint(x: x + 1, y: y + 1), anchor: .topLeading)

                        if item.entry.isColorful {
                            let mainText = Text(displayText)
                                .font(font)
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 1.0, green: 0.42, blue: 0.65),
                                            Color(red: 1.0, green: 0.78, blue: 0.32),
                                            Color(red: 0.40, green: 0.80, blue: 1.0),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                            layerCtx.draw(layerCtx.resolve(mainText), at: CGPoint(x: x, y: y), anchor: .topLeading)
                        } else {
                            let mainText = Text(displayText)
                                .font(font)
                                .foregroundColor(Self.color(fromRGB: item.entry.colorRGB))
                            layerCtx.draw(layerCtx.resolve(mainText), at: CGPoint(x: x, y: y), anchor: .topLeading)
                        }
                    }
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
