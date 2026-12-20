import Foundation

// MARK: - UP 主空间扩展（课堂、图文、点赞/投币、舰长、充电榜、动态搜索、资料编辑）

public struct SpaceCheeseItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let title: String
    public let subtitle: String
    public let cover: String
    public let statusInfo: String
    public let link: String

    public init(
        id: Int64,
        title: String,
        subtitle: String = "",
        cover: String = "",
        statusInfo: String = "",
        link: String = ""
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.statusInfo = statusInfo
        self.link = link
    }
}

public struct SpaceOpusItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let cover: String
    public let statText: String
    public let jumpURL: String

    public init(id: String, title: String, cover: String = "", statText: String = "", jumpURL: String = "") {
        self.id = id
        self.title = title
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.statText = statText
        self.jumpURL = jumpURL
    }
}

public struct SpaceGuardMember: Identifiable, Hashable, Sendable {
    public var id: Int64 { uid }
    public let uid: Int64
    public let username: String
    public let face: String
    public let guardLevel: Int
    public let medalName: String
    public let medalLevel: Int

    public init(
        uid: Int64,
        username: String,
        face: String = "",
        guardLevel: Int = 3,
        medalName: String = "",
        medalLevel: Int = 0
    ) {
        self.uid = uid
        self.username = username
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.guardLevel = guardLevel
        self.medalName = medalName
        self.medalLevel = medalLevel
    }

    public var guardLabel: String {
        switch guardLevel {
        case 1: return "总督"
        case 2: return "提督"
        default: return "舰长"
        }
    }
}

public struct SpaceUpowerRankMember: Identifiable, Hashable, Sendable {
    public var id: Int64 { mid }
    public let mid: Int64
    public let nickname: String
    public let avatar: String
    public let rank: Int
    public let day: Int

    public init(mid: Int64, nickname: String, avatar: String = "", rank: Int = 0, day: Int = 0) {
        self.mid = mid
        self.nickname = nickname
        self.avatar = BiliURLNormalizer.normalizeImageURL(avatar)
        self.rank = rank
        self.day = day
    }
}

public struct SpaceDynamicSearchItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let authorName: String
    public let pubTime: String
    public let text: String

    public init(id: String, authorName: String, pubTime: String, text: String) {
        self.id = id
        self.authorName = authorName
        self.pubTime = pubTime
        self.text = text
    }
}

