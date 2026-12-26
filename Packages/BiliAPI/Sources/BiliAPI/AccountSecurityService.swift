import Foundation
import Security

// MARK: - Batch 1 (M12) Models: Login Devices, Space Privacy, Multi-Account, Follow Order

public struct LoginDeviceItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let deviceName: String
    public let isCurrentDevice: Bool
    public let latestLoginAt: String
    public let source: String

    public init(
        id: String,
        deviceName: String,
        isCurrentDevice: Bool,
        latestLoginAt: String,
        source: String
    ) {
        self.id = id
        self.deviceName = deviceName
        self.isCurrentDevice = isCurrentDevice
        self.latestLoginAt = latestLoginAt
        self.source = source
    }
}

public struct SpacePrivacySettingItem: Identifiable, Hashable, Sendable {
    public var id: String { key }

    public let key: String
    public let title: String
    public let section: Int
    public let isReverse: Bool
    public var rawValue: Int

    public init(key: String, title: String, section: Int, isReverse: Bool = false, rawValue: Int = 0) {
        self.key = key
        self.title = title
        self.section = section
        self.isReverse = isReverse
        self.rawValue = rawValue
    }

    public var isEnabled: Bool {
        get { isReverse ? rawValue == 0 : rawValue == 1 }
        set { rawValue = isReverse ? (newValue ? 0 : 1) : (newValue ? 1 : 0) }
    }
}

public struct SavedAccountSummary: Identifiable, Hashable, Sendable {
    public var id: String { role.rawValue }

    public let role: AccountRole
    public let mid: Int64
    public let uname: String
    public let face: String
    public let vipStatus: Int
    public let isLoggedIn: Bool

    public init(
        role: AccountRole,
        mid: Int64,
        uname: String = "",
        face: String = "",
        vipStatus: Int = 0,
        isLoggedIn: Bool = false
    ) {
        self.role = role
        self.mid = mid
        self.uname = uname
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.vipStatus = vipStatus
        self.isLoggedIn = isLoggedIn
    }
}

public enum FollowRelationOrder: String, CaseIterable, Identifiable, Sendable {
    case recent = ""
    case mostFrequent = "attention"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .recent: return "最近关注"
        case .mostFrequent: return "最常访问"
        }
    }
}

public struct PooledAccountInfo: Identifiable, Hashable, Sendable {
    public var id: Int64 { mid }

    public let mid: Int64
    public let uname: String
    public let face: String
    public let vipStatus: Int
    public let level: Int
    public let assignedRoles: [AccountRole]

    public init(
        mid: Int64,
        uname: String,
        face: String = "",
        vipStatus: Int = 0,
        level: Int = 0,
        assignedRoles: [AccountRole] = []
    ) {
        self.mid = mid
        self.uname = uname
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.vipStatus = vipStatus
        self.level = level
        self.assignedRoles = assignedRoles
    }
}

public enum AccountRoleBinding: Hashable, Sendable {
    case followMain
    case anonymous
    case account(mid: Int64, uname: String, face: String, vipStatus: Int)
}

public struct MultiAccountSnapshot: Sendable {
    public let pool: [PooledAccountInfo]
    public let bindings: [AccountRole: AccountRoleBinding]

    public init(
        pool: [PooledAccountInfo] = [],
        bindings: [AccountRole: AccountRoleBinding] = [:]
    ) {
        self.pool = pool
        self.bindings = bindings
    }
}

public extension AccountRole {
    var displayTitle: String {
        switch self {
        case .main: return "主账号"
        case .recommend: return "首页推荐"
        case .heartbeat: return "历史与心跳"
        case .video: return "视频播放"
        case .anonymous: return "匿名/无痕"
        }
    }

    var roleDescription: String {
        switch self {
        case .main:
            return "个人资料、关注/粉丝、动态、收藏夹、评论、私信与三连交互"
        case .recommend:
            return "首页推荐流、热门排行榜、搜索与直播推荐（可独立养号或匿名）"
        case .video:
            return "视频/番剧取流与画质权限（可单独绑定大会员账号获取 4K/杜比）"
        case .heartbeat:
            return "观看进度与历史记录上报（设为匿名/无痕即可不留播放记录）"
        case .anonymous:
            return "仅使用匿名设备指纹，不携带登录凭证"
        }
    }

