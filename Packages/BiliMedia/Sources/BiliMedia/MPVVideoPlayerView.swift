import AppKit
import CoreFoundation
import CoreVideo
import IOSurface
import OpenGL.GL3
import QuartzCore
import SwiftUI

private func mpvGetOpenGLProcAddress(
    _ ctx: UnsafeMutableRawPointer?,
    _ name: UnsafePointer<CChar>?
) -> UnsafeMutableRawPointer? {
    guard let name else { return nil }
    let symbolName = String(cString: name)
    guard let cfName = CFStringCreateWithCString(
        kCFAllocatorDefault,
        symbolName,
        CFStringBuiltInEncodings.ASCII.rawValue
    ) else {
        return nil
    }
    guard let bundle = CFBundleGetBundleWithIdentifier("com.apple.opengl" as CFString) else {
        return nil
    }
    return CFBundleGetFunctionPointerForName(bundle, cfName)
}

private struct SendableIOSurfaceBox: @unchecked Sendable {
    let surface: IOSurfaceRef
}

/// Heap-allocated callback token owned by `MPVOffscreenRenderer` for the exact lifetime of a
/// `mpv_render_context`. Invalidated before `mpv_render_context_free` and released only after
/// `mpv_render_context_free` returns, so libmpv's background VO thread can never dereference
/// a deallocated renderer.
private final class MPVRenderCallbackBox: @unchecked Sendable {
    private let lock = NSLock()
    private weak var renderer: MPVOffscreenRenderer?

    init(renderer: MPVOffscreenRenderer) {
        self.renderer = renderer
    }

    func invalidate() {
        lock.lock()
        renderer = nil
        lock.unlock()
    }

    func notify() {
        lock.lock()
        let target = renderer
        lock.unlock()
        target?.scheduleFrameRender()
    }
}

private func mpvRenderUpdateTrampoline(_ ctx: UnsafeMutableRawPointer?) {
    guard let ctx else { return }
    let box = Unmanaged<MPVRenderCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
    box.notify()
}

/// Offscreen OpenGL + IOSurface double-buffered renderer for libmpv (`vo=libmpv`).
///
/// Matches PiliPlus / media_kit's macOS rendering architecture:
/// - Owns one standalone offscreen `CGLContextObj` and one `mpv_render_context` that are
///   completely decoupled from any `NSWindow` or `CAOpenGLLayer`.
/// - Renders each frame into a ping-pong pair of GPU-backed `IOSurface` FBOs and publishes
///   the completed `IOSurface` directly to a plain `CALayer.contents` (zero-copy WindowServer
///   compositing).
/// - Because no `CAOpenGLLayer` is ever moved across windows, windowed <-> borderless fullscreen
///   <-> native macOS Space fullscreen transitions never drop frames, go black, or crash.
private final class MPVOffscreenRenderer: @unchecked Sendable {
    private struct RenderSlot {
        let surface: IOSurfaceRef
        let texture: GLuint
        let fbo: GLuint
        let width: Int
        let height: Int
    }

    private let renderQueue = DispatchQueue(label: "com.bilimac.mpv.offscreen-render", qos: .userInteractive)
    private let stateLock = NSLock()

    private var cglPixelFormat: CGLPixelFormatObj?
    private var cglContext: CGLContextObj?
    private var libraryRef: MPVLoadedLibrary?
    private var renderContextRef: OpaquePointer?
    private var callbackBox: MPVRenderCallbackBox?
    private var slots: [RenderSlot] = []
    private var nextSlotIndex = 0

    private var targetWidth: Int = 1920
    private var targetHeight: Int = 1080
    private var renderPending = false
    private var forceRenderPending = false
    private var isDetaching = false

    private let onSurfaceReady: @Sendable (SendableIOSurfaceBox) -> Void

    init(onSurfaceReady: @escaping @Sendable (SendableIOSurfaceBox) -> Void) {
        self.onSurfaceReady = onSurfaceReady
    }

