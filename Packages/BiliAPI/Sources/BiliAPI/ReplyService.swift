import Foundation
import BiliWire

private final class WebReplyItemBox: Decodable, Sendable {
    struct Member: Decodable, Sendable {
        let uname: String?
        let avatar: String?
    }

    struct Picture: Decodable, Sendable {
        let imgSrc: String?

        private enum CodingKeys: String, CodingKey {
            case imgSrc = "img_src"
        }
    }

    struct EmoteMeta: Decodable, Sendable {
        let size: Int?
    }

    struct Emote: Decodable, Sendable {
        let text: String?
        let url: String?
        let meta: EmoteMeta?
    }

    struct Content: Decodable, Sendable {
        let message: String?
        let pictures: [Picture]?
        let emote: [String: Emote]?
    }

    struct UpAction: Decodable, Sendable {
        let like: Bool?
    }

    struct ReplyControl: Decodable, Sendable {
        let location: String?
    }

    let rpid: Int64
    let oid: Int64?
    let mid: Int64?
    let root: Int64?
    let parent: Int64?
    let ctime: Int64?
    let like: Int64?
    let action: Int?
    let rcount: Int?
    let member: Member?
    let content: Content?
    let upAction: UpAction?
    let replyControl: ReplyControl?
    let replies: [WebReplyItemBox]?

    private enum CodingKeys: String, CodingKey {
        case rpid
        case oid
        case mid
        case root
        case parent
        case ctime
        case like
        case action
        case rcount
        case member
        case content
        case upAction = "up_action"
        case replyControl = "reply_control"
        case replies
    }

    func toModel(defaultOid: Int64, isPinned: Bool = false) -> ReplyComment {
        let pictures = (content?.pictures ?? []).compactMap(\.imgSrc).filter { !$0.isEmpty }
        var emotes: [String: ReplyCommentEmote] = [:]
        if let rawEmotes = content?.emote {
            for (key, value) in rawEmotes {
                let token = (value.text?.isEmpty == false ? value.text : nil) ?? key
                let url = BiliURLNormalizer.normalizeImageURL(value.url ?? "")
                guard !token.isEmpty, !url.isEmpty else { continue }
                emotes[token] = ReplyCommentEmote(
                    text: token,
                    url: url,
                    size: value.meta?.size ?? 1
                )
            }
        }
        let previews = (replies ?? []).map { $0.toModel(defaultOid: oid ?? defaultOid) }
        return ReplyComment(
            rpid: rpid,
            oid: oid ?? defaultOid,
            mid: mid ?? 0,
            root: root ?? 0,
            parent: parent ?? 0,
            uname: member?.uname ?? "",
            avatar: member?.avatar ?? "",
            message: content?.message ?? "",
            like: like ?? 0,
            ctime: ctime ?? 0,
            replyCount: rcount ?? previews.count,
            isLiked: (action ?? 0) == 1,
            isUpLiked: upAction?.like ?? false,
            isPinned: isPinned,
            location: replyControl?.location ?? "",
            pictures: pictures,
            emotes: emotes,
            previewReplies: previews
        )
    }
}

private struct WebReplyListPayload: Decodable, Sendable {
    struct Upper: Decodable, Sendable {
        let top: WebReplyItemBox?
    }

    let upper: Upper?
    let replies: [WebReplyItemBox]?
}

private struct WebSubReplyPayload: Decodable, Sendable {
    struct Page: Decodable, Sendable {
        let num: Int?
        let size: Int?
        let count: Int?
    }

    let page: Page?
    let root: WebReplyItemBox?
    let replies: [WebReplyItemBox]?
}

private struct WebReplyAddPayload: Decodable, Sendable {
    let rpid: Int64?
    let reply: WebReplyItemBox?
}

public struct ReplyService: Sendable {
    public let client: BiliClient
    public let grpcClient: GrpcClient

    public init(client: BiliClient) {
        self.client = client
        self.grpcClient = GrpcClient(client: client)
    }

