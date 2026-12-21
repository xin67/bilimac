import CoreGraphics
import Foundation

public enum DanmakuStyle: String, Sendable, Equatable, Hashable {
    case scroll
    case top
    case bottom
    case advanced
}



public struct DanmakuEntry: Identifiable, Sendable, Equatable, Hashable {
    public let id: Int64
    public let time: Double
    public let text: String
    public let style: DanmakuStyle
    public let colorRGB: UInt32
    public let fontSize: Double
    public let isColorful: Bool
    public let advancedSpec: AdvancedDanmakuSpec?

    public init(
        id: Int64,
        time: Double,
        text: String,
        style: DanmakuStyle = .scroll,
        colorRGB: UInt32 = 0xFFFFFF,
        fontSize: Double = 25,
        isColorful: Bool = false,
        advancedSpec: AdvancedDanmakuSpec? = nil
    ) {
        self.id = id
        self.time = max(0, time)
        self.text = text
        self.style = style
        self.colorRGB = colorRGB & 0x00FF_FFFF
        self.fontSize = fontSize > 0 ? fontSize : 25
        self.isColorful = isColorful
        self.advancedSpec = advancedSpec
    }
}

public struct DanmakuRenderConfig: Sendable, Equatable {
    public var isEnabled: Bool
    public var opacity: Double
    public var fontSizeScale: Double
    public var lineHeight: Double
    public var speedMultiplier: Double
    public var displayAreaRatio: Double
    public var blockScroll: Bool
    public var blockTop: Bool
    public var blockBottom: Bool
    public var blockColorful: Bool
    public var mergeDuplicate: Bool
    public var blockedKeywords: [String]

    public init(
        isEnabled: Bool = true,
        opacity: Double = 0.85,
        fontSizeScale: Double = 1.0,
        lineHeight: Double = 1.25,
        speedMultiplier: Double = 1.0,
        displayAreaRatio: Double = 0.75,
        blockScroll: Bool = false,
        blockTop: Bool = false,
        blockBottom: Bool = false,
        blockColorful: Bool = false,
        mergeDuplicate: Bool = false,
        blockedKeywords: [String] = []
    ) {
        self.isEnabled = isEnabled
        self.opacity = min(1.0, max(0.2, opacity))
        self.fontSizeScale = min(2.0, max(0.7, fontSizeScale))
        self.lineHeight = min(2.0, max(1.0, lineHeight))
        self.speedMultiplier = min(1.6, max(0.6, speedMultiplier))
        self.displayAreaRatio = min(1.0, max(0.25, displayAreaRatio))
        self.blockScroll = blockScroll
        self.blockTop = blockTop
        self.blockBottom = blockBottom
        self.blockColorful = blockColorful
        self.mergeDuplicate = mergeDuplicate
        self.blockedKeywords = blockedKeywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public func isStyleBlocked(_ style: DanmakuStyle) -> Bool {
        switch style {
        case .scroll:
            return blockScroll
        case .top:
            return blockTop
        case .bottom:
            return blockBottom
        case .advanced:
            return false
        }
    }

    public func isColorBlocked(_ colorRGB: UInt32, isColorful: Bool = false) -> Bool {
        guard blockColorful else { return false }
        if isColorful { return true }
        let rgb = colorRGB & 0x00FF_FFFF
        return rgb != 0xFFFFFF
    }

    public func isTextBlocked(_ text: String) -> Bool {
        guard !blockedKeywords.isEmpty else { return false }
        let lowered = text.lowercased()
        for keyword in blockedKeywords {
            if lowered.contains(keyword.lowercased()) {
                return true
            }
        }
        return false
    }
}

public struct ActiveDanmaku: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let entry: DanmakuEntry
    public let trackIndex: Int
    public let startTime: Double
    public let duration: Double
    public let estimatedWidth: Double
    public let fontSize: Double
    public let yPosition: Double
    public var repeatCount: Int
    /// Frozen playback time while user selected/hovered this danmaku.
    public var frozenAtTime: Double?

