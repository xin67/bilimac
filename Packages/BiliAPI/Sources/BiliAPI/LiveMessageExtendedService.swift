import Foundation

// MARK: - 直播间进阶（表情包、屏蔽词/用户管理、样式弹幕）与私信会话高级管理

public struct LiveEmoticonItem: Identifiable, Hashable, Sendable {
    public var id: String { uniqueId }
    public let uniqueId: String
    public let emoji: String
    public let url: String
    public let isOfficial: Bool

    public init(uniqueId: String, emoji: String, url: String = "", isOfficial: Bool = false) {
        self.uniqueId = uniqueId
        self.emoji = emoji
        self.url = BiliURLNormalizer.normalizeImageURL(url)
        self.isOfficial = isOfficial
    }
}

public struct LiveEmoticonPackage: Identifiable, Hashable, Sendable {
    public let id: Int
    public let pkgName: String
    public let emoticons: [LiveEmoticonItem]

    public init(id: Int, pkgName: String, emoticons: [LiveEmoticonItem]) {
        self.id = id
        self.pkgName = pkgName
        self.emoticons = emoticons
    }
}

public struct LiveShieldUserItem: Identifiable, Hashable, Sendable {
    public var id: Int64 { uid }
    public let uid: Int64
    public let uname: String

    public init(uid: Int64, uname: String) {
        self.uid = uid
        self.uname = uname
    }
}

public struct LiveUserRoomConfig: Sendable, Equatable {
    public let shieldKeywords: [String]
    public let shieldUsers: [LiveShieldUserItem]
    public let silentRank: Int
    public let maxDanmakuLength: Int

    public init(
        shieldKeywords: [String] = [],
        shieldUsers: [LiveShieldUserItem] = [],
        silentRank: Int = 0,
        maxDanmakuLength: Int = 20
    ) {
        self.shieldKeywords = shieldKeywords
        self.shieldUsers = shieldUsers
        self.silentRank = silentRank
        self.maxDanmakuLength = maxDanmakuLength
    }
}

public extension LiveService {
    func fetchLiveEmoticons(roomId: Int64) async throws -> [LiveEmoticonPackage] {
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-ucenter/v2/emoticon/GetEmoticons") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Pkg: Decodable, Sendable {
                struct Emote: Decodable, Sendable {
                    let emoticonUnique: String?
                    let emoji: String?
                    let url: String?
                    let perm: Int?
                    private enum CodingKeys: String, CodingKey {
                        case emoticonUnique = "emoticon_unique"
                        case emoji, url, perm
                    }
                }
                let pkgId: Int?
                let pkgName: String?
                let emoticons: [Emote]?
                private enum CodingKeys: String, CodingKey {
                    case pkgId = "pkg_id"
                    case pkgName = "pkg_name"
                    case emoticons
                }
            }
            let data: [Pkg]?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "platform", value: "pc"),
                SignedQueryItem(name: "room_id", value: String(roomId)),
            ],
            role: .main,
            signing: .none
        )
        return (payload.data ?? []).enumerated().map { idx, pkg in
            LiveEmoticonPackage(
                id: pkg.pkgId ?? idx,
                pkgName: pkg.pkgName ?? "表情包",
                emoticons: (pkg.emoticons ?? []).compactMap { emote in
                    guard let uid = emote.emoticonUnique, !uid.isEmpty else { return nil }
                    return LiveEmoticonItem(
                        uniqueId: uid,
                        emoji: emote.emoji ?? uid,
                        url: emote.url ?? "",
                        isOfficial: (emote.perm ?? 1) == 1
                    )
                }
            )
        }
    }

    func fetchLiveUserRoomConfig(roomId: Int64) async throws -> LiveUserRoomConfig {
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-room/v1/index/getInfoByUser") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct ShieldInfo: Decodable, Sendable {
                struct ShieldUser: Decodable, Sendable {
                    let uid: Int64?
                    let uname: String?
                }
                let shieldUserList: [ShieldUser]?
                let keywordList: [String]?
                private enum CodingKeys: String, CodingKey {
                    case shieldUserList = "shield_user_list"
                    case keywordList = "keyword_list"
                }
            }
            struct Property: Decodable, Sendable {
                struct Danmu: Decodable, Sendable { let length: Int? }
                let danmu: Danmu?
            }
            let shieldInfo: ShieldInfo?
            let property: Property?
            private enum CodingKeys: String, CodingKey {
                case shieldInfo = "shield_info"
                case property
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "room_id", value: String(roomId)),
                SignedQueryItem(name: "from", value: "0"),
                SignedQueryItem(name: "not_mock_enter_effect", value: "1"),
                SignedQueryItem(name: "web_location", value: "444.8"),
            ],
            role: .main,
            signing: .wbi
        )
        let users = (payload.shieldInfo?.shieldUserList ?? []).compactMap { item -> LiveShieldUserItem? in
            guard let uid = item.uid else { return nil }
            return LiveShieldUserItem(uid: uid, uname: item.uname ?? "UID \(uid)")
        }
        return LiveUserRoomConfig(
            shieldKeywords: payload.shieldInfo?.keywordList ?? [],
            shieldUsers: users,
            silentRank: 0,
            maxDanmakuLength: payload.property?.danmu?.length ?? 20
        )
    }

    func addLiveShieldKeyword(_ keyword: String) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-ucenter/v1/banned/AddShieldKeyword") else {
            throw BiliAPIError.invalidURL
        }
        let body = "keyword=\(BiliCrypto.rfc3986Encode(keyword))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))&csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    func deleteLiveShieldKeyword(_ keyword: String) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-ucenter/v1/banned/DelShieldKeyword") else {
            throw BiliAPIError.invalidURL
        }
        let body = "keyword=\(BiliCrypto.rfc3986Encode(keyword))&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))&csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    func setLiveShieldUser(uid: Int64, roomId: Int64, shield: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/liveact/shield_user") else {
            throw BiliAPIError.invalidURL
        }
        let body = "uid=\(uid)&roomid=\(roomId)&type=\(shield ? 1 : 0)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))&csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    func setLiveSilent(type: String = "member", level: Int) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/liveact/user_silent") else {
            throw BiliAPIError.invalidURL
        }
        let body = "type=\(BiliCrypto.rfc3986Encode(type))&level=\(level)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))&csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    func sendStyledLiveDanmaku(
        roomId: Int64,
        message: String,
        color: Int = 16777215,
        bubble: Int = 0,
        dmType: Int? = nil
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/msg/send") else {
            throw BiliAPIError.invalidURL
        }
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        appendField("bubble", String(bubble))
        appendField("msg", message)
        appendField("color", String(color))
        appendField("mode", "1")
        if let dmType {
            appendField("dm_type", String(dmType))
        }
        appendField("fontsize", "25")
        appendField("rnd", String(Int(Date().timeIntervalSince1970)))
        appendField("roomid", String(roomId))
        appendField("csrf", creds.csrf)
        appendField("csrf_token", creds.csrf)
        body.append(Data("--\(boundary)--\r\n".utf8))

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "web_location", value: "444.8")],
            headers: ["Content-Type": "multipart/form-data; boundary=\(boundary)"],
            body: body,
            role: .main,
            signing: .wbi
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }
}

