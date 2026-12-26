import Foundation

public struct VideoOwner: Sendable, Codable, Equatable, Hashable {
    public let mid: Int64
    public let name: String
    public let face: String

    public init(mid: Int64 = 0, name: String = "", face: String = "") {
        self.mid = mid
        self.name = name
        self.face = BiliURLNormalizer.normalizeImageURL(face)
    }

    private enum CodingKeys: String, CodingKey {
        case mid
        case name
        case face
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.mid = try container.decodeIfPresent(Int64.self, forKey: .mid) ?? 0
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        let rawFace = try container.decodeIfPresent(String.self, forKey: .face) ?? ""
        self.face = BiliURLNormalizer.normalizeImageURL(rawFace)
    }
}

public struct VideoStat: Sendable, Codable, Equatable, Hashable {
    public let view: Int64
    public let danmaku: Int64
    public let reply: Int64
    public let favorite: Int64
    public let coin: Int64
    public let share: Int64
    public let like: Int64

    public init(
        view: Int64 = 0,
        danmaku: Int64 = 0,
        reply: Int64 = 0,
        favorite: Int64 = 0,
        coin: Int64 = 0,
        share: Int64 = 0,
        like: Int64 = 0
    ) {
        self.view = view
        self.danmaku = danmaku
        self.reply = reply
        self.favorite = favorite
        self.coin = coin
        self.share = share
        self.like = like
    }

    private enum CodingKeys: String, CodingKey {
        case view
        case danmaku
        case reply
        case favorite
        case coin
        case share
        case like
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.view = (try? container.decodeIfPresent(Int64.self, forKey: .view)) ?? 0
        self.danmaku = (try? container.decodeIfPresent(Int64.self, forKey: .danmaku)) ?? 0
        self.reply = (try? container.decodeIfPresent(Int64.self, forKey: .reply)) ?? 0
        self.favorite = (try? container.decodeIfPresent(Int64.self, forKey: .favorite)) ?? 0
        self.coin = (try? container.decodeIfPresent(Int64.self, forKey: .coin)) ?? 0
        self.share = (try? container.decodeIfPresent(Int64.self, forKey: .share)) ?? 0
        self.like = (try? container.decodeIfPresent(Int64.self, forKey: .like)) ?? 0
    }
}

public struct VideoCardItem: Sendable, Equatable, Hashable, Identifiable {
    public var id: String {
        if !bvid.isEmpty { return bvid }
        if aid > 0 { return "av\(aid)" }
        if epId > 0 { return "ep\(epId)" }
        return "cid\(cid)"
    }

    public let bvid: String
    public let aid: Int64
    public let cid: Int64
    public let title: String
    public let pic: String
    public let duration: Int
    public let pubdate: Int64
    public let owner: VideoOwner
    public let stat: VideoStat
    public let epId: Int64
    public let seasonId: Int64
    public let isFollowed: Bool

    public init(
        bvid: String,
        aid: Int64,
        cid: Int64 = 0,
        title: String,
        pic: String,
        duration: Int,
        pubdate: Int64 = 0,
        owner: VideoOwner,
        stat: VideoStat = VideoStat(),
        epId: Int64 = 0,
        seasonId: Int64 = 0,
        isFollowed: Bool = false
    ) {
        self.bvid = bvid
        self.aid = aid
        self.cid = cid
        self.title = title
        self.pic = BiliURLNormalizer.normalizeImageURL(pic)
        self.duration = duration
        self.pubdate = pubdate
        self.owner = owner
        self.stat = stat
        self.epId = epId
        self.seasonId = seasonId
        self.isFollowed = isFollowed
    }
}

public struct VideoPage: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: Int64 { cid }

    public let cid: Int64
    public let page: Int
    public let part: String
    public let duration: Int

    public init(cid: Int64, page: Int, part: String, duration: Int) {
        self.cid = cid
        self.page = page
        self.part = part
        self.duration = duration
    }

    private enum CodingKeys: String, CodingKey {
        case cid
        case page
        case part
        case duration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.cid = try container.decode(Int64.self, forKey: .cid)
        self.page = try container.decodeIfPresent(Int.self, forKey: .page) ?? 1
        self.part = try container.decodeIfPresent(String.self, forKey: .part) ?? ""
        self.duration = try container.decodeIfPresent(Int.self, forKey: .duration) ?? 0
    }
}