    public init(
        entry: DanmakuEntry,
        trackIndex: Int,
        startTime: Double,
        duration: Double,
        estimatedWidth: Double,
        fontSize: Double,
        yPosition: Double,
        repeatCount: Int = 1,
        frozenAtTime: Double? = nil
    ) {
        self.id = entry.id
        self.entry = entry
        self.trackIndex = trackIndex
        self.startTime = startTime
        self.duration = duration
        self.estimatedWidth = estimatedWidth
        self.fontSize = fontSize
        self.yPosition = yPosition
        self.repeatCount = max(1, repeatCount)
        self.frozenAtTime = frozenAtTime
    }

    public func effectiveTime(for currentTime: Double) -> Double {
        frozenAtTime ?? currentTime
    }

    public func xPosition(at currentTime: Double, viewportWidth: Double) -> Double {
        let t = effectiveTime(for: currentTime)
        switch entry.style {
        case .scroll:
            let progress = (t - startTime) / max(duration, 0.001)
            return viewportWidth - progress * (viewportWidth + estimatedWidth)
        case .top, .bottom:
            return max(8.0, (viewportWidth - estimatedWidth) * 0.5)
        case .advanced:
            guard let spec = entry.advancedSpec else {
                return max(8.0, (viewportWidth - estimatedWidth) * 0.5)
            }
            let res = spec.interpolatedPosition(elapsed: max(0, t - startTime), viewportSize: CGSize(width: viewportWidth, height: 1000))
            return Double(res.point.x)
        }
    }

    public func resolvedYPosition(at currentTime: Double, viewportHeight: Double) -> Double {
        guard entry.style == .advanced, let spec = entry.advancedSpec else {
            return yPosition
        }
        let t = effectiveTime(for: currentTime)
        let res = spec.interpolatedPosition(elapsed: max(0, t - startTime), viewportSize: CGSize(width: 1000, height: viewportHeight))
        return Double(res.point.y)
    }

    public func resolvedAlpha(at currentTime: Double) -> Double {
        guard entry.style == .advanced, let spec = entry.advancedSpec else {
            return 1.0
        }
        let t = effectiveTime(for: currentTime)
        let res = spec.interpolatedPosition(elapsed: max(0, t - startTime), viewportSize: CGSize(width: 1000, height: 1000))
        return res.alpha
    }

    public func isExpired(at currentTime: Double) -> Bool {
        if frozenAtTime != nil { return false }
        return currentTime >= startTime + duration || currentTime < startTime - 0.5
    }
}

public struct DanmakuTrackScheduler: Sendable {
    public static let scrollBaseDuration: Double = 8.0
    public static let fixedDuration: Double = 4.0
    private static let horizontalSafetyGap: Double = 24.0
    private static let staleWindowSeconds: Double = 1.5

    private var entries: [DanmakuEntry] = []
    private var seenIDs: Set<Int64> = []
    private var nextEmitIndex: Int = 0
    private var lastAdvanceTime: Double?
    private var lastConfig: DanmakuRenderConfig?

    public private(set) var activeItems: [ActiveDanmaku] = []

    public var totalEntryCount: Int {
        entries.count
    }

    public init(entries: [DanmakuEntry] = []) {
        if !entries.isEmpty {
            loadEntries(entries)
        }
    }

    public mutating func loadEntries(_ newEntries: [DanmakuEntry]) {
        seenIDs.removeAll()
        var unique: [DanmakuEntry] = []
        unique.reserveCapacity(newEntries.count)
        for entry in newEntries where !entry.text.isEmpty && seenIDs.insert(entry.id).inserted {
            unique.append(entry)
        }
        unique.sort { lhs, rhs in
            if lhs.time != rhs.time {
                return lhs.time < rhs.time
            }
            return lhs.id < rhs.id
        }
        entries = unique
        activeItems.removeAll()
        nextEmitIndex = 0
        lastAdvanceTime = nil
        lastConfig = nil
    }

    public mutating func mergeEntries(_ newEntries: [DanmakuEntry], currentTime: Double) {
        var added = false
        for entry in newEntries where !entry.text.isEmpty && seenIDs.insert(entry.id).inserted {
            entries.append(entry)
            added = true
        }
        guard added else { return }

        entries.sort { lhs, rhs in
            if lhs.time != rhs.time {
                return lhs.time < rhs.time
            }
            return lhs.id < rhs.id
        }

        let activeIDs = Set(activeItems.map(\.id))
        nextEmitIndex = lowerBound(for: currentTime - 0.05)
        while nextEmitIndex < entries.count && activeIDs.contains(entries[nextEmitIndex].id) {
            nextEmitIndex += 1
        }
    }

