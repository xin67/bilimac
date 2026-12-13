import Foundation

public enum PgcSeasonType: Int, CaseIterable, Identifiable, Sendable, Hashable {
    case anime = 1
    case movie = 2
    case documentary = 3
    case guochuang = 4
    case tv = 5
    case variety = 7

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .anime:
            return "番剧"
        case .guochuang:
            return "国创"
        case .movie:
            return "电影"
        case .documentary:
            return "纪录片"
        case .tv:
            return "电视剧"
        case .variety:
            return "综艺"
        }
    }

    public var followListType: Int {
        switch self {
        case .anime, .guochuang:
            return 1
        case .movie, .documentary, .tv, .variety:
            return 2
        }
    }
}

public struct PgcCardItem: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64 { seasonId }

    public let seasonId: Int64
    public let mediaId: Int64
    public let epId: Int64
    public let title: String
    public let cover: String
    public let badge: String
    public let indexShow: String
    public let score: String
    public let subtitle: String

    public init(
        seasonId: Int64,
        mediaId: Int64 = 0,
        epId: Int64 = 0,
        title: String,
        cover: String,
        badge: String = "",
        indexShow: String = "",
        score: String = "",
        subtitle: String = ""
    ) {
        self.seasonId = seasonId
        self.mediaId = mediaId
        self.epId = epId
        self.title = title
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.badge = badge
        self.indexShow = indexShow
        self.score = score
        self.subtitle = subtitle
    }
}

public struct PgcStat: Sendable, Equatable, Hashable, Codable {
    public let views: Int64
    public let danmakus: Int64
    public let likes: Int64
    public let coins: Int64
    public let favorites: Int64
    public let share: Int64
    public let reply: Int64
    public let follow: Int64

    public init(
        views: Int64 = 0,
        danmakus: Int64 = 0,
        likes: Int64 = 0,
        coins: Int64 = 0,
        favorites: Int64 = 0,
        share: Int64 = 0,
        reply: Int64 = 0,
        follow: Int64 = 0
    ) {
        self.views = views
        self.danmakus = danmakus
        self.likes = likes
        self.coins = coins
        self.favorites = favorites
        self.share = share
        self.reply = reply
        self.follow = follow
    }
}

public struct PgcSeasonBrief: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64 { seasonId }

    public let seasonId: Int64
    public let seasonTitle: String
    public let cover: String
    public let badge: String

    public init(
        seasonId: Int64,
        seasonTitle: String,
        cover: String = "",
        badge: String = ""
    ) {
        self.seasonId = seasonId
        self.seasonTitle = seasonTitle
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.badge = badge
    }
}

public struct PgcSection: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64
    public let title: String
    public let type: Int
    public let episodes: [PgcEpisode]

    public init(
        id: Int64,
        title: String,
        type: Int = 0,
        episodes: [PgcEpisode] = []
    ) {
        self.id = id
        self.title = title
        self.type = type
        self.episodes = episodes
    }
}

public struct PgcEpisode: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64 { epId }

    public let epId: Int64
    public let aid: Int64
    public let cid: Int64
    public let bvid: String
    public let title: String
    public let longTitle: String
    public let showTitle: String
    public let cover: String
    public let badge: String
    public let duration: Int
    public let pubTime: Int64
    public let shareCopy: String

    public var durationSeconds: Int {
        duration > 10_000 ? duration / 1000 : duration
    }

    public var displayTitle: String {
        if !showTitle.isEmpty {
            return showTitle
        }
        if longTitle.isEmpty {
            return title
        }
        return "\(title) \(longTitle)"
    }

    public init(
        epId: Int64,
        aid: Int64,
        cid: Int64,
        bvid: String = "",
        title: String,
        longTitle: String = "",
        showTitle: String = "",
        cover: String = "",
        badge: String = "",
        duration: Int = 0,
        pubTime: Int64 = 0,
        shareCopy: String = ""
    ) {
        self.epId = epId
        self.aid = aid
        self.cid = cid
        self.bvid = bvid
        self.title = title
        self.longTitle = longTitle
        self.showTitle = showTitle
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.badge = badge
        self.duration = duration
        self.pubTime = pubTime
        self.shareCopy = shareCopy
    }

    public func toVideoCardItem(seasonTitle: String, seasonId: Int64 = 0) -> VideoCardItem {
        let resolvedTitle = shareCopy.isEmpty ? "\(seasonTitle) \(displayTitle)" : shareCopy
        return VideoCardItem(
            bvid: bvid,
            aid: aid,
            cid: cid,
            title: resolvedTitle,
            pic: cover,
            duration: durationSeconds,
            pubdate: pubTime,
            owner: VideoOwner(mid: 0, name: seasonTitle, face: ""),
            stat: VideoStat(),
            epId: epId,
            seasonId: seasonId
        )
    }
}

