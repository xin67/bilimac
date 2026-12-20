import Foundation
import BiliWire

private struct MsgFeedUnreadPayload: Decodable, Sendable {
    let at: Int?
    let like: Int?
    let reply: Int?
    let sysMsg: Int?

    private enum CodingKeys: String, CodingKey {
        case at
        case like
        case reply
        case sysMsg = "sys_msg"
    }
}

private struct WhisperUnreadPayload: Decodable, Sendable {
    let unfollowUnread: Int?
    let followUnread: Int?

    private enum CodingKeys: String, CodingKey {
        case unfollowUnread = "unfollow_unread"
        case followUnread = "follow_unread"
    }
}

private struct MsgFeedListPayload: Decodable, Sendable {
    struct UserInfo: Decodable, Sendable {
        let mid: Int64?
        let nickname: String?
        let avatar: String?
    }

    struct ItemDetail: Decodable, Sendable {
        let title: String?
        let sourceContent: String?
        let targetReplyContent: String?
        let uri: String?

        private enum CodingKeys: String, CodingKey {
            case title
            case sourceContent = "source_content"
            case targetReplyContent = "target_reply_content"
            case uri
        }
    }

    struct Entry: Decodable, Sendable {
        let id: Int64?
        let user: UserInfo?
        let users: [UserInfo]?
        let item: ItemDetail?
        let replyTime: Int64?
        let atTime: Int64?
        let likeTime: Int64?

        private enum CodingKeys: String, CodingKey {
            case id
            case user
            case users
            case item
            case replyTime = "reply_time"
            case atTime = "at_time"
            case likeTime = "like_time"
        }
    }

    struct LikeTotal: Decodable, Sendable {
        let items: [Entry]?
    }

    let items: [Entry]?
    let total: LikeTotal?
}

private struct WhisperSessionsPayload: Decodable, Sendable {
    struct LastMsg: Decodable, Sendable {
        let content: String?
        let msgType: Int?
        let timestamp: Int64?

        private enum CodingKeys: String, CodingKey {
            case content
            case msgType = "msg_type"
            case timestamp
        }
    }

    struct AccountInfo: Decodable, Sendable {
        let name: String?
        let picUrl: String?

        private enum CodingKeys: String, CodingKey {
            case name
            case picUrl = "pic_url"
        }
    }

    struct SessionRaw: Decodable, Sendable {
        let talkerId: Int64?
        let sessionType: Int?
        let unreadCount: Int?
        let lastMsg: LastMsg?
        let accountInfo: AccountInfo?

        private enum CodingKeys: String, CodingKey {
            case talkerId = "talker_id"
            case sessionType = "session_type"
            case unreadCount = "unread_count"
            case lastMsg = "last_msg"
            case accountInfo = "account_info"
        }
    }

    let sessionList: [SessionRaw]?

    private enum CodingKeys: String, CodingKey {
        case sessionList = "session_list"
    }
}

private struct WhisperMessagesPayload: Decodable, Sendable {
    struct MsgRaw: Decodable, Sendable {
        let msgKey: Int64?
        let msgSeqno: Int64?
        let senderUid: Int64?
        let receiverId: Int64?
        let msgType: Int?
        let content: String?
        let timestamp: Int64?

        private enum CodingKeys: String, CodingKey {
            case msgKey = "msg_key"
            case msgSeqno = "msg_seqno"
            case senderUid = "sender_uid"
            case receiverId = "receiver_id"
            case msgType = "msg_type"
            case content
            case timestamp
        }
    }

    let messages: [MsgRaw]?
}

private struct SendWhisperPayload: Decodable, Sendable {
    let msgKey: Int64?

    private enum CodingKeys: String, CodingKey {
        case msgKey = "msg_key"
    }
}

public struct MessageService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchUnreadSummary() async throws -> MessageUnreadSummary {
        guard let feedURL = URL(string: "\(BiliHost.api)/x/msgfeed/unread"),
              let dmURL = URL(string: "\(BiliHost.vc)/session_svr/v1/session_svr/single_unread") else {
            throw BiliAPIError.invalidURL
        }

