import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
public final class MPVPlaybackEngine: PlaybackEngine {
    public let engineKind: PlaybackEngineKind = .mpv

    public private(set) var state: PlaybackState = .idle
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double = 0
    public private(set) var bufferedRanges: [ClosedRange<Double>] = []
    public private(set) var videoSize: CGSize = .zero

    public var rate: Float = 1.0 {
        didSet {
            let clamped = max(0.25, min(rate, 4.0))
            if clamped != rate {
                rate = clamped
                return
            }
            setProperty("speed", value: String(format: "%.2f", clamped))
        }
    }

    public var volume: Float = 1.0 {
        didSet {
            let clamped = max(0.0, min(volume, 1.0))
            if clamped != volume {
                volume = clamped
                return
            }
            setProperty("volume", value: String(format: "%.1f", clamped * 100.0))
        }
    }

    public var isMuted: Bool = false {
        didSet {
            setProperty("mute", value: isMuted ? "yes" : "no")
        }
    }

    public var enableHardwareDecode: Bool = true

    public var sharpenAmount: Double = 0.0 {
        didSet {
            setProperty("sharpen", value: String(format: "%.2f", sharpenAmount))
        }
    }

    public var glslShaderPaths: [String] = [] {
        didSet {
            applyGLSLShaders()
        }
    }

    public var audioDevice: String = "auto" {
        didSet {
            let trimmed = audioDevice.trimmingCharacters(in: .whitespacesAndNewlines)
            setProperty("audio-device", value: trimmed.isEmpty ? "auto" : trimmed)
        }
    }

    public var tuningOptions: MpvTuningOptions?