    deinit {
        detachRenderContext()
    }

    func updateTargetPixelSize(width: Int, height: Int) {
        let clampedW = max(64, min(3840, width))
        let clampedH = max(64, min(2160, height))
        stateLock.lock()
        let changed = (clampedW != targetWidth || clampedH != targetHeight)
        targetWidth = clampedW
        targetHeight = clampedH
        let active = !isDetaching && renderContextRef != nil
        stateLock.unlock()

        if changed && active {
            scheduleFrameRender(force: true)
        }
    }

    func attach(library: MPVLoadedLibrary, handle: OpaquePointer) {
        detachRenderContext()

        renderQueue.sync {
            stateLock.lock()
            isDetaching = false
            stateLock.unlock()

            guard ensureCGLContext(), let cglCtx = cglContext,
                  let createFn = library.mpvRenderContextCreate else {
                return
            }

            CGLSetCurrentContext(cglCtx)
            defer { CGLSetCurrentContext(nil) }

            var apiType = Array("opengl".utf8CString)
            var glInitParams = MPVOpenGLInitParams(
                getProcAddress: mpvGetOpenGLProcAddress,
                getProcAddressCtx: nil
            )
            var createdCtx: OpaquePointer?

            let status: Int32 = apiType.withUnsafeMutableBufferPointer { apiBuf in
                withUnsafeMutablePointer(to: &glInitParams) { glParamsPtr in
                    var params: [MPVRenderParam] = [
                        MPVRenderParam(
                            type: MPVRenderParamType.apiType,
                            data: UnsafeMutableRawPointer(apiBuf.baseAddress)
                        ),
                        MPVRenderParam(
                            type: MPVRenderParamType.openglInitParams,
                            data: UnsafeMutableRawPointer(glParamsPtr)
                        ),
                        MPVRenderParam(
                            type: MPVRenderParamType.invalid,
                            data: nil
                        ),
                    ]
                    return params.withUnsafeMutableBufferPointer { paramsBuf in
                        createFn(&createdCtx, handle, paramsBuf.baseAddress)
                    }
                }
            }

            guard status >= 0, let createdCtx else {
                return
            }

            let newBox = MPVRenderCallbackBox(renderer: self)

            stateLock.lock()
            libraryRef = library
            renderContextRef = createdCtx
            callbackBox = newBox
            renderPending = false
            stateLock.unlock()

            library.mpvRenderContextSetUpdateCallback?(
                createdCtx,
                mpvRenderUpdateTrampoline,
                Unmanaged.passUnretained(newBox).toOpaque()
            )
        }

        scheduleFrameRender(force: true)
    }

    func detachRenderContext() {
        stateLock.lock()
        isDetaching = true
        let oldBox = callbackBox
        stateLock.unlock()

        oldBox?.invalidate()

        renderQueue.sync {
            stateLock.lock()
            let renderCtx = renderContextRef
            let lib = libraryRef
            let boxToRelease = callbackBox
            renderContextRef = nil
            libraryRef = nil
            callbackBox = nil
            renderPending = false
            forceRenderPending = false
            stateLock.unlock()

            boxToRelease?.invalidate()

            if let cglCtx = cglContext {
                CGLSetCurrentContext(cglCtx)
                if let renderCtx, let lib {
                    lib.mpvRenderContextSetUpdateCallback?(renderCtx, nil, nil)
                    lib.mpvRenderContextFree?(renderCtx)
                }
                destroySlotsLocked()
                CGLSetCurrentContext(nil)
                CGLDestroyContext(cglCtx)
                cglContext = nil
            } else if let renderCtx, let lib {
                lib.mpvRenderContextSetUpdateCallback?(renderCtx, nil, nil)
                lib.mpvRenderContextFree?(renderCtx)
            }

            if let pf = cglPixelFormat {
                CGLDestroyPixelFormat(pf)
                cglPixelFormat = nil
            }
        }
    }