        async let feedReq: MsgFeedUnreadPayload? = try? client.request(
            url: feedURL,
            method: .get,
            role: .main,
            signing: .none
        )
        async let dmReq: WhisperUnreadPayload? = try? client.request(
            url: dmURL,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
            ],
            role: .main,
            signing: .none
        )

        let feed = await feedReq
        let dm = await dmReq
        return MessageUnreadSummary(
            reply: feed?.reply ?? 0,
            at: feed?.at ?? 0,
            like: feed?.like ?? 0,
            sysMsg: feed?.sysMsg ?? 0,
            unfollowUnread: dm?.unfollowUnread ?? 0,
            followUnread: dm?.followUnread ?? 0
        )
    }

    public func fetchSystemMessages(category: SystemMessageCategory) async throws -> [SystemMessageItem] {
        let path: String
        switch category {
        case .reply:
            path = "/x/msgfeed/reply"
        case .at:
            path = "/x/msgfeed/at"
        case .like:
            path = "/x/msgfeed/like"
        }

        guard let url = URL(string: "\(BiliHost.api)\(path)") else {
            throw BiliAPIError.invalidURL
        }

        let payload: MsgFeedListPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "platform", value: "web"),
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
            ],
            role: .main,
            signing: .none
        )

        let entries = payload.items ?? payload.total?.items ?? []
        return entries.compactMap { entry -> SystemMessageItem? in
            guard let id = entry.id else { return nil }
            let primaryUser = entry.user ?? entry.users?.first
            let timestamp = entry.replyTime ?? entry.atTime ?? entry.likeTime ?? 0
            return SystemMessageItem(
                id: id,
                category: category,
                senderMid: primaryUser?.mid ?? 0,
                senderName: primaryUser?.nickname ?? "哔哩用户",
                senderFace: primaryUser?.avatar ?? "",
                title: entry.item?.title ?? "",
                sourceContent: entry.item?.sourceContent ?? "",
                replyContent: entry.item?.targetReplyContent ?? "",
                timeSeconds: timestamp,
                uri: entry.item?.uri ?? ""
            )
        }
    }

    public func fetchWhisperSessions(size: Int = 30) async throws -> [WhisperSession] {
        guard let url = URL(string: "\(BiliHost.vc)/session_svr/v1/session_svr/get_sessions") else {
            throw BiliAPIError.invalidURL
        }

        let payload: WhisperSessionsPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "session_type", value: "1"),
                SignedQueryItem(name: "group_fold", value: "1"),
                SignedQueryItem(name: "unfollow_fold", value: "0"),
                SignedQueryItem(name: "sort_rule", value: "2"),
                SignedQueryItem(name: "size", value: String(max(1, size))),
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
            ],
            role: .main,
            signing: .none
        )

        return (payload.sessionList ?? []).compactMap { raw -> WhisperSession? in
            guard let talkerId = raw.talkerId, talkerId > 0 else { return nil }
            let preview = Self.extractMessageText(
                rawContent: raw.lastMsg?.content,
                msgType: raw.lastMsg?.msgType ?? 1
            )
            return WhisperSession(
                talkerId: talkerId,
                sessionType: raw.sessionType ?? 1,
                unreadCount: raw.unreadCount ?? 0,
                lastMessageText: preview,
                lastTimestamp: raw.lastMsg?.timestamp ?? 0,
                talkerName: raw.accountInfo?.name ?? "用户 \(talkerId)",
                talkerFace: raw.accountInfo?.picUrl ?? ""
            )
        }
    }

    public func fetchSessionMessages(
        talkerId: Int64,
        sessionType: Int = 1,
        size: Int = 30
    ) async throws -> [WhisperMessage] {
        guard talkerId > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.vc)/svr_sync/v1/svr_sync/fetch_session_msgs") else {
            throw BiliAPIError.invalidURL
        }

        let payload: WhisperMessagesPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "talker_id", value: String(talkerId)),
                SignedQueryItem(name: "session_type", value: String(sessionType)),
                SignedQueryItem(name: "size", value: String(max(1, size))),
                SignedQueryItem(name: "sender_device_id", value: "1"),
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
            ],
            role: .main,
            signing: .none
        )

        return (payload.messages ?? [])
            .compactMap { raw -> WhisperMessage? in
                guard let key = raw.msgKey else { return nil }
                return WhisperMessage(
                    msgKey: key,
                    msgSeqno: raw.msgSeqno ?? 0,
                    senderUid: raw.senderUid ?? 0,
                    receiverId: raw.receiverId ?? 0,
                    msgType: raw.msgType ?? 1,
                    contentText: Self.extractMessageText(rawContent: raw.content, msgType: raw.msgType ?? 1),
                    timestamp: raw.timestamp ?? 0
                )
            }
            .sorted { $0.timestamp < $1.timestamp }
    }

    public func sendWhisperMessage(
        receiverId: Int64,
        text: String
    ) async throws -> WhisperMessage {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard receiverId > 0, !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "私信内容不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty,
              creds.mid > 0 else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.vc)/web_im/v1/web_im/send_msg") else {
            throw BiliAPIError.invalidURL
        }

        let contentJSON = try JSONSerialization.data(withJSONObject: ["content": trimmed])
        let contentString = String(data: contentJSON, encoding: .utf8) ?? "{\"content\":\"\"}"
        let nowSec = Int64(Date().timeIntervalSince1970)
        let devId = UUID().uuidString.uppercased()

        let formParts = [
            "msg[sender_uid]=\(creds.mid)",
            "msg[receiver_id]=\(receiverId)",
            "msg[receiver_type]=1",
            "msg[msg_type]=1",
            "msg[msg_status]=0",
            "msg[content]=\(BiliCrypto.rfc3986Encode(contentString))",
            "msg[timestamp]=\(nowSec)",
            "msg[dev_id]=\(BiliCrypto.rfc3986Encode(devId))",
            "msg[new_face_version]=0",
            "from_firework=0",
            "build=0",
            "mobi_app=web",
            "csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ]

        let payload: SendWhisperPayload = try await client.request(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Referer": "\(BiliHost.web)/",
            ],
            body: Data(formParts.joined(separator: "&").utf8),
            role: .main,
            signing: .none
        )

        return WhisperMessage(
            msgKey: payload.msgKey ?? nowSec * 1000,
            senderUid: creds.mid,
            receiverId: receiverId,
            msgType: 1,
            contentText: trimmed,
            timestamp: nowSec
        )
    }

    private static func extractMessageText(rawContent: String?, msgType: Int) -> String {
        guard let rawContent, !rawContent.isEmpty else {
            return msgType == 2 ? "[图片]" : "[消息]"
        }
        if let data = rawContent.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let text = obj["content"] as? String, !text.isEmpty {
                return text
            }
            if let times = obj["times"] as? NSNumber, times.intValue == 0 {
                return "[内容已失效]"
            }
            if let title = obj["title"] as? String, !title.isEmpty {
                return "[\(title)]"
            }
            if let url = obj["url"] as? String, !url.isEmpty {
                return msgType == 2 ? "[图片]" : url
            }
        }
        return rawContent
    }
}
