import Foundation

public struct UserSpaceRoute: Sendable, Codable, Equatable, Hashable {
    public let mid: Int64
    public let name: String
    public let face: String

    public init(mid: Int64, name: String = "", face: String = "") {
        self.mid = mid
        self.name = name
        self.face = BiliURLNormalizer.normalizeImageURL(face)
    }
}

public struct UserSpaceProfile: Sendable, Equatable {
    public let mid: Int64
    public let name: String
    public let face: String
    public let sign: String
    public let level: Int
    public let sex: String
    public let topPhoto: String
    public let officialTitle: String
    public let isFollowed: Bool
    public let followerCount: Int64
    public let followingCount: Int64
    public let likesCount: Int64

    public init(
        mid: Int64,
        name: String = "",
        face: String = "",
        sign: String = "",
        level: Int = 0,
        sex: String = "",
        topPhoto: String = "",
        officialTitle: String = "",
        isFollowed: Bool = false,
        followerCount: Int64 = 0,
        followingCount: Int64 = 0,
        likesCount: Int64 = 0
    ) {
        self.mid = mid
        self.name = name
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.sign = sign
        self.level = level
        self.sex = sex
        self.topPhoto = BiliURLNormalizer.normalizeImageURL(topPhoto)
        self.officialTitle = officialTitle
        self.isFollowed = isFollowed
        self.followerCount = followerCount
        self.followingCount = followingCount
        self.likesCount = likesCount
    }
}

public enum SpaceVideoSortOrder: String, Sendable, CaseIterable, Identifiable {
    case pubdate
    case click
    case stow

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pubdate:
            return "最新发布"
        case .click:
            return "最多播放"
        case .stow:
            return "最多收藏"
        }
    }
}

public struct SpaceVideoPage: Sendable, Equatable {
    public let page: Int
    public let pageSize: Int
    public let totalCount: Int
    public let items: [VideoCardItem]

    public var hasMore: Bool {
        page * pageSize < totalCount
    }

    public init(
        page: Int,
        pageSize: Int,
        totalCount: Int,
        items: [VideoCardItem]
    ) {
        self.page = page
        self.pageSize = pageSize
        self.totalCount = totalCount
        self.items = items
    }
}

public enum SpaceRelationAction: Int, Sendable, Hashable {
    case follow = 1
    case unfollow = 2
    case block = 5
    case unblock = 6
    case removeFollower = 7
}

public struct FollowTagItem: Identifiable, Hashable, Sendable {
    public var id: Int64 { tagId }

    public let tagId: Int64
    public let name: String
    public let count: Int

    public init(tagId: Int64, name: String, count: Int = 0) {
        self.tagId = tagId
        self.name = name
        self.count = count
    }
}

public struct SpaceSeasonSeriesItem: Identifiable, Hashable, Sendable {
    public var id: String { "\(isSeason ? "s" : "r")_\(collectionId)" }

    public let collectionId: Int64
    public let isSeason: Bool
    public let title: String
    public let cover: String
    public let total: Int
    public let description: String
    public let previewVideos: [VideoCardItem]

    public init(
        collectionId: Int64,
        isSeason: Bool,
        title: String,
        cover: String = "",
        total: Int = 0,
        description: String = "",
        previewVideos: [VideoCardItem] = []
    ) {
        self.collectionId = collectionId
        self.isSeason = isSeason
        self.title = title
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.total = total
        self.description = description
        self.previewVideos = previewVideos
    }
}