    nonisolated public static func discoverGLSLShaders(in directoryURL: URL) -> [String] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return entries
            .filter { $0.pathExtension.lowercased() == "glsl" }
            .map(\.path)
            .sorted()
    }

    private struct WeakRenderContainer {
        weak var view: MPVRenderContainerNSView?
        let isFullscreen: Bool
    }

    @ObservationIgnored private let customSearchPaths: [String]?
    @ObservationIgnored private var library: MPVLoadedLibrary?
    @ObservationIgnored private var mpvHandle: OpaquePointer?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private lazy var persistentRenderHostView = MPVMetalHostNSView(frame: .zero)
    @ObservationIgnored private var registeredContainers: [WeakRenderContainer] = []
    @ObservationIgnored private weak var renderHostView: MPVMetalHostNSView?
    @ObservationIgnored private var renderHostID: Int64 = 0
    @ObservationIgnored private var hasLoadedCurrentFile = false
    @ObservationIgnored private var desiredPlaying = false

    public var isRenderHostAttached: Bool {
        renderHostID != 0
    }

    public func requestRedraw() {
        renderHostView?.requestRedraw()
    }

    public init(searchPaths: [String]? = nil) {
        self.customSearchPaths = searchPaths
    }

    /// Registers `container` as an active mount target and reparents the single persistent
    /// `MPVMetalHostNSView` into the highest-priority active container (fullscreen always takes
    /// precedence over a dying inline container during SwiftUI transition ticks).
    public func mountRenderHost(into container: MPVRenderContainerNSView, isFullscreen: Bool = false) {
        registeredContainers.removeAll { $0.view == nil }
        if let existingIdx = registeredContainers.firstIndex(where: { $0.view === container }) {
            if registeredContainers[existingIdx].isFullscreen != isFullscreen {
                registeredContainers[existingIdx] = WeakRenderContainer(view: container, isFullscreen: isFullscreen)
            }
        } else {
            registeredContainers.append(WeakRenderContainer(view: container, isFullscreen: isFullscreen))
        }
        syncActiveRenderContainer()
    }

    /// Unregisters `container` when SwiftUI dismantles it and immediately hands the persistent
    /// render host to the next highest-priority live container (if any), keeping `mpv_render_context`
    /// alive across windowed <-> fullscreen transitions with zero black frames.
    public func unmountRenderHost(from container: MPVRenderContainerNSView) {
        registeredContainers.removeAll { $0.view == nil || $0.view === container }
        syncActiveRenderContainer()
    }

    private func syncActiveRenderContainer() {
        registeredContainers.removeAll { $0.view == nil }
        let target = registeredContainers.last(where: { $0.isFullscreen && $0.view != nil })?.view
            ?? registeredContainers.last(where: { $0.view != nil })?.view

        let host = persistentRenderHostView
        if let target {
            target.mount(host)
            if renderHostView !== host || renderHostID != host.hostViewID {
                attachRenderHost(host)
            }
        } else if host.superview != nil {
            host.removeFromSuperview()
        }
    }

    public func attachRenderHost(_ view: MPVMetalHostNSView?) {
        let newID = view?.hostViewID ?? 0
        guard renderHostID != newID else { return }

        renderHostView?.detachRenderContext()
        renderHostView = view
        renderHostID = newID

        if let view, let library, let mpvHandle {
            view.attach(library: library, handle: mpvHandle)
        }
    }

    public func attachRenderHostID(_ hostID: Int64) {
        renderHostID = hostID
    }

    public func detachRenderHost() {
        renderHostView?.detachRenderContext()
        renderHostView = nil
        renderHostID = 0
    }

    public func detachRenderHost(ifMatching hostID: Int64) {
        if renderHostID == hostID {
            detachRenderHost()
        }
    }

    public func load(_ source: MediaPlaybackSource) async throws {
        shutdown()
        state = .loading

        // Always ensure the persistent OpenGL host view is attached before creating mpv_render_context.
        if renderHostView == nil {
            attachRenderHost(persistentRenderHostView)
        }
        guard !Task.isCancelled else {
            state = .idle
            throw CancellationError()
        }

        guard let loadedLibrary = MPVLibraryLoader.load(searchPaths: customSearchPaths) else {
            let message = "未检测到 libmpv 动态库，请运行 `brew install mpv` 安装或切换至 AVPlayer 内核。"
            state = .failed(message)
            throw BiliMediaError.mpvUnavailable(message)
        }

        guard let primaryVideoURL = source.video.urls.first else {
            let message = "Missing video URL in MediaPlaybackSource"
            state = .failed(message)
            throw BiliMediaError.invalidSource(message)
        }

        guard let handle = loadedLibrary.mpvCreate() else {
            let message = "mpv_create() returned nil"
            state = .failed(message)
            throw BiliMediaError.mpvOperationFailed(message)
        }

        library = loadedLibrary
        mpvHandle = handle

        // Strictly use `vo=libmpv` so libmpv renders via mpv_render_context inside MPVVideoPlayerView
        // and NEVER spawns a separate Cocoa window.
        let options: [(String, String)] = [
            ("vo", "libmpv"),
            ("force-window", "no"),
            ("terminal", "no"),
            ("osc", "no"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("ao", "coreaudio,avfoundation"),
            ("hwdec", enableHardwareDecode ? "auto-safe" : "no"),
            ("tone-mapping", "auto"),
            ("hdr-compute-peak", "auto"),
            ("keep-open", "yes"),
            ("cache", "yes"),
            ("video-sync", "audio"),
            ("sub-auto", "no"),
            ("referrer", source.referer.absoluteString),
            ("user-agent", source.userAgent),
        ]

        for (key, value) in options {
            _ = setOption(key, value: value)
        }

        if let tuningOptions {
            for (key, value) in tuningOptions.toMpvOptions() {
                _ = setOption(key, value: value)
            }
        }

        if source.startTime > 0 {
            _ = setOption("start", value: String(format: "%.3f", source.startTime))
        }

        let initCode = loadedLibrary.mpvInitialize(handle)
        guard initCode >= 0 else {
            let message = loadedLibrary.errorDescription(for: initCode)
            shutdown()
            state = .failed(message)
            throw BiliMediaError.mpvOperationFailed(message)
        }

        // Attach the OpenGL render context before loading media so the first video frame renders in-place.
        renderHostView?.attach(library: loadedLibrary, handle: handle)

        setProperty("volume", value: String(format: "%.1f", volume * 100.0))
        setProperty("mute", value: isMuted ? "yes" : "no")
        setProperty("speed", value: String(format: "%.2f", rate))
        let trimmedAudio = audioDevice.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAudio.isEmpty && trimmedAudio != "auto" {
            setProperty("audio-device", value: trimmedAudio)
        }
        if sharpenAmount != 0 {
            setProperty("sharpen", value: String(format: "%.2f", sharpenAmount))
        }
        applyGLSLShaders()

        // Match PiliPlus's `edl://` muxing format so separate Bilibili DASH video & audio streams
        // open atomically with identical HTTP headers and exact A/V seek synchronization.
        let loadTarget: String
        if let audioURL = source.audio?.urls.first {
            let videoStr = primaryVideoURL.absoluteString
            let audioStr = audioURL.absoluteString
            loadTarget = "edl://!no_chapters;%\(videoStr.utf8.count)%\(videoStr);!new_stream;!no_chapters;%\(audioStr.utf8.count)%\(audioStr)"
        } else {
            loadTarget = primaryVideoURL.absoluteString
        }

        let loadCode = loadedLibrary.runCommand(handle, ["loadfile", loadTarget, "replace"])
        guard loadCode >= 0 else {
            let message = loadedLibrary.errorDescription(for: loadCode)
            shutdown()
            state = .failed(message)
            throw BiliMediaError.mpvOperationFailed(message)
        }

        for subtitleURL in source.subtitleURLs {
            _ = loadedLibrary.runCommand(handle, ["sub-add", subtitleURL.absoluteString, "auto"])
        }

        hasLoadedCurrentFile = false
        desiredPlaying = false
        state = .loading
        startEventPolling()
    }

    private func applyGLSLShaders() {
        let validPaths = glslShaderPaths
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }
        setProperty("glsl-shaders", value: validPaths.joined(separator: ":"))
    }

    public func play() {
        guard mpvHandle != nil else { return }
        desiredPlaying = true
        setProperty("pause", value: "no")
        if hasLoadedCurrentFile {
            state = .playing
        } else {
            state = .loading
        }
    }

    public func pause() {
        guard mpvHandle != nil else { return }
        desiredPlaying = false
        setProperty("pause", value: "yes")
        state = .paused
    }

    public func seek(to seconds: Double) async -> Bool {
        guard let library, let handle = mpvHandle else { return false }
        let clamped = max(0, seconds)
        let code = library.runCommand(handle, ["seek", String(format: "%.3f", clamped), "absolute"])
        if code >= 0 {
            currentTime = clamped
            return true
        }
        return false
    }

    public func shutdown() {
        pollTask?.cancel()
        pollTask = nil
        hasLoadedCurrentFile = false
        desiredPlaying = false

        // Always free mpv_render_context BEFORE terminating the mpv core to prevent deadlocks.
        renderHostView?.detachRenderContext()

        let oldLibrary = library
        let oldHandle = mpvHandle
        mpvHandle = nil
        library = nil

        if let oldLibrary, let oldHandle {
            let rawPtr = UInt(bitPattern: oldHandle)
            DispatchQueue.global(qos: .userInitiated).async {
                if let ptr = OpaquePointer(bitPattern: rawPtr) {
                    oldLibrary.mpvTerminateDestroy(ptr)
                }
            }
        }

        state = .idle
        currentTime = 0
        duration = 0
        bufferedRanges = []
        videoSize = .zero
    }

    private func setOption(_ name: String, value: String) -> Int32 {
        guard let library, let handle = mpvHandle else { return -1 }
        return name.withCString { cName in
            value.withCString { cVal in
                library.mpvSetOptionString(handle, cName, cVal)
            }
        }
    }

    private func setInt64Option(_ name: String, value: Int64) -> Int32 {
        guard let library, let handle = mpvHandle else { return -1 }
        if let setOpt = library.mpvSetOption {
            var mutableValue = value
            return name.withCString { cName in
                withUnsafeMutablePointer(to: &mutableValue) { ptr in
                    setOpt(handle, cName, MPVFormat.int64, ptr)
                }
            }
        }
        return setOption(name, value: String(value))
    }

    private func setProperty(_ name: String, value: String) {
        guard let library, let handle = mpvHandle else { return }
        _ = name.withCString { cName in
            value.withCString { cVal in
                library.mpvSetPropertyString(handle, cName, cVal)
            }
        }
    }

    private func startEventPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.pollMPVState()
            }
        }
    }

    private func pollMPVState() {
        guard let library, let handle = mpvHandle else { return }

        while let event = library.pollEvent(handle, timeout: 0), event.eventID != MPVEventHeader.none {
            switch event.eventID {
            case MPVEventHeader.fileLoaded:
                hasLoadedCurrentFile = true
            case MPVEventHeader.endFile:
                if event.endFileReason == MPVEventHeader.endFileReasonError {
                    let errCode = event.endFileError ?? event.error
                    state = .failed("libmpv 播放失败：\(library.errorDescription(for: errCode))")
                } else {
                    state = .ended
                }
            case MPVEventHeader.shutdown:
                shutdown()
                return
            default:
                break
            }
        }

        if let timePos = library.getDoubleProperty(handle, name: "time-pos"), timePos.isFinite {
            let clamped = max(0, timePos)
            currentTime = clamped
            if clamped > 0.05 && !hasLoadedCurrentFile {
                hasLoadedCurrentFile = true
            }
        }
        if let dur = library.getDoubleProperty(handle, name: "duration"), dur.isFinite, dur > 0 {
            duration = dur
        }
        if let width = library.getInt64Property(handle, name: "video-params/w"),
           let height = library.getInt64Property(handle, name: "video-params/h"),
           width > 0, height > 0 {
            videoSize = CGSize(width: CGFloat(width), height: CGFloat(height))
        }

        if case .failed = state { return }
        if state == .ended { return }

        let paused = library.getFlagProperty(handle, name: "pause") ?? !desiredPlaying
        let pausedForCache = library.getFlagProperty(handle, name: "paused-for-cache") ?? false
        let coreIdle = library.getFlagProperty(handle, name: "core-idle") ?? false

        if !hasLoadedCurrentFile {
            state = paused ? .paused : .loading
        } else if paused {
            state = .paused
        } else if pausedForCache || coreIdle {
            state = .loading
        } else {
            state = .playing
        }
    }
}
