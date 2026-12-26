import Foundation

extension VideoCardItem: Codable {
    private enum CodingKeys: String, CodingKey {
        case bvid
        case aid
        case cid
        case title
        case pic
        case duration
        case pubdate
        case owner
        case stat
        case epId
        case seasonId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let bvid = try container.decode(String.self, forKey: .bvid)
        let aid = try container.decode(Int64.self, forKey: .aid)
        let cid = try container.decodeIfPresent(Int64.self, forKey: .cid) ?? 0
        let title = try container.decode(String.self, forKey: .title)
        let pic = try container.decode(String.self, forKey: .pic)
        let duration = try container.decode(Int.self, forKey: .duration)
        let pubdate = try container.decodeIfPresent(Int64.self, forKey: .pubdate) ?? 0
        let owner = try container.decode(VideoOwner.self, forKey: .owner)
        let stat = try container.decodeIfPresent(VideoStat.self, forKey: .stat) ?? VideoStat()
        let epId = try container.decodeIfPresent(Int64.self, forKey: .epId) ?? 0
        let seasonId = try container.decodeIfPresent(Int64.self, forKey: .seasonId) ?? 0
        self.init(
            bvid: bvid,
            aid: aid,
            cid: cid,
            title: title,
            pic: pic,
            duration: duration,
            pubdate: pubdate,
            owner: owner,
            stat: stat,
            epId: epId,
            seasonId: seasonId
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bvid, forKey: .bvid)
        try container.encode(aid, forKey: .aid)
        try container.encode(cid, forKey: .cid)
        try container.encode(title, forKey: .title)
        try container.encode(pic, forKey: .pic)
        try container.encode(duration, forKey: .duration)
        try container.encode(pubdate, forKey: .pubdate)
        try container.encode(owner, forKey: .owner)
        try container.encode(stat, forKey: .stat)
        try container.encode(epId, forKey: .epId)
        try container.encode(seasonId, forKey: .seasonId)
    }
}

public enum DynamicFeedType: String, Sendable, CaseIterable, Identifiable {
    case all
    case video
    case pgc
    case article

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all:
            return "全部"
        case .video:
            return "投稿"
        case .pgc:
            return "番剧"
        case .article:
            return "专栏"
        }
    }
}

public struct DynamicAuthor: Sendable, Equatable, Hashable {
    public let mid: Int64
    public let name: String
    public let face: String
    public let pubAction: String
    public let pubTime: String

    public init(
        mid: Int64 = 0,
        name: String = "",
        face: String = "",
        pubAction: String = "",
        pubTime: String = ""
    ) {
        self.mid = mid
        self.name = name
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.pubAction = pubAction
        self.pubTime = pubTime
    }
}

public struct DynamicOrigItem: Sendable, Equatable, Hashable {
    public let idStr: String
    public let type: String
    public let author: DynamicAuthor
    public let text: String
    public let emotes: [String: ReplyCommentEmote]
    public let video: VideoCardItem?
    public let images: [String]
    public let livePhotoURLs: [String: String]

    public init(
        idStr: String,
        type: String,
        author: DynamicAuthor,
        text: String,
        emotes: [String: ReplyCommentEmote] = [:],
        video: VideoCardItem? = nil,
        images: [String] = [],
        livePhotoURLs: [String: String] = [:]
    ) {
        self.idStr = idStr
        self.type = type
        self.author = author
        self.text = text
        self.emotes = emotes
        self.video = video
        self.images = images.map(BiliURLNormalizer.normalizeImageURL)
        self.livePhotoURLs = Dictionary(livePhotoURLs.compactMap { key, val -> (String, String)? in
            let normKey = BiliURLNormalizer.normalizeImageURL(key)
            let normVal = BiliURLNormalizer.normalizeImageURL(val)
            guard !normKey.isEmpty, !normVal.isEmpty else { return nil }
            return (normKey, normVal)
        }, uniquingKeysWith: { _, latest in latest })
    }
}

public struct DynamicFeedItem: Sendable, Equatable, Hashable, Identifiable {
    public var id: String { idStr }

    public let idStr: String
    public let type: String
    public let author: DynamicAuthor
    public let text: String
    public let opusTitle: String
    public let opusJumpURL: String
    public let articleCvId: Int64
    public let hasFullOpus: Bool
    public let topicId: Int64
    public let topicName: String
    public let voteId: Int64
    public let voteTitle: String
    public let isTop: Bool
    public let emotes: [String: ReplyCommentEmote]
    public let video: VideoCardItem?
    public let liveRoom: LiveRoomCard?
    public let images: [String]
    public let livePhotoURLs: [String: String]
    public let commentIdStr: String
    public let commentType: Int
    public let forwardCount: Int64
    public let commentCount: Int64
    public let likeCount: Int64
    public let isLiked: Bool
    public let orig: DynamicOrigItem?

    public var isArticleOpus: Bool {
        type == "DYNAMIC_TYPE_ARTICLE"
            || articleCvId > 0
            || !opusTitle.isEmpty
            || author.pubAction.contains("文章")
            || hasFullOpus
    }