    var symbolName: String {
        switch self {
        case .main: return "person.crop.circle.fill"
        case .recommend: return "sparkles"
        case .video: return "play.tv.fill"
        case .heartbeat: return "clock.arrow.circlepath"
        case .anonymous: return "eye.slash"
        }
    }
}

// MARK: - AccountToolsService Extensions (Blacklist, Login Devices, Space Privacy, Follow Management)

public extension AccountToolsService {
    func fetchFollowings(
        mid: Int64,
        page: Int = 1,
        pageSize: Int = 50,
        order: FollowRelationOrder
    ) async throws -> RelationUserPage {
        guard mid > 0 else {
            return RelationUserPage(items: [], total: 0, hasMore: false)
        }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/followings") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let mid: Int64
                let uname: String?
                let face: String?
                let sign: String?
                let mtime: Int64?
                let attribute: Int?
            }
            let list: [Entry]?
            let total: Int?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "vmid", value: String(mid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
                SignedQueryItem(name: "order", value: "desc"),
                SignedQueryItem(name: "order_type", value: order.rawValue),
            ],
            role: .main,
            signing: .none
        )
        let items = (payload.list ?? []).map { entry in
            RelationUserItem(
                mid: entry.mid,
                uname: entry.uname ?? "UID \(entry.mid)",
                face: entry.face ?? "",
                sign: entry.sign ?? "",
                mtime: entry.mtime ?? 0,
                isMutual: (entry.attribute ?? 0) == 6
            )
        }
        let total = payload.total ?? items.count
        return RelationUserPage(items: items, total: total, hasMore: page * pageSize < total && !items.isEmpty)
    }

    func searchFollowings(
        mid: Int64,
        keyword: String,
        page: Int = 1,
        pageSize: Int = 30
    ) async throws -> RelationUserPage {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mid > 0, !trimmed.isEmpty else {
            return RelationUserPage(items: [], total: 0, hasMore: false)
        }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/followings/search") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let mid: Int64
                let uname: String?
                let face: String?
                let sign: String?
                let mtime: Int64?
                let attribute: Int?
            }
            let list: [Entry]?
            let total: Int?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "vmid", value: String(mid)),
                SignedQueryItem(name: "name", value: trimmed),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
            ],
            role: .main,
            signing: .none
        )
        let items = (payload.list ?? []).map { entry in
            RelationUserItem(
                mid: entry.mid,
                uname: entry.uname ?? "UID \(entry.mid)",
                face: entry.face ?? "",
                sign: entry.sign ?? "",
                mtime: entry.mtime ?? 0,
                isMutual: (entry.attribute ?? 0) == 6
            )
        }
        let total = payload.total ?? items.count
        return RelationUserPage(items: items, total: total, hasMore: page * pageSize < total && !items.isEmpty)
    }

    func fetchFollowTagUsers(
        tagId: Int64,
        mid: Int64,
        page: Int = 1,
        pageSize: Int = 50
    ) async throws -> [RelationUserItem] {
        guard mid > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/tag") else {
            throw BiliAPIError.invalidURL
        }
        struct Entry: Decodable, Sendable {
            let mid: Int64
            let uname: String?
            let face: String?
            let sign: String?
            let mtime: Int64?
            let attribute: Int?
        }
        let entries: [Entry] = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "mid", value: String(mid)),
                SignedQueryItem(name: "tagid", value: String(tagId)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
            ],
            role: .main,
            signing: .none
        )
        return entries.map { entry in
            RelationUserItem(
                mid: entry.mid,
                uname: entry.uname ?? "UID \(entry.mid)",
                face: entry.face ?? "",
                sign: entry.sign ?? "",
                mtime: entry.mtime ?? 0,
                isMutual: (entry.attribute ?? 0) == 6
            )
        }
    }

    func createFollowTag(name: String) async throws -> Int64 {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "分组名称不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/tag/create") else {
            throw BiliAPIError.invalidURL
        }
        struct CreatePayload: Decodable, Sendable { let tagid: Int64? }
        let body = "tag=\(BiliCrypto.rfc3986Encode(trimmed))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let payload: CreatePayload = try await client.request(
            url: url,
            method: .post,
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        return payload.tagid ?? 0
    }

    func renameFollowTag(tagId: Int64, name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "分组名称不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/tag/update") else {
            throw BiliAPIError.invalidURL
        }
        let body = "tagid=\(tagId)&name=\(BiliCrypto.rfc3986Encode(trimmed))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    func deleteFollowTag(tagId: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/tag/del") else {
            throw BiliAPIError.invalidURL
        }
        let body = "tagid=\(tagId)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    func sortFollowTags(tagIDs: [Int64]) async throws {
        guard !tagIDs.isEmpty else { return }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/tags/update_sort") else {
            throw BiliAPIError.invalidURL
        }
        let joined = tagIDs.map(String.init).joined(separator: ",")
        let body = "tagids=\(BiliCrypto.rfc3986Encode(joined))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: [
                SignedQueryItem(name: "x-bili-device-req-json", value: #"{"platform":"web","device":"pc","spmid":"333.1387"}"#)
            ],
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    func setSpecialFollow(mid: Int64, isSpecial: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        let path = isSpecial ? "/x/relation/tag/special/add" : "/x/relation/tag/special/del"
        guard let url = URL(string: "\(BiliHost.api)\(path)") else {
            throw BiliAPIError.invalidURL
        }
        let body = "fid=\(mid)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    func fetchBlacklist(page: Int = 1, pageSize: Int = 50) async throws -> RelationUserPage {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/relation/blacks") else {
            throw BiliAPIError.invalidURL
        }
        struct BlackPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let mid: Int64
                let uname: String?
                let face: String?
                let sign: String?
                let mtime: Int64?
            }
            let list: [Entry]?
            let total: Int?
        }
        let payload: BlackPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
                SignedQueryItem(name: "re_version", value: "0"),
                SignedQueryItem(name: "jsonp", value: "jsonp"),
                SignedQueryItem(name: "csrf", value: creds.csrf),
            ],
            role: .main,
            signing: .none
        )
        let items = (payload.list ?? []).map { entry in
            RelationUserItem(
                mid: entry.mid,
                uname: entry.uname ?? "UID \(entry.mid)",
                face: entry.face ?? "",
                sign: entry.sign ?? "",
                mtime: entry.mtime ?? 0,
                isMutual: false
            )
        }
        let total = payload.total ?? items.count
        return RelationUserPage(items: items, total: total, hasMore: page * pageSize < total && !items.isEmpty)
    }

    func removeFromBlacklist(mid: Int64) async throws {
        let spaceService = SpaceService(client: client)
        try await spaceService.modifyRelation(mid: mid, action: .unblock)
    }

    func fetchLoginDevices() async throws -> [LoginDeviceItem] {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.passport)/x/safecenter/user_login_devices") else {
            throw BiliAPIError.invalidURL
        }
        let buvid = try await client.router.resolvedBuvid(for: .main)
        struct DevicesPayload: Decodable, Sendable {
            struct Device: Decodable, Sendable {
                let deviceName: String?
                let isCurrentDevice: Bool?
                let latestLoginAt: String?
                let source: String?

                private enum CodingKeys: String, CodingKey {
                    case deviceName = "device_name"
                    case isCurrentDevice = "is_current_device"
                    case latestLoginAt = "latest_login_at"
                    case source
                }
            }
            let devices: [Device]?
        }

        var queryItems = [
            SignedQueryItem(name: "local_id", value: buvid),
            SignedQueryItem(name: "buvid", value: buvid),
            SignedQueryItem(name: "device_name", value: "android"),
            SignedQueryItem(name: "device_platform", value: "android"),
            SignedQueryItem(name: "csrf", value: creds.csrf),
            SignedQueryItem(name: "mobi_app", value: "android_hd"),
            SignedQueryItem(name: "platform", value: "android"),
            SignedQueryItem(name: "statistics", value: #"{"appId":1,"platform":3,"version":"8.25.0","abtest":""}"#),
        ]
        if let accessKey = creds.accessKey, !accessKey.isEmpty {
            queryItems.append(SignedQueryItem(name: "access_key", value: accessKey))
        }

        let payload: DevicesPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .app()
        )
        return (payload.devices ?? []).enumerated().map { idx, device in
            LoginDeviceItem(
                id: "dev_\(idx)_\(device.deviceName ?? "")_\(device.latestLoginAt ?? "")",
                deviceName: device.deviceName ?? "未知设备",
                isCurrentDevice: device.isCurrentDevice ?? false,
                latestLoginAt: device.latestLoginAt ?? "",
                source: device.source ?? ""
            )
        }
    }

    func fetchSpacePrivacySettings(mid: Int64) async throws -> [SpacePrivacySettingItem] {
        guard mid > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/space/setting/app") else {
            throw BiliAPIError.invalidURL
        }
        struct SettingPayload: Decodable, Sendable {
            let privacy: [String: Int]?
        }
        let payload: SettingPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "mid", value: String(mid))],
            role: .main,
            signing: .none
        )
        let dict = payload.privacy ?? [:]
        let defs: [(key: String, title: String, section: Int, reverse: Bool)] = [
            ("fav_video", "公开我的收藏", 0, false),
            ("bangumi", "公开我的追番追剧", 0, false),
            ("comic", "公开我的追漫", 0, false),
            ("coins_video", "公开最近投币的视频", 0, false),
            ("likes_video", "公开最近点赞的视频", 0, false),
            ("played_game", "公开最近玩过的游戏", 0, false),
            ("dress_up", "公开拥有的粉丝装扮", 0, false),
            ("disable_following", "公开我的关注列表", 0, true),
            ("disable_show_fans", "公开我的粉丝列表", 0, true),
            ("close_space_medal", "公开佩戴的粉丝勋章", 1, true),
            ("only_show_wearing", "勋章墙公开显示所有粉丝勋章", 1, true),
            ("disable_show_school", "公开学校信息", 1, true),
            ("live_playback", "投稿视频列表中展现直播回放", 2, false),
            ("charge_video", "投稿视频列表中展现包月充电专属视频", 2, false),
            ("lesson_video", "投稿视频列表中展现课堂视频", 2, false),
        ]
        return defs.map { def in
            SpacePrivacySettingItem(
                key: def.key,
                title: def.title,
                section: def.section,
                isReverse: def.reverse,
                rawValue: dict[def.key] ?? 0
            )
        }
    }

    func updateSpacePrivacySettings(_ items: [SpacePrivacySettingItem]) async throws {
        guard !items.isEmpty else { return }
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/space/privacy/batch/modify") else {
            throw BiliAPIError.invalidURL
        }
        let body = items
            .map { "\($0.key)=\($0.rawValue)" }
            .joined(separator: "&")
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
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