public struct PgcSeasonDetail: Sendable, Equatable {
    public let seasonId: Int64
    public let mediaId: Int64
    public let type: Int
    public let title: String
    public let seasonTitle: String
    public let subtitle: String
    public let evaluate: String
    public let actors: String
    public let cover: String
    public let badge: String
    public let newEpDesc: String
    public let pubTimeShow: String
    public let ratingScore: Double
    public let ratingCount: Int64
    public let areas: [String]
    public let styles: [String]
    public let isFollowed: Bool
    public let followStatus: Int
    public let lastEpId: Int64
    public let lastTime: Int
    public let stat: PgcStat
    public let episodes: [PgcEpisode]
    public let seasons: [PgcSeasonBrief]
    public let sections: [PgcSection]

    public var pgcTypeLabel: String {
        (type == 1 || type == 4) ? "追番" : "追剧"
    }

    public func findInitialEpisode(preferredEpId: Int64? = nil) -> (episode: PgcEpisode?, sectionIndex: Int?) {
        let targetEpId: Int64? = {
            if let preferredEpId, preferredEpId > 0 { return preferredEpId }
            if lastEpId > 0 { return lastEpId }
            return nil
        }()

        if let targetEpId {
            if let ep = episodes.first(where: { $0.epId == targetEpId }) {
                return (ep, nil)
            }
            for (idx, sec) in sections.enumerated() {
                if let ep = sec.episodes.first(where: { $0.epId == targetEpId }) {
                    return (ep, idx)
                }
            }
        }

        if let first = episodes.first {
            return (first, nil)
        }
        if let firstSecEp = sections.first?.episodes.first {
            return (firstSecEp, 0)
        }
        return (nil, nil)
    }

    public init(
        seasonId: Int64,
        mediaId: Int64 = 0,
        type: Int = 1,
        title: String,
        seasonTitle: String = "",
        subtitle: String = "",
        evaluate: String = "",
        actors: String = "",
        cover: String = "",
        badge: String = "",
        newEpDesc: String = "",
        pubTimeShow: String = "",
        ratingScore: Double = 0,
        ratingCount: Int64 = 0,
        areas: [String] = [],
        styles: [String] = [],
        isFollowed: Bool = false,
        followStatus: Int = 2,
        lastEpId: Int64 = 0,
        lastTime: Int = 0,
        stat: PgcStat = PgcStat(),
        episodes: [PgcEpisode] = [],
        seasons: [PgcSeasonBrief] = [],
        sections: [PgcSection] = []
    ) {
        self.seasonId = seasonId
        self.mediaId = mediaId
        self.type = type
        self.title = title
        self.seasonTitle = seasonTitle
        self.subtitle = subtitle
        self.evaluate = evaluate
        self.actors = actors
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.badge = badge
        self.newEpDesc = newEpDesc
        self.pubTimeShow = pubTimeShow
        self.ratingScore = ratingScore
        self.ratingCount = ratingCount
        self.areas = areas
        self.styles = styles
        self.isFollowed = isFollowed
        self.followStatus = followStatus
        self.lastEpId = lastEpId
        self.lastTime = lastTime
        self.stat = stat
        self.episodes = episodes
        self.seasons = seasons
        self.sections = sections
    }
}

public struct PgcIndexPage: Sendable, Equatable {
    public let items: [PgcCardItem]
    public let hasNext: Bool

    public init(items: [PgcCardItem], hasNext: Bool) {
        self.items = items
        self.hasNext = hasNext
    }
}

public struct PgcFollowPage: Sendable, Equatable {
    public let items: [PgcCardItem]
    public let total: Int
    public let hasMore: Bool

    public init(items: [PgcCardItem], total: Int, hasMore: Bool) {
        self.items = items
        self.total = total
        self.hasMore = hasMore
    }
}
