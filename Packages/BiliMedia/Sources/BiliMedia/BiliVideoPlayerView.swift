import AppKit
import AVFoundation
import AVKit
import CoreImage
import SwiftUI

public struct BiliVideoPlayerView: NSViewRepresentable {
    public let player: AVPlayer
    public let controlsStyle: AVPlayerViewControlsStyle
    public let videoGravity: AVLayerVideoGravity
    public let pipController: NativePiPController?

    public init(
        player: AVPlayer,
        controlsStyle: AVPlayerViewControlsStyle = .none,
        videoGravity: AVLayerVideoGravity = .resizeAspect,
        pipController: NativePiPController? = nil
    ) {
        self.player = player
        self.controlsStyle = controlsStyle
        self.videoGravity = videoGravity
        self.pipController = pipController
    }

    @MainActor
    public init(
        engine: AVPlayerEngine,
        controlsStyle: AVPlayerViewControlsStyle = .none,
        videoGravity: AVLayerVideoGravity = .resizeAspect,
        pipController: NativePiPController? = nil
    ) {
        self.player = engine.player
        self.controlsStyle = controlsStyle
        self.videoGravity = videoGravity
        self.pipController = pipController
    }

    public func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = controlsStyle
        view.allowsPictureInPicturePlayback = true
        view.showsFullScreenToggleButton = false
        view.videoGravity = videoGravity
        attachPiPIfPossible(in: view)
        return view
    }

    public func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        if nsView.controlsStyle != controlsStyle {
            nsView.controlsStyle = controlsStyle
        }
        if nsView.videoGravity != videoGravity {
            nsView.videoGravity = videoGravity
        }
        attachPiPIfPossible(in: nsView)
    }

    public static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player = nil
    }

    private func attachPiPIfPossible(in view: NSView) {
        guard let pipController else { return }
        if let playerLayer = Self.findPlayerLayer(in: view.layer) {
            pipController.attach(playerLayer: playerLayer)
        } else {
            for subview in view.subviews {
                if let playerLayer = Self.findPlayerLayer(in: subview.layer) {
                    pipController.attach(playerLayer: playerLayer)
                    return
                }
            }
        }
    }

    private static func findPlayerLayer(in layer: CALayer?) -> AVPlayerLayer? {
        guard let layer else { return nil }
        if let playerLayer = layer as? AVPlayerLayer {
            return playerLayer
        }
        for sub in layer.sublayers ?? [] {
            if let found = findPlayerLayer(in: sub) {
                return found
            }
        }
        return nil
    }
}

private struct UnsafeSendablePixelBuffer: @unchecked Sendable {
    let value: CVPixelBuffer
}

/// Official `AVFoundation` (`AVPlayerItemVideoOutput`) + `CoreImage` ambient video glow.
/// Samples a tiny frame at 2 fps off the main thread, applies saturation + Gaussian blur
/// at micro resolution (96×64 px) in CoreImage on a background worker, and displays the
/// pre-blurred texture with zero SwiftUI `.blur()` offscreen passes.
@MainActor
@Observable
final class VideoAmbientFrameSampler {
    var currentImage: NSImage?

    private weak var observedPlayer: AVPlayer?
    private weak var attachedItem: AVPlayerItem?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var pollTask: Task<Void, Never>?
    private var isProcessingFrame = false
    private let saturation: Double

    /// Shared stateless GPU-backed CIContext safe for background thread rendering.
    private nonisolated static let sharedCIContext = CIContext(options: [
        .cacheIntermediates: false,
        .priorityRequestLow: true,
    ])

    init(saturation: Double = 1.65) {
        self.saturation = saturation
    }

