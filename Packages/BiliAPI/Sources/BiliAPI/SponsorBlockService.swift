import Foundation

public enum SponsorActionType: String, Codable, Sendable, Equatable, Hashable {
    case skip
    case mute
    case full
    case poi
    case unknown

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        self = SponsorActionType(rawValue: raw) ?? .unknown
    }
}

public enum SponsorSegmentCategory: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case sponsor
    case selfpromo
    case interaction
    case intro
    case outro
    case preview
    case padding
    case filler
    case musicOfftopic = "music_offtopic"
    case poiHighlight = "poi_highlight"
    case exclusiveAccess = "exclusive_access"
    case jumpscare
    case unknown

    public static var configurableCases: [SponsorSegmentCategory] {
        allCases.filter { $0 != .unknown }
    }

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sponsor:
            return "赞助/恰饭"
        case .selfpromo:
            return "自我推广"
        case .interaction:
            return "三连提醒"
        case .intro:
            return "开场动画"
        case .outro:
            return "片尾"
        case .preview:
            return "回顾/预览"
        case .padding:
            return "填充内容"
        case .filler:
            return "离题"
        case .musicOfftopic:
            return "非音乐部分"
        case .poiHighlight:
            return "精彩时刻"
        case .exclusiveAccess:
            return "品牌合作"
        case .jumpscare:
            return "惊吓"
        case .unknown:
            return "其他片段"
        }
    }

    public var defaultEnabled: Bool {
        self == .sponsor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        self = SponsorSegmentCategory(rawValue: raw) ?? .unknown
    }
}

public struct SponsorSegment: Sendable, Equatable, Hashable, Identifiable {
    public var id: String { uuid }

    public let uuid: String
    public let category: SponsorSegmentCategory
    public let actionType: SponsorActionType
    public let startTime: Double
    public let endTime: Double
    public let votes: Int
    public let videoDuration: Double

    public init(
        uuid: String,
        category: SponsorSegmentCategory,
        actionType: SponsorActionType = .skip,
        startTime: Double,
        endTime: Double,
        votes: Int = 0,
        videoDuration: Double = 0
    ) {
        self.uuid = uuid
        self.category = category
        self.actionType = actionType
        self.startTime = startTime
        self.endTime = endTime
        self.votes = votes
        self.videoDuration = videoDuration
    }
}

public enum SponsorBlockMatcher {
    public static func matchSegment(
        at currentTime: Double,
        segments: [SponsorSegment],
        enabledCategories: Set<SponsorSegmentCategory>,
        skippedUUIDs: Set<String>
    ) -> SponsorSegment? {
        segments.first { segment in
            segment.actionType == .skip &&
                enabledCategories.contains(segment.category) &&
                !skippedUUIDs.contains(segment.uuid) &&
                currentTime >= segment.startTime &&
                currentTime < segment.endTime - 0.5
        }
    }

    public static func matchManualSegment(
        at currentTime: Double,
        segments: [SponsorSegment],
        autoSkipCategories: Set<SponsorSegmentCategory>,
        skippedUUIDs: Set<String>
    ) -> SponsorSegment? {
        segments.first { segment in
            segment.actionType == .skip &&
                !autoSkipCategories.contains(segment.category) &&
                !skippedUUIDs.contains(segment.uuid) &&
                currentTime >= segment.startTime &&
                currentTime < segment.endTime - 0.5
        }
    }

    public static func pruneSkippedUUIDs(
        for seekTime: Double,
        segments: [SponsorSegment],
        skippedUUIDs: Set<String>
    ) -> Set<String> {
        var updated = skippedUUIDs
        for segment in segments where seekTime < segment.startTime - 2.0 {
            updated.remove(segment.uuid)
        }
        return updated
    }
}

private struct SponsorSegmentPayload: Decodable, Sendable {
    let uuid: String
    let category: SponsorSegmentCategory
    let actionType: SponsorActionType?
    let segment: [Double]
    let votes: Int?
    let videoDuration: Double?

    private enum CodingKeys: String, CodingKey {
        case uuid = "UUID"
        case category
        case actionType
        case segment
        case votes
        case videoDuration
    }
}

public struct SponsorBlockService: Sendable {
    public let baseURL: String
    private let session: URLSession

    public init(
        baseURL: String = BiliHost.sponsorBlock,
        sessionConfiguration: URLSessionConfiguration? = nil
    ) {
        self.baseURL = baseURL
        let config = (sessionConfiguration?.copy() as? URLSessionConfiguration) ?? .ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        self.session = URLSession(configuration: config)
    }

    public func fetchSkipSegments(
        bvid: String,
        cid: Int64? = nil,
        baseURL overrideBaseURL: String? = nil
    ) async throws -> [SponsorSegment] {
        let rawBase = (overrideBaseURL ?? baseURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !rawBase.isEmpty,
              var components = URLComponents(string: "\(rawBase)/api/skipSegments") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [URLQueryItem(name: "videoID", value: bvid)]
        if let cid, cid > 0 {
            queryItems.append(URLQueryItem(name: "cid", value: String(cid)))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw BiliAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = HTTPMethod.get.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("BiliMac/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BiliAPIError.decodingFailed("Non-HTTP response from SponsorBlock server")
        }

        if httpResponse.statusCode == 404 {
            return []
        }
        guard httpResponse.statusCode == 200 else {
            throw BiliAPIError.httpStatus(httpResponse.statusCode)
        }

        let payloads: [SponsorSegmentPayload]
        do {
            payloads = try JSONDecoder().decode([SponsorSegmentPayload].self, from: data)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }

        return payloads
            .compactMap { item -> SponsorSegment? in
                guard item.segment.count >= 2 else { return nil }
                let start = item.segment[0]
                let end = item.segment[1]
                guard start.isFinite, end.isFinite, end > start else { return nil }
                return SponsorSegment(
                    uuid: item.uuid,
                    category: item.category,
                    actionType: item.actionType ?? .skip,
                    startTime: start,
                    endTime: end,
                    votes: item.votes ?? 0,
                    videoDuration: item.videoDuration ?? 0
                )
            }
            .sorted { $0.startTime < $1.startTime }
    }
}