public struct WhisperSessionPrivacy: Sendable, Equatable {
    public var dndEnabled: Bool
    public var pushSetting: Int // 0 = 接收, 1 = 屏蔽

    public init(dndEnabled: Bool = false, pushSetting: Int = 0) {
        self.dndEnabled = dndEnabled
        self.pushSetting = pushSetting
    }
}

public extension MessageService {
    func fetchSecondarySessions(sessionType: Int = 2, size: Int = 20) async throws -> [WhisperSession] {
        guard let url = URL(string: "\(BiliHost.vc)/session_svr/v1/session_svr/get_sessions") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Session: Decodable, Sendable {
                struct LastMsg: Decodable, Sendable {
                    let content: String?
                    let timestamp: Int64?
                }
                let talkerId: Int64
                let unreadCount: Int?
                let lastMsg: LastMsg?
                private enum CodingKeys: String, CodingKey {
                    case talkerId = "talker_id"
                    case unreadCount = "unread_count"
                    case lastMsg = "last_msg"
                }
            }
            let sessionList: [Session]?
            private enum CodingKeys: String, CodingKey {
                case sessionList = "session_list"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "session_type", value: String(sessionType)),
                SignedQueryItem(name: "group_fold", value: "1"),
                SignedQueryItem(name: "unfollow_fold", value: "1"),
                SignedQueryItem(name: "sort_rule", value: "2"),
                SignedQueryItem(name: "size", value: String(size)),
                SignedQueryItem(name: "mobi_app", value: "web"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.sessionList ?? []).map { session in
            WhisperSession(
                talkerId: session.talkerId,
                sessionType: sessionType,
                unreadCount: session.unreadCount ?? 0,
                lastMessageText: session.lastMsg?.content ?? "",
                lastTimestamp: session.lastMsg?.timestamp ?? 0,
                talkerName: "UID \(session.talkerId)",
                talkerFace: ""
            )
        }
    }

