import Foundation
import BiliWire

// MARK: - 1. Gaia 风控验证码服务 (gaia-vgate)

public struct GaiaVgateChallenge: Sendable, Equatable {
    public let token: String
    public let gt: String
    public let challenge: String

    public init(token: String, gt: String, challenge: String) {
        self.token = token
        self.gt = gt
        self.challenge = challenge
    }
}

public struct GaiaValidateService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func register(vVoucher: String) async throws -> GaiaVgateChallenge {
        let trimmed = vVoucher.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "缺少 v_voucher 凭证")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/gaia-vgate/v1/register") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems: [SignedQueryItem] = []
        if let creds = try? await client.router.credentials(for: .main),
           creds.isLoggedIn, !creds.csrf.isEmpty {
            queryItems.append(SignedQueryItem(name: "csrf", value: creds.csrf))
        }

        struct RegisterPayload: Decodable, Sendable {
            struct Geetest: Decodable, Sendable {
                let gt: String?
                let challenge: String?
            }

            let token: String?
            let geetest: Geetest?
        }

        let formBody = "v_voucher=\(BiliCrypto.rfc3986Encode(trimmed))"
        let payload: RegisterPayload = try await client.request(
            url: url,
            method: .post,
            queryItems: queryItems,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )

        guard let token = payload.token, !token.isEmpty,
              let gt = payload.geetest?.gt, !gt.isEmpty,
              let challenge = payload.geetest?.challenge, !challenge.isEmpty else {
            throw BiliAPIError.decodingFailed("风控注册未返回完整的极验参数")
        }

        return GaiaVgateChallenge(token: token, gt: gt, challenge: challenge)
    }

    public func validate(
        challenge: String,
        seccode: String,
        token: String,
        validate: String
    ) async throws -> String {
        guard let url = URL(string: "\(BiliHost.api)/x/gaia-vgate/v1/validate") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems: [SignedQueryItem] = []
        if let creds = try? await client.router.credentials(for: .main),
           creds.isLoggedIn, !creds.csrf.isEmpty {
            queryItems.append(SignedQueryItem(name: "csrf", value: creds.csrf))
        }

        let formBody = [
            "challenge=\(BiliCrypto.rfc3986Encode(challenge))",
            "seccode=\(BiliCrypto.rfc3986Encode(seccode))",
            "token=\(BiliCrypto.rfc3986Encode(token))",
            "validate=\(BiliCrypto.rfc3986Encode(validate))",
        ].joined(separator: "&")

        struct ValidatePayload: Decodable, Sendable {
            let isValid: Int?
            let griskId: String?

            private enum CodingKeys: String, CodingKey {
                case isValid = "is_valid"
                case griskId = "grisk_id"
            }
        }

        let payload: ValidatePayload = try await client.request(
            url: url,
            method: .post,
            queryItems: queryItems,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )

        guard (payload.isValid ?? 0) == 1 else {
            throw BiliAPIError.apiError(code: -400, message: "风控校验未通过，请重试")
        }
        return payload.griskId ?? ""
    }
}

// MARK: - 2. 番剧 / 国创放送时间表 (PGC Timeline)

public enum PgcTimelineType: Int, CaseIterable, Identifiable, Sendable {
    case anime = 1
    case guochuang = 4

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .anime: return "番剧时间表"
        case .guochuang: return "国创时间表"
        }
    }
}

public struct PgcTimelineEpisode: Identifiable, Hashable, Sendable {
    public let id: String
    public let seasonId: Int64
    public let episodeId: Int64
    public let title: String
    public let cover: String
    public let pubIndex: String
    public let pubTime: String
    public let isFollowed: Bool

    public init(
        seasonId: Int64,
        episodeId: Int64,
        title: String,
        cover: String,
        pubIndex: String,
        pubTime: String,
        isFollowed: Bool
    ) {
        self.id = "\(seasonId)_\(episodeId)_\(pubTime)"
        self.seasonId = seasonId
        self.episodeId = episodeId
        self.title = title
        self.cover = cover
        self.pubIndex = pubIndex
        self.pubTime = pubTime
        self.isFollowed = isFollowed
    }
}

public struct PgcTimelineDay: Identifiable, Hashable, Sendable {
    public let id: String
    public let date: String
    public let dateTimestamp: Int64
    public let dayOfWeek: Int
    public let isToday: Bool
    public let episodes: [PgcTimelineEpisode]