public struct VideoTag: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: Int64 { tagId }

    public let tagId: Int64
    public let tagName: String
    public let tagType: String

    public init(tagId: Int64, tagName: String, tagType: String = "") {
        self.tagId = tagId
        self.tagName = tagName
        self.tagType = tagType
    }
}

public struct VideoUgcEpisode: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: Int64
    public let aid: Int64
    public let cid: Int64
    public let bvid: String
    public let title: String
    public let pic: String
    public let duration: Int
    public let pubdate: Int64
    public let owner: VideoOwner
    public let stat: VideoStat

    public init(
        id: Int64,
        aid: Int64,
        cid: Int64 = 0,
        bvid: String,
        title: String,
        pic: String = "",
        duration: Int = 0,
        pubdate: Int64 = 0,
        owner: VideoOwner = VideoOwner(),
        stat: VideoStat = VideoStat()
    ) {
        self.id = id
        self.aid = aid
        self.cid = cid
        self.bvid = bvid
        self.title = title
        self.pic = BiliURLNormalizer.normalizeImageURL(pic)
        self.duration = duration
        self.pubdate = pubdate
        self.owner = owner
        self.stat = stat
    }

    public func toVideoCardItem(fallbackOwner: VideoOwner = VideoOwner()) -> VideoCardItem {
        let resolvedOwner = owner.mid > 0 || !owner.name.isEmpty ? owner : fallbackOwner
        return VideoCardItem(
            bvid: bvid,
            aid: aid,
            cid: cid,
            title: title,
            pic: pic,
            duration: duration,
            pubdate: pubdate,
            owner: resolvedOwner,
            stat: stat
        )
    }
}

public struct VideoUgcSection: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: Int64
    public let seasonId: Int64
    public let title: String
    public let episodes: [VideoUgcEpisode]

    public init(
        id: Int64,
        seasonId: Int64 = 0,
        title: String,
        episodes: [VideoUgcEpisode]
    ) {
        self.id = id
        self.seasonId = seasonId
        self.title = title
        self.episodes = episodes
    }
}

public struct VideoUgcSeason: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: Int64
    public let title: String
    public let cover: String
    public let mid: Int64
    public let intro: String
    public let epCount: Int
    public let sections: [VideoUgcSection]

    public var allEpisodes: [VideoUgcEpisode] {
        sections.flatMap(\.episodes)
    }

    public init(
        id: Int64,
        title: String,
        cover: String = "",
        mid: Int64 = 0,
        intro: String = "",
        epCount: Int = 0,
        sections: [VideoUgcSection]
    ) {
        self.id = id
        self.title = title
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.mid = mid
        self.intro = intro
        self.epCount = epCount > 0 ? epCount : sections.reduce(0) { $0 + $1.episodes.count }
        self.sections = sections
    }

    public func indexOf(bvid: String, aid: Int64) -> Int? {
        allEpisodes.firstIndex { ep in
            (!bvid.isEmpty && ep.bvid == bvid) || (aid > 0 && ep.aid == aid)
        }
    }

    public func nextEpisode(afterBvid bvid: String, aid: Int64) -> VideoUgcEpisode? {
        let episodes = allEpisodes
        guard let idx = indexOf(bvid: bvid, aid: aid), idx + 1 < episodes.count else {
            return nil
        }
        return episodes[idx + 1]
    }
}

public struct VideoStaffMember: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let mid: Int64
    public let title: String
    public let name: String
    public let face: String
    public let follower: Int64

    public var id: Int64 { mid }

    public init(
        mid: Int64 = 0,
        title: String = "",
        name: String = "",
        face: String = "",
        follower: Int64 = 0
    ) {
        self.mid = mid
        self.title = title
        self.name = name
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.follower = follower
    }

    private enum CodingKeys: String, CodingKey {
        case mid, title, name, face, follower
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mid = (try? c.decodeIfPresent(Int64.self, forKey: .mid)) ?? 0
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        let rawFace = (try? c.decodeIfPresent(String.self, forKey: .face)) ?? ""
        self.face = BiliURLNormalizer.normalizeImageURL(rawFace)
        self.follower = (try? c.decodeIfPresent(Int64.self, forKey: .follower)) ?? 0
    }
}