    func scheduleFrameRender(force: Bool = false) {
        stateLock.lock()
        if isDetaching || renderContextRef == nil {
            stateLock.unlock()
            return
        }
        if force {
            forceRenderPending = true
        }
        if renderPending {
            stateLock.unlock()
            return
        }
        renderPending = true
        stateLock.unlock()

        renderQueue.async { [weak self] in
            self?.renderNextFrameOnQueue()
        }
    }

    private func renderNextFrameOnQueue() {
        stateLock.lock()
        renderPending = false
        let shouldForce = forceRenderPending
        forceRenderPending = false
        guard !isDetaching,
              let renderCtx = renderContextRef,
              let lib = libraryRef,
              let renderFn = lib.mpvRenderContextRender else {
            stateLock.unlock()
            return
        }
        let width = targetWidth
        let height = targetHeight
        stateLock.unlock()

        guard let cglCtx = cglContext else { return }

        CGLSetCurrentContext(cglCtx)
        defer { CGLSetCurrentContext(nil) }

        let updateFlags = lib.mpvRenderContextUpdate?(renderCtx) ?? 0
        guard (updateFlags & 1) != 0 || shouldForce else {
            return
        }

        guard ensureSlotsLocked(width: width, height: height), !slots.isEmpty else {
            return
        }

        let slot = slots[nextSlotIndex]
        nextSlotIndex = (nextSlotIndex + 1) % slots.count

        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), slot.fbo)
        glViewport(0, 0, GLsizei(slot.width), GLsizei(slot.height))

        var fboStruct = MPVOpenGLFBO(
            fbo: GLint(slot.fbo),
            w: GLint(slot.width),
            h: GLint(slot.height),
            internalFormat: 0
        )
        var flipY: Int32 = 0
        var blockForTargetTime: Int32 = 0

        withUnsafeMutablePointer(to: &fboStruct) { fboPtr in
            withUnsafeMutablePointer(to: &flipY) { flipPtr in
                withUnsafeMutablePointer(to: &blockForTargetTime) { blockPtr in
                    var params: [MPVRenderParam] = [
                        MPVRenderParam(
                            type: MPVRenderParamType.openglFBO,
                            data: UnsafeMutableRawPointer(fboPtr)
                        ),
                        MPVRenderParam(
                            type: MPVRenderParamType.flipY,
                            data: UnsafeMutableRawPointer(flipPtr)
                        ),
                        MPVRenderParam(
                            type: MPVRenderParamType.blockForTargetTime,
                            data: UnsafeMutableRawPointer(blockPtr)
                        ),
                        MPVRenderParam(
                            type: MPVRenderParamType.invalid,
                            data: nil
                        ),
                    ]
                    _ = params.withUnsafeMutableBufferPointer { buf in
                        renderFn(renderCtx, buf.baseAddress)
                    }
                }
            }
        }

        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
        glFinish()

        onSurfaceReady(SendableIOSurfaceBox(surface: slot.surface))
    }

    private func ensureCGLContext() -> Bool {
        if cglContext != nil { return true }

        let preferred: [CGLPixelFormatAttribute] = [
            kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(kCGLOGLPVersion_3_2_Core.rawValue),
            kCGLPFAAccelerated,
            kCGLPFAAllowOfflineRenderers,
            kCGLPFASupportsAutomaticGraphicsSwitching,
            CGLPixelFormatAttribute(0),
        ]
        var pf: CGLPixelFormatObj?
        var numFormats: GLint = 0
        if CGLChoosePixelFormat(preferred, &pf, &numFormats) != kCGLNoError || pf == nil {
            let fallback: [CGLPixelFormatAttribute] = [
                kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(kCGLOGLPVersion_3_2_Core.rawValue),
                CGLPixelFormatAttribute(0),
            ]
            guard CGLChoosePixelFormat(fallback, &pf, &numFormats) == kCGLNoError, pf != nil else {
                return false
            }
        }

        var ctx: CGLContextObj?
        guard CGLCreateContext(pf!, nil, &ctx) == kCGLNoError, let ctx else {
            CGLDestroyPixelFormat(pf!)
            return false
        }

        cglPixelFormat = pf
        cglContext = ctx
        return true
    }

    private func ensureSlotsLocked(width: Int, height: Int) -> Bool {
        if let first = slots.first, first.width == width, first.height == height {
            return true
        }

        destroySlotsLocked()

        guard let cglCtx = cglContext else { return false }

        var created: [RenderSlot] = []
        created.reserveCapacity(3)

        for _ in 0..<3 {
            let props: [CFString: Any] = [
                kIOSurfaceWidth: width,
                kIOSurfaceHeight: height,
                kIOSurfaceBytesPerElement: 4,
                kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA,
            ]
            guard let surface = IOSurfaceCreate(props as CFDictionary) else {
                destroySlotsLocked(extra: created)
                return false
            }

            var texture: GLuint = 0
            glGenTextures(1, &texture)
            glBindTexture(GLenum(GL_TEXTURE_RECTANGLE), texture)
            glTexParameteri(GLenum(GL_TEXTURE_RECTANGLE), GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR)
            glTexParameteri(GLenum(GL_TEXTURE_RECTANGLE), GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
            glTexParameteri(GLenum(GL_TEXTURE_RECTANGLE), GLenum(GL_TEXTURE_WRAP_S), GL_CLAMP_TO_EDGE)
            glTexParameteri(GLenum(GL_TEXTURE_RECTANGLE), GLenum(GL_TEXTURE_WRAP_T), GL_CLAMP_TO_EDGE)

            let bindErr = CGLTexImageIOSurface2D(
                cglCtx,
                GLenum(GL_TEXTURE_RECTANGLE),
                GLenum(GL_RGBA),
                GLsizei(width),
                GLsizei(height),
                GLenum(GL_BGRA),
                GLenum(GL_UNSIGNED_INT_8_8_8_8_REV),
                surface,
                0
            )
            glBindTexture(GLenum(GL_TEXTURE_RECTANGLE), 0)

            guard bindErr == kCGLNoError else {
                glDeleteTextures(1, &texture)
                destroySlotsLocked(extra: created)
                return false
            }

            var fbo: GLuint = 0
            glGenFramebuffers(1, &fbo)
            glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo)
            glFramebufferTexture2D(
                GLenum(GL_FRAMEBUFFER),
                GLenum(GL_COLOR_ATTACHMENT0),
                GLenum(GL_TEXTURE_RECTANGLE),
                texture,
                0
            )
            let fboStatus = glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER))
            glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)

            guard fboStatus == GLenum(GL_FRAMEBUFFER_COMPLETE) else {
                glDeleteFramebuffers(1, &fbo)
                glDeleteTextures(1, &texture)
                destroySlotsLocked(extra: created)
                return false
            }

            created.append(RenderSlot(
                surface: surface,
                texture: texture,
                fbo: fbo,
                width: width,
                height: height
            ))
        }

        slots = created
        nextSlotIndex = 0
        return true
    }

    private func destroySlotsLocked(extra: [RenderSlot] = []) {
        let all = slots + extra
        slots.removeAll()
        nextSlotIndex = 0
        for slot in all {
            var fbo = slot.fbo
            var tex = slot.texture
            glDeleteFramebuffers(1, &fbo)
            glDeleteTextures(1, &tex)
        }
    }
}

