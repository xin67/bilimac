import Foundation

public struct ArticleService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchArticleDetail(cvId: Int64) async throws -> ArticleDetail {
        guard cvId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的专栏 cv 号")
        }
        guard let infoURL = URL(string: "\(BiliHost.api)/x/article/viewinfo"),
              let htmlURL = URL(string: "\(BiliHost.web)/read/cv\(cvId)") else {
            throw BiliAPIError.invalidURL
        }

        struct ViewInfoPayload: Decodable, Sendable {
            struct Stats: Decodable, Sendable {
                let view: Int64?
                let favorite: Int64?
                let like: Int64?
                let reply: Int64?
                let coin: Int64?
            }

            let title: String?
            let bannerUrl: String?
            let mid: Int64?
            let authorName: String?
            let stats: Stats?
            let originImageUrls: [String]?

            private enum CodingKeys: String, CodingKey {
                case title
                case bannerUrl = "banner_url"
                case mid
                case authorName = "author_name"
                case stats
                case originImageUrls = "origin_image_urls"
            }
        }

        let info: ViewInfoPayload = try await client.request(
            url: infoURL,
            method: .get,
            queryItems: [SignedQueryItem(name: "id", value: String(cvId))],
            role: .recommend,
            signing: .none
        )

        var paragraphs: [String] = []
        var extractedImages: [String] = info.originImageUrls ?? []

        if let (htmlData, _) = try? await client.sendRaw(
            url: htmlURL,
            method: .get,
            headers: ["Referer": BiliHost.web],
            role: .recommend,
            signing: .none
        ), let html = String(data: htmlData, encoding: .utf8) {
            paragraphs = Self.extractParagraphs(from: html)
            if extractedImages.isEmpty {
                extractedImages = Self.extractImageURLs(from: html)
            }
        }

        if paragraphs.isEmpty {
            paragraphs = ["正文内容需在网页端渲染或暂不可解析，可点击右上角在浏览器中打开原文。"]
        }

        return ArticleDetail(
            cvId: cvId,
            title: info.title ?? "专栏 cv\(cvId)",
            authorName: info.authorName ?? "",
            authorMid: info.mid ?? 0,
            bannerURL: info.bannerUrl ?? "",
            paragraphs: paragraphs,
            imageURLs: extractedImages,
            viewCount: info.stats?.view ?? 0,
            likeCount: info.stats?.like ?? 0,
            replyCount: info.stats?.reply ?? 0,
            coinCount: info.stats?.coin ?? 0,
            favoriteCount: info.stats?.favorite ?? 0
        )
    }

    public func fetchSpaceArticles(mid: Int64, page: Int = 1, pageSize: Int = 20) async throws -> [ArticleCardItem] {
        guard mid > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/space/article") else {
            throw BiliAPIError.invalidURL
        }

        struct SpaceArticlePayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                struct Author: Decodable, Sendable {
                    let mid: Int64?
                    let name: String?
                    let face: String?
                }
                struct Stats: Decodable, Sendable {
                    let view: Int64?
                    let like: Int64?
                    let reply: Int64?
                }

                let id: Int64
                let title: String?
                let summary: String?
                let bannerUrl: String?
                let imageUrls: [String]?
                let publishTime: Int64?
                let author: Author?
                let stats: Stats?

                private enum CodingKeys: String, CodingKey {
                    case id
                    case title
                    case summary
                    case bannerUrl = "banner_url"
                    case imageUrls = "image_urls"
                    case publishTime = "publish_time"
                    case author
                    case stats
                }
            }

            let articles: [Entry]?
        }

        let payload: SpaceArticlePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "mid", value: String(mid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
                SignedQueryItem(name: "sort", value: "publish_time"),
            ],
            role: .main,
            signing: .none
        )

        return (payload.articles ?? []).map { entry in
            ArticleCardItem(
                cvId: entry.id,
                title: entry.title ?? "专栏 cv\(entry.id)",
                summary: entry.summary ?? "",
                authorName: entry.author?.name ?? "",
                authorMid: entry.author?.mid ?? mid,
                authorFace: entry.author?.face ?? "",
                cover: entry.bannerUrl ?? entry.imageUrls?.first ?? "",
                viewCount: entry.stats?.view ?? 0,
                likeCount: entry.stats?.like ?? 0,
                replyCount: entry.stats?.reply ?? 0,
                publishTime: entry.publishTime ?? 0
            )
        }
    }

    private static func extractParagraphs(from html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"<p[^>]*>(.*?)</p>"#, options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return []
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var result: [String] = []
        for match in matches {
            guard match.numberOfRanges > 1 else { continue }
            let raw = ns.substring(with: match.range(at: 1))
            let cleaned = raw
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                result.append(cleaned)
            }
            if result.count >= 80 { break }
        }
        return result
    }

    private static func extractImageURLs(from html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"data-src="([^"]+)""#, options: [.caseInsensitive]) else {
            return []
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var urls: [String] = []
        var seen = Set<String>()
        for match in matches {
            guard match.numberOfRanges > 1 else { continue }
            let raw = ns.substring(with: match.range(at: 1))
            let normalized = BiliURLNormalizer.normalizeImageURL(raw)
            if !normalized.isEmpty, seen.insert(normalized).inserted {
                urls.append(normalized)
            }
            if urls.count >= 16 { break }
        }
        return urls
    }
}
