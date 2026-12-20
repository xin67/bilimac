import Foundation

public struct MessageUnreadSummary: Equatable, Sendable {
    public let reply: Int
    public let at: Int
    public let like: Int
    public let sysMsg: Int
    public let unfollowUnread: Int
    public let followUnread: Int

    public var totalWhisperUnread: Int {
        unfollowUnread + followUnread
    }

    public var totalUnread: Int {
        reply + at + like + sysMsg + totalWhisperUnread
    }

    public init(
        reply: Int = 0,
        at: Int = 0,
        like: Int = 0,
        sysMsg: Int = 0,
        unfollowUnread: Int = 0,
        followUnread: Int = 0
    ) {
        self.reply = max(0, reply)
        self.at = max(0, at)
        self.like = max(0, like)
        self.sysMsg = max(0, sysMsg)
        self.unfollowUnread = max(0, unfollowUnread)
        self.followUnread = max(0, followUnread)
    }
}

public enum SystemMessageCategory: String, CaseIterable, Identifiable, Sendable {
    case reply = "回复我的"
    case at = "@我的"
    case like = "收到的赞"

    public var id: String { rawValue }
}

public struct SystemMessageItem: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let category: SystemMessageCategory
    public let senderMid: Int64
    public let senderName: String
    public let senderFace: String
    public let title: String
    public let sourceContent: String
    public let replyContent: String
    public let timeSeconds: Int64
    public let uri: String

    public init(
        id: Int64,
        category: SystemMessageCategory,
        senderMid: Int64 = 0,
        senderName: String = "",
        senderFace: String = "",
        title: String = "",
        sourceContent: String = "",
        replyContent: String = "",
        timeSeconds: Int64 = 0,
        uri: String = ""
    ) {
        self.id = id
        self.category = category
        self.senderMid = senderMid
        self.senderName = senderName
        self.senderFace = BiliURLNormalizer.normalizeImageURL(senderFace)
        self.title = title
        self.sourceContent = sourceContent
        self.replyContent = replyContent
        self.timeSeconds = timeSeconds
        self.uri = uri
    }
}

public struct WhisperSession: Identifiable, Hashable, Sendable {
    public var id: String { "\(talkerId)_\(sessionType)" }

    public let talkerId: Int64
    public let sessionType: Int
    public let unreadCount: Int
    public let lastMessageText: String
    public let lastTimestamp: Int64
    public let talkerName: String
    public let talkerFace: String

    public init(
        talkerId: Int64,
        sessionType: Int = 1,
        unreadCount: Int = 0,
        lastMessageText: String = "",
        lastTimestamp: Int64 = 0,
        talkerName: String = "",
        talkerFace: String = ""
    ) {
        self.talkerId = talkerId
        self.sessionType = sessionType
        self.unreadCount = max(0, unreadCount)
        self.lastMessageText = lastMessageText
        self.lastTimestamp = lastTimestamp
        self.talkerName = talkerName
        self.talkerFace = BiliURLNormalizer.normalizeImageURL(talkerFace)
    }
}

public struct WhisperMessage: Identifiable, Hashable, Sendable {
    public var id: Int64 { msgKey }

    public let msgKey: Int64
    public let msgSeqno: Int64
    public let senderUid: Int64
    public let receiverId: Int64
    public let msgType: Int
    public let contentText: String
    public let timestamp: Int64

    public init(
        msgKey: Int64,
        msgSeqno: Int64 = 0,
        senderUid: Int64,
        receiverId: Int64,
        msgType: Int = 1,
        contentText: String,
        timestamp: Int64
    ) {
        self.msgKey = msgKey
        self.msgSeqno = msgSeqno
        self.senderUid = senderUid
        self.receiverId = receiverId
        self.msgType = msgType
        self.contentText = contentText
        self.timestamp = timestamp
    }
}