public final class MPVMetalHostNSView: NSView {
    private let displayLayer = CALayer()
    private var renderer: MPVOffscreenRenderer?
    private var latestSurface: IOSurfaceRef?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureBacking()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureBacking()
    }

    public override func makeBackingLayer() -> CALayer {
        displayLayer
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateRenderTargetSize()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateRenderTargetSize()
        if let latestSurface {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            displayLayer.contents = latestSurface
            CATransaction.commit()
        }
        renderer?.scheduleFrameRender(force: true)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncDisplayLayerFrame()
        updateRenderTargetSize()
    }

    public override func layout() {
        super.layout()
        syncDisplayLayerFrame()
        updateRenderTargetSize()
    }

    public var hostViewID: Int64 {
        Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())))
    }

    public func attach(library: MPVLoadedLibrary, handle: OpaquePointer) {
        updateRenderTargetSize()
        renderer?.attach(library: library, handle: handle)
    }

    public func detachRenderContext() {
        renderer?.detachRenderContext()
        latestSurface = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.contents = nil
        CATransaction.commit()
    }

    public func requestRedraw() {
        if let latestSurface {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            displayLayer.contents = latestSurface
            CATransaction.commit()
        }
        renderer?.scheduleFrameRender(force: true)
    }

    private func configureBacking() {
        displayLayer.isOpaque = true
        displayLayer.backgroundColor = NSColor.black.cgColor
        displayLayer.contentsGravity = .resizeAspect
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize

        renderer = MPVOffscreenRenderer { [weak self] box in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.latestSurface = box.surface
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.displayLayer.contents = box.surface
                CATransaction.commit()
            }
        }
    }

    private func syncDisplayLayerFrame() {
        if displayLayer.frame != bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            displayLayer.frame = bounds
            CATransaction.commit()
        }
    }

    private func updateRenderTargetSize() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        displayLayer.contentsScale = scale
        let pixelW = Int((bounds.width * scale).rounded())
        let pixelH = Int((bounds.height * scale).rounded())
        guard pixelW >= 64, pixelH >= 64 else { return }
        renderer?.updateTargetPixelSize(width: pixelW, height: pixelH)
    }
}