public struct VideoDetail: Sendable, Equatable {
    public let bvid: String
    public let aid: Int64
    public let cid: Int64
    public let title: String
    public let desc: String
    public let pic: String
    public let duration: Int
    public let pubdate: Int64
    public let owner: VideoOwner
    public let stat: VideoStat
    public let pages: [VideoPage]
    public let ugcSeason: VideoUgcSeason?
    public let staff: [VideoStaffMember]

    public init(
        bvid: String,
        aid: Int64,
        cid: Int64,
        title: String,
        desc: String,
        pic: String,
        duration: Int,
        pubdate: Int64,
        owner: VideoOwner,
        stat: VideoStat,
        pages: [VideoPage],
        ugcSeason: VideoUgcSeason? = nil,
        staff: [VideoStaffMember] = []
    ) {
        self.bvid = bvid
        self.aid = aid
        self.cid = cid
        self.title = title
        self.desc = desc
        self.pic = BiliURLNormalizer.normalizeImageURL(pic)
        self.duration = duration
        self.pubdate = pubdate
        self.owner = owner
        self.stat = stat
        self.pages = pages
        self.ugcSeason = ugcSeason
        self.staff = staff
    }
}

public struct DashSegmentBase: Codable, Sendable, Equatable {
    public let initialization: String
    public let indexRange: String

    public init(initialization: String, indexRange: String) {
        self.initialization = initialization
        self.indexRange = indexRange
    }

    private enum CodingKeys: String, CodingKey {
        case Initialization
        case initialization
        case indexRange
        case index_range
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let initVal = try container.decodeIfPresent(String.self, forKey: .Initialization) {
            self.initialization = initVal
        } else {
            self.initialization = try container.decodeIfPresent(String.self, forKey: .initialization) ?? ""
        }
        if let indexVal = try container.decodeIfPresent(String.self, forKey: .indexRange) {
            self.indexRange = indexVal
        } else {
            self.indexRange = try container.decodeIfPresent(String.self, forKey: .index_range) ?? ""
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(initialization, forKey: .initialization)
        try container.encode(indexRange, forKey: .indexRange)
    }
}

public struct DashMediaStream: Sendable, Equatable, Identifiable {
    public let id: Int
    public let baseURL: String
    public let backupURL: [String]
    public let bandwidth: Int
    public let mimeType: String
    public let codecs: String
    public let width: Int
    public let height: Int
    public let frameRate: String
    public let segmentBase: DashSegmentBase?

    public init(
        id: Int,
        baseURL: String,
        backupURL: [String] = [],
        bandwidth: Int = 0,
        mimeType: String = "",
        codecs: String = "",
        width: Int = 0,
        height: Int = 0,
        frameRate: String = "",
        segmentBase: DashSegmentBase? = nil
    ) {
        self.id = id
        self.baseURL = baseURL
        self.backupURL = backupURL
        self.bandwidth = bandwidth
        self.mimeType = mimeType
        self.codecs = codecs
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.segmentBase = segmentBase
    }
}

public struct DashInfo: Sendable, Equatable {
    public let duration: Int
    public let video: [DashMediaStream]
    public let audio: [DashMediaStream]

    public init(duration: Int = 0, video: [DashMediaStream], audio: [DashMediaStream]) {
        self.duration = duration
        self.video = video
        self.audio = audio
    }
}

public struct DurlStream: Sendable, Equatable {
    public let url: String
    public let backupURL: [String]
    public let size: Int64
    public let length: Int

    public init(url: String, backupURL: [String] = [], size: Int64 = 0, length: Int = 0) {
        self.url = url
        self.backupURL = backupURL
        self.size = size
        self.length = length
    }
}

public struct PlaySupportFormat: Sendable, Equatable {
    public let quality: Int
    public let format: String
    public let newDescription: String
    public let displayDesc: String
    public let codecs: [String]

