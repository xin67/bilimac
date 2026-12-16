import Foundation

public struct ArticleCardItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String {
        if !opusId.isEmpty {
            return "opus_\(opusId)"
        }
        return "cv\(cvId)"
    }

    public let cvId: Int64
    public let opusId: String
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
    public let pubTimeText: String
    public let commentId: Int64
    public let commentType: Int

    public init(
        cvId: Int64,
        opusId: String = "",
        title: String,
        summary: String = "",
        authorName: String = "",
        authorMid: Int64 = 0,
        authorFace: String = "",
        cover: String = "",
        viewCount: Int64 = 0,
        likeCount: Int64 = 0,
        replyCount: Int64 = 0,
        publishTime: Int64 = 0,
        pubTimeText: String = "",
        commentId: Int64 = 0,
        commentType: Int = 12
    ) {
        self.cvId = cvId
        self.opusId = opusId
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
        self.pubTimeText = pubTimeText
        self.commentId = commentId > 0 ? commentId : cvId
        self.commentType = commentType > 0 ? commentType : 12
    }
}

public struct OpusTextNode: Sendable, Equatable, Hashable, Identifiable {
    public let id: Int
    public let text: String
    public let isBold: Bool
    public let isItalic: Bool
    public let isStrikethrough: Bool
    public let fontSize: Double
    public let colorHex: String?
    public let jumpURL: String?
    public let richType: String?
    public let rid: String?
    public let emoteURL: String?
    public let emoteSize: Int
    public let latex: String?

    public init(
        id: Int = 0,
        text: String,
        isBold: Bool = false,
        isItalic: Bool = false,
        isStrikethrough: Bool = false,
        fontSize: Double = 16,
        colorHex: String? = nil,
        jumpURL: String? = nil,
        richType: String? = nil,
        rid: String? = nil,
        emoteURL: String? = nil,
        emoteSize: Int = 1,
        latex: String? = nil
    ) {
        self.id = id
        self.text = text
        self.isBold = isBold
        self.isItalic = isItalic
        self.isStrikethrough = isStrikethrough
        self.fontSize = fontSize
        self.colorHex = colorHex
        self.jumpURL = jumpURL
        self.richType = richType
        self.rid = rid
        self.emoteURL = emoteURL.map(BiliURLNormalizer.normalizeImageURL)
        self.emoteSize = max(1, emoteSize)
        self.latex = latex
    }
}

public struct OpusPicItem: Sendable, Equatable, Hashable, Identifiable {
    public var id: String { url }
    public let url: String
    public let width: Double?
    public let height: Double?
    public let liveURL: String?

    public var aspectRatio: Double? {
        guard let w = width, let h = height, w > 0, h > 0 else { return nil }
        return w / h
    }

    public init(url: String, width: Double? = nil, height: Double? = nil, liveURL: String? = nil) {
        self.url = BiliURLNormalizer.normalizeImageURL(url)
        self.width = width
        self.height = height
        self.liveURL = liveURL.map(BiliURLNormalizer.normalizeImageURL)
    }
}

public struct OpusLinkCard: Sendable, Equatable, Hashable {
    public let cardType: String
    public let title: String
    public let subtitle: String
    public let cover: String
    public let jumpURL: String
    public let bvid: String
    public let opusId: String
    public let badge: String

    public init(
        cardType: String,
        title: String,
        subtitle: String = "",
        cover: String = "",
        jumpURL: String = "",
        bvid: String = "",
        opusId: String = "",
        badge: String = ""
    ) {
        self.cardType = cardType
        self.title = title
        self.subtitle = subtitle
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.jumpURL = jumpURL
        self.bvid = bvid
        self.opusId = opusId
        self.badge = badge
    }
}

public struct OpusCollectionInfo: Sendable, Equatable, Hashable {
    public let id: Int64
    public let name: String
    public let title: String
    public let countText: String

    public init(id: Int64, name: String, title: String, countText: String = "") {
        self.id = id
        self.name = name
        self.title = title
        self.countText = countText
    }
}

public enum OpusContentBlock: Sendable, Equatable, Hashable {
    case heading(nodes: [OpusTextNode], align: Int)
    case paragraph(nodes: [OpusTextNode], align: Int)
    case blockquote(nodes: [OpusTextNode])
    case images(pics: [OpusPicItem])
    case divider(imageURL: String?)
    case list(ordered: Bool, items: [[OpusTextNode]])
    case code(content: String, language: String)
    case linkCard(OpusLinkCard)
}

public struct ArticleDetail: Sendable, Equatable {
    public let cvId: Int64
    public let opusId: String
    public let title: String
    public let authorName: String
    public let authorMid: Int64
    public let authorFace: String
    public let pubTimeText: String
    public let bannerURL: String
    public let topPics: [OpusPicItem]
    public let blocks: [OpusContentBlock]
    public let paragraphs: [String]
    public let imageURLs: [String]
    public let tags: [String]
    public let collection: OpusCollectionInfo?
    public let commentOid: Int64
    public let commentType: Int
    public let viewCount: Int64
    public let likeCount: Int64
    public let replyCount: Int64
    public let coinCount: Int64
    public let favoriteCount: Int64
    public let forwardCount: Int64
    public let isLiked: Bool
    public let isFavorited: Bool

    public init(
        cvId: Int64,
        opusId: String = "",
        title: String,
        authorName: String = "",
        authorMid: Int64 = 0,
        authorFace: String = "",
        pubTimeText: String = "",
        bannerURL: String = "",
        topPics: [OpusPicItem] = [],
        blocks: [OpusContentBlock] = [],
        paragraphs: [String] = [],
        imageURLs: [String] = [],
        tags: [String] = [],
        collection: OpusCollectionInfo? = nil,
        commentOid: Int64 = 0,
        commentType: Int = 12,
        viewCount: Int64 = 0,
        likeCount: Int64 = 0,
        replyCount: Int64 = 0,
        coinCount: Int64 = 0,
        favoriteCount: Int64 = 0,
        forwardCount: Int64 = 0,
        isLiked: Bool = false,
        isFavorited: Bool = false
    ) {
        self.cvId = cvId
        self.opusId = opusId
        self.title = title
        self.authorName = authorName
        self.authorMid = authorMid
        self.authorFace = BiliURLNormalizer.normalizeImageURL(authorFace)
        self.pubTimeText = pubTimeText
        self.bannerURL = BiliURLNormalizer.normalizeImageURL(bannerURL)
        self.topPics = topPics
        self.blocks = blocks
        self.paragraphs = paragraphs
        self.imageURLs = imageURLs.map(BiliURLNormalizer.normalizeImageURL)
        self.tags = tags
        self.collection = collection
        self.commentOid = commentOid > 0 ? commentOid : cvId
        self.commentType = commentType > 0 ? commentType : 12
        self.viewCount = viewCount
        self.likeCount = likeCount
        self.replyCount = replyCount
        self.coinCount = coinCount
        self.favoriteCount = favoriteCount
        self.forwardCount = forwardCount
        self.isLiked = isLiked
        self.isFavorited = isFavorited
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
