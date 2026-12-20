import Foundation

// MARK: - 系统通知模型

public struct SystemNotificationItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let title: String
    public let content: String
    public let timeDesc: String
    public let linkURL: String

    public init(
        id: Int64,
        title: String,
        content: String,
        timeDesc: String = "",
        linkURL: String = ""
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.timeDesc = timeDesc
        self.linkURL = linkURL
    }
}

// MARK: - 私信全局设置与消息链接设置

public struct WhisperGlobalSettings: Sendable, Equatable {
    public var foldUnfollowed: Bool
    public var showPushNotification: Bool
    public var interceptUnfollowed: Bool

    public init(
        foldUnfollowed: Bool = true,
        showPushNotification: Bool = true,
        interceptUnfollowed: Bool = false
    ) {
        self.foldUnfollowed = foldUnfollowed
        self.showPushNotification = showPushNotification
        self.interceptUnfollowed = interceptUnfollowed
    }
}

public struct WhisperLinkSettings: Sendable, Equatable {
    public var replyMeNotify: Bool
    public var atMeNotify: Bool
    public var likeMeNotify: Bool
    public var systemNotify: Bool

    public init(
        replyMeNotify: Bool = true,
        atMeNotify: Bool = true,
        likeMeNotify: Bool = true,
        systemNotify: Bool = true
    ) {
        self.replyMeNotify = replyMeNotify
        self.atMeNotify = atMeNotify
        self.likeMeNotify = likeMeNotify
        self.systemNotify = systemNotify
    }
}

// MARK: - WhisperM26Service