    public init(
        quality: Int,
        format: String = "",
        newDescription: String = "",
        displayDesc: String = "",
        codecs: [String] = []
    ) {
        self.quality = quality
        self.format = format
        self.newDescription = newDescription
        self.displayDesc = displayDesc
        self.codecs = codecs
    }
}

public struct PgcClipSegment: Sendable, Codable, Equatable, Hashable {
    public let start: Double
    public let end: Double
    public let clipType: String
    public let toastText: String

    public var isIntro: Bool {
        clipType == "CLIP_TYPE_OP"
    }

    public var isOutro: Bool {
        clipType == "CLIP_TYPE_ED"
    }

    public init(start: Double, end: Double, clipType: String, toastText: String = "") {
        self.start = start
        self.end = end
        self.clipType = clipType
        self.toastText = toastText
    }
}

public struct PlayStreamInfo: Sendable, Equatable {
    public let quality: Int
    public let acceptQuality: [Int]
    public let acceptDescription: [String]
    public let supportFormats: [PlaySupportFormat]
    public let dash: DashInfo?
    public let durl: [DurlStream]
    public let lastPlayTimeMs: Int64
    public let clipInfoList: [PgcClipSegment]

    public init(
        quality: Int,
        acceptQuality: [Int],
        acceptDescription: [String],
        supportFormats: [PlaySupportFormat] = [],
        dash: DashInfo?,
        durl: [DurlStream] = [],
        lastPlayTimeMs: Int64 = 0,
        clipInfoList: [PgcClipSegment] = []
    ) {
        self.quality = quality
        self.acceptQuality = acceptQuality
        self.acceptDescription = acceptDescription
        self.supportFormats = supportFormats
        self.dash = dash
        self.durl = durl
        self.lastPlayTimeMs = lastPlayTimeMs
        self.clipInfoList = clipInfoList
    }
}

public enum SearchOrder: String, Sendable, CaseIterable, Identifiable {
    case totalrank
    case click
    case pubdate
    case dm
    case stow
    case scores

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .totalrank:
            return "综合排序"
        case .click:
            return "最多播放"
        case .pubdate:
            return "最新发布"
        case .dm:
            return "最多弹幕"
        case .stow:
            return "最多收藏"
        case .scores:
            return "最多评论"
        }
    }
}

public struct SearchVideoPage: Sendable, Equatable {
    public let page: Int
    public let pageSize: Int
    public let numResults: Int
    public let numPages: Int
    public let items: [VideoCardItem]

    public init(
        page: Int,
        pageSize: Int,
        numResults: Int,
        numPages: Int,
        items: [VideoCardItem]
    ) {
        self.page = page
        self.pageSize = pageSize
        self.numResults = numResults
        self.numPages = numPages
        self.items = items
    }
}

public enum ReplySortMode: Int, Sendable, CaseIterable, Identifiable {
    case hot = 2
    case latest = 0

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .hot:
            return "按热度"
        case .latest:
            return "按时间"
        }
    }
}

public struct ReplyCommentEmote: Sendable, Equatable, Hashable, Codable {
    public let text: String
    public let url: String
    public let size: Int

    public init(text: String, url: String, size: Int = 1) {
        self.text = text
        self.url = BiliURLNormalizer.normalizeImageURL(url)
        self.size = max(1, size)
    }
}

public struct ReplyCommentNote: Sendable, Equatable, Hashable, Codable {
    public let cvid: Int64
    public let clickURL: String
    public let images: [String]
    public let summary: String

    public init(
        cvid: Int64 = 0,
        clickURL: String = "",
        images: [String] = [],
        summary: String = ""
    ) {
        self.cvid = cvid
        self.clickURL = BiliURLNormalizer.normalizeImageURL(clickURL)
        self.images = images.map { BiliURLNormalizer.normalizeImageURL($0) }
        self.summary = summary
    }
}

public struct ReplyComment: Sendable, Equatable, Identifiable {
    public var id: Int64 { rpid }