    func setSessionTop(talkerId: Int64, isTop: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/session_svr/v1/session_svr/set_top") else {
            throw BiliAPIError.invalidURL
        }
        let body = [
            ("talker_id", String(talkerId)),
            ("session_type", "1"),
            ("op_type", isTop ? "0" : "1"),
            ("build", "0"),
            ("mobi_app", "web"),
            ("csrf_token", creds.csrf),
            ("csrf", creds.csrf),
        ]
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

    func removeSession(talkerId: Int64) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/session_svr/v1/session_svr/remove_session") else {
            throw BiliAPIError.invalidURL
        }
        let body = [
            ("talker_id", String(talkerId)),
            ("session_type", "1"),
            ("build", "0"),
            ("mobi_app", "web"),
            ("csrf_token", creds.csrf),
            ("csrf", creds.csrf),
        ]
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

    func fetchSessionPrivacy(talkerUid: Int64) async throws -> WhisperSessionPrivacy {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let dndURL = URL(string: "\(BiliHost.vc)/link_setting/v1/link_setting/get_msg_dnd"),
              let ssURL = URL(string: "\(BiliHost.vc)/link_setting/v1/link_setting/get_session_ss") else {
            throw BiliAPIError.invalidURL
        }
        struct DndPayload: Decodable, Sendable {
            struct Setting: Decodable, Sendable { let setting: Int? }
            let uidSettings: [Setting]?
            private enum CodingKeys: String, CodingKey { case uidSettings = "uid_settings" }
        }
        struct SsPayload: Decodable, Sendable {
            let pushSetting: Int?
            private enum CodingKeys: String, CodingKey { case pushSetting = "push_setting" }
        }
        let dnd = try? await client.request(
            url: dndURL,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "own_uid", value: String(creds.mid)),
                SignedQueryItem(name: "uids_str", value: String(talkerUid)),
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
                SignedQueryItem(name: "csrf", value: creds.csrf),
                SignedQueryItem(name: "csrf_token", value: creds.csrf),
            ],
            role: .main,
            signing: .none
        ) as DndPayload
        let ss = try? await client.request(
            url: ssURL,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "talker_uid", value: String(talkerUid)),
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
                SignedQueryItem(name: "csrf", value: creds.csrf),
                SignedQueryItem(name: "csrf_token", value: creds.csrf),
            ],
            role: .main,
            signing: .none
        ) as SsPayload
        return WhisperSessionPrivacy(
            dndEnabled: (dnd?.uidSettings?.first?.setting ?? 0) == 1,
            pushSetting: ss?.pushSetting ?? 0
        )
    }

    func setSessionDnd(talkerUid: Int64, enabled: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/link_setting/v1/link_setting/set_msg_dnd") else {
            throw BiliAPIError.invalidURL
        }
        let body = [
            ("uid", String(creds.mid)),
            ("setting", enabled ? "1" : "0"),
            ("dnd_uid", String(talkerUid)),
            ("build", "0"),
            ("mobi_app", "web"),
            ("csrf_token", creds.csrf),
            ("csrf", creds.csrf),
        ]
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

    func setSessionPushSetting(talkerUid: Int64, setting: Int) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/link_setting/v1/link_setting/set_push_ss") else {
            throw BiliAPIError.invalidURL
        }
        let body = [
            ("setting", String(setting)),
            ("talker_uid", String(talkerUid)),
            ("build", "0"),
            ("mobi_app", "web"),
            ("csrf_token", creds.csrf),
            ("csrf", creds.csrf),
        ]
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

    func sendWhisperImage(receiverUid: Int64, uploaded: UploadedBfsImage) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/web_im/v1/web_im/send_msg") else {
            throw BiliAPIError.invalidURL
        }
        let devId = UUID().uuidString.uppercased()
        let contentObj: [String: Any] = [
            "url": uploaded.url,
            "height": max(1, uploaded.height),
            "width": max(1, uploaded.width),
            "imageType": "jpeg",
            "original": 1,
            "size": max(1, Int(uploaded.size)),
        ]
        let contentData = try JSONSerialization.data(withJSONObject: contentObj)
        let contentStr = String(data: contentData, encoding: .utf8) ?? "{}"
        let fields = [
            ("msg[sender_uid]", String(creds.mid)),
            ("msg[receiver_id]", String(receiverUid)),
            ("msg[receiver_type]", "1"),
            ("msg[msg_type]", "2"),
            ("msg[msg_status]", "0"),
            ("msg[content]", contentStr),
            ("msg[timestamp]", String(Int(Date().timeIntervalSince1970))),
            ("msg[new_face_version]", "0"),
            ("msg[dev_id]", devId),
            ("from_firework", "0"),
            ("build", "0"),
            ("mobi_app", "web"),
            ("csrf_token", creds.csrf),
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