    public mutating func reset(to time: Double) {
        activeItems.removeAll()
        nextEmitIndex = lowerBound(for: max(0, time) - 0.05)
        lastAdvanceTime = max(0, time)
    }

    public mutating func clear() {
        entries.removeAll()
        seenIDs.removeAll()
        activeItems.removeAll()
        nextEmitIndex = 0
        lastAdvanceTime = nil
        lastConfig = nil
    }

    @discardableResult
    public mutating func advance(
        to currentTime: Double,
        viewportSize: CGSize,
        config: DanmakuRenderConfig,
        pausedDanmakuID: Int64? = nil
    ) -> [ActiveDanmaku] {
        guard config.isEnabled, viewportSize.width > 0, viewportSize.height > 0 else {
            if !config.isEnabled {
                activeItems.removeAll()
            }
            return []
        }

        if let previous = lastAdvanceTime {
            if currentTime < previous - 1.0 || currentTime > previous + 5.0 {
                reset(to: currentTime)
            }
        } else if nextEmitIndex == 0 && currentTime > Self.staleWindowSeconds {
            reset(to: currentTime)
        }
        lastAdvanceTime = currentTime

        // Freeze/unfreeze selected danmaku so it hovers in place while inspected
        for idx in activeItems.indices {
            if let pausedID = pausedDanmakuID, activeItems[idx].id == pausedID {
                if activeItems[idx].frozenAtTime == nil {
                    activeItems[idx].frozenAtTime = currentTime
                }
            } else if activeItems[idx].frozenAtTime != nil {
                activeItems[idx].frozenAtTime = nil
            }
        }

        if lastConfig != config {
            lastConfig = config
            activeItems.removeAll { item in
                item.isExpired(at: currentTime)
                    || config.isStyleBlocked(item.entry.style)
                    || config.isColorBlocked(item.entry.colorRGB, isColorful: item.entry.isColorful)
                    || config.isTextBlocked(item.entry.text)
            }
        } else {
            activeItems.removeAll { item in
                item.isExpired(at: currentTime)
            }
        }

        let baseFontSize = 20.0 * config.fontSizeScale
        let trackHeight = max(18.0, baseFontSize * config.lineHeight * 1.16)
        let viewportWidth = Double(viewportSize.width)
        let viewportHeight = Double(viewportSize.height)
        let usableHeight = max(trackHeight, viewportHeight * config.displayAreaRatio)
        let maxTracks = max(1, Int(floor(usableHeight / trackHeight)))

        while nextEmitIndex < entries.count && entries[nextEmitIndex].time <= currentTime {
            let entry = entries[nextEmitIndex]
            nextEmitIndex += 1

            if currentTime - entry.time > Self.staleWindowSeconds {
                continue
            }
            if config.isStyleBlocked(entry.style)
                || config.isColorBlocked(entry.colorRGB, isColorful: entry.isColorful)
                || config.isTextBlocked(entry.text) {
                continue
            }
            if activeItems.contains(where: { $0.id == entry.id }) {
                continue
            }
            if config.mergeDuplicate,
               entry.style != .advanced,
               let existingIdx = activeItems.firstIndex(where: { $0.entry.text == entry.text }) {
                activeItems[existingIdx].repeatCount += 1
                continue
            }

            let scaledFontSize = max(12.0, min(52.0, entry.fontSize * 0.85 * config.fontSizeScale))
            let estimatedWidth = Self.estimateTextWidth(entry.text, fontSize: scaledFontSize)

            switch entry.style {
            case .scroll:
                let duration = Self.scrollBaseDuration / config.speedMultiplier
                if let track = allocateScrollTrack(
                    maxTracks: maxTracks,
                    viewportWidth: viewportWidth,
                    candidateWidth: estimatedWidth,
                    candidateDuration: duration,
                    currentTime: currentTime
                ) {
                    let yPos = Double(track) * trackHeight + 8.0
                    activeItems.append(
                        ActiveDanmaku(
                            entry: entry,
                            trackIndex: track,
                            startTime: currentTime,
                            duration: duration,
                            estimatedWidth: estimatedWidth,
                            fontSize: scaledFontSize,
                            yPosition: yPos
                        )
                    )
                }

            case .top:
                if let track = allocateFixedTrack(style: .top, maxTracks: maxTracks) {
                    let yPos = Double(track) * trackHeight + 8.0
                    activeItems.append(
                        ActiveDanmaku(
                            entry: entry,
                            trackIndex: track,
                            startTime: currentTime,
                            duration: Self.fixedDuration,
                            estimatedWidth: estimatedWidth,
                            fontSize: scaledFontSize,
                            yPosition: yPos
                        )
                    )
                }

            case .bottom:
                if let track = allocateFixedTrack(style: .bottom, maxTracks: maxTracks) {
                    let yPos = max(8.0, viewportHeight - Double(track + 1) * trackHeight - 8.0)
                    activeItems.append(
                        ActiveDanmaku(
                            entry: entry,
                            trackIndex: track,
                            startTime: currentTime,
                            duration: Self.fixedDuration,
                            estimatedWidth: estimatedWidth,
                            fontSize: scaledFontSize,
                            yPosition: yPos
                        )
                    )
                }

            case .advanced:
                let dur = entry.advancedSpec?.duration ?? Self.fixedDuration
                let yPos = (entry.advancedSpec?.startY ?? 0.5) * viewportHeight
                activeItems.append(
                    ActiveDanmaku(
                        entry: entry,
                        trackIndex: -1,
                        startTime: currentTime,
                        duration: dur,
                        estimatedWidth: estimatedWidth,
                        fontSize: scaledFontSize,
                        yPosition: yPos
                    )
                )
            }
        }

        return activeItems
    }

