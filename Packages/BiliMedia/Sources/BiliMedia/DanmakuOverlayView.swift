import AppKit
import CoreGraphics
import CoreText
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

private final class DanmakuSpriteEntry: @unchecked Sendable {
    let cgImage: CGImage
    let logicalSize: CGSize
    let scale: CGFloat

    init(cgImage: CGImage, logicalSize: CGSize, scale: CGFloat) {
        self.cgImage = cgImage
        self.logicalSize = logicalSize
        self.scale = scale
    }
}

@MainActor
private final class DanmakuSpriteCache {
    static let shared = DanmakuSpriteCache()
    private let cache = NSCache<NSString, DanmakuSpriteEntry>()

    private init() {
        cache.countLimit = 240
        cache.totalCostLimit = 32 * 1024 * 1024 // 32 MB 字节上限，防止超长/大字号弹幕膨胀内存
    }

    func sprite(
        text: String,
        fontSize: Double,
        colorRGB: UInt32,
        isColorful: Bool,
        scale: CGFloat
    ) -> DanmakuSpriteEntry? {
        let clampedScale = max(1.0, min(3.0, scale.rounded()))
        let quantizedSize = Int((fontSize * 2.0).rounded())
        let key = "\(text)|\(quantizedSize)|\(isColorful ? -1 : Int(colorRGB))|\(Int(clampedScale))" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }

        let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, CGFloat(fontSize), nil)
        let shadowAttr: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black.withAlphaComponent(0.75),
        ]
        let shadowLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: shadowAttr))

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawWidth = CGFloat(CTLineGetTypographicBounds(shadowLine, &ascent, &descent, &leading))
        guard rawWidth > 0 else { return nil }

        let padX: CGFloat = 2
        let padY: CGFloat = 2
        let logicalWidth = ceil(rawWidth) + padX * 2 + 2
        let logicalHeight = ceil(ascent + descent) + padY * 2 + 2
        let pixelWidth = max(1, Int(ceil(logicalWidth * clampedScale)))
        let pixelHeight = max(1, Int(ceil(logicalHeight * clampedScale)))

        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }

        ctx.scaleBy(x: clampedScale, y: clampedScale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)

        let baselineY = padY + descent + 1

        ctx.textPosition = CGPoint(x: padX + 1, y: baselineY - 1)
        CTLineDraw(shadowLine, ctx)

        if isColorful {
            let whiteAttr: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white,
            ]
            let mainLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: whiteAttr))
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.textPosition = CGPoint(x: padX, y: baselineY)
            CTLineDraw(mainLine, ctx)
            ctx.setBlendMode(.sourceIn)
            let colors = [
                CGColor(srgbRed: 1.0, green: 0.42, blue: 0.65, alpha: 1.0),
                CGColor(srgbRed: 1.0, green: 0.78, blue: 0.32, alpha: 1.0),
                CGColor(srgbRed: 0.40, green: 0.80, blue: 1.0, alpha: 1.0),
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.5, 1]) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: padX, y: 0),
                    end: CGPoint(x: padX + rawWidth, y: 0),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        } else {
            let r = CGFloat((colorRGB >> 16) & 0xFF) / 255.0
            let g = CGFloat((colorRGB >> 8) & 0xFF) / 255.0
            let b = CGFloat(colorRGB & 0xFF) / 255.0
            let mainAttr: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0),
            ]
            let mainLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: mainAttr))
            ctx.textPosition = CGPoint(x: padX, y: baselineY)
            CTLineDraw(mainLine, ctx)
        }

        guard let cgImage = ctx.makeImage() else { return nil }
        let entry = DanmakuSpriteEntry(
            cgImage: cgImage,
            logicalSize: CGSize(width: logicalWidth, height: logicalHeight),
            scale: clampedScale
        )
        let byteCost = max(1, cgImage.bytesPerRow * cgImage.height)
        cache.setObject(entry, forKey: key, cost: byteCost)
        return entry
    }
}

