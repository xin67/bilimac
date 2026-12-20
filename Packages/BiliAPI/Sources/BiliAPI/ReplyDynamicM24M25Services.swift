import Foundation

// MARK: - 评论 / 动态可见性反诈检测结果

public enum AntiFraudCheckResult: Sendable, Equatable {
    case visible
    case shadowBanned
    case deleted
    case failed(String)

    public var displayLabel: String {
        switch self {
        case .visible: return "正常可见"
        case .shadowBanned: return "疑似仅自己可见"
        case .deleted: return "疑似已被系统删除"
        case let .failed(msg): return "检测失败：\(msg)"
        }
    }
}

// MARK: - 个人历史评论条目（我的评论）

public struct MyReplyRecord: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let oid: Int64
    public let type: Int
    public let message: String
    public let targetTitle: String
    public let targetURL: String
    public let ctime: Int64

    public init(
        id: Int64,
        oid: Int64,
        type: Int = 1,
        message: String,
        targetTitle: String = "",
        targetURL: String = "",
        ctime: Int64 = 0
    ) {
        self.id = id
        self.oid = oid
        self.type = type
        self.message = message
        self.targetTitle = targetTitle
        self.targetURL = targetURL
        self.ctime = ctime
    }
}

// MARK: - ReplyM24Service

public struct ReplyM24Service: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    /// 发评反诈：以匿名路由回查评论在公开视图中是否可见
    public func checkCommentVisibility(
        oid: Int64,
        type: Int = 1,
        rpid: Int64,
        root: Int64 = 0
    ) async -> AntiFraudCheckResult {
        guard oid > 0, rpid > 0 else { return .failed("参数无效") }
        let path = root > 0 ? "/x/v2/reply/reply" : "/x/v2/reply/main"
        guard let url = URL(string: "\(BiliHost.api)\(path)") else {
            return .failed("地址无效")
        }
        var items = [
            SignedQueryItem(name: "oid", value: String(oid)),
            SignedQueryItem(name: "type", value: String(type)),
        ]
        if root > 0 {
            items.append(SignedQueryItem(name: "root", value: String(root)))
            items.append(SignedQueryItem(name: "pn", value: "1"))
            items.append(SignedQueryItem(name: "ps", value: "20"))
        } else {
            items.append(SignedQueryItem(name: "mode", value: "2")) // 最新
            items.append(SignedQueryItem(name: "ps", value: "20"))
        }

        struct ProbePayload: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let rpid: Int64?
            }
            let replies: [Item]?
        }

        func probeOnce() async throws -> AntiFraudCheckResult {
            let anonPayload: ProbePayload = try await client.request(
                url: url,
                method: .get,
                queryItems: items,
                role: .anonymous,
                signing: .none
            )
            if (anonPayload.replies ?? []).contains(where: { $0.rpid == rpid }) {
                return .visible
            }
            let selfPayload: ProbePayload = try await client.request(
                url: url,
                method: .get,
                queryItems: items,
                role: .main,
                signing: .none
            )
            if (selfPayload.replies ?? []).contains(where: { $0.rpid == rpid }) {
                return .shadowBanned
            }
            return .deleted
        }

        do {
            let first = try await probeOnce()
            if first == .visible { return .visible }
            // Bilibili comment indexing can lag ~1s after post; retry once before flagging shadow-banned/deleted.
            try? await Task.sleep(for: .milliseconds(1200))
            return try await probeOnce()
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 点踩 / 取消点踩评论（/x/v2/reply/hate）
    public func hateReply(oid: Int64, type: Int = 1, rpid: Int64, isHate: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/hate") else {
            throw BiliAPIError.invalidURL
        }
        let body = "oid=\(oid)&type=\(type)&rpid=\(rpid)&action=\(isHate ? 1 : 0)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    /// 举报评论（/x/v2/reply/report）
    public func reportReply(
        oid: Int64,
        type: Int = 1,
        rpid: Int64,
        reason: Int = 1,
        content: String = ""
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/report") else {
            throw BiliAPIError.invalidURL
        }
        let body = "oid=\(oid)&type=\(type)&rpid=\(rpid)&reason=\(reason)&content=\(BiliCrypto.rfc3986Encode(content))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    /// 置顶 / 取消置顶评论（UP 主权限，/x/v2/reply/top）
    public func topReply(oid: Int64, type: Int = 1, rpid: Int64, isTop: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/top") else {
            throw BiliAPIError.invalidURL
        }
        let body = "oid=\(oid)&type=\(type)&rpid=\(rpid)&action=\(isTop ? 1 : 0)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    /// 发送带图评论（/x/v2/reply/add 附带 pictures JSON）
    public func postReplyWithImages(
        oid: Int64,
        type: Int = 1,
        message: String,
        root: Int64 = 0,
        parent: Int64 = 0,
        pictures: [UploadedBfsImage]
    ) async throws -> Int64 {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/add") else {
            throw BiliAPIError.invalidURL
        }
        var pairs: [(String, String)] = [
            ("oid", String(oid)),
            ("type", String(type)),
            ("message", message),
            ("plat", "1"),
            ("csrf", creds.csrf),
        ]
        if root > 0 { pairs.append(("root", String(root))) }
        if parent > 0 { pairs.append(("parent", String(parent))) }
        if !pictures.isEmpty {
            struct PicEntry: Encodable {
                let img_src: String
                let img_width: Int
                let img_height: Int
                let img_size: Double
            }
            let encoded = try JSONEncoder().encode(
                pictures.map {
                    PicEntry(
                        img_src: $0.url,
                        img_width: max(1, $0.width),
                        img_height: max(1, $0.height),
                        img_size: max(1.0, $0.size)
                    )
                }
            )
            if let json = String(data: encoded, encoding: .utf8) {
                pairs.append(("pictures", json))
            }
        }
        let body = pairs
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
        struct AddPayload: Decodable, Sendable {
            let rpid: Int64?
        }
        let payload: AddPayload = try await client.request(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        return payload.rpid ?? 0
    }
}

