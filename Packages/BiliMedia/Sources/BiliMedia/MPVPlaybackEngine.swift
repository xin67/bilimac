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

    private let customSearchPaths: [String]?
    private var library: MPVLoadedLibrary?
    private var mpvHandle: OpaquePointer?
    private var pollTask: Task<Void, Never>?
    private var renderHostID: Int64 = 0

    public var isRenderHostAttached: Bool {
        renderHostID != 0
    }

    public init(searchPaths: [String]? = nil) {
        self.customSearchPaths = searchPaths
    }

    public func attachRenderHost(_ view: MPVMetalHostNSView?) {
        attachRenderHostID(view?.hostViewID ?? 0)
    }

    public func attachRenderHostID(_ hostID: Int64) {
        renderHostID = hostID
    }

    public func detachRenderHost() {
        renderHostID = 0
    }

    public func detachRenderHost(ifMatching hostID: Int64) {
        if renderHostID == hostID {
            renderHostID = 0
        }
    }

    public func load(_ source: MediaPlaybackSource) async throws {
        shutdown()
        state = .loading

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

        let headerFields = "Referer: \(source.referer.absoluteString),User-Agent: \(source.userAgent)"
        let voValue = renderHostID != 0 ? "gpu" : "libmpv"
        let options: [(String, String)] = [
            ("hwdec", enableHardwareDecode ? "videotoolbox" : "no"),
            ("ao", "audiounit"),
            ("vo", voValue),
            ("target-colorspace-hint", "yes"),
            ("tone-mapping", "auto"),
            ("keep-open", "yes"),
            ("cache", "yes"),
            ("video-sync", "audio"),
            ("sub-auto", "no"),
            ("http-header-fields", headerFields),
        ]

        for (key, value) in options {
            _ = setOption(key, value: value)
        }

        if let tuningOptions {
            for (key, value) in tuningOptions.toMpvOptions() {
                _ = setOption(key, value: value)
            }
        }

        if renderHostID != 0 {
            _ = setInt64Option("wid", value: renderHostID)
        }

        if source.startTime > 0 {
            _ = setOption("start", value: String(format: "%.3f", source.startTime))
        }

        if let audioURL = source.audio?.urls.first {
            _ = setOption("audio-file", value: audioURL.absoluteString)
        }

        let initCode = loadedLibrary.mpvInitialize(handle)
        guard initCode >= 0 else {
            let message = loadedLibrary.errorDescription(for: initCode)
            shutdown()
            state = .failed(message)
            throw BiliMediaError.mpvOperationFailed(message)
        }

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

        let loadCode = loadedLibrary.runCommand(handle, ["loadfile", primaryVideoURL.absoluteString, "replace"])
        guard loadCode >= 0 else {
            let message = loadedLibrary.errorDescription(for: loadCode)
            shutdown()
            state = .failed(message)
            throw BiliMediaError.mpvOperationFailed(message)
        }

        for subtitleURL in source.subtitleURLs {
            _ = loadedLibrary.runCommand(handle, ["sub-add", subtitleURL.absoluteString, "auto"])
        }

        state = .ready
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
        setProperty("pause", value: "no")
        state = .playing
    }

    public func pause() {
        guard mpvHandle != nil else { return }
        setProperty("pause", value: "yes")
        if state == .playing || state == .ready {
            state = .paused
        }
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

        if let library, let handle = mpvHandle {
            library.mpvTerminateDestroy(handle)
        }
        mpvHandle = nil
        library = nil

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
                state = .playing
            case MPVEventHeader.endFile:
                state = .ended
            case MPVEventHeader.shutdown:
                shutdown()
                return
            default:
                break
            }
        }

        if let timePos = library.getDoubleProperty(handle, name: "time-pos"), timePos.isFinite {
            currentTime = max(0, timePos)
        }
        if let dur = library.getDoubleProperty(handle, name: "duration"), dur.isFinite, dur > 0 {
            duration = dur
        }
        if let width = library.getInt64Property(handle, name: "video-params/w"),
           let height = library.getInt64Property(handle, name: "video-params/h"),
           width > 0, height > 0 {
            videoSize = CGSize(width: CGFloat(width), height: CGFloat(height))
        }
        if let paused = library.getFlagProperty(handle, name: "pause") {
            if paused && state == .playing {
                state = .paused
            } else if !paused && (state == .paused || state == .ready) {
                state = .playing
            }
        }
    }
}