public extension SpaceService {
    func fetchSpaceCheese(mid: Int64, page: Int = 1) async throws -> [SpaceCheeseItem] {
        guard let url = URL(string: "\(BiliHost.api)/pugv/app/web/season/page") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let seasonId: Int64?
                let title: String?
                let subtitle: String?
                let cover: String?
                let status: String?
                let link: String?
                private enum CodingKeys: String, CodingKey {
                    case seasonId = "season_id"
                    case title, subtitle, cover, status, link
                }
            }
            let items: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: "30"),
                SignedQueryItem(name: "mid", value: String(mid)),
                SignedQueryItem(name: "web_location", value: "333.1387"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.items ?? []).enumerated().map { idx, item in
            SpaceCheeseItem(
                id: item.seasonId ?? Int64(idx + 1),
                title: item.title ?? "课堂课程",
                subtitle: item.subtitle ?? "",
                cover: item.cover ?? "",
                statusInfo: item.status ?? "",
                link: item.link ?? ""
            )
        }
    }

    func fetchSpaceOpus(hostMid: Int64, page: Int = 1, offset: String = "") async throws -> (items: [SpaceOpusItem], nextOffset: String, hasMore: Bool) {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/opus/feed/space") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                struct Cover: Decodable, Sendable { let url: String? }
                struct Stat: Decodable, Sendable { let like: String? }
                let opusId: String?
                let content: String?
                let cover: Cover?
                let stat: Stat?
                let jumpUrl: String?
                private enum CodingKeys: String, CodingKey {
                    case opusId = "opus_id"
                    case content, cover, stat
                    case jumpUrl = "jump_url"
                }
            }
            let items: [Entry]?
            let offset: String?
            let hasMore: Bool?
            private enum CodingKeys: String, CodingKey {
                case items, offset
                case hasMore = "has_more"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "host_mid", value: String(hostMid)),
                SignedQueryItem(name: "page", value: String(max(1, page))),
                SignedQueryItem(name: "offset", value: offset),
                SignedQueryItem(name: "type", value: "all"),
                SignedQueryItem(name: "web_location", value: "333.1387"),
            ],
            role: .main,
            signing: .wbi
        )
        let mapped = (payload.items ?? []).compactMap { entry -> SpaceOpusItem? in
            guard let oid = entry.opusId, !oid.isEmpty else { return nil }
            return SpaceOpusItem(
                id: oid,
                title: entry.content ?? "图文 #\(oid)",
                cover: entry.cover?.url ?? "",
                statText: entry.stat?.like ?? "",
                jumpURL: entry.jumpUrl ?? "\(BiliHost.web)/opus/\(oid)"
            )
        }
        return (mapped, payload.offset ?? "", payload.hasMore ?? false)
    }

    func fetchSpaceLikeVideos(mid: Int64, page: Int = 1) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.app)/x/v2/space/likearc") else {
            throw BiliAPIError.invalidURL
        }
        return try await fetchCoinOrLikeVideos(url: url, mid: mid, page: page)
    }

    func fetchSpaceCoinVideos(mid: Int64, page: Int = 1) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.app)/x/v2/space/coinarc") else {
            throw BiliAPIError.invalidURL
        }
        return try await fetchCoinOrLikeVideos(url: url, mid: mid, page: page)
    }

    private func fetchCoinOrLikeVideos(url: URL, mid: Int64, page: Int) async throws -> [VideoCardItem] {
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let param: String?
                let bvid: String?
                let title: String?
                let cover: String?
                let author: String?
                let duration: Int?
                let play: Int64?
                let danmaku: Int64?
            }
            let item: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: "20"),
                SignedQueryItem(name: "vmid", value: String(mid)),
            ],
            role: .main,
            signing: .none
        )
        return (payload.item ?? []).compactMap { entry in
            let aid = Int64(entry.param ?? "") ?? 0
            let bvid = entry.bvid ?? ""
            guard !bvid.isEmpty || aid > 0 else { return nil }
            return VideoCardItem(
                bvid: bvid.isEmpty ? "av\(aid)" : bvid,
                aid: aid,
                cid: 0,
                title: entry.title ?? "视频",
                pic: entry.cover ?? "",
                duration: entry.duration ?? 0,
                owner: VideoOwner(mid: mid, name: entry.author ?? "", face: ""),
                stat: VideoStat(view: entry.play ?? 0, danmaku: entry.danmaku ?? 0, reply: 0, favorite: 0, coin: 0, share: 0, like: 0)
            )
        }
    }

    func fetchMemberGuard(ruid: Int64, page: Int = 1) async throws -> [SpaceGuardMember] {
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-ucenter/v1/guard/MainGuardCardAll") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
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
                let uinfo: UInfo?
                let guardLevel: Int?
                private enum CodingKeys: String, CodingKey {
                    case uinfo
                    case guardLevel = "guard_level"
                }
            }
            let list: [Entry]?
            let top3: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "page", value: String(max(1, page))),
                SignedQueryItem(name: "page_size", value: "20"),
                SignedQueryItem(name: "ruid", value: String(ruid)),
            ],
            role: .main,
            signing: .none
        )
        let combined = (page == 1 ? (payload.top3 ?? []) : []) + (payload.list ?? [])
        var seen = Set<Int64>()
        return combined.compactMap { entry in
            guard let uid = entry.uinfo?.uid, seen.insert(uid).inserted else { return nil }
            return SpaceGuardMember(
                uid: uid,
                username: entry.uinfo?.base?.name ?? "UID \(uid)",
                face: entry.uinfo?.base?.face ?? "",
                guardLevel: entry.guardLevel ?? 3,
                medalName: entry.uinfo?.medal?.name ?? "",
                medalLevel: entry.uinfo?.medal?.level ?? 0
            )
        }
    }

    func fetchUpowerRank(upMid: Int64, page: Int = 1) async throws -> [SpaceUpowerRankMember] {
        guard let url = URL(string: "\(BiliHost.api)/x/upower/up/member/rank/v2") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let mid: Int64
                let nickname: String?
                let avatar: String?
                let day: Int?
            }
            let rankInfo: [Entry]?
            private enum CodingKeys: String, CodingKey {
                case rankInfo = "rank_info"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "up_mid", value: String(upMid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: "100"),
                SignedQueryItem(name: "mobi_app", value: "web"),
                SignedQueryItem(name: "web_location", value: "333.1196"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.rankInfo ?? []).enumerated().map { idx, entry in
            SpaceUpowerRankMember(
                mid: entry.mid,
                nickname: entry.nickname ?? "UID \(entry.mid)",
                avatar: entry.avatar ?? "",
                rank: idx + 1,
                day: entry.day ?? 0
            )
        }
    }

    func searchSpaceDynamics(mid: Int64, keyword: String, page: Int = 1, offset: String = "") async throws -> [SpaceDynamicSearchItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/feed/space/search") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                struct Modules: Decodable, Sendable {
                    struct Author: Decodable, Sendable {
                        let name: String?
                        let pubTime: String?
                        private enum CodingKeys: String, CodingKey {
                            case name
                            case pubTime = "pub_time"
                        }
                    }
                    struct Dynamic: Decodable, Sendable {
                        struct Desc: Decodable, Sendable { let text: String? }
                        let desc: Desc?
                    }
                    let moduleAuthor: Author?
                    let moduleDynamic: Dynamic?
                    private enum CodingKeys: String, CodingKey {
                        case moduleAuthor = "module_author"
                        case moduleDynamic = "module_dynamic"
                    }
                }
                let idStr: String?
                let modules: Modules?
                private enum CodingKeys: String, CodingKey {
                    case idStr = "id_str"
                    case modules
                }
            }
            let items: [Entry]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "host_mid", value: String(mid)),
                SignedQueryItem(name: "page", value: String(max(1, page))),
                SignedQueryItem(name: "offset", value: offset),
                SignedQueryItem(name: "keyword", value: keyword),
                SignedQueryItem(name: "web_location", value: "333.1387"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.items ?? []).compactMap { entry in
            guard let id = entry.idStr, !id.isEmpty else { return nil }
            return SpaceDynamicSearchItem(
                id: id,
                authorName: entry.modules?.moduleAuthor?.name ?? "",
                pubTime: entry.modules?.moduleAuthor?.pubTime ?? "",
                text: entry.modules?.moduleDynamic?.desc?.text ?? "动态 #\(id)"
            )
        }
    }

    func fetchAccountProfile() async throws -> UserAccountProfile {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/member/web/account") else {
            throw BiliAPIError.invalidURL
        }
        struct AccountPayload: Decodable, Sendable {
            let mid: Int64?
            let uname: String?
            let sign: String?
            let sex: String?
            let birthday: String?
        }
        let payload: AccountPayload = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )
        return UserAccountProfile(
            mid: payload.mid ?? creds.mid,
            uname: payload.uname ?? "",
            sign: payload.sign ?? "",
            sex: payload.sex ?? "保密",
            birthday: payload.birthday ?? ""
        )
    }

    func updateUserProfile(uname: String, sign: String, sex: String, birthday: String) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/member/web/update") else {
            throw BiliAPIError.invalidURL
        }
        let fields = [
            ("uname", uname),
            ("usersign", sign),
            ("sex", sex),
            ("birthday", birthday),
            ("csrf", creds.csrf),
        ]
        let body = fields
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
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

    func updateUserAvatar(imageData: Data, filename: String = "avatar.jpg") async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/member/web/face/update?csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))") else {
            throw BiliAPIError.invalidURL
        }
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        appendField("dopost", "save")
        appendField("DisplayRank", "10000")
        let ext = (filename as NSString).pathExtension.lowercased()
        let mime = ext == "png" ? "image/png" : "image/jpeg"
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"face\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mime)\r\n\r\n".utf8))
        body.append(imageData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: ["Content-Type": "multipart/form-data; boundary=\(boundary)"],
            body: body,
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    func reportUser(mid: Int64, reason: String, reasonV2: Int? = nil) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "https://space.bilibili.com/ajax/report/add") else {
            throw BiliAPIError.invalidURL
        }
        var fields: [(String, String)] = [
            ("mid", String(mid)),
            ("reason", reason),
            ("csrf", creds.csrf),
        ]
        if let reasonV2 {
            fields.append(("reason_v2", String(reasonV2)))
        }
        let body = fields
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")

        struct ReportMemberResp: Decodable, Sendable {
            let status: Bool?
            let data: String?
            let message: String?
        }
        let (data, _) = try await client.sendRaw(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        let decoded = try JSONDecoder().decode(ReportMemberResp.self, from: data)
        guard decoded.status == true else {
            throw BiliAPIError.apiError(code: -1, message: decoded.message ?? decoded.data ?? "举报提交失败")
        }
    }

    func reportDynamic(mid: Int64, dynamicId: String, reasonType: Int, reasonDesc: String? = nil) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/dynamic_report/add?csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))") else {
            throw BiliAPIError.invalidURL
        }
        var fields: [(String, String)] = [
            ("accused_uid", String(mid)),
            ("dynamic_id", dynamicId),
            ("reason_type", String(reasonType)),
        ]
        if let reasonDesc, !reasonDesc.isEmpty {
            fields.append(("reason_desc", reasonDesc))
        }
        let body = fields
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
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

    func reportVideo(aid: Int64, reason: Int, desc: String = "") async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/appeal/v2/submit") else {
            throw BiliAPIError.invalidURL
        }
        let fields: [(String, String)] = [
            ("aid", String(aid)),
            ("tid", String(reason)),
            ("desc", desc),
            ("attach", ""),
            ("csrf", creds.csrf),
        ]
        let body = fields
            .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
            .joined(separator: "&")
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
}

public struct UserAccountProfile: Sendable, Equatable {
    public let mid: Int64
    public let uname: String
    public let sign: String
    public let sex: String
    public let birthday: String

    public init(mid: Int64, uname: String, sign: String, sex: String, birthday: String) {
        self.mid = mid
        self.uname = uname
        self.sign = sign
        self.sex = sex
        self.birthday = birthday
    }
}