    public let rpid: Int64
    public let oid: Int64
    public let mid: Int64
    public let root: Int64
    public let parent: Int64
    public let dialog: Int64
    public let uname: String
    public let avatar: String
    public let message: String
    public let like: Int64
    public let ctime: Int64
    public let replyCount: Int
    public let isLiked: Bool
    public let isHated: Bool
    public let isUpLiked: Bool
    public let isPinned: Bool
    public let isUpAuthor: Bool
    public let memberLevel: Int
    public let isVip: Bool
    public let vipLabel: String
    public let fansMedalName: String
    public let fansMedalLevel: Int
    public let location: String
    public let pictures: [String]
    public let emotes: [String: ReplyCommentEmote]
    public let previewReplies: [ReplyComment]
    public let note: ReplyCommentNote?

    public init(
        rpid: Int64,
        oid: Int64,
        mid: Int64,
        root: Int64 = 0,
        parent: Int64 = 0,
        dialog: Int64 = 0,
        uname: String,
        avatar: String = "",
        message: String,
        like: Int64 = 0,
        ctime: Int64 = 0,
        replyCount: Int = 0,
        isLiked: Bool = false,
        isHated: Bool = false,
        isUpLiked: Bool = false,
        isPinned: Bool = false,
        isUpAuthor: Bool = false,
        memberLevel: Int = 0,
        isVip: Bool = false,
        vipLabel: String = "",
        fansMedalName: String = "",
        fansMedalLevel: Int = 0,
        location: String = "",
        pictures: [String] = [],
        emotes: [String: ReplyCommentEmote] = [:],
        previewReplies: [ReplyComment] = [],
        note: ReplyCommentNote? = nil
    ) {
        self.rpid = rpid
        self.oid = oid
        self.mid = mid
        self.root = root
        self.parent = parent
        self.dialog = dialog
        self.uname = uname
        self.avatar = BiliURLNormalizer.normalizeImageURL(avatar)
        self.message = message
        self.like = like
        self.ctime = ctime
        self.replyCount = replyCount
        self.isLiked = isLiked
        self.isHated = isHated
        self.isUpLiked = isUpLiked
        self.isPinned = isPinned
        self.isUpAuthor = isUpAuthor
        self.memberLevel = memberLevel
        self.isVip = isVip
        self.vipLabel = vipLabel
        self.fansMedalName = fansMedalName
        self.fansMedalLevel = fansMedalLevel
        self.location = location
        self.pictures = pictures.map { BiliURLNormalizer.normalizeImageURL($0) }
        self.emotes = emotes
        self.previewReplies = previewReplies
        self.note = note
    }

    public func withLikeState(isLiked: Bool, like: Int64, isHated: Bool? = nil) -> ReplyComment {
        ReplyComment(
            rpid: rpid,
            oid: oid,
            mid: mid,
            root: root,
            parent: parent,
            dialog: dialog,
            uname: uname,
            avatar: avatar,
            message: message,
            like: max(0, like),
            ctime: ctime,
            replyCount: replyCount,
            isLiked: isLiked,
            isHated: isHated ?? (isLiked ? false : self.isHated),
            isUpLiked: isUpLiked,
            isPinned: isPinned,
            isUpAuthor: isUpAuthor,
            memberLevel: memberLevel,
            isVip: isVip,
            vipLabel: vipLabel,
            fansMedalName: fansMedalName,
            fansMedalLevel: fansMedalLevel,
            location: location,
            pictures: pictures,
            emotes: emotes,
            previewReplies: previewReplies,
            note: note
        )
    }

    public func withHateState(isHated: Bool) -> ReplyComment {
        let nextLiked = isHated ? false : isLiked
        let nextLike = (isHated && isLiked) ? max(0, like - 1) : like
        return ReplyComment(
            rpid: rpid,
            oid: oid,
            mid: mid,
            root: root,
            parent: parent,
            dialog: dialog,
            uname: uname,
            avatar: avatar,
            message: message,
            like: nextLike,
            ctime: ctime,
            replyCount: replyCount,
            isLiked: nextLiked,
            isHated: isHated,
            isUpLiked: isUpLiked,
            isPinned: isPinned,
            isUpAuthor: isUpAuthor,
            memberLevel: memberLevel,
            isVip: isVip,
            vipLabel: vipLabel,
            fansMedalName: fansMedalName,
            fansMedalLevel: fansMedalLevel,
            location: location,
            pictures: pictures,
            emotes: emotes,
            previewReplies: previewReplies,
            note: note
        )
    }

