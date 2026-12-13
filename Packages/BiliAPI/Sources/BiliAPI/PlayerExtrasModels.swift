import Foundation

public struct SubtitleTrack: Identifiable, Hashable, Sendable {
    public let id: String
    public let lan: String
    public let lanDoc: String
    public let subtitleURL: String
    public let isAI: Bool

    public init(
        id: String,
        lan: String,
        lanDoc: String,
        subtitleURL: String,
        isAI: Bool = false
    ) {
        self.id = id
        self.lan = lan
        self.lanDoc = lanDoc
        self.subtitleURL = BiliURLNormalizer.normalizeImageURL(subtitleURL)
        self.isAI = isAI
    }
}

public struct SubtitleCue: Identifiable, Equatable, Sendable {
    public let id: Int
    public let from: Double
    public let to: Double
    public let content: String

    public init(id: Int, from: Double, to: Double, content: String) {
        self.id = id
        self.from = max(0, from)
        self.to = max(from, to)
        self.content = content
    }

    public func isActive(at seconds: Double) -> Bool {
        seconds >= from && seconds <= to
    }
}

public struct VideoViewPoint: Identifiable, Hashable, Sendable {
    public var id: String { "\(from)_\(to)_\(title)" }

    public let title: String
    public let from: Double
    public let to: Double
    public let imgURL: String

    public init(title: String, from: Double, to: Double, imgURL: String = "") {
        self.title = title
        self.from = max(0, from)
        self.to = max(from, to)
        self.imgURL = BiliURLNormalizer.normalizeImageURL(imgURL)
    }
}

public struct PlayerV2Extras: Equatable, Sendable {
    public let subtitles: [SubtitleTrack]
    public let viewPoints: [VideoViewPoint]

    public init(subtitles: [SubtitleTrack] = [], viewPoints: [VideoViewPoint] = []) {
        self.subtitles = subtitles
        self.viewPoints = viewPoints
    }
}

public struct VideoAIConclusion: Equatable, Sendable {
    public struct PartOutline: Identifiable, Equatable, Sendable {
        public var id: String { "\(timestamp)_\(content)" }
        public let timestamp: Double
        public let content: String

        public init(timestamp: Double, content: String) {
            self.timestamp = max(0, timestamp)
            self.content = content
        }
    }

    public struct Outline: Identifiable, Equatable, Sendable {
        public var id: String { "\(timestamp)_\(title)" }
        public let title: String
        public let timestamp: Double
        public let parts: [PartOutline]

        public init(title: String, timestamp: Double, parts: [PartOutline]) {
            self.title = title
            self.timestamp = max(0, timestamp)
            self.parts = parts
        }
    }

    public let summary: String
    public let outlines: [Outline]

    public var isEmpty: Bool {
        summary.isEmpty && outlines.isEmpty
    }

    public init(summary: String, outlines: [Outline] = []) {
        self.summary = summary
        self.outlines = outlines
    }
}

public struct HighEnergyCurve: Equatable, Sendable {
    public let stepSeconds: Double
    public let values: [Double]

    public var isEmpty: Bool { values.count < 2 }

    public init(stepSeconds: Double = 0, values: [Double] = []) {
        self.stepSeconds = max(0, stepSeconds)
        self.values = values
    }
}
