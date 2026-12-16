import Foundation

public enum SearchDurationFilter: Int, Sendable, CaseIterable, Identifiable {
    case all = 0
    case under10Minutes = 1
    case tenTo30Minutes = 2
    case thirtyTo60Minutes = 3
    case over60Minutes = 4

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .all:
            return "全部时长"
        case .under10Minutes:
            return "10 分钟以下"
        case .tenTo30Minutes:
            return "10-30 分钟"
        case .thirtyTo60Minutes:
            return "30-60 分钟"
        case .over60Minutes:
            return "60 分钟以上"
        }
    }
}

public enum SearchPubTimeFilter: Int, Sendable, CaseIterable, Identifiable {
    case all = 0
    case lastDay = 1
    case lastWeek = 2
    case lastHalfYear = 3

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .all:
            return "全部时间"
        case .lastDay:
            return "最近一天"
        case .lastWeek:
            return "最近一周"
        case .lastHalfYear:
            return "最近半年"
        }
    }

    public func timestampRange(now: Date = Date()) -> (begin: Int64, end: Int64)? {
        let end = Int64(now.timeIntervalSince1970)
        switch self {
        case .all:
            return nil
        case .lastDay:
            return (end - 86_400, end)
        case .lastWeek:
            return (end - 7 * 86_400, end)
        case .lastHalfYear:
            return (end - 180 * 86_400, end)
        }
    }
}

public enum SearchVideoZoneFilter: Int, Sendable, CaseIterable, Identifiable {
    case all = 0
    case douga = 1
    case anime = 13
    case guochuang = 167
    case music = 3
    case dance = 129
    case game = 4
    case knowledge = 36
    case tech = 188
    case sports = 234
    case car = 223
    case life = 160
    case food = 221
    case animal = 217
    case kichiku = 119
    case fashion = 115
    case information = 202
    case ent = 5
    case cinephile = 181
    case documentary = 177
    case movie = 23
    case tv = 11

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部分区"
        case .douga: return "动画"
        case .anime: return "番剧"
        case .guochuang: return "国创"
        case .music: return "音乐"
        case .dance: return "舞蹈"
        case .game: return "游戏"
        case .knowledge: return "知识"
        case .tech: return "科技"
        case .sports: return "运动"
        case .car: return "汽车"
        case .life: return "生活"
        case .food: return "美食"
        case .animal: return "动物圈"
        case .kichiku: return "鬼畜"
        case .fashion: return "时尚"
        case .information: return "资讯"
        case .ent: return "娱乐"
        case .cinephile: return "影视"
        case .documentary: return "纪录片"
        case .movie: return "电影"
        case .tv: return "电视剧"
        }
    }
}

public enum SearchUserOrder: String, Sendable, CaseIterable, Identifiable {
    case defaultOrder = "default"
    case fansDesc = "fans_desc"
    case fansAsc = "fans_asc"
    case levelDesc = "level_desc"
    case levelAsc = "level_asc"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .defaultOrder: return "默认排序"
        case .fansDesc: return "粉丝数由高到低"
        case .fansAsc: return "粉丝数由低到高"
        case .levelDesc: return "Lv 等级由高到低"
        case .levelAsc: return "Lv 等级由低到高"
        }
    }

    public var orderParam: String {
        switch self {
        case .defaultOrder: return ""
        case .fansDesc, .fansAsc: return "fans"
        case .levelDesc, .levelAsc: return "level"
        }
    }

    public var orderSortParam: Int {
        switch self {
        case .defaultOrder, .fansDesc, .levelDesc: return 0
        case .fansAsc, .levelAsc: return 1
        }
    }
}

public enum SearchUserTypeFilter: Int, Sendable, CaseIterable, Identifiable {
    case all = 0
    case up = 1
    case normal = 2
    case verified = 3

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部用户"
        case .up: return "UP 主"
        case .normal: return "普通用户"
        case .verified: return "认证用户"
        }
    }
}

