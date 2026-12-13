import Foundation

public struct ArticleCardItem: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64 { cvId }

    public let cvId: Int64
    public let title: String
    public let summary: String
    public let authorName: String
    public let authorMid: Int64
    public let authorFace: String
    public let cover: String
    public let viewCount: Int64
    public let likeCount: Int64
    public let replyCount: Int64
    public let publishTime: Int64

    public init(
        cvId: Int64,
        title: String,
        summary: String = "",
        authorName: String = "",
        authorMid: Int64 = 0,
        authorFace: String = "",
        cover: String = "",
        viewCount: Int64 = 0,
        likeCount: Int64 = 0,
        replyCount: Int64 = 0,
        publishTime: Int64 = 0
    ) {
        self.cvId = cvId
        self.title = title
        self.summary = summary
        self.authorName = authorName
        self.authorMid = authorMid
        self.authorFace = BiliURLNormalizer.normalizeImageURL(authorFace)
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.viewCount = viewCount
        self.likeCount = likeCount
        self.replyCount = replyCount
        self.publishTime = publishTime
    }
}

public struct ArticleDetail: Sendable, Equatable {
    public let cvId: Int64
    public let title: String
    public let authorName: String
    public let authorMid: Int64
    public let authorFace: String
    public let bannerURL: String
    public let paragraphs: [String]
    public let imageURLs: [String]
    public let viewCount: Int64
    public let likeCount: Int64
    public let replyCount: Int64
    public let coinCount: Int64
    public let favoriteCount: Int64

    public init(
        cvId: Int64,
        title: String,
        authorName: String = "",
        authorMid: Int64 = 0,
        authorFace: String = "",
        bannerURL: String = "",
        paragraphs: [String] = [],
        imageURLs: [String] = [],
        viewCount: Int64 = 0,
        likeCount: Int64 = 0,
        replyCount: Int64 = 0,
        coinCount: Int64 = 0,
        favoriteCount: Int64 = 0
    ) {
        self.cvId = cvId
        self.title = title
        self.authorName = authorName
        self.authorMid = authorMid
        self.authorFace = BiliURLNormalizer.normalizeImageURL(authorFace)
        self.bannerURL = BiliURLNormalizer.normalizeImageURL(bannerURL)
        self.paragraphs = paragraphs
        self.imageURLs = imageURLs.map(BiliURLNormalizer.normalizeImageURL)
        self.viewCount = viewCount
        self.likeCount = likeCount
        self.replyCount = replyCount
        self.coinCount = coinCount
        self.favoriteCount = favoriteCount
    }
}

public struct SearchArticlePage: Sendable, Equatable {
    public let page: Int
    public let pageSize: Int
    public let numResults: Int
    public let numPages: Int
    public let items: [ArticleCardItem]

    public init(
        page: Int,
        pageSize: Int,
        numResults: Int,
        numPages: Int,
        items: [ArticleCardItem]
    ) {
        self.page = page
        self.pageSize = pageSize
        self.numResults = numResults
        self.numPages = numPages
        self.items = items
    }
}