// MARK: - Native RSA PKCS1 Encryption Helper for App Password Login

public enum BiliRSAEncryptor {
    public static func encryptPKCS1Base64(plaintext: String, publicKeyPEM: String) throws -> String {
        let stripped = publicKeyPEM
            .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let keyData = Data(base64Encoded: stripped) else {
            throw BiliAPIError.decodingFailed("Invalid RSA public key PEM")
        }

        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
        ]
        var error: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error) else {
            throw BiliAPIError.decodingFailed("SecKeyCreateWithData failed: \(error?.takeRetainedValue().localizedDescription ?? "unknown")")
        }
        guard let encrypted = SecKeyCreateEncryptedData(
            secKey,
            .rsaEncryptionPKCS1,
            Data(plaintext.utf8) as CFData,
            &error
        ) as Data? else {
            throw BiliAPIError.decodingFailed("RSA encryption failed: \(error?.takeRetainedValue().localizedDescription ?? "unknown")")
        }
        return encrypted.base64EncodedString()
    }
}

public extension AuthService {
    func loginByAppPassword(
        username: String,
        password: String,
        geeChallenge: String? = nil,
        geeSeccode: String? = nil,
        geeValidate: String? = nil,
        recaptchaToken: String? = nil,
        role: AccountRole = .main
    ) async throws -> BiliCredentials {
        try await loginByAppPassword(
            username: username,
            password: password,
            geeChallenge: geeChallenge,
            geeSeccode: geeSeccode,
            geeValidate: geeValidate,
            recaptchaToken: recaptchaToken,
            targetRole: role
        )
    }

