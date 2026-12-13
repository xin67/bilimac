import AppKit
import Foundation
import MediaPlayer

public struct NowPlayingMetadata: Sendable, Equatable {
    public let title: String
    public let artist: String
    public let duration: Double
    public let elapsedTime: Double
    public let playbackRate: Double
    public let isPlaying: Bool
    public let artworkURLString: String?

    public init(
        title: String,
        artist: String,
        duration: Double,
        elapsedTime: Double,
        playbackRate: Double,
        isPlaying: Bool,
        artworkURLString: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.duration = max(0, duration)
        self.elapsedTime = max(0, elapsedTime)
        self.playbackRate = playbackRate
        self.isPlaying = isPlaying
        self.artworkURLString = artworkURLString
    }
}

public struct NowPlayingCommandHandlers: Sendable {
    public let onPlay: @MainActor @Sendable () -> Void
    public let onPause: @MainActor @Sendable () -> Void
    public let onTogglePlayPause: @MainActor @Sendable () -> Void
    public let onSkipForward: @MainActor @Sendable (Double) -> Void
    public let onSkipBackward: @MainActor @Sendable (Double) -> Void
    public let onSeek: @MainActor @Sendable (Double) -> Void

    public init(
        onPlay: @escaping @MainActor @Sendable () -> Void,
        onPause: @escaping @MainActor @Sendable () -> Void,
        onTogglePlayPause: @escaping @MainActor @Sendable () -> Void,
        onSkipForward: @escaping @MainActor @Sendable (Double) -> Void,
        onSkipBackward: @escaping @MainActor @Sendable (Double) -> Void,
        onSeek: @escaping @MainActor @Sendable (Double) -> Void
    ) {
        self.onPlay = onPlay
        self.onPause = onPause
        self.onTogglePlayPause = onTogglePlayPause
        self.onSkipForward = onSkipForward
        self.onSkipBackward = onSkipBackward
        self.onSeek = onSeek
    }
}

@MainActor
public final class NowPlayingController {
    public static let shared = NowPlayingController()

    private static let artworkUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private var activeToken: UUID?
    private var activeHandlers: NowPlayingCommandHandlers?
    private var commandsRegistered = false

    private var lastMetadata: NowPlayingMetadata?
    private var cachedArtworkURL: String?
    private var cachedArtwork: MPMediaItemArtwork?
    private var artworkFetchTask: Task<Void, Never>?

    private init() {}

    public func isActive(token: UUID) -> Bool {
        activeToken == token
    }

    @discardableResult
    public func activate(handlers: NowPlayingCommandHandlers) -> UUID {
        let token = UUID()
        activeToken = token
        activeHandlers = handlers
        lastMetadata = nil
        registerRemoteCommandsIfNeeded()
        setRemoteCommandsEnabled(true)
        return token
    }

    public func update(token: UUID, metadata: NowPlayingMetadata) {
        guard token == activeToken else { return }

        lastMetadata = metadata

        let normalizedURL = Self.normalizeArtworkURL(metadata.artworkURLString)
        if let normalizedURL, normalizedURL != cachedArtworkURL {
            cachedArtworkURL = normalizedURL
            cachedArtwork = nil
            startArtworkFetch(urlString: normalizedURL, token: token)
        } else if normalizedURL == nil, cachedArtworkURL != nil {
            artworkFetchTask?.cancel()
            artworkFetchTask = nil
            cachedArtworkURL = nil
            cachedArtwork = nil
        }

        applyNowPlayingInfo(metadata)
    }

    public func deactivate(token: UUID) {
        guard token == activeToken else { return }

        activeToken = nil
        activeHandlers = nil
        lastMetadata = nil
        artworkFetchTask?.cancel()
        artworkFetchTask = nil
        cachedArtworkURL = nil
        cachedArtwork = nil
        setRemoteCommandsEnabled(false)

        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }

    private func applyNowPlayingInfo(_ metadata: NowPlayingMetadata) {
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: metadata.title,
            MPMediaItemPropertyArtist: metadata.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: metadata.elapsedTime,
            MPNowPlayingInfoPropertyPlaybackRate: metadata.isPlaying ? metadata.playbackRate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if metadata.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = metadata.duration
        }
        if let cachedArtwork {
            info[MPMediaItemPropertyArtwork] = cachedArtwork
        }
        center.nowPlayingInfo = info
        center.playbackState = metadata.isPlaying ? .playing : .paused
    }

    private func startArtworkFetch(urlString: String, token: UUID) {
        artworkFetchTask?.cancel()
        guard let url = URL(string: urlString) else { return }

        artworkFetchTask = Task { [weak self] in
            var request = URLRequest(url: url)
            request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            request.setValue(Self.artworkUserAgent, forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 12

            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  !Task.isCancelled else {
                return
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return
            }

            await MainActor.run {
                guard let self,
                      !Task.isCancelled,
                      self.activeToken == token,
                      self.cachedArtworkURL == urlString,
                      let artwork = Self.makeArtwork(from: data) else {
                    return
                }

                self.cachedArtwork = artwork
                if let latest = self.lastMetadata {
                    self.applyNowPlayingInfo(latest)
                }
            }
        }
    }

    private nonisolated static func makeArtwork(from data: Data) -> MPMediaItemArtwork? {
        guard let nsImage = NSImage(data: data),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
              nsImage.size.width > 0,
              nsImage.size.height > 0 else {
            return nil
        }
        let boundsSize = nsImage.size
        return MPMediaItemArtwork(boundsSize: boundsSize) { _ in
            NSImage(cgImage: cgImage, size: boundsSize)
        }
    }

    private static func normalizeArtworkURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") {
            return "https:" + trimmed
        }
        if trimmed.hasPrefix("http://") {
            return "https://" + trimmed.dropFirst(7)
        }
        return trimmed
    }

    private func registerRemoteCommandsIfNeeded() {
        guard !commandsRegistered else { return }
        commandsRegistered = true

        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.playCommand.addTarget { _ in
            Task { @MainActor in
                NowPlayingController.shared.activeHandlers?.onPlay()
            }
            return .success
        }

        commandCenter.pauseCommand.addTarget { _ in
            Task { @MainActor in
                NowPlayingController.shared.activeHandlers?.onPause()
            }
            return .success
        }

        commandCenter.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in
                NowPlayingController.shared.activeHandlers?.onTogglePlayPause()
            }
            return .success
        }

        commandCenter.skipForwardCommand.preferredIntervals = [15]
        commandCenter.skipForwardCommand.addTarget { event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor in
                NowPlayingController.shared.activeHandlers?.onSkipForward(interval)
            }
            return .success
        }

        commandCenter.skipBackwardCommand.preferredIntervals = [15]
        commandCenter.skipBackwardCommand.addTarget { event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor in
                NowPlayingController.shared.activeHandlers?.onSkipBackward(interval)
            }
            return .success
        }

        commandCenter.changePlaybackPositionCommand.addTarget { event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetTime = positionEvent.positionTime
            Task { @MainActor in
                NowPlayingController.shared.activeHandlers?.onSeek(targetTime)
            }
            return .success
        }
    }

    private func setRemoteCommandsEnabled(_ enabled: Bool) {
        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = enabled
        commandCenter.pauseCommand.isEnabled = enabled
        commandCenter.togglePlayPauseCommand.isEnabled = enabled
        commandCenter.skipForwardCommand.isEnabled = enabled
        commandCenter.skipBackwardCommand.isEnabled = enabled
        commandCenter.changePlaybackPositionCommand.isEnabled = enabled
    }
}