    func start(player: AVPlayer) {
        if observedPlayer === player, pollTask != nil {
            return
        }
        stop()
        observedPlayer = player
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sampleFrameIfAvailable()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        detachOutput()
        observedPlayer = nil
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

    private func sampleFrameIfAvailable() async {
        guard !isProcessingFrame,
              let player = observedPlayer,
              let item = player.currentItem,
              item.status == .readyToPlay else {
            return
        }

        // Skip redundant sampling while paused if we already have a glow frame
        if player.timeControlStatus == .paused, currentImage != nil {
            return
        }

        let output = ensureOutputAttached(to: item)
        let hostTime = CACurrentMediaTime()
        let itemTime = output.itemTime(forHostTime: hostTime)
        let primaryTime = itemTime.isValid ? itemTime : item.currentTime()
        let fallbackTime = item.currentTime()

        let pixelBuffer: CVPixelBuffer? = {
            if primaryTime.isValid,
               (output.hasNewPixelBuffer(forItemTime: primaryTime) || currentImage == nil),
               let buf = output.copyPixelBuffer(forItemTime: primaryTime, itemTimeForDisplay: nil) {
                return buf
            }
            if fallbackTime.isValid,
               (output.hasNewPixelBuffer(forItemTime: fallbackTime) || currentImage == nil),
               let buf = output.copyPixelBuffer(forItemTime: fallbackTime, itemTimeForDisplay: nil) {
                return buf
            }
            return nil
        }()
        guard let pixelBuffer else { return }

        isProcessingFrame = true
        defer { isProcessingFrame = false }

        let boxedBuffer = UnsafeSendablePixelBuffer(value: pixelBuffer)
        let sat = self.saturation

        let renderedCGImage: CGImage? = await Task.detached(priority: .utility) {
            Self.renderPreBlurredGlow(from: boxedBuffer.value, saturation: sat)
        }.value

        guard !Task.isCancelled, let cgImage = renderedCGImage else { return }
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        withAnimation(.linear(duration: 0.45)) {
            currentImage = nsImage
        }
    }

    /// Downscales to 120×68, boosts saturation, and applies a wide Gaussian blur into a 176×124
    /// padded texture off the main thread. When scaled past the player bounds (`x: 1.52, y: 1.88`),
    /// the bright blurred core aligns right at the video border and feathers smoothly outward on
    /// all 4 sides with zero hard edges and zero SwiftUI `.blur()` offscreen passes.
    private nonisolated static func renderPreBlurredGlow(
        from pixelBuffer: CVPixelBuffer,
        saturation: Double
    ) -> CGImage? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        guard extent.width > 0, extent.height > 0 else { return nil }

        let coreW: CGFloat = 120
        let coreH: CGFloat = 68
        let pad: CGFloat = 28
        let scaleX = coreW / extent.width
        let scaleY = coreH / extent.height

        let scaled = ciImage
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .cropped(to: CGRect(x: 0, y: 0, width: coreW, height: coreH))

        let saturated = scaled.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: saturation,
            kCIInputBrightnessKey: 0.05,
            kCIInputContrastKey: 1.08,
        ])

        let blurred = saturated.applyingFilter("CIGaussianBlur", parameters: [
            kCIInputRadiusKey: 14.0,
        ])

        let renderRect = CGRect(
            x: -pad,
            y: -pad,
            width: coreW + pad * 2,
            height: coreH + pad * 2
        )
        return sharedCIContext.createCGImage(blurred, from: renderRect)
    }
}

public struct BiliVideoAmbientGlowView: View {
    public let player: AVPlayer
    public var blurRadius: CGFloat
    public var saturation: Double

    @State private var sampler: VideoAmbientFrameSampler

    public init(
        player: AVPlayer,
        blurRadius: CGFloat = 48,
        saturation: Double = 1.75
    ) {
        self.player = player
        self.blurRadius = blurRadius
        self.saturation = saturation
        _sampler = State(initialValue: VideoAmbientFrameSampler(saturation: saturation))
    }

    @MainActor
    public init(
        engine: AVPlayerEngine,
        blurRadius: CGFloat = 48,
        saturation: Double = 1.75
    ) {
        self.player = engine.player
        self.blurRadius = blurRadius
        self.saturation = saturation
        _sampler = State(initialValue: VideoAmbientFrameSampler(saturation: saturation))
    }

    public var body: some View {
        Group {
            if let image = sampler.currentImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.medium)
            } else {
                Color.clear
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            sampler.start(player: player)
        }
        .onChange(of: ObjectIdentifier(player)) { _, _ in
            sampler.start(player: player)
        }
        .onDisappear {
            sampler.stop()
        }
    }
}