    /// 原生 App 密码登录；当 `targetRole == nil` 时仅存入账号池，不覆盖任何现有角色绑定。
    func loginByAppPassword(
        username: String,
        password: String,
        geeChallenge: String? = nil,
        geeSeccode: String? = nil,
        geeValidate: String? = nil,
        recaptchaToken: String? = nil,
        targetRole: AccountRole?
    ) async throws -> BiliCredentials {
        let webKey = try await fetchWebPublicKey()
        let encryptedPassword = try BiliRSAEncryptor.encryptPKCS1Base64(
            plaintext: webKey.hash + password,
            publicKeyPEM: webKey.key
        )
        guard let url = URL(string: "\(BiliHost.passport)/x/passport-login/oauth2/login") else {
            throw BiliAPIError.invalidURL
        }
        let buvid = try await client.router.resolvedBuvid(for: .anonymous)
        var items: [SignedQueryItem] = [
            SignedQueryItem(name: "build", value: "2001100"),
            SignedQueryItem(name: "buvid", value: buvid),
            SignedQueryItem(name: "c_locale", value: "zh_CN"),
            SignedQueryItem(name: "channel", value: "master"),
            SignedQueryItem(name: "disable_rcmd", value: "0"),
            SignedQueryItem(name: "local_id", value: buvid),
            SignedQueryItem(name: "mobi_app", value: "android_hd"),
            SignedQueryItem(name: "password", value: encryptedPassword),
            SignedQueryItem(name: "permission", value: "ALL"),
            SignedQueryItem(name: "platform", value: "android"),
            SignedQueryItem(name: "s_locale", value: "zh_CN"),
            SignedQueryItem(name: "statistics", value: #"{"appId":1,"platform":3,"version":"8.25.0","abtest":""}"#),
            SignedQueryItem(name: "username", value: username),
        ]
        if let geeChallenge, !geeChallenge.isEmpty {
            items.append(SignedQueryItem(name: "gee_challenge", value: geeChallenge))
        }
        if let geeSeccode, !geeSeccode.isEmpty {
            items.append(SignedQueryItem(name: "gee_seccode", value: geeSeccode))
        }
        if let geeValidate, !geeValidate.isEmpty {
            items.append(SignedQueryItem(name: "gee_validate", value: geeValidate))
        }
        if let recaptchaToken, !recaptchaToken.isEmpty {
            items.append(SignedQueryItem(name: "recaptcha_token", value: recaptchaToken))
        }

        let formBody = AppSigner.sign(items: items).signedQuery

        struct LoginPayload: Decodable, Sendable {
            struct TokenInfo: Decodable, Sendable {
                let mid: Int64?
                let accessToken: String?
                let refreshToken: String?

                private enum CodingKeys: String, CodingKey {
                    case mid
                    case accessToken = "access_token"
                    case refreshToken = "refresh_token"
                }
            }
            struct CookieInfo: Decodable, Sendable {
                struct Entry: Decodable, Sendable { let name: String; let value: String }
                let cookies: [Entry]?
            }
            let status: Int?
            let message: String?
            let url: String?
            let tokenInfo: TokenInfo?
            let cookieInfo: CookieInfo?

            private enum CodingKeys: String, CodingKey {
                case status, message, url
                case tokenInfo = "token_info"
                case cookieInfo = "cookie_info"
            }
        }

        let payload: LoginPayload = try await client.request(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded; charset=utf-8",
                "buvid": buvid,
            ],
            body: Data(formBody.utf8),
            role: .anonymous,
            signing: .none
        )

        if let status = payload.status, status != 0 {
            throw BiliAPIError.apiError(
                code: status,
                message: payload.message ?? "当前登录环境触发安全验证，请切换至官方安全网页登录"
            )
        }

        var cookies: [String: String] = [:]
        if let entries = payload.cookieInfo?.cookies {
            for entry in entries where !entry.name.isEmpty {
                cookies[entry.name] = entry.value
            }
        }
        let mid = payload.tokenInfo?.mid ?? Int64(cookies["DedeUserID"] ?? "") ?? 0
        let creds = BiliCredentials(
            mid: mid,
            accessKey: payload.tokenInfo?.accessToken,
            refreshToken: payload.tokenInfo?.refreshToken,
            cookies: cookies
        )
        guard creds.mid > 0, creds.isLoggedIn else {
            throw BiliAPIError.apiError(code: -101, message: "登录凭证不完整或未返回有效会话，请重试或切换至网页登录")
        }
        if let targetRole {
            try await client.router.saveCredentials(creds, for: targetRole)
        } else {
            try await client.router.saveAccountToPool(creds)
        }
        return creds
    }
}

