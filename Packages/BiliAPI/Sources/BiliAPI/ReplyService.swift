import Foundation
import BiliWire

private final class WebReplyItemBox: Decodable, Sendable {
    struct LevelInfo: Decodable, Sendable {
        let currentLevel: Int?

        private enum CodingKeys: String, CodingKey {
            case currentLevel = "current_level"
        }
    }

    struct VipLabel: Decodable, Sendable {
        let text: String?
    }

    struct Vip: Decodable, Sendable {
        let vipStatus: Int?
        let vipType: Int?
        let label: VipLabel?
    }

    struct FansDetail: Decodable, Sendable {
        let medalName: String?
        let level: Int?

        private enum CodingKeys: String, CodingKey {
            case medalName = "medal_name"
            case level
        }
    }

    struct Member: Decodable, Sendable {
        let uname: String?
        let avatar: String?
        let levelInfo: LevelInfo?
        let vip: Vip?
        let fansDetail: FansDetail?

        private enum CodingKeys: String, CodingKey {
            case uname
            case avatar
            case levelInfo = "level_info"
            case vip
            case fansDetail = "fans_detail"
        }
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

    struct RichTextNote: Decodable, Sendable {
        let clickURL: String?
        let images: [String]?
        let summary: String?

        private enum CodingKeys: String, CodingKey {
            case clickURL = "click_url"
            case images
            case summary
        }
    }

    struct RichText: Decodable, Sendable {
        let note: RichTextNote?
    }

    struct Content: Decodable, Sendable {
        let message: String?
        let pictures: [Picture]?
        let emote: [String: Emote]?
        let richText: RichText?

        private enum CodingKeys: String, CodingKey {
            case message
            case pictures
            case emote
            case richText = "rich_text"
        }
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
    let dialog: Int64?
    let ctime: Int64?
    let like: Int64?
    let action: Int?
    let rcount: Int?
    let noteCvid: Int64?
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
        case dialog
        case ctime
        case like
        case action
        case rcount
        case noteCvid = "note_cvid"
        case member
        case content
        case upAction = "up_action"
        case replyControl = "reply_control"
        case replies
    }

    func toModel(defaultOid: Int64, isPinned: Bool = false, upperMid: Int64 = 0) -> ReplyComment {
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
        let resolvedOid = oid ?? defaultOid
        let resolvedMid = mid ?? 0
        let previews = (replies ?? []).map { $0.toModel(defaultOid: resolvedOid, upperMid: upperMid) }
        let isVipActive = (member?.vip?.vipStatus ?? 0) == 1
        let resolvedNote: ReplyCommentNote?
        if let rawNote = content?.richText?.note {
            let normalizedImages = (rawNote.images ?? []).map { BiliURLNormalizer.normalizeImageURL($0) }.filter { !$0.isEmpty }
            let noteURL = rawNote.clickURL ?? ""
            let noteSummary = rawNote.summary ?? ""
            if (noteCvid ?? 0) > 0 || !noteURL.isEmpty || !normalizedImages.isEmpty || !noteSummary.isEmpty {
                resolvedNote = ReplyCommentNote(
                    cvid: noteCvid ?? 0,
                    clickURL: noteURL,
                    images: normalizedImages,
                    summary: noteSummary
                )
            } else {
                resolvedNote = nil
            }
        } else if let cvid = noteCvid, cvid > 0 {
            resolvedNote = ReplyCommentNote(cvid: cvid)
        } else {
            resolvedNote = nil
        }
        return ReplyComment(
            rpid: rpid,
            oid: resolvedOid,
            mid: resolvedMid,
            root: root ?? 0,
            parent: parent ?? 0,
            dialog: dialog ?? 0,
            uname: member?.uname ?? "",
            avatar: member?.avatar ?? "",
            message: content?.message ?? "",
            like: like ?? 0,
            ctime: ctime ?? 0,
            replyCount: rcount ?? previews.count,
            isLiked: (action ?? 0) == 1,
            isHated: (action ?? 0) == 2,
            isUpLiked: upAction?.like ?? false,
            isPinned: isPinned,
            isUpAuthor: upperMid > 0 && resolvedMid == upperMid,
            memberLevel: member?.levelInfo?.currentLevel ?? 0,
            isVip: isVipActive,
            vipLabel: isVipActive ? (member?.vip?.label?.text ?? "") : "",
            fansMedalName: member?.fansDetail?.medalName ?? "",
            fansMedalLevel: member?.fansDetail?.level ?? 0,
            location: replyControl?.location ?? "",
            pictures: pictures,
            emotes: emotes,
            previewReplies: previews,
            note: resolvedNote
        )
    }
}

private struct WebReplyListPayload: Decodable, Sendable {
    struct Upper: Decodable, Sendable {
        let mid: Int64?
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

    struct Upper: Decodable, Sendable {
        let mid: Int64?
    }

    let page: Page?
    let upper: Upper?
    let root: WebReplyItemBox?
    let replies: [WebReplyItemBox]?
}

private struct WebDialogReplyPayload: Decodable, Sendable {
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
        // When logged in, `/x/v2/reply` with `pn/ps` returns complete comment pages reliably
        // without the WBI `pagination_str` truncation bug (matching PiliPlus #3504).
        let isLoggedIn = (try? await client.router.credentials(for: .recommend)?.isLoggedIn) ?? false

        if !isLoggedIn, let wbiURL = URL(string: "\(BiliHost.api)/x/v2/reply/wbi/main") {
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
                if !parsed.isEmpty {
                    return parsed
                }
            }
        }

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
        let upperMid = payload.upper?.mid ?? 0

        if includePinned, let pinned = payload.upper?.top {
            let model = pinned.toModel(defaultOid: oid, isPinned: true, upperMid: upperMid)
            if seenIDs.insert(model.rpid).inserted {
                result.append(model)
            }
        }