    public init(
        date: String,
        dateTimestamp: Int64,
        dayOfWeek: Int,
        isToday: Bool,
        episodes: [PgcTimelineEpisode]
    ) {
        self.id = "\(date)_\(dateTimestamp)"
        self.date = date
        self.dateTimestamp = dateTimestamp
        self.dayOfWeek = dayOfWeek
        self.isToday = isToday
        self.episodes = episodes
    }

    public var weekdayLabel: String {
        switch dayOfWeek {
        case 1: return "周一"
        case 2: return "周二"
        case 3: return "周三"
        case 4: return "周四"
        case 5: return "周五"
        case 6: return "周六"
        case 7: return "周日"
        default: return date
        }
    }
}

public struct PgcTimelineService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchTimeline(
        type: PgcTimelineType = .anime,
        before: Int = 6,
        after: Int = 6
    ) async throws -> [PgcTimelineDay] {
        guard let url = URL(string: "\(BiliHost.api)/pgc/web/timeline") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "types", value: String(type.rawValue)),
            SignedQueryItem(name: "before", value: String(max(0, before))),
            SignedQueryItem(name: "after", value: String(max(0, after))),
        ]

        let (data, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        struct TimelineEnvelope: Decodable, Sendable {
            struct RawEpisode: Decodable, Sendable {
                let seasonId: Int64?
                let episodeId: Int64?
                let title: String?
                let cover: String?
                let pubIndex: String?
                let pubTime: String?
                let follow: Int?

                private enum CodingKeys: String, CodingKey {
                    case seasonId = "season_id"
                    case episodeId = "episode_id"
                    case title
                    case cover
                    case pubIndex = "pub_index"
                    case pubTime = "pub_time"
                    case follow
                }
            }

            struct RawDay: Decodable, Sendable {
                let date: String?
                let dateTs: Int64?
                let dayOfWeek: Int?
                let isToday: Int?
                let episodes: [RawEpisode]?

                private enum CodingKeys: String, CodingKey {
                    case date
                    case dateTs = "date_ts"
                    case dayOfWeek = "day_of_week"
                    case isToday = "is_today"
                    case episodes
                }
            }

            let code: Int
            let message: String?
            let result: [RawDay]?
        }

        let decoded: TimelineEnvelope
        do {
            decoded = try JSONDecoder().decode(TimelineEnvelope.self, from: data)
        } catch {
            throw BiliAPIError.decodingFailed(error.localizedDescription)
        }

        guard decoded.code == 0 else {
            throw BiliAPIError.apiError(code: decoded.code, message: decoded.message ?? "获取放送时间表失败")
        }

        return (decoded.result ?? []).map { rawDay in
            let eps = (rawDay.episodes ?? []).compactMap { ep -> PgcTimelineEpisode? in
                guard let seasonId = ep.seasonId, seasonId > 0 else { return nil }
                return PgcTimelineEpisode(
                    seasonId: seasonId,
                    episodeId: ep.episodeId ?? 0,
                    title: ep.title ?? "",
                    cover: BiliURLNormalizer.normalizeImageURL(ep.cover ?? ""),
                    pubIndex: ep.pubIndex ?? "",
                    pubTime: ep.pubTime ?? "",
                    isFollowed: (ep.follow ?? 0) == 1
                )
            }
            return PgcTimelineDay(
                date: rawDay.date ?? "",
                dateTimestamp: rawDay.dateTs ?? 0,
                dayOfWeek: rawDay.dayOfWeek ?? 0,
                isToday: (rawDay.isToday ?? 0) == 1,
                episodes: eps
            )
        }
    }
}

// MARK: - 3. 直播间高能榜、点赞与粉丝牌切换

public enum LiveContributionRankKind: String, CaseIterable, Identifiable, Sendable {
    case onlineRank = "online_rank"
    case contributionRank = "contribution_rank"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .onlineRank: return "高能用户"
        case .contributionRank: return "贡献榜"
        }
    }

    var switchParam: String {
        switch self {
        case .onlineRank: return "contribution_rank"
        case .contributionRank: return "contribution_rank"
        }
    }
}

public struct LiveContributionRankMember: Identifiable, Hashable, Sendable {
    public let id: String
    public let uid: Int64
    public let name: String
    public let face: String
    public let rank: Int
    public let score: Int64
    public let medalName: String
    public let medalLevel: Int