    public func fetchReplies(
        oid: Int64,
        type: Int = 1,
        page: Int = 1,
        sort: Int = 2
    ) async throws -> [ReplyComment] {
        // Primary: WBI-signed /x/v2/reply/wbi/main (mode 3 = hot, 2 = latest)
        if let wbiURL = URL(string: "\(BiliHost.api)/x/v2/reply/wbi/main") {
            let mode = sort == 0 ? 2 : 3
            let paginationJSON = page <= 1 ? "{\"offset\":\"\"}" : "{\"offset\":\"{\\\"type\\\":1,\\\"direction\\\":1,\\\"Data\\\":{\\\"cursor\\\":\(page)}}\"}"
            let wbiItems = [
                SignedQueryItem(name: "oid", value: String(oid)),
                SignedQueryItem(name: "type", value: String(type)),
                SignedQueryItem(name: "mode", value: String(mode)),
                SignedQueryItem(name: "next", value: String(max(0, page - 1))),
                SignedQueryItem(name: "pagination_str", value: paginationJSON),
                SignedQueryItem(name: "plat", value: "1"),
                SignedQueryItem(name: "web_location", value: "1315875"),
            ]
            if let payload: WebReplyListPayload = try? await client.request(
                url: wbiURL,
                method: .get,
                queryItems: wbiItems,
                role: .recommend,
                signing: .wbi
            ) {
                let parsed = Self.mapWebReplyList(payload, oid: oid, includePinned: page == 1)
                if !parsed.isEmpty || page > 1 {
                    return parsed
                }
            }
        }

        // Fallback: legacy /x/v2/reply
        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "oid", value: String(oid)),
            SignedQueryItem(name: "type", value: String(type)),
            SignedQueryItem(name: "pn", value: String(page)),
            SignedQueryItem(name: "ps", value: "20"),
            SignedQueryItem(name: "sort", value: String(sort)),
        ]

        let payload: WebReplyListPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        return Self.mapWebReplyList(payload, oid: oid, includePinned: page == 1)
    }

    private static func mapWebReplyList(
        _ payload: WebReplyListPayload,
        oid: Int64,
        includePinned: Bool
    ) -> [ReplyComment] {
        var result: [ReplyComment] = []
        var seenIDs = Set<Int64>()

        if includePinned, let pinned = payload.upper?.top {
            let model = pinned.toModel(defaultOid: oid, isPinned: true)
            if seenIDs.insert(model.rpid).inserted {
                result.append(model)
            }
        }

        for item in payload.replies ?? [] {
            let model = item.toModel(defaultOid: oid)
            if seenIDs.insert(model.rpid).inserted {
                result.append(model)
            }
        }

        return result
    }

    public func fetchSubReplies(
        oid: Int64,
        root: Int64,
        type: Int = 1,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> ReplySubPage {
        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/reply") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "oid", value: String(oid)),
            SignedQueryItem(name: "type", value: String(type)),
            SignedQueryItem(name: "root", value: String(root)),
            SignedQueryItem(name: "pn", value: String(max(1, page))),
            SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
        ]

        let payload: WebSubReplyPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        let replies = (payload.replies ?? []).map { $0.toModel(defaultOid: oid) }
        return ReplySubPage(
            root: payload.root?.toModel(defaultOid: oid),
            replies: replies,
            page: payload.page?.num ?? page,
            pageSize: payload.page?.size ?? pageSize,
            totalCount: payload.page?.count ?? replies.count
        )
    }

    public func postReply(
        oid: Int64,
        message: String,
        type: Int = 1,
        root: Int64 = 0,
        parent: Int64 = 0
    ) async throws -> ReplyComment {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "评论内容不能为空")
        }

        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/add") else {
            throw BiliAPIError.invalidURL
        }

        var parts = [
            "oid=\(oid)",
            "type=\(type)",
            "message=\(BiliCrypto.rfc3986Encode(trimmed))",
            "plat=1",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ]
        if root > 0 {
            parts.append("root=\(root)")
        }
        if parent > 0 {
            parts.append("parent=\(parent)")
        }

        let payload: WebReplyAddPayload = try await client.request(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(parts.joined(separator: "&").utf8),
            role: .main,
            signing: .none
        )

        if let reply = payload.reply {
            return reply.toModel(defaultOid: oid)
        }

        return ReplyComment(
            rpid: payload.rpid ?? Int64(Date().timeIntervalSince1970 * 1000),
            oid: oid,
            mid: creds.mid,
            root: root,
            parent: parent,
            uname: "我",
            message: trimmed,
            ctime: Int64(Date().timeIntervalSince1970)
        )
    }

    public func setReplyLike(
        oid: Int64,
        rpid: Int64,
        liked: Bool,
        type: Int = 1
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/action") else {
            throw BiliAPIError.invalidURL
        }

        let actionFlag = liked ? "1" : "0"
        let formBody = [
            "oid=\(oid)",
            "type=\(type)",
            "rpid=\(rpid)",
            "action=\(actionFlag)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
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

    public func deleteReply(
        oid: Int64,
        rpid: Int64,
        type: Int = 1
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/del") else {
            throw BiliAPIError.invalidURL
        }

        let formBody = [
            "oid=\(oid)",
            "type=\(type)",
            "rpid=\(rpid)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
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

    public func fetchMainListGrpc(
        oid: Int64,
        type: Int = 1,
        sort: Int = 2,
        nextOffset: String = ""
    ) async throws -> ReplyMainListGrpcPage {
        let grpcMode: Int32 = sort == 0 ? 2 : 3 // 2 = MAIN_LIST_TIME, 3 = MAIN_LIST_HOT
        var writer = ProtoWriter()
        writer.int64(field: 1, value: oid)
        writer.int64(field: 2, value: Int64(type))
        writer.message(field: 3) { cursor in
            cursor.int32(field: 3, value: grpcMode)
        }
        if !nextOffset.isEmpty {
            writer.message(field: 11) { pagination in
                pagination.string(field: 1, value: nextOffset)
            }
        }

        let responseBytes = try await grpcClient.unaryCall(
            path: "/bilibili.main.community.reply.v1.Reply/MainList",
            requestPayload: writer.data,
            role: .recommend
        )

        var reader = ProtoReader(data: responseBytes)
        var replies: [ReplyComment] = []
        var resolvedNextOffset = ""
        var isEnd = false

        do {
            try reader.forEachField { field in
                switch field.fieldNumber {
                case 1:
                    if let cursorData = field.bytesValue {
                        var cursorReader = ProtoReader(data: cursorData)
                        try cursorReader.forEachField { cursorField in
                            if cursorField.fieldNumber == 3, let v = cursorField.varintValue {
                                isEnd = (v != 0)
                            }
                        }
                    }
                case 2:
                    if let replyData = field.bytesValue,
                       let reply = try Self.parseGrpcReplyInfo(replyData, defaultOid: oid) {
                        replies.append(reply)
                    }
                case 20:
                    if let pageData = field.bytesValue {
                        var pageReader = ProtoReader(data: pageData)
                        try pageReader.forEachField { pageField in
                            if pageField.fieldNumber == 1, let offset = pageField.stringValue {
                                resolvedNextOffset = offset
                            }
                        }
                    }
                default:
                    break
                }
            }
        } catch {
            throw BiliAPIError.decodingFailed("Failed to decode Reply MainList gRPC response: \(error)")
        }

        return ReplyMainListGrpcPage(
            replies: replies,
            nextOffset: resolvedNextOffset,
            isEnd: isEnd
        )
    }

    private static func parseGrpcReplyInfo(_ data: Data, defaultOid: Int64, depth: Int = 0) throws -> ReplyComment? {
        var reader = ProtoReader(data: data)
        var rpid: Int64 = 0
        var oid: Int64 = defaultOid
        var root: Int64 = 0
        var parent: Int64 = 0
        var mid: Int64 = 0
        var like: Int64 = 0
        var ctime: Int64 = 0
        var replyCount = 0
        var uname = ""
        var avatar = ""
        var message = ""
        var isLiked = false
        var isUpLiked = false
        var location = ""
        var pictures: [String] = []
        var previewReplies: [ReplyComment] = []

        try reader.forEachField { field in
            switch field.fieldNumber {
            case 1:
                if depth == 0, let childData = field.bytesValue,
                   let child = try Self.parseGrpcReplyInfo(childData, defaultOid: oid, depth: 1) {
                    previewReplies.append(child)
                }
            case 2:
                rpid = field.int64Value ?? rpid
            case 3:
                oid = field.int64Value ?? oid
            case 5:
                mid = field.int64Value ?? mid
            case 6:
                root = field.int64Value ?? root
            case 7:
                parent = field.int64Value ?? parent
            case 9:
                like = field.int64Value ?? like
            case 10:
                ctime = field.int64Value ?? ctime
            case 11:
                replyCount = Int(field.int64Value ?? Int64(replyCount))
            case 12:
                if let contentData = field.bytesValue {
                    var contentReader = ProtoReader(data: contentData)
                    try contentReader.forEachField { cf in
                        if cf.fieldNumber == 1 {
                            message = cf.stringValue ?? message
                        } else if cf.fieldNumber == 13, let picData = cf.bytesValue {
                            var picReader = ProtoReader(data: picData)
                            try picReader.forEachField { pf in
                                if pf.fieldNumber == 1, let src = pf.stringValue, !src.isEmpty {
                                    pictures.append(src)
                                }
                            }
                        }
                    }
                }
            case 13:
                if let memberData = field.bytesValue {
                    var memberReader = ProtoReader(data: memberData)
                    try memberReader.forEachField { mf in
                        if mf.fieldNumber == 2 {
                            uname = mf.stringValue ?? uname
                        } else if mf.fieldNumber == 4 {
                            avatar = mf.stringValue ?? avatar
                        }
                    }
                }
            case 14:
                if let ctrlData = field.bytesValue {
                    var ctrlReader = ProtoReader(data: ctrlData)
                    try ctrlReader.forEachField { cf in
                        switch cf.fieldNumber {
                        case 1:
                            if let action = cf.varintValue {
                                isLiked = (action == 1)
                            }
                        case 2:
                            if let upLike = cf.varintValue {
                                isUpLiked = (upLike != 0)
                            }
                        case 26:
                            location = cf.stringValue ?? location
                        default:
                            break
                        }
                    }
                }
            default:
                break
            }
        }

        guard rpid > 0 else { return nil }
        return ReplyComment(
            rpid: rpid,
            oid: oid,
            mid: mid,
            root: root,
            parent: parent,
            uname: uname,
            avatar: avatar,
            message: message,
            like: like,
            ctime: ctime,
            replyCount: max(replyCount, previewReplies.count),
            isLiked: isLiked,
            isUpLiked: isUpLiked,
            location: location,
            pictures: pictures,
            previewReplies: previewReplies
        )
    }

    public func fetchReplyEmotes() async throws -> [ReplyEmoteItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/emote/user/panel/web") else {
            throw BiliAPIError.invalidURL
        }

        struct EmotePanelPayload: Decodable, Sendable {
            struct Package: Decodable, Sendable {
                struct Emote: Decodable, Sendable {
                    let id: Int64?
                    let text: String?
                    let url: String?
                }

                let text: String?
                let emote: [Emote]?
            }

            let packages: [Package]?
        }

        let payload: EmotePanelPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "business", value: "reply")],
            role: .recommend,
            signing: .none
        )

        var result: [ReplyEmoteItem] = []
        var seen = Set<String>()
        for pkg in payload.packages ?? [] {
            let pkgName = pkg.text ?? "表情"
            for emote in pkg.emote ?? [] {
                let text = (emote.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, seen.insert(text).inserted else { continue }
                result.append(
                    ReplyEmoteItem(
                        id: emote.id ?? Int64(result.count + 1),
                        text: text,
                        url: BiliURLNormalizer.normalizeImageURL(emote.url ?? ""),
                        packageName: pkgName
                    )
                )
            }
        }
        return result
    }
}

public struct ReplyEmoteItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let text: String
    public let url: String
    public let packageName: String

    public init(id: Int64, text: String, url: String = "", packageName: String = "常用") {
        self.id = id
        self.text = text
        self.url = url
        self.packageName = packageName
    }

    public static let builtInDefaults: [ReplyEmoteItem] = [
        ReplyEmoteItem(id: 1, text: "[doge]"),
        ReplyEmoteItem(id: 2, text: "[妙啊]"),
        ReplyEmoteItem(id: 3, text: "[打call]"),
        ReplyEmoteItem(id: 4, text: "[支持]"),
        ReplyEmoteItem(id: 5, text: "[笑哭]"),
        ReplyEmoteItem(id: 6, text: "[思考]"),
        ReplyEmoteItem(id: 7, text: "[吃瓜]"),
        ReplyEmoteItem(id: 8, text: "[脱单doge]"),
        ReplyEmoteItem(id: 9, text: "[点赞]"),
        ReplyEmoteItem(id: 10, text: "[大哭]"),
        ReplyEmoteItem(id: 11, text: "[偷笑]"),
        ReplyEmoteItem(id: 12, text: "[星星眼]"),
    ]
}