public final class MPVRenderContainerNSView: NSView {
    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    public func mount(_ renderView: MPVMetalHostNSView) {
        var needsRedraw = false
        if renderView.superview !== self {
            renderView.removeFromSuperview()
            renderView.translatesAutoresizingMaskIntoConstraints = true
            renderView.autoresizingMask = [.width, .height]
            renderView.frame = bounds
            addSubview(renderView)
            needsRedraw = true
        } else if renderView.frame != bounds {
            renderView.frame = bounds
            needsRedraw = true
        }
        if needsRedraw {
            renderView.requestRedraw()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for subview in subviews {
            if subview is MPVMetalHostNSView, subview.frame != bounds {
                subview.frame = bounds
            }
            (subview as? MPVMetalHostNSView)?.requestRedraw()
        }
    }

    public override func layout() {
        super.layout()
        for subview in subviews where subview is MPVMetalHostNSView {
            if subview.frame != bounds {
                subview.frame = bounds
                (subview as? MPVMetalHostNSView)?.requestRedraw()
            }
        }
    }
}

public struct MPVVideoPlayerView: NSViewRepresentable {
    public let engine: MPVPlaybackEngine
    public let isFullscreen: Bool

    public final class Coordinator {
        weak var engine: MPVPlaybackEngine?

        init(engine: MPVPlaybackEngine) {
            self.engine = engine
        }
    }

    public init(engine: MPVPlaybackEngine, isFullscreen: Bool = false) {
        self.engine = engine
        self.isFullscreen = isFullscreen
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    public func makeNSView(context: Context) -> MPVRenderContainerNSView {
        let container = MPVRenderContainerNSView(frame: .zero)
        context.coordinator.engine = engine
        engine.mountRenderHost(into: container, isFullscreen: isFullscreen)
        return container
    }

    public func updateNSView(_ nsView: MPVRenderContainerNSView, context: Context) {
        context.coordinator.engine = engine
        engine.mountRenderHost(into: nsView, isFullscreen: isFullscreen)
    }

    public static func dismantleNSView(_ nsView: MPVRenderContainerNSView, coordinator: Coordinator) {
        coordinator.engine?.unmountRenderHost(from: nsView)
    }
}
