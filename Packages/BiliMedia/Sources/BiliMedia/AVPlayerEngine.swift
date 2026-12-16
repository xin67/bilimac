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

    public init(byteFetcher: any MediaByteFetching = URLSessionMediaByteFetcher()) {
        self.byteFetcher = byteFetcher
        self.player = AVPlayer()
        self.player.volume = 1.0
        self.player.isMuted = false
    }

    public func load(_ source: MediaPlaybackSource) async throws {
        shutdown()
        state = .loading

        do {
            let playerItem: AVPlayerItem
            if source.video.initializationRange != nil, source.video.indexRange != nil {
                let bridge = DashBridge(fetcher: byteFetcher)
                let masterURL = try await bridge.start(
                    source: source,
                    allowHDRVideoRange: AVPlayer.eligibleForHDRPlayback
                )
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

            installObservers(for: playerItem)
            player.replaceCurrentItem(with: playerItem)
            player.volume = volume
            player.isMuted = isMuted

            if source.startTime > 0 {
                _ = await seek(to: source.startTime)
            }
        } catch {
            dashBridge?.close()
            dashBridge = nil
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    public func play() {
        guard player.currentItem != nil else { return }
        player.playImmediately(atRate: rate)
        state = .playing
    }

    public func pause() {
        player.pause()
        if state == .playing || state == .ready {
            state = .paused
        }
    }

    public func seek(to seconds: Double) async -> Bool {
        guard player.currentItem != nil else { return false }
        let clamped = max(0, seconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        let completed = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        if completed {
            currentTime = clamped
        }
        return completed
    }

    public func shutdown() {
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

        state = .idle
        currentTime = 0
        duration = 0
        bufferedRanges = []
        videoSize = .zero
    }

    private func installObservers(for item: AVPlayerItem) {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let secs = time.seconds
                if secs.isFinite && secs >= 0 {
                    self.currentTime = secs
                }
            }
        }

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            let itemStatus = observedItem.status
            let itemErrorMessage = Self.describePlayerItemError(observedItem, fallbackError: observedItem.error)
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch itemStatus {
                case .readyToPlay:
                    if self.state == .loading || self.state == .idle {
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
            Task { @MainActor [weak self] in
                guard let self else { return }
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
            Task { @MainActor [weak self] in
                self?.bufferedRanges = ranges
            }
        }

        presentationSizeObservation = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] observedItem, _ in
            let size = observedItem.presentationSize
            Task { @MainActor [weak self] in
                guard let self else { return }
                if size.width > 0 && size.height > 0 {
                    self.videoSize = size
                }
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            let controlStatus = observedPlayer.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch controlStatus {
                case .playing:
                    self.state = .playing
                case .paused:
                    if self.state == .playing {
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
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.state = .ended
            }
        }

        failedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let notifError = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let msg = Self.describePlayerItemError(item, fallbackError: notifError) ?? "AVPlayer failed to play to end"
            Task { @MainActor [weak self] in
                self?.state = .failed(msg)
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
