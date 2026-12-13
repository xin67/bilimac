import AppKit
import QuartzCore
import SwiftUI

public final class MPVMetalHostNSView: NSView {
    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureMetalBacking()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureMetalBacking()
    }

    public override func makeBackingLayer() -> CALayer {
        let metalLayer = CAMetalLayer()
        metalLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        metalLayer.backgroundColor = NSColor.black.cgColor
        return metalLayer
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackingScale()
    }

    public var hostViewID: Int64 {
        Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())))
    }

    private func configureMetalBacking() {
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }

    private func updateBackingScale() {
        guard let metalLayer = layer as? CAMetalLayer else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
    }
}

public struct MPVVideoPlayerView: NSViewRepresentable {
    public let engine: MPVPlaybackEngine

    public final class Coordinator {
        weak var engine: MPVPlaybackEngine?
        var hostViewID: Int64 = 0

        init(engine: MPVPlaybackEngine) {
            self.engine = engine
        }
    }

    public init(engine: MPVPlaybackEngine) {
        self.engine = engine
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    public func makeNSView(context: Context) -> MPVMetalHostNSView {
        let view = MPVMetalHostNSView(frame: .zero)
        context.coordinator.engine = engine
        context.coordinator.hostViewID = view.hostViewID
        engine.attachRenderHost(view)
        return view
    }

    public func updateNSView(_ nsView: MPVMetalHostNSView, context: Context) {
        context.coordinator.engine = engine
        context.coordinator.hostViewID = nsView.hostViewID
        engine.attachRenderHost(nsView)
    }

    public static func dismantleNSView(_ nsView: MPVMetalHostNSView, coordinator: Coordinator) {
        coordinator.engine?.detachRenderHost(ifMatching: coordinator.hostViewID)
        nsView.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
    }
}