public enum SearchArticleOrder: String, Sendable, CaseIterable, Identifiable {
    case totalrank
    case pubdate
    case click
    case attention
    case scores

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .totalrank: return "综合排序"
        case .pubdate: return "最新发布"
        case .click: return "最多点击"
        case .attention: return "最多喜欢"
        case .scores: return "最多评论"
        }
    }
}

public enum SearchArticleCategoryFilter: Int, Sendable, CaseIterable, Identifiable {
    case all = 0
    case anime = 2
    case game = 1
    case cinephile = 28
    case life = 3
    case interest = 29
    case lightNovel = 16
    case tech = 17
    case note = 41

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部分区"
        case .anime: return "动画"
        case .game: return "游戏"
        case .cinephile: return "影视"
        case .life: return "生活"
        case .interest: return "兴趣"
        case .lightNovel: return "轻小说"
        case .tech: return "科技"
        case .note: return "笔记"
        }
    }
}

public struct SearchTrendingItem: Sendable, Equatable, Identifiable {
    public var id: String { "\(isTopPinned ? "top-" : "")\(position)-\(keyword)" }

    public let keyword: String
    public let showName: String
    public let icon: String
    public let position: Int
    public let showLiveIcon: Bool
    public let recommendReason: String
    public let isTopPinned: Bool

    public init(
        keyword: String,
        showName: String,
        icon: String = "",
        position: Int = 0,
        showLiveIcon: Bool = false,
        recommendReason: String = "",
        isTopPinned: Bool = false
    ) {
        self.keyword = keyword
        self.showName = showName.isEmpty ? keyword : showName
        self.icon = BiliURLNormalizer.normalizeImageURL(icon)
        self.position = position
        self.showLiveIcon = showLiveIcon
        self.recommendReason = recommendReason
        self.isTopPinned = isTopPinned
    }
}

public struct SearchTrendingResult: Sendable, Equatable {
    public let items: [SearchTrendingItem]
    public let topCount: Int

    public init(items: [SearchTrendingItem], topCount: Int = 0) {
        self.items = items
        self.topCount = topCount
    }
}

public struct SearchUserItem: Sendable, Equatable, Hashable, Identifiable {
    public var id: Int64 { mid }

    public let mid: Int64
    public let uname: String
    public let upic: String
    public let usign: String
    public let fans: Int64
    public let videos: Int
    public let level: Int
    public let officialVerifyDesc: String
    public let isLive: Bool
    public let roomId: Int64

    public init(
        mid: Int64,
        uname: String,
        upic: String = "",
        usign: String = "",
        fans: Int64 = 0,
        videos: Int = 0,
        level: Int = 0,
        officialVerifyDesc: String = "",
        isLive: Bool = false,
        roomId: Int64 = 0
    ) {
        self.mid = mid
        self.uname = uname
        self.upic = BiliURLNormalizer.normalizeImageURL(upic)
        self.usign = usign
        self.fans = fans
        self.videos = videos
        self.level = level
        self.officialVerifyDesc = officialVerifyDesc
        self.isLive = isLive
        self.roomId = roomId
    }

    public func toSpaceRoute() -> UserSpaceRoute {
        UserSpaceRoute(mid: mid, name: uname, face: upic)
    }
}

public struct SearchUserPage: Sendable, Equatable {
    public let page: Int
    public let pageSize: Int
    public let numResults: Int
    public let numPages: Int
    public let items: [SearchUserItem]

    public init(
        page: Int,
        pageSize: Int,
        numResults: Int,
        numPages: Int,
        items: [SearchUserItem]
    ) {
        self.page = page
        self.pageSize = pageSize
        self.numResults = numResults
        self.numPages = numPages
        self.items = items
    }
}

public struct SearchLivePage: Sendable, Equatable {
    public let page: Int
    public let pageSize: Int
    public let numResults: Int
    public let numPages: Int
    public let items: [LiveRoomCard]

    public init(
        page: Int,
        pageSize: Int,
        numResults: Int,
        numPages: Int,
        items: [LiveRoomCard]
    ) {
        self.page = page
        self.pageSize = pageSize
        self.numResults = numResults
        self.numPages = numPages
        self.items = items
    }
}
