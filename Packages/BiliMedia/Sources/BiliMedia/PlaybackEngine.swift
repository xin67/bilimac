import AVFoundation
import CoreGraphics
import Foundation

public enum PlaybackEngineKind: String, CaseIterable, Sendable, Identifiable {
    case avplayer
    case mpv

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .avplayer:
            return "AVPlayer"
        case .mpv:
            return "libmpv"
        }
    }
}

public enum PlaybackState: Sendable, Equatable {
    case idle
    case loading
    case ready
    case playing
    case paused
    case ended
    case failed(String)
}

public enum BiliMediaError: Error, Sendable, Equatable, LocalizedError {
    case invalidSource(String)
    case upstreamFailed(String)
    case bridgeFailed(String)
    case mpvUnavailable(String)
    case mpvOperationFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidSource(message),
             let .upstreamFailed(message),
             let .bridgeFailed(message),
             let .mpvUnavailable(message),
             let .mpvOperationFailed(message):
            return message
        }
    }
}

public struct MediaTrackDescriptor: Sendable, Equatable {
    public let urls: [URL]
    public let bandwidth: Int
    public let codecs: String
    public let width: Int
    public let height: Int
    public let initializationRange: String?
    public let indexRange: String?
    public let videoRange: String?

    public init(
        urls: [URL],
        bandwidth: Int = 0,
        codecs: String = "",
        width: Int = 0,
        height: Int = 0,
        initializationRange: String? = nil,
        indexRange: String? = nil,
        videoRange: String? = nil
    ) {
        self.urls = urls
        self.bandwidth = bandwidth
        self.codecs = codecs
        self.width = width
        self.height = height
        self.initializationRange = initializationRange
        self.indexRange = indexRange
        self.videoRange = videoRange
    }
}

public enum VideoCodecPreference: String, CaseIterable, Sendable, Identifiable {
    case auto
    case avc
    case hevc
    case av1

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto:
            return "自动"
        case .avc:
            return "AVC (H.264)"
        case .hevc:
            return "HEVC (H.265)"
        case .av1:
            return "AV1"
        }
    }
}

public enum AudioQualityPreference: String, CaseIterable, Sendable, Identifiable {
    case auto
    case hiRes
    case dolby
    case standard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto:
            return "自动最高"
        case .hiRes:
            return "Hi-Res 无损"
        case .dolby:
            return "杜比全景声"
        case .standard:
            return "标准 192K"
        }
    }
}

public struct MediaPlaybackSource: Sendable, Equatable {
    public let video: MediaTrackDescriptor
    public let audio: MediaTrackDescriptor?
    public let referer: URL
    public let userAgent: String
    public let startTime: Double
    public let subtitleURLs: [URL]

    public init(
        video: MediaTrackDescriptor,
        audio: MediaTrackDescriptor? = nil,
        referer: URL,
        userAgent: String,
        startTime: Double = 0,
        subtitleURLs: [URL] = []
    ) {
        self.video = video
        self.audio = audio
        self.referer = referer
        self.userAgent = userAgent
        self.startTime = max(0, startTime)
        self.subtitleURLs = subtitleURLs
    }
}

@MainActor
public protocol PlaybackEngine: AnyObject {
    var engineKind: PlaybackEngineKind { get }
    var state: PlaybackState { get }
    var currentTime: Double { get }
    var duration: Double { get }
    var bufferedRanges: [ClosedRange<Double>] { get }
    var videoSize: CGSize { get }
    var rate: Float { get set }
    var volume: Float { get set }
    var isMuted: Bool { get set }

    func load(_ source: MediaPlaybackSource) async throws
    func play()
    func pause()
    func seek(to seconds: Double) async -> Bool
    func shutdown()
}