    public var commentOid: Int64 {
        if let parsed = Int64(commentIdStr), parsed > 0 {
            return parsed
        }
        if articleCvId > 0 {
            return articleCvId
        }
        if let videoAid = video?.aid, videoAid > 0 {
            return videoAid
        }
        return Int64(idStr) ?? 0
    }

    public func toArticleCardItem() -> ArticleCardItem {
        let resolvedTitle: String
        if !opusTitle.isEmpty {
            resolvedTitle = opusTitle
        } else {
            let firstLine = text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? ""
            resolvedTitle = firstLine.isEmpty ? "\(author.name) 的专栏文章" : String(firstLine.prefix(60))
        }
        return ArticleCardItem(
            cvId: articleCvId,
            opusId: idStr,
            title: resolvedTitle,
            summary: text,
            authorName: author.name,
            authorMid: author.mid,
            authorFace: author.face,
            cover: images.first ?? "",
            pubTimeText: author.pubTime,
            commentId: commentOid,
            commentType: commentType
        )
    }

    public init(
        idStr: String,
        type: String,
        author: DynamicAuthor,
        text: String,
        opusTitle: String = "",
        opusJumpURL: String = "",
        articleCvId: Int64 = 0,
        hasFullOpus: Bool = false,
        topicId: Int64 = 0,
        topicName: String = "",
        voteId: Int64 = 0,
        voteTitle: String = "",
        isTop: Bool = false,
        emotes: [String: ReplyCommentEmote] = [:],
        video: VideoCardItem? = nil,
        liveRoom: LiveRoomCard? = nil,
        images: [String] = [],
        livePhotoURLs: [String: String] = [:],
        commentIdStr: String = "",
        commentType: Int = 17,
        forwardCount: Int64 = 0,
        commentCount: Int64 = 0,
        likeCount: Int64 = 0,
        isLiked: Bool = false,
        orig: DynamicOrigItem? = nil
    ) {
        self.idStr = idStr
        self.type = type
        self.author = author
        self.text = text
        self.opusTitle = opusTitle
        self.opusJumpURL = opusJumpURL
        self.articleCvId = articleCvId
        self.hasFullOpus = hasFullOpus
        self.topicId = topicId
        self.topicName = topicName
        self.voteId = voteId
        self.voteTitle = voteTitle
        self.isTop = isTop
        self.emotes = emotes
        self.video = video
        self.liveRoom = liveRoom
        self.images = images.map(BiliURLNormalizer.normalizeImageURL)
        self.livePhotoURLs = Dictionary(livePhotoURLs.compactMap { key, val -> (String, String)? in
            let normKey = BiliURLNormalizer.normalizeImageURL(key)
            let normVal = BiliURLNormalizer.normalizeImageURL(val)
            guard !normKey.isEmpty, !normVal.isEmpty else { return nil }
            return (normKey, normVal)
        }, uniquingKeysWith: { _, latest in latest })
        self.commentIdStr = commentIdStr
        self.commentType = commentType > 0 ? commentType : 17
        self.forwardCount = max(0, forwardCount)
        self.commentCount = max(0, commentCount)
        self.likeCount = max(0, likeCount)
        self.isLiked = isLiked
        self.orig = orig
    }
}

public struct DynamicUpItem: Sendable, Equatable, Hashable, Identifiable {
    public var id: Int64 { mid }

    public let mid: Int64
    public let uname: String
    public let face: String
    public let hasUpdate: Bool
    public let isLive: Bool

    public init(
        mid: Int64,
        uname: String,
        face: String = "",
        hasUpdate: Bool = false,
        isLive: Bool = false
    ) {
        self.mid = mid
        self.uname = uname
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.hasUpdate = hasUpdate
        self.isLive = isLive
    }
}

public struct DynamicFeedPage: Sendable, Equatable {
    public let items: [DynamicFeedItem]
    public let offset: String
    public let hasMore: Bool

    public init(items: [DynamicFeedItem], offset: String, hasMore: Bool) {
        self.items = items
        self.offset = offset
        self.hasMore = hasMore
    }
}

public struct HistoryVideoItem: Sendable, Equatable, Hashable, Identifiable {
    public var id: String {
        "\(bvid.isEmpty ? "av\(aid)" : bvid)_\(viewAt)"
    }

    public let bvid: String
    public let aid: Int64
    public let cid: Int64
    public let title: String
    public let cover: String
    public let authorName: String
    public let authorMid: Int64
    public let authorFace: String
    public let duration: Int
    public let progress: Int
    public let viewAt: Int64

    public init(
        bvid: String,
        aid: Int64,
        cid: Int64 = 0,
        title: String,
        cover: String,
        authorName: String,
        authorMid: Int64 = 0,
        authorFace: String = "",
        duration: Int = 0,
        progress: Int = 0,
        viewAt: Int64 = 0
    ) {
        self.bvid = bvid
        self.aid = aid
        self.cid = cid
        self.title = title
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.authorName = authorName
        self.authorMid = authorMid
        self.authorFace = BiliURLNormalizer.normalizeImageURL(authorFace)
        self.duration = duration
        self.progress = progress
        self.viewAt = viewAt
    }