    public func withPinned(_ pinned: Bool) -> ReplyComment {
        ReplyComment(
            rpid: rpid,
            oid: oid,
            mid: mid,
            root: root,
            parent: parent,
            dialog: dialog,
            uname: uname,
            avatar: avatar,
            message: message,
            like: like,
            ctime: ctime,
            replyCount: replyCount,
            isLiked: isLiked,
            isHated: isHated,
            isUpLiked: isUpLiked,
            isPinned: pinned,
            isUpAuthor: isUpAuthor,
            memberLevel: memberLevel,
            isVip: isVip,
            vipLabel: vipLabel,
            fansMedalName: fansMedalName,
            fansMedalLevel: fansMedalLevel,
            location: location,
            pictures: pictures,
            emotes: emotes,
            previewReplies: previewReplies,
            note: note
        )
    }

    public func withReplyCount(_ count: Int, previewReplies: [ReplyComment]? = nil) -> ReplyComment {
        ReplyComment(
            rpid: rpid,
            oid: oid,
            mid: mid,
            root: root,
            parent: parent,
            dialog: dialog,
            uname: uname,
            avatar: avatar,
            message: message,
            like: like,
            ctime: ctime,
            replyCount: max(0, count),
            isLiked: isLiked,
            isHated: isHated,
            isUpLiked: isUpLiked,
            isPinned: isPinned,
            isUpAuthor: isUpAuthor,
            memberLevel: memberLevel,
            isVip: isVip,
            vipLabel: vipLabel,
            fansMedalName: fansMedalName,
            fansMedalLevel: fansMedalLevel,
            location: location,
            pictures: pictures,
            emotes: emotes,
            previewReplies: previewReplies ?? self.previewReplies,
            note: note
        )
    }
}

public struct ReplySubPage: Sendable, Equatable {
    public let root: ReplyComment?
    public let replies: [ReplyComment]
    public let page: Int
    public let pageSize: Int
    public let totalCount: Int

    public var hasMore: Bool {
        page * pageSize < totalCount
    }

    public init(
        root: ReplyComment?,
        replies: [ReplyComment],
        page: Int,
        pageSize: Int,
        totalCount: Int
    ) {
        self.root = root
        self.replies = replies
        self.page = page
        self.pageSize = pageSize
        self.totalCount = totalCount
    }
}

public struct ReplyMainListGrpcPage: Sendable, Equatable {
    public let replies: [ReplyComment]
    public let nextOffset: String
    public let isEnd: Bool

    public init(replies: [ReplyComment], nextOffset: String, isEnd: Bool) {
        self.replies = replies
        self.nextOffset = nextOffset
        self.isEnd = isEnd
    }
}

public enum BiliHTMLCleaner {
    public static func stripHighlightTags(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(
            of: #"</?em\b[^>]*>"#,
            with: "",
            options: .regularExpression
        )
        return stripped
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
    }
}

public enum BiliDurationParser {
    public static func parse(_ raw: String) -> Int {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let seconds = Int(trimmed) {
            return max(0, seconds)
        }
        let parts = trimmed.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 2:
            return parts[0] * 60 + parts[1]
        case 3:
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default:
            return 0
        }
    }

    public static func format(_ seconds: Int) -> String {
        let safe = max(0, seconds)
        let hours = safe / 3600
        let minutes = (safe % 3600) / 60
        let secs = safe % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}

public enum BiliURLNormalizer {
    public static func normalizeImageURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("//") {
            return "https:\(trimmed)"
        }
        if trimmed.hasPrefix("http://") {
            return "https://" + trimmed.dropFirst("http://".count)
        }
        return trimmed
    }
}