public struct DanmakuOverlayView: View {
    @Environment(\.displayScale) private var displayScale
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
        let _ = maskController?.maskVersion
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying || !config.isEnabled)) { timeline in
            Canvas { context, size in
                let _ = maskController?.maskVersion
                guard config.isEnabled, size.width > 0, size.height > 0 else { return }

                let snapshot = controller.step(
                    at: timeline.date,
                    viewportSize: size,
                    config: config,
                    pausedDanmakuID: selectedDanmakuID
                )
                guard !snapshot.items.isEmpty else { return }

                if let maskImage = maskController?.currentMaskImage {
                    context.drawLayer { layerCtx in
                        drawDanmakuItems(snapshot.items, at: snapshot.time, into: &layerCtx, size: size)
                        applyPortraitMask(maskImage, into: &layerCtx, size: size)
                    }
                } else {
                    var mutableCtx = context
                    drawDanmakuItems(snapshot.items, at: snapshot.time, into: &mutableCtx, size: size)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func drawDanmakuItems(
        _ items: [ActiveDanmaku],
        at time: Double,
        into context: inout GraphicsContext,
        size: CGSize
    ) {
        let viewportWidth = Double(size.width)
        let viewportHeight = Double(size.height)
        let spriteCache = DanmakuSpriteCache.shared
        let scale = displayScale

        for item in items {
            let x = item.xPosition(at: time, viewportWidth: viewportWidth)
            let y = item.resolvedYPosition(at: time, viewportHeight: viewportHeight)
            let alpha = item.resolvedAlpha(at: time)
            let itemOpacity = config.opacity * alpha
            guard itemOpacity > 0.005 else { continue }

            let displayText = item.repeatCount > 1
                ? "\(item.entry.text) ×\(item.repeatCount)"
                : item.entry.text
            let extraWidth = item.repeatCount > 1 ? 30.0 : 0.0
            let rotationZ = item.entry.advancedSpec?.rotationZ ?? 0
            let needsTransform = abs(rotationZ) > 0.01

            if needsTransform {
                context.drawLayer { layerCtx in
                    layerCtx.opacity = itemOpacity
                    layerCtx.translateBy(x: x, y: y)
                    layerCtx.rotate(by: .degrees(rotationZ))
                    layerCtx.translateBy(x: -x, y: -y)
                    drawSingleItem(
                        item,
                        displayText: displayText,
                        extraWidth: extraWidth,
                        x: x,
                        y: y,
                        spriteCache: spriteCache,
                        scale: scale,
                        into: &layerCtx
                    )
                }
            } else {
                context.opacity = itemOpacity
                drawSingleItem(
                    item,
                    displayText: displayText,
                    extraWidth: extraWidth,
                    x: x,
                    y: y,
                    spriteCache: spriteCache,
                    scale: scale,
                    into: &context
                )
            }
        }
        context.opacity = 1.0
    }

    private func drawSingleItem(
        _ item: ActiveDanmaku,
        displayText: String,
        extraWidth: Double,
        x: Double,
        y: Double,
        spriteCache: DanmakuSpriteCache,
        scale: CGFloat,
        into context: inout GraphicsContext
    ) {
        if let selectedID = selectedDanmakuID, item.entry.id == selectedID {
            let pillRect = CGRect(
                x: x - 6,
                y: y - 3,
                width: item.estimatedWidth + extraWidth + 12,
                height: max(24.0, item.fontSize * 1.35) + 4
            )
            let pillPath = Path(roundedRect: pillRect, cornerRadius: 8)
            context.fill(pillPath, with: .color(Color.accentColor.opacity(0.28)))
            context.stroke(pillPath, with: .color(Color.accentColor.opacity(0.95)), lineWidth: 1.4)
        }

        if let sprite = spriteCache.sprite(
            text: displayText,
            fontSize: item.fontSize,
            colorRGB: item.entry.colorRGB,
            isColorful: item.entry.isColorful,
            scale: scale
        ) {
            let resolved = context.resolve(Image(decorative: sprite.cgImage, scale: sprite.scale))
            context.draw(resolved, at: CGPoint(x: x - 2, y: y - 2), anchor: .topLeading)
        }
    }

    private func applyPortraitMask(
        _ maskImage: CGImage,
        into context: inout GraphicsContext,
        size: CGSize
    ) {
        let imgW = CGFloat(maskImage.width)
        let imgH = CGFloat(maskImage.height)
        guard imgW > 0, imgH > 0 else { return }

        let videoRect = DanmakuPortraitMaskCanvas.fittedVideoRect(
            containerSize: size,
            contentAspect: imgW / imgH,
            isAspectFill: isVideoAspectFill
        )

        context.blendMode = .destinationIn
        if !isVideoAspectFill {
            if videoRect.minX > 0 {
                context.fill(Path(CGRect(x: 0, y: 0, width: videoRect.minX, height: size.height)), with: .color(.white))
            }
            if videoRect.maxX < size.width {
                context.fill(Path(CGRect(x: videoRect.maxX, y: 0, width: size.width - videoRect.maxX, height: size.height)), with: .color(.white))
            }
            if videoRect.minY > 0 {
                context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: videoRect.minY)), with: .color(.white))
            }
            if videoRect.maxY < size.height {
                context.fill(Path(CGRect(x: 0, y: videoRect.maxY, width: size.width, height: size.height - videoRect.maxY)), with: .color(.white))
            }
        }
        let resolved = context.resolve(Image(decorative: maskImage, scale: 1.0))
        context.draw(resolved, in: videoRect)
        context.blendMode = .normal
    }
}