    public func toVideoCardItem() -> VideoCardItem {
        VideoCardItem(
            bvid: bvid,
            aid: aid,
            cid: cid,
            title: title,
            pic: cover,
            duration: duration,
            pubdate: viewAt,
            owner: VideoOwner(mid: authorMid, name: authorName, face: authorFace),
            stat: VideoStat()
        )
    }
}

public struct HistoryPage: Sendable, Equatable {
    public let items: [HistoryVideoItem]
    public let cursorMax: Int64
    public let cursorViewAt: Int64

    public var hasMore: Bool {
        !items.isEmpty && (cursorMax > 0 || cursorViewAt > 0)
    }

    public init(items: [HistoryVideoItem], cursorMax: Int64, cursorViewAt: Int64) {
        self.items = items
        self.cursorMax = cursorMax
        self.cursorViewAt = cursorViewAt
    }
}

public struct WatchLaterPage: Sendable, Equatable {
    public let count: Int
    public let items: [VideoCardItem]

    public init(count: Int, items: [VideoCardItem]) {
        self.count = count
        self.items = items
    }
}

public struct FavFolder: Sendable, Equatable, Hashable, Identifiable {
    public let id: Int64
    public let title: String
    public let mediaCount: Int

    public init(id: Int64, title: String, mediaCount: Int) {
        self.id = id
        self.title = title
        self.mediaCount = mediaCount
    }
}

public struct FavFolderMembership: Sendable, Equatable, Hashable, Identifiable {
    public let id: Int64
    public let title: String
    public let mediaCount: Int
    public let isFavorited: Bool

    public init(id: Int64, title: String, mediaCount: Int, isFavorited: Bool) {
        self.id = id
        self.title = title
        self.mediaCount = mediaCount
        self.isFavorited = isFavorited
    }
}

public struct VideoPlaybackProgress: Sendable, Equatable {
    public let lastPlayTimeMs: Int64
    public let lastPlayCid: Int64

    public var lastPlaySeconds: Double {
        max(0, Double(lastPlayTimeMs) / 1000.0)
    }

    public init(lastPlayTimeMs: Int64 = 0, lastPlayCid: Int64 = 0) {
        self.lastPlayTimeMs = max(0, lastPlayTimeMs)
        self.lastPlayCid = lastPlayCid
    }
}

public struct VideoShotInfo: Sendable, Equatable {
    public let pvdata: String
    public let imgXLen: Int
    public let imgYLen: Int
    public let imgXSize: Int
    public let imgYSize: Int
    public let images: [String]
    public let indices: [Int]

    public init(
        pvdata: String = "",
        imgXLen: Int = 10,
        imgYLen: Int = 10,
        imgXSize: Int = 160,
        imgYSize: Int = 90,
        images: [String] = [],
        indices: [Int] = []
    ) {
        self.pvdata = BiliURLNormalizer.normalizeImageURL(pvdata)
        self.imgXLen = max(1, imgXLen)
        self.imgYLen = max(1, imgYLen)
        self.imgXSize = max(1, imgXSize)
        self.imgYSize = max(1, imgYSize)
        self.images = images.map(BiliURLNormalizer.normalizeImageURL)
        self.indices = indices
    }
}

public struct FavResourcePage: Sendable, Equatable {
    public let hasMore: Bool
    public let items: [VideoCardItem]

    public init(hasMore: Bool, items: [VideoCardItem]) {
        self.hasMore = hasMore
        self.items = items
    }
}

public struct VideoRelationStatus: Sendable, Equatable {
    public let liked: Bool
    public let coinCount: Int
    public let favorited: Bool

    public init(liked: Bool = false, coinCount: Int = 0, favorited: Bool = false) {
        self.liked = liked
        self.coinCount = coinCount
        self.favorited = favorited
    }
}

public struct TripleActionResult: Sendable, Equatable {
    public let liked: Bool
    public let coined: Bool
    public let favorited: Bool

    public init(liked: Bool, coined: Bool, favorited: Bool) {
        self.liked = liked
        self.coined = coined
        self.favorited = favorited
    }
}

enum FlexibleStatParser {
    static func parseInt64(from string: String?) -> Int64 {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 0
        }
        if let exact = Int64(raw) {
            return exact
        }
        let maxSafe = Double(Int64.max / 2)
        if raw.hasSuffix("万"), let num = Double(raw.dropLast()), num.isFinite {
            let scaled = num * 10_000.0
            guard scaled.isFinite else { return 0 }
            return Int64(min(max(scaled, -maxSafe), maxSafe))
        }
        if raw.hasSuffix("亿"), let num = Double(raw.dropLast()), num.isFinite {
            let scaled = num * 100_000_000.0
            guard scaled.isFinite else { return 0 }
            return Int64(min(max(scaled, -maxSafe), maxSafe))
        }
        return 0
    }
}