    public static func estimateTextWidth(_ text: String, fontSize: Double) -> Double {
        var width: Double = 0
        for scalar in text.unicodeScalars {
            if scalar.value < 0x80 {
                width += fontSize * 0.62
            } else {
                width += fontSize * 1.05
            }
        }
        return max(fontSize, width + 12.0)
    }

    private func allocateScrollTrack(
        maxTracks: Int,
        viewportWidth: Double,
        candidateWidth: Double,
        candidateDuration: Double,
        currentTime: Double
    ) -> Int? {
        let candidateVelocity = (viewportWidth + candidateWidth) / max(candidateDuration, 0.001)
        var latestIndexPerTrack = [Int](repeating: -1, count: maxTracks)
        for idx in activeItems.indices {
            let item = activeItems[idx]
            guard item.entry.style == .scroll else { continue }
            let t = item.trackIndex
            guard t >= 0 && t < maxTracks else { continue }
            let existingIdx = latestIndexPerTrack[t]
            if existingIdx < 0 || item.startTime > activeItems[existingIdx].startTime {
                latestIndexPerTrack[t] = idx
            }
        }

        for track in 0..<maxTracks {
            let latestIdx = latestIndexPerTrack[track]
            guard latestIdx >= 0 else {
                return track
            }
            let latest = activeItems[latestIdx]
            let prevX = latest.xPosition(at: currentTime, viewportWidth: viewportWidth)
            let prevRightEdge = prevX + latest.estimatedWidth
            guard prevRightEdge + Self.horizontalSafetyGap <= viewportWidth else {
                continue
            }

            let prevRemaining = max(0, (latest.startTime + latest.duration) - currentTime)
            let candidateHeadWhenPrevExits = viewportWidth - candidateVelocity * prevRemaining
            if candidateHeadWhenPrevExits >= Self.horizontalSafetyGap {
                return track
            }
        }

        return nil
    }

    private func allocateFixedTrack(style: DanmakuStyle, maxTracks: Int) -> Int? {
        var occupied = [Bool](repeating: false, count: maxTracks)
        for item in activeItems where item.entry.style == style {
            let t = item.trackIndex
            if t >= 0 && t < maxTracks {
                occupied[t] = true
            }
        }
        for track in 0..<maxTracks where !occupied[track] {
            return track
        }
        return nil
    }

    private func lowerBound(for targetTime: Double) -> Int {
        var low = 0
        var high = entries.count
        while low < high {
            let mid = (low + high) / 2
            if entries[mid].time < targetTime {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }
}
