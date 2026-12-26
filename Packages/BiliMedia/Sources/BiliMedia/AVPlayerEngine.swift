import AVFoundation
import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
public final class AVPlayerEngine: PlaybackEngine {
    public let engineKind: PlaybackEngineKind = .avplayer
    public let player: AVPlayer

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
            if state == .playing {
                player.rate = clamped
            }
        }
    }

    public var volume: Float = 1.0 {
        didSet {
            let clamped = max(0.0, min(volume, 1.0))
            if clamped != volume {
                volume = clamped
                return
            }
            player.volume = clamped
        }
    }

    public var isMuted: Bool = false {
        didSet {
            player.isMuted = isMuted
        }
    }

    private let byteFetcher: any MediaByteFetching
    private var dashBridge: DashBridge?
    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    private var durationObservation: NSKeyValueObservation?
    private var loadedRangesObservation: NSKeyValueObservation?
    private var presentationSizeObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failedToEndObserver: NSObjectProtocol?
    private var desiredPlaying: Bool = false
    private var pendingStartTime: Double = 0

    public init(byteFetcher: any MediaByteFetching = URLSessionMediaByteFetcher()) {
        self.byteFetcher = byteFetcher
        self.player = AVPlayer()
        self.player.volume = 1.0
        self.player.isMuted = false
    }

    private var loadGeneration: UInt64 = 0

    public func load(_ source: MediaPlaybackSource) async throws {
        shutdown()
        let gen = loadGeneration
        state = .loading
        pendingStartTime = max(0, source.startTime)

        var localBridge: DashBridge?
        do {
            let playerItem: AVPlayerItem
            if source.video.initializationRange != nil, source.video.indexRange != nil {
                let bridge = DashBridge(fetcher: byteFetcher)
                localBridge = bridge
                let masterURL = try await bridge.start(
                    source: source,
                    allowHDRVideoRange: AVPlayer.eligibleForHDRPlayback
                )
                guard gen == loadGeneration else {
                    bridge.close()
                    return
                }
                self.dashBridge = bridge
                let asset = AVURLAsset(url: masterURL)
                playerItem = AVPlayerItem(asset: asset)
            } else {
                guard let primaryURL = source.video.urls.first else {
                    throw BiliMediaError.invalidSource("Missing video URL in MediaPlaybackSource")
                }
                let headerFields = [
                    "Referer": source.referer.absoluteString,
                    "User-Agent": source.userAgent,
                ]
                let asset = AVURLAsset(
                    url: primaryURL,
                    options: ["AVURLAssetHTTPHeaderFieldsKey": headerFields]
                )
                playerItem = AVPlayerItem(asset: asset)
            }

            guard gen == loadGeneration else {
                localBridge?.close()
                return
            }
            playerItem.preferredForwardBufferDuration = 20.0
            playerItem.canUseNetworkResourcesForLiveStreamingWhilePaused = true

            installObservers(for: playerItem, generation: gen)
            player.automaticallyWaitsToMinimizeStalling = true
            player.replaceCurrentItem(with: playerItem)
            player.volume = volume
            player.isMuted = isMuted

            if pendingStartTime > 0 && playerItem.status == .readyToPlay {
                let target = pendingStartTime
                pendingStartTime = 0
                _ = await seek(to: target)
            }
        } catch {
            localBridge?.close()
            if gen == loadGeneration {
                dashBridge?.close()
                dashBridge = nil
                pendingStartTime = 0
                state = .failed(error.localizedDescription)
            }
            throw error
        }
    }

    public func play() {
        guard let item = player.currentItem else { return }
        desiredPlaying = true
        if state == .ended {
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = 0
        }
        if item.status == .readyToPlay && pendingStartTime <= 0 {
            player.play()
            player.rate = rate
            state = .playing
        } else {
            // Item is still preparing or waiting to seek to startTime;
            // request playback now and re-assert once `.readyToPlay` fires.
            player.play()
            player.rate = rate
            state = .loading
        }
    }

    public func pause() {
        desiredPlaying = false
        player.pause()
        if state == .playing || state == .ready || state == .loading {
            state = .paused
        }
    }

    public func seek(to seconds: Double) async -> Bool {
        guard let targetItem = player.currentItem else { return false }
        let gen = loadGeneration
        let clamped = max(0, seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        let completed = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        guard gen == loadGeneration, player.currentItem === targetItem else { return false }
        if completed {
            currentTime = clamped
            if state == .ended {
                state = .paused
            }
        }
        return completed
    }

    public func shutdown() {
        loadGeneration &+= 1
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }

        statusObservation?.invalidate()
        statusObservation = nil
        durationObservation?.invalidate()
        durationObservation = nil
        loadedRangesObservation?.invalidate()
        loadedRangesObservation = nil
        presentationSizeObservation?.invalidate()
        presentationSizeObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil

        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failedToEndObserver {
            NotificationCenter.default.removeObserver(failedToEndObserver)
            self.failedToEndObserver = nil
        }

        player.pause()
        player.replaceCurrentItem(with: nil)

        dashBridge?.close()
        dashBridge = nil

        desiredPlaying = false
        pendingStartTime = 0
        state = .idle
        currentTime = 0
        duration = 0
        bufferedRanges = []
        videoSize = .zero
    }

    private func installObservers(for item: AVPlayerItem, generation: UInt64) {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak item] time in
            Task { @MainActor [weak self] in
                guard let self, let item, self.loadGeneration == generation, self.player.currentItem === item else { return }
                let secs = time.seconds
                if secs.isFinite && secs >= 0 {
                    self.currentTime = secs
                }
            }
        }

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            let itemStatus = observedItem.status
            let itemErrorMessage = Self.describePlayerItemError(observedItem, fallbackError: observedItem.error)
            Task { @MainActor [weak self, weak observedItem] in
                guard let self, let observedItem, self.loadGeneration == generation, self.player.currentItem === observedItem else { return }
                switch itemStatus {
                case .readyToPlay:
                    if self.pendingStartTime > 0 {
                        let target = self.pendingStartTime
                        self.pendingStartTime = 0
                        let shouldPlay = self.desiredPlaying
                        Task { @MainActor [weak self, weak observedItem] in
                            guard let self, let observedItem, self.loadGeneration == generation, self.player.currentItem === observedItem else { return }
                            _ = await self.seek(to: target)
                            guard self.loadGeneration == generation, self.player.currentItem === observedItem else { return }
                            if shouldPlay && self.desiredPlaying {
                                self.player.play()
                                self.player.rate = self.rate
                                self.state = .playing
                            } else if self.state == .loading || self.state == .idle {
                                self.state = .ready
                            }
                        }
                    } else if self.desiredPlaying {
                        self.player.play()
                        self.player.rate = self.rate
                        self.state = .playing
                    } else if self.state == .loading || self.state == .idle {
                        self.state = .ready
                    }
                case .failed:
                    self.state = .failed(itemErrorMessage ?? "AVPlayerItem failed to load")
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        durationObservation = item.observe(\.duration, options: [.initial, .new]) { [weak self] observedItem, _ in
            let secs = observedItem.duration.seconds
            Task { @MainActor [weak self, weak observedItem] in
                guard let self, let observedItem, self.loadGeneration == generation, self.player.currentItem === observedItem else { return }
                if secs.isFinite && secs > 0 {
                    self.duration = secs
                }
            }
        }

        loadedRangesObservation = item.observe(\.loadedTimeRanges, options: [.initial, .new]) { [weak self] observedItem, _ in
            let ranges: [ClosedRange<Double>] = observedItem.loadedTimeRanges.compactMap { value in
                let range = value.timeRangeValue
                let start = range.start.seconds
                let dur = range.duration.seconds
                guard start.isFinite, dur.isFinite, dur >= 0 else { return nil }
                return start...(start + dur)
            }
            Task { @MainActor [weak self, weak observedItem] in
                guard let self, let observedItem, self.loadGeneration == generation, self.player.currentItem === observedItem else { return }
                self.bufferedRanges = ranges
            }
        }

        presentationSizeObservation = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] observedItem, _ in
            let size = observedItem.presentationSize
            Task { @MainActor [weak self, weak observedItem] in
                guard let self, let observedItem, self.loadGeneration == generation, self.player.currentItem === observedItem else { return }
                if size.width > 0 && size.height > 0 {
                    self.videoSize = size
                }
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self, weak item] observedPlayer, _ in
            let controlStatus = observedPlayer.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self, let item, self.loadGeneration == generation, self.player.currentItem === item else { return }
                switch controlStatus {
                case .playing:
                    self.state = .playing
                case .paused:
                    // Ignore transient `.paused` notifications while the item is still preparing or seeking
                    // to `pendingStartTime` with `desiredPlaying == true`.
                    if self.desiredPlaying && (self.player.currentItem?.status != .readyToPlay || self.pendingStartTime > 0) {
                        return
                    }
                    if self.state == .playing {
                        self.desiredPlaying = false
                        self.state = .paused
                    }
                case .waitingToPlayAtSpecifiedRate:
                    break
                @unknown default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            Task { @MainActor [weak self] in
                guard let self, let item, self.loadGeneration == generation, self.player.currentItem === item else { return }
                self.state = .ended
            }
        }

        failedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] notification in
            guard let item else { return }
            let notifError = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let msg = Self.describePlayerItemError(item, fallbackError: notifError) ?? "AVPlayer failed to play to end"
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation, self.player.currentItem === item else { return }
                self.state = .failed(msg)
            }
        }
    }

    private nonisolated static func describePlayerItemError(_ item: AVPlayerItem, fallbackError: Error?) -> String? {
        let nsErr = (fallbackError ?? item.error) as NSError?
        let base: String? = {
            guard let nsErr else { return nil }
            if let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError {
                return "\(nsErr.localizedDescription) [\(underlying.domain):\(underlying.code)]"
            }
            return "\(nsErr.localizedDescription) [\(nsErr.domain):\(nsErr.code)]"
        }()
        let lastEvent = item.errorLog()?.events.last
        let logDetail: String? = {
            guard let lastEvent else { return nil }
            let comment = lastEvent.errorComment ?? ""
            if !comment.isEmpty {
                return "status \(lastEvent.errorStatusCode): \(comment)"
            }
            if lastEvent.errorStatusCode != 0 {
                return "status \(lastEvent.errorStatusCode)"
            }
            return nil
        }()
        switch (base, logDetail) {
        case let (b?, l?) where !b.contains(l):
            return "\(b) (\(l))"
        case let (b?, _):
            return b
        case let (nil, l?):
            return l
        default:
            return nil
        }
    }
}