    public init(
        uid: Int64,
        name: String,
        face: String,
        rank: Int,
        score: Int64,
        medalName: String = "",
        medalLevel: Int = 0
    ) {
        self.id = "\(rank)_\(uid)"
        self.uid = uid
        self.name = name
        self.face = face
        self.rank = rank
        self.score = score
        self.medalName = medalName
        self.medalLevel = medalLevel
    }
}

public struct LiveContributionRankPage: Sendable, Equatable {
    public let count: Int
    public let items: [LiveContributionRankMember]

    public init(count: Int, items: [LiveContributionRankMember]) {
        self.count = count
        self.items = items
    }
}

public struct LiveFansMedalItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let medalId: Int64
    public let targetId: Int64
    public let targetName: String
    public let medalName: String
    public let level: Int
    public let isLighted: Bool
    public let isWearing: Bool

    public init(
        medalId: Int64,
        targetId: Int64,
        targetName: String,
        medalName: String,
        level: Int,
        isLighted: Bool,
        isWearing: Bool
    ) {
        self.id = medalId
        self.medalId = medalId
        self.targetId = targetId
        self.targetName = targetName
        self.medalName = medalName
        self.level = level
        self.isLighted = isLighted
        self.isWearing = isWearing
    }
}

public struct LiveRoomExtrasService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchContributionRank(
        ruid: Int64,
        roomId: Int64,
        page: Int = 1,
        type: LiveContributionRankKind = .onlineRank
    ) async throws -> LiveContributionRankPage {
        guard let url = URL(string: "\(BiliHost.live)/xlive/general-interface/v1/rank/queryContributionRank") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "ruid", value: String(ruid)),
            SignedQueryItem(name: "room_id", value: String(roomId)),
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "page_size", value: "50"),
            SignedQueryItem(name: "type", value: type.rawValue),
            SignedQueryItem(name: "switch", value: type.switchParam),
            SignedQueryItem(name: "platform", value: "web"),
            SignedQueryItem(name: "web_location", value: "444.8"),
        ]

        struct Payload: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                struct UInfo: Decodable, Sendable {
                    struct Base: Decodable, Sendable {
                        let name: String?
                        let face: String?
                    }

                    struct Medal: Decodable, Sendable {
                        let name: String?
                        let level: Int?
                    }

                    let uid: Int64?
                    let base: Base?
                    let medal: Medal?
                }

                let uid: Int64?
                let name: String?
                let face: String?
                let rank: Int?
                let score: Int64?
                let uinfo: UInfo?
            }

            let count: Int?
            let item: [Item]?
        }

        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .wbi
        )

        let members = (payload.item ?? []).enumerated().map { idx, row in
            let resolvedUid = row.uinfo?.uid ?? row.uid ?? 0
            let resolvedName = row.uinfo?.base?.name ?? row.name ?? "用户 \(resolvedUid)"
            let resolvedFace = BiliURLNormalizer.normalizeImageURL(row.uinfo?.base?.face ?? row.face ?? "")
            return LiveContributionRankMember(
                uid: resolvedUid,
                name: resolvedName,
                face: resolvedFace,
                rank: row.rank ?? (idx + 1),
                score: row.score ?? 0,
                medalName: row.uinfo?.medal?.name ?? "",
                medalLevel: row.uinfo?.medal?.level ?? 0
            )
        }

        return LiveContributionRankPage(
            count: payload.count ?? members.count,
            items: members
        )
    }

    public func reportLike(
        roomId: Int64,
        anchorId: Int64,
        clickTime: Int = 1
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-ucenter/v1/like_info_v3/like/likeReportV3") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = [
            "click_time=\(max(1, clickTime))",
            "room_id=\(roomId)",
            "uid=\(creds.mid)",
            "anchor_id=\(anchorId)",
            "web_location=444.8",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .wbi
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func fetchFansMedalPanel(page: Int = 1, pageSize: Int = 30) async throws -> [LiveFansMedalItem] {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-ucenter/v1/fansMedal/panel") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "page_size", value: String(max(1, pageSize))),
            SignedQueryItem(name: "target_id", value: String(creds.mid)),
        ]

        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                struct Medal: Decodable, Sendable {
                    let medalId: Int64?
                    let targetId: Int64?
                    let medalName: String?
                    let level: Int?
                    let isLighted: Int?
                    let wearingStatus: Int?

                    private enum CodingKeys: String, CodingKey {
                        case medalId = "medal_id"
                        case targetId = "target_id"
                        case medalName = "medal_name"
                        case level
                        case isLighted = "is_lighted"
                        case wearingStatus = "wearing_status"
                    }
                }

                struct AnchorInfo: Decodable, Sendable {
                    let nickName: String?

                    private enum CodingKeys: String, CodingKey {
                        case nickName = "nick_name"
                    }
                }

                let medal: Medal?
                let anchorInfo: AnchorInfo?

                private enum CodingKeys: String, CodingKey {
                    case medal
                    case anchorInfo = "anchor_info"
                }
            }

            let list: [Entry]?
            let specialList: [Entry]?

            private enum CodingKeys: String, CodingKey {
                case list
                case specialList = "special_list"
            }
        }

        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        var seen = Set<Int64>()
        var result: [LiveFansMedalItem] = []
        for entry in (payload.specialList ?? []) + (payload.list ?? []) {
            guard let medal = entry.medal, let medalId = medal.medalId, medalId > 0 else { continue }
            guard seen.insert(medalId).inserted else { continue }
            result.append(
                LiveFansMedalItem(
                    medalId: medalId,
                    targetId: medal.targetId ?? 0,
                    targetName: entry.anchorInfo?.nickName ?? "主播",
                    medalName: medal.medalName ?? "",
                    level: medal.level ?? 0,
                    isLighted: (medal.isLighted ?? 0) == 1,
                    isWearing: (medal.wearingStatus ?? 0) == 1
                )
            )
        }
        return result
    }

    public func wearMedal(medalId: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-ucenter/v1/fansMedal/wear") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = [
            "medal_id=\(medalId)",
            "target_id=0",
            "room_id=0",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func takeOffMedal() async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-ucenter/v1/fansMedal/take_off") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = [
            "target_id=0",
            "room_id=0",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func deleteMedal(medalId: Int64) async throws {
        guard medalId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的勋章 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-ucenter/v1/fansMedal/web_room/del_medal") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = [
            "medal_id=\(medalId)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }
}

// MARK: - 4. 私信关键词屏蔽管理 (gRPC bilibili.app.im.v1.im)

public struct WhisperKeywordBlockList: Sendable, Equatable {
    public let keywords: [String]
    public let listLimit: Int
    public let charLimit: Int
    public let listLimitText: String

    public init(
        keywords: [String],
        listLimit: Int = 50,
        charLimit: Int = 20,
        listLimitText: String = ""
    ) {
        self.keywords = keywords
        self.listLimit = listLimit
        self.charLimit = charLimit
        self.listLimitText = listLimitText
    }
}

public struct WhisperKeywordBlockService: Sendable {
    public let client: BiliClient
    public let grpcClient: GrpcClient

    public init(client: BiliClient) {
        self.client = client
        self.grpcClient = GrpcClient(client: client)
    }

    public func fetchKeywords() async throws -> WhisperKeywordBlockList {
        let responseBytes = try await grpcClient.unaryCall(
            path: "/bilibili.app.im.v1.im/KeywordBlockingList",
            requestPayload: Data(),
            role: .main
        )
        return try Self.decodeListReply(responseBytes)
    }

    public func addKeyword(_ keyword: String) async throws -> String {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "关键词不能为空")
        }
        var writer = ProtoWriter()
        writer.string(field: 1, value: trimmed)

        let responseBytes = try await grpcClient.unaryCall(
            path: "/bilibili.app.im.v1.im/KeywordBlockingAdd",
            requestPayload: writer.data,
            role: .main
        )
        return Self.decodeToastReply(responseBytes)
    }

    public func deleteKeyword(_ keyword: String) async throws -> String {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "关键词不能为空")
        }
        var writer = ProtoWriter()
        writer.string(field: 1, value: trimmed)

        let responseBytes = try await grpcClient.unaryCall(
            path: "/bilibili.app.im.v1.im/KeywordBlockingDelete",
            requestPayload: writer.data,
            role: .main
        )
        return Self.decodeToastReply(responseBytes)
    }

    public static func decodeListReply(_ data: Data) throws -> WhisperKeywordBlockList {
        var reader = ProtoReader(data: data)
        var keywords: [String] = []
        var listLimit = 50
        var charLimit = 20
        var listLimitText = ""

        try reader.forEachField { field in
            switch field.fieldNumber {
            case 1:
                if let itemBytes = field.bytesValue {
                    var itemReader = ProtoReader(data: itemBytes)
                    try itemReader.forEachField { subField in
                        if subField.fieldNumber == 1, let kw = subField.stringValue, !kw.isEmpty {
                            keywords.append(kw)
                        }
                    }
                }
            case 2:
                if let v = field.int64Value { listLimit = Int(v) }
            case 3:
                if let v = field.int64Value { charLimit = Int(v) }
            case 4:
                if let text = field.stringValue { listLimitText = text }
            default:
                break
            }
        }
        return WhisperKeywordBlockList(
            keywords: keywords,
            listLimit: listLimit,
            charLimit: charLimit,
            listLimitText: listLimitText
        )
    }

    public static func decodeToastReply(_ data: Data) -> String {
        var reader = ProtoReader(data: data)
        var toast = ""
        try? reader.forEachField { field in
            if field.fieldNumber == 1, let text = field.stringValue {
                toast = text
            }
        }
        return toast
    }
}