        for item in payload.replies ?? [] {
            let model = item.toModel(defaultOid: oid, upperMid: upperMid)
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
        pageSize: Int = 20,
        sort: Int = 0
    ) async throws -> ReplySubPage {
        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/reply") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "oid", value: String(oid)),
            SignedQueryItem(name: "type", value: String(type)),
            SignedQueryItem(name: "root", value: String(root)),
            SignedQueryItem(name: "pn", value: String(max(1, page))),
            SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
        ]
        if sort != 0 {
            queryItems.append(SignedQueryItem(name: "sort", value: String(sort)))
        }

        let payload: WebSubReplyPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        let upperMid = payload.upper?.mid ?? 0
        let replies = (payload.replies ?? []).map { $0.toModel(defaultOid: oid, upperMid: upperMid) }
        return ReplySubPage(
            root: payload.root?.toModel(defaultOid: oid, upperMid: upperMid),
            replies: replies,
            page: payload.page?.num ?? page,
            pageSize: payload.page?.size ?? pageSize,
            totalCount: payload.page?.count ?? replies.count
        )
    }

    public func fetchDialogReplies(
        oid: Int64,
        root: Int64,
        dialog: Int64,
        type: Int = 1,
        size: Int = 20,
        minFloor: Int? = nil
    ) async throws -> [ReplyComment] {
        guard let url = URL(string: "\(BiliHost.api)/x/v2/reply/dialog/cursor") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "type", value: String(type)),
            SignedQueryItem(name: "oid", value: String(oid)),
            SignedQueryItem(name: "root", value: String(root)),
            SignedQueryItem(name: "dialog", value: String(dialog)),
            SignedQueryItem(name: "size", value: String(max(1, size))),
        ]
        if let minFloor {
            queryItems.append(SignedQueryItem(name: "min_floor", value: String(minFloor)))
        }

        let payload: WebDialogReplyPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        return (payload.replies ?? []).map { $0.toModel(defaultOid: oid) }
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
        var isHated = false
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
                                isHated = (action == 2)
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
            isHated: isHated,
            isUpLiked: isUpLiked,
            location: location,
            pictures: pictures,
            previewReplies: previewReplies
        )
    }

    public func fetchReplyEmotes() async throws -> [ReplyEmoteItem] {
        let packages = try await fetchReplyEmotePackages()
        var result: [ReplyEmoteItem] = []
        var seen = Set<String>()
        for pkg in packages {
            for emote in pkg.emotes {
                guard seen.insert(emote.text).inserted else { continue }
                result.append(emote)
            }
        }
        return result
    }

    public func fetchReplyEmotePackages() async throws -> [ReplyEmotePackage] {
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

                let id: Int64?
                let text: String?
                let url: String?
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

        var result: [ReplyEmotePackage] = []
        for (index, pkg) in (payload.packages ?? []).enumerated() {
            let pkgName = (pkg.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = pkgName.isEmpty ? "表情包 \(index + 1)" : pkgName
            var seen = Set<String>()
            var emotes: [ReplyEmoteItem] = []
            for emote in pkg.emote ?? [] {
                let text = (emote.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, seen.insert(text).inserted else { continue }
                emotes.append(
                    ReplyEmoteItem(
                        id: emote.id ?? Int64(emotes.count + 1),
                        text: text,
                        url: BiliURLNormalizer.normalizeImageURL(emote.url ?? ""),
                        packageName: resolvedName
                    )
                )
            }
            guard !emotes.isEmpty else { continue }
            result.append(
                ReplyEmotePackage(
                    id: pkg.id ?? Int64(index + 1),
                    name: resolvedName,
                    iconURL: BiliURLNormalizer.normalizeImageURL(pkg.url ?? ""),
                    emotes: emotes
                )
            )
        }
        return result
    }

    public func searchMentionUsers(keyword: String) async throws -> [ReplyMentionUser] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/type") else {
            throw BiliAPIError.invalidURL
        }

        struct UserSearchPayload: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                let mid: Int64?
                let uname: String?
                let upic: String?
                let usign: String?
            }
            let result: [Item]?
        }

        let payload: UserSearchPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "search_type", value: "bili_user"),
                SignedQueryItem(name: "keyword", value: trimmed),
                SignedQueryItem(name: "page", value: "1"),
                SignedQueryItem(name: "page_size", value: "12"),
            ],
            role: .recommend,
            signing: .wbi
        )

        return (payload.result ?? []).compactMap { item in
            guard let mid = item.mid, mid > 0 else { return nil }
            let uname = (item.uname ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uname.isEmpty else { return nil }
            return ReplyMentionUser(
                mid: mid,
                uname: uname,
                avatar: BiliURLNormalizer.normalizeImageURL(item.upic ?? ""),
                sign: item.usign ?? ""
            )
        }
    }
}

public struct ReplyMentionUser: Identifiable, Hashable, Sendable {
    public let mid: Int64
    public let uname: String
    public let avatar: String
    public let sign: String

    public var id: Int64 { mid }

    public init(mid: Int64, uname: String, avatar: String = "", sign: String = "") {
        self.mid = mid
        self.uname = uname
        self.avatar = avatar
        self.sign = sign
    }
}

public struct ReplyEmotePackage: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let iconURL: String
    public let emotes: [ReplyEmoteItem]

    public init(id: Int64, name: String, iconURL: String = "", emotes: [ReplyEmoteItem]) {
        self.id = id
        self.name = name
        self.iconURL = iconURL
        self.emotes = emotes
    }

    public static let builtInDefaultPackages: [ReplyEmotePackage] = [
        ReplyEmotePackage(id: 0, name: "常用", emotes: ReplyEmoteItem.builtInDefaults)
    ]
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
