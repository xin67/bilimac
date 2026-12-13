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

public struct SearchTrendingItem: Sendable, Equatable, Identifiable {
    public var id: String { "\(position)-\(keyword)" }

    public let keyword: String
    public let showName: String
    public let icon: String
    public let position: Int

    public init(keyword: String, showName: String, icon: String = "", position: Int = 0) {
        self.keyword = keyword
        self.showName = showName.isEmpty ? keyword : showName
        self.icon = BiliURLNormalizer.normalizeImageURL(icon)
        self.position = position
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