// MARK: - 评论细粒度过滤引擎

public struct CommentFilterPolicy: Sendable, Equatable {
    public var maxAtCount: Int
    public var blockAtOnly: Bool
    public var blockCopyIntro: Bool
    public var blockCommercial: Bool
    public var blockedKeywords: [String]

    public init(
        maxAtCount: Int = 0,
        blockAtOnly: Bool = false,
        blockCopyIntro: Bool = false,
        blockCommercial: Bool = false,
        blockedKeywords: [String] = []
    ) {
        self.maxAtCount = maxAtCount
        self.blockAtOnly = blockAtOnly
        self.blockCopyIntro = blockCopyIntro
        self.blockCommercial = blockCommercial
        self.blockedKeywords = blockedKeywords
    }
}

public enum CommentFilterEngine {
    public static let commercialMarkers: [String] = [
        "广告", "推广", "带货", "领券", "券后", "好物推荐", "下单", "淘宝", "拼多多", "京东", "tb.cn", "jd.com", "pinduoduo", "b23.tv/cm",
    ]

    public static func shouldBlock(
        message: String,
        policy: CommentFilterPolicy,
        videoIntro: String = ""
    ) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }

        if policy.maxAtCount > 0 {
            let atCount = trimmed.filter { $0 == "@" }.count
            if atCount >= policy.maxAtCount { return true }
        }

        if policy.blockAtOnly {
            let stripped = trimmed
                .replacingOccurrences(of: #"@\S+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if stripped.isEmpty && trimmed.contains("@") {
                return true
            }
        }

        if policy.blockCopyIntro && !videoIntro.isEmpty {
            let normIntro = videoIntro.trimmingCharacters(in: .whitespacesAndNewlines)
            if normIntro.count >= 12 && normIntro.contains(trimmed) && trimmed.count >= 10 {
                return true
            }
        }

        let lower = trimmed.lowercased()
        if policy.blockCommercial && commercialMarkers.contains(where: { lower.contains($0) }) {
            return true
        }

        for kw in policy.blockedKeywords {
            let cleanKw = kw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !cleanKw.isEmpty && lower.contains(cleanKw) {
                return true
            }
        }
        return false
    }
}

// MARK: - DynamicM25Service（动态反诈与正在直播的关注 UP 主）

public struct LiveFollowedUpItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let mid: Int64
    public let roomId: Int64
    public let name: String
    public let face: String
    public let title: String

    public init(mid: Int64, roomId: Int64, name: String, face: String, title: String) {
        self.id = mid
        self.mid = mid
        self.roomId = roomId
        self.name = name
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.title = title
    }
}

public struct DynamicM25Service: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    /// 发布 / 转发动态反诈可见性检查
    public func checkDynamicVisibility(dynamicId: String) async -> AntiFraudCheckResult {
        guard !dynamicId.isEmpty else { return .failed("动态 ID 为空") }
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/detail") else {
            return .failed("地址无效")
        }
        struct Payload: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let idStr: String?
                private enum CodingKeys: String, CodingKey {
                    case idStr = "id_str"
                }
            }
            let item: Item?
        }
        do {
            let anon: Payload = try await client.request(
                url: url,
                method: .get,
                queryItems: [SignedQueryItem(name: "id", value: dynamicId)],
                role: .anonymous,
                signing: .none
            )
            if anon.item?.idStr == dynamicId {
                return .visible
            }
            let own: Payload = try await client.request(
                url: url,
                method: .get,
                queryItems: [SignedQueryItem(name: "id", value: dynamicId)],
                role: .main,
                signing: .none
            )
            return own.item?.idStr == dynamicId ? .shadowBanned : .deleted
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 获取动态页顶部「正在直播的关注 UP 主」（/x/polymer/web-dynamic/v1/portal）
    public func fetchLiveFollowedUps() async throws -> [LiveFollowedUpItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/portal") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct LiveItem: Decodable, Sendable {
                let mid: Int64?
                let roomId: Int64?
                let uname: String?
                let face: String?
                let title: String?

                private enum CodingKeys: String, CodingKey {
                    case mid, uname, face, title
                    case roomId = "room_id"
                }
            }
            struct LiveUsers: Decodable, Sendable {
                let items: [LiveItem]?
            }
            let liveUsers: LiveUsers?

            private enum CodingKeys: String, CodingKey {
                case liveUsers = "live_users"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )
        return (payload.liveUsers?.items ?? []).compactMap { item in
            guard let mid = item.mid, let roomId = item.roomId, roomId > 0 else { return nil }
            return LiveFollowedUpItem(
                mid: mid,
                roomId: roomId,
                name: item.uname ?? "主播",
                face: item.face ?? "",
                title: item.title ?? "正在直播"
            )
        }
    }
}