public struct WhisperM26Service: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    /// 拉取系统通知（/x/msgfeed/sys_msg）
    public func fetchSystemNotifications(cursor: Int64 = 0, pageSize: Int = 20) async throws -> [SystemNotificationItem] {
        guard let url = URL(string: "\(BiliHost.vc)/link_setting/v1/link_setting/get") else {
            throw BiliAPIError.invalidURL
        }
        _ = url
        guard let sysURL = URL(string: "https://message.bilibili.com/x/sys-msg/query_user_notify") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let id: Int64?
                let title: String?
                let content: String?
                let timeAt: String?

                private enum CodingKeys: String, CodingKey {
                    case id, title, content
                    case timeAt = "time_at"
                }
            }
            let systemNotifyList: [Entry]?

            private enum CodingKeys: String, CodingKey {
                case systemNotifyList = "system_notify_list"
            }
        }
        let payload: Payload = try await client.request(
            url: sysURL,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "csrf", value: ""),
                SignedQueryItem(name: "page_size", value: String(max(1, pageSize))),
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
            ] + (cursor > 0 ? [SignedQueryItem(name: "cursor", value: String(cursor))] : []),
            role: .main,
            signing: .none
        )
        return (payload.systemNotifyList ?? []).compactMap { entry in
            guard let id = entry.id else { return nil }
            return SystemNotificationItem(
                id: id,
                title: entry.title ?? "系统通知",
                content: entry.content ?? "",
                timeDesc: entry.timeAt ?? ""
            )
        }
    }

    /// 撤回自己发送的私信消息（msg_type = 5）
    public func recallWhisperMessage(
        talkerId: Int64,
        sessionType: Int = 1,
        msgKey: Int64
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/web_im/v1/web_im/send_msg") else {
            throw BiliAPIError.invalidURL
        }
        let now = Int64(Date().timeIntervalSince1970)
        let pairs: [(String, String)] = [
            ("msg[sender_uid]", String(creds.mid)),
            ("msg[receiver_id]", String(talkerId)),
            ("msg[receiver_type]", String(sessionType)),
            ("msg[msg_type]", "5"),
            ("msg[msg_status]", "0"),
            ("msg[content]", String(msgKey)),
            ("msg[timestamp]", String(now)),
            ("msg[dev_id]", UUID().uuidString.uppercased()),
            ("csrf", creds.csrf),
            ("csrf_token", creds.csrf),
        ]
        let body = pairs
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

    /// 置顶 / 取消置顶私信会话（/session_svr/v1/session_svr/set_top）
    public func setSessionTop(talkerId: Int64, sessionType: Int = 1, isTop: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/session_svr/v1/session_svr/set_top") else {
            throw BiliAPIError.invalidURL
        }
        let body = "talker_id=\(talkerId)&session_type=\(sessionType)&op_type=\(isTop ? 0 : 1)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))&csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))"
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

    /// 发送私信图片消息（msg_type = 2）
    public func sendWhisperImage(
        talkerId: Int64,
        sessionType: Int = 1,
        image: UploadedBfsImage
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/web_im/v1/web_im/send_msg") else {
            throw BiliAPIError.invalidURL
        }
        struct ImageContent: Encodable {
            let url: String
            let height: Int
            let width: Int
            let imageType: String
            let original: Int
            let size: Int
        }
        let contentData = try JSONEncoder().encode(
            ImageContent(
                url: image.url,
                height: max(1, image.height),
                width: max(1, image.width),
                imageType: "jpeg",
                original: 1,
                size: max(1, Int(image.size))
            )
        )
        let contentJSON = String(data: contentData, encoding: .utf8) ?? "{}"
        let now = Int64(Date().timeIntervalSince1970)
        let pairs: [(String, String)] = [
            ("msg[sender_uid]", String(creds.mid)),
            ("msg[receiver_id]", String(talkerId)),
            ("msg[receiver_type]", String(sessionType)),
            ("msg[msg_type]", "2"),
            ("msg[msg_status]", "0"),
            ("msg[content]", contentJSON),
            ("msg[timestamp]", String(now)),
            ("msg[dev_id]", UUID().uuidString.uppercased()),
            ("csrf", creds.csrf),
            ("csrf_token", creds.csrf),
        ]
        let body = pairs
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

    /// 拉取未关注人消息二级信箱（session_type = 2）
    public func fetchUnfollowedSessions(size: Int = 30) async throws -> [WhisperSession] {
        guard let url = URL(string: "\(BiliHost.vc)/session_svr/v1/session_svr/get_sessions") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct LastMsg: Decodable, Sendable {
                let content: String?
                let timestamp: Int64?
            }
            struct Entry: Decodable, Sendable {
                let talkerId: Int64?
                let sessionType: Int?
                let unreadCount: Int?
                let lastMsg: LastMsg?

                private enum CodingKeys: String, CodingKey {
                    case talkerId = "talker_id"
                    case sessionType = "session_type"
                    case unreadCount = "unread_count"
                    case lastMsg = "last_msg"
                }
            }
            let sessionList: [Entry]?

            private enum CodingKeys: String, CodingKey {
                case sessionList = "session_list"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "session_type", value: "2"),
                SignedQueryItem(name: "group_fold", value: "1"),
                SignedQueryItem(name: "unfollow_fold", value: "1"),
                SignedQueryItem(name: "size", value: String(max(1, size))),
                SignedQueryItem(name: "sort_rule", value: "2"),
            ],
            role: .main,
            signing: .none
        )
        return (payload.sessionList ?? []).compactMap { entry in
            guard let tid = entry.talkerId else { return nil }
            return WhisperSession(
                talkerId: tid,
                sessionType: entry.sessionType ?? 1,
                unreadCount: entry.unreadCount ?? 0,
                lastMessageText: entry.lastMsg?.content ?? "[消息]",
                lastTimestamp: entry.lastMsg?.timestamp ?? 0,
                talkerName: "UID \(tid)",
                talkerFace: ""
            )
        }
    }

    /// 标记私信会话为已读（/session_svr/v1/session_svr/update_ack）
    public func markSessionRead(
        talkerId: Int64,
        sessionType: Int = 1,
        ackSeqno: Int64 = 0
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/session_svr/v1/session_svr/update_ack") else {
            throw BiliAPIError.invalidURL
        }
        var pairs: [(String, String)] = [
            ("talker_id", String(talkerId)),
            ("session_type", String(sessionType)),
            ("build", "0"),
            ("mobi_app", "web"),
            ("csrf_token", creds.csrf),
            ("csrf", creds.csrf),
        ]
        if ackSeqno > 0 {
            pairs.insert(("ack_seqno", String(ackSeqno)), at: 2)
        }
        let body = pairs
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

    /// 拉取私信全局与消息通知链接设置（/link_setting/v1/link_setting/get）
    public func fetchLinkAndGlobalSettings() async throws -> (global: WhisperGlobalSettings, links: WhisperLinkSettings) {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/link_setting/v1/link_setting/get") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            let showUnfollowedMsg: Int?
            let msgNotify: Int?
            let setComment: Int?
            let setAt: Int?
            let setLike: Int?
            let unfollowFold: Int?
            let setSys: Int?

            private enum CodingKeys: String, CodingKey {
                case showUnfollowedMsg = "show_unfollowed_msg"
                case msgNotify = "msg_notify"
                case setComment = "set_comment"
                case setAt = "set_at"
                case setLike = "set_like"
                case unfollowFold = "unfollow_fold"
                case setSys = "set_sys"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "msg_notify", value: "1"),
                SignedQueryItem(name: "show_unfollowed_msg", value: "1"),
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
                SignedQueryItem(name: "csrf", value: creds.csrf),
                SignedQueryItem(name: "csrf_token", value: creds.csrf),
            ],
            role: .main,
            signing: .none
        )
        let global = WhisperGlobalSettings(
            foldUnfollowed: (payload.showUnfollowedMsg ?? 1) == 1,
            showPushNotification: (payload.msgNotify ?? 1) != 3,
            interceptUnfollowed: (payload.unfollowFold ?? 0) == 1
        )
        let links = WhisperLinkSettings(
            replyMeNotify: (payload.setComment ?? 0) == 0,
            atMeNotify: (payload.setAt ?? 0) == 0,
            likeMeNotify: (payload.setLike ?? 0) == 0,
            systemNotify: (payload.setSys ?? 0) == 0
        )
        return (global, links)
    }

    /// 分享内容给好友（私信卡片 / 链接消息）
    public func sendWhisperShareCard(
        receiverId: Int64,
        sessionType: Int = 1,
        shareType: WhisperShareContentType,
        aid: Int64 = 0,
        bvid: String = "",
        title: String,
        cover: String = "",
        author: String = "",
        shareURL: String = "",
        extraText: String = ""
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/web_im/v1/web_im/send_msg") else {
            throw BiliAPIError.invalidURL
        }

        let msgType: String
        let contentJSON: String
        if shareType == .video && aid > 0 {
            msgType = "7"
            let cardObj: [String: Any] = [
                "id": aid,
                "title": title,
                "headline": title,
                "source": 5,
                "thumb": cover,
                "author": author,
                "bvid": bvid,
            ]
            let data = try JSONSerialization.data(withJSONObject: cardObj)
            contentJSON = String(data: data, encoding: .utf8) ?? "{}"
        } else {
            msgType = "1"
            let prefix = "[\(shareType.displayLabel)] \(title)"
            let bodyText = shareURL.isEmpty ? prefix : "\(prefix)\n\(shareURL)"
            let data = try JSONEncoder().encode(["content": bodyText])
            contentJSON = String(data: data, encoding: .utf8) ?? "{}"
        }

        let now = Int64(Date().timeIntervalSince1970)
        let pairs: [(String, String)] = [
            ("msg[sender_uid]", String(creds.mid)),
            ("msg[receiver_id]", String(receiverId)),
            ("msg[receiver_type]", String(sessionType)),
            ("msg[msg_type]", msgType),
            ("msg[msg_status]", "0"),
            ("msg[content]", contentJSON),
            ("msg[timestamp]", String(now)),
            ("msg[dev_id]", UUID().uuidString.uppercased()),
            ("build", "0"),
            ("mobi_app", "web"),
            ("csrf", creds.csrf),
            ("csrf_token", creds.csrf),
        ]
        let body = pairs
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

        let trimmedExtra = extraText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedExtra.isEmpty {
            let extraData = try JSONEncoder().encode(["content": trimmedExtra])
            let extraJSON = String(data: extraData, encoding: .utf8) ?? "{}"
            let extraPairs: [(String, String)] = [
                ("msg[sender_uid]", String(creds.mid)),
                ("msg[receiver_id]", String(receiverId)),
                ("msg[receiver_type]", String(sessionType)),
                ("msg[msg_type]", "1"),
                ("msg[msg_status]", "0"),
                ("msg[content]", extraJSON),
                ("msg[timestamp]", String(Int64(Date().timeIntervalSince1970))),
                ("msg[dev_id]", UUID().uuidString.uppercased()),
                ("build", "0"),
                ("mobi_app", "web"),
                ("csrf", creds.csrf),
                ("csrf_token", creds.csrf),
            ]
            let extraBody = extraPairs
                .map { "\(BiliCrypto.rfc3986Encode($0.0))=\(BiliCrypto.rfc3986Encode($0.1))" }
                .joined(separator: "&")
            let _: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
                url: url,
                method: .post,
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: Data(extraBody.utf8),
                role: .main,
                signing: .none
            )
        }
    }

    /// 更新私信与消息通知设置（/link_setting/v1/link_setting/set）
    public func updateLinkAndGlobalSettings(
        global: WhisperGlobalSettings,
        links: WhisperLinkSettings
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.vc)/link_setting/v1/link_setting/set") else {
            throw BiliAPIError.invalidURL
        }
        let pairs: [(String, String)] = [
            ("show_unfollowed_msg", global.foldUnfollowed ? "1" : "0"),
            ("msg_notify", global.showPushNotification ? "1" : "3"),
            ("unfollow_fold", global.interceptUnfollowed ? "1" : "0"),
            ("set_comment", links.replyMeNotify ? "0" : "1"),
            ("set_at", links.atMeNotify ? "0" : "1"),
            ("set_like", links.likeMeNotify ? "0" : "1"),
            ("set_sys", links.systemNotify ? "0" : "1"),
            ("csrf", creds.csrf),
            ("csrf_token", creds.csrf),
        ]
        let body = pairs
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

public enum WhisperShareContentType: String, Sendable, Hashable {
    case video
    case pgc
    case dynamic
    case article
    case live

    public var displayLabel: String {
        switch self {
        case .video: return "视频"
        case .pgc: return "番剧/影视"
        case .dynamic: return "动态"
        case .article: return "专栏"
        case .live: return "直播"
        }
    }
}