// MARK: - 5. UP 主空间公开追番 & 公开收藏夹

public struct SpacePublicBangumiItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let seasonId: Int64
    public let title: String
    public let cover: String
    public let seasonTypeName: String
    public let progress: String
    public let badge: String

    public init(
        seasonId: Int64,
        title: String,
        cover: String,
        seasonTypeName: String,
        progress: String,
        badge: String
    ) {
        self.id = seasonId
        self.seasonId = seasonId
        self.title = title
        self.cover = cover
        self.seasonTypeName = seasonTypeName
        self.progress = progress
        self.badge = badge
    }
}

public struct SpacePublicFavFolder: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let mediaId: Int64
    public let title: String
    public let mediaCount: Int

    public init(mediaId: Int64, title: String, mediaCount: Int) {
        self.id = mediaId
        self.mediaId = mediaId
        self.title = title
        self.mediaCount = mediaCount
    }
}

public struct SpaceMoreTabsService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchPublicBangumi(
        vmid: Int64,
        type: Int = 1,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> [SpacePublicBangumiItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/space/bangumi/follow/list") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "vmid", value: String(vmid)),
            SignedQueryItem(name: "type", value: String(type)),
            SignedQueryItem(name: "pn", value: String(max(1, page))),
            SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
        ]

        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let seasonId: Int64?
                let title: String?
                let cover: String?
                let seasonTypeName: String?
                let progress: String?
                let badge: String?

                private enum CodingKeys: String, CodingKey {
                    case seasonId = "season_id"
                    case title
                    case cover
                    case seasonTypeName = "season_type_name"
                    case progress
                    case badge
                }
            }

            let list: [Entry]?
        }

        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        return (payload.list ?? []).compactMap { entry in
            guard let sid = entry.seasonId, sid > 0 else { return nil }
            return SpacePublicBangumiItem(
                seasonId: sid,
                title: entry.title ?? "",
                cover: BiliURLNormalizer.normalizeImageURL(entry.cover ?? ""),
                seasonTypeName: entry.seasonTypeName ?? "",
                progress: entry.progress ?? "",
                badge: entry.badge ?? ""
            )
        }
    }

    public func fetchPublicFavFolders(
        upMid: Int64,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> [SpacePublicFavFolder] {
        guard let url = URL(string: "\(BiliHost.api)/x/v3/fav/folder/created/list") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "up_mid", value: String(upMid)),
            SignedQueryItem(name: "pn", value: String(max(1, page))),
            SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
        ]

        struct Payload: Decodable, Sendable {
            struct Folder: Decodable, Sendable {
                let id: Int64?
                let title: String?
                let mediaCount: Int?

                private enum CodingKeys: String, CodingKey {
                    case id
                    case title
                    case mediaCount = "media_count"
                }
            }

            let list: [Folder]?
        }

        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        return (payload.list ?? []).compactMap { folder in
            guard let mid = folder.id, mid > 0 else { return nil }
            return SpacePublicFavFolder(
                mediaId: mid,
                title: folder.title ?? "收藏夹",
                mediaCount: folder.mediaCount ?? 0
            )
        }
    }
}
