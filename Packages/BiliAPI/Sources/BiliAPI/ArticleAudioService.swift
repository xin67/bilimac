import Foundation

public struct ArticleService: Sendable {
    public static let opusDetailFeatures = "onlyfansVote,onlyfansAssetsV2,onlyfansOpusCard,decorationCard,htmlNewStyle,ugcDelete,editable,opusPrivateVisible,opusTribeeApprovedThread,opusTribeeRejectThread,opusTribeeFeatured,opusTribeeModifyCategory,opusTribeeRemoveThread,opusTribeeCoin,tribeeEdit,avatarAutoTheme,avatarTypeOpus,sunflowerStyle,articleEnhance,cardsEnhance,eva3CardOpus,eva3CardVideo,eva3CardComment,eva3CardVote,eva3CardUser"

    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    /// Unified loader supporting both modern Opus articles (`opusId`) and legacy `cvId` articles.
    public func fetchDetail(for card: ArticleCardItem) async throws -> ArticleDetail {
        if !card.opusId.isEmpty {
            do {
                let detail = try await fetchOpusDetail(opusId: card.opusId)
                if !detail.blocks.isEmpty || !detail.paragraphs.isEmpty {
                    return detail
                }
            } catch {
                if card.cvId <= 0 {
                    throw error
                }
            }
        }
        if card.cvId > 0 {
            return try await fetchArticleDetail(cvId: card.cvId)
        }
        throw BiliAPIError.apiError(code: -400, message: "无效的专栏 ID")
    }

    /// Mirrors PiliPlus `DynamicsHttp.opusDetail` (`/x/polymer/web-dynamic/v1/opus/detail`).
    public func fetchOpusDetail(opusId: String) async throws -> ArticleDetail {
        let trimmedId = opusId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的图文 Opus ID")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/opus/detail") else {
            throw BiliAPIError.invalidURL
        }

        let (rawData, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "timezone_offset", value: "-480"),
                SignedQueryItem(name: "features", value: Self.opusDetailFeatures),
                SignedQueryItem(name: "id", value: trimmedId),
            ],
            headers: ["Referer": "\(BiliHost.web)/opus/\(trimmedId)"],
            role: .main,
            signing: .wbi
        )

        guard let root = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            throw BiliAPIError.apiError(code: -1, message: "无法解析图文详情响应")
        }
        let code = Self.intVal(root["code"]) ?? -1
        if code != 0 {
            let msg = (root["message"] as? String) ?? "加载图文详情失败 (\(code))"
            throw BiliAPIError.apiError(code: code, message: msg)
        }
        guard let data = root["data"] as? [String: Any] else {
            throw BiliAPIError.apiError(code: -1, message: "图文详情数据为空")
        }

        // PiliPlus fallback handling: if server asks to fallback to legacy cv article
        if let fallback = data["fallback"] as? [String: Any],
           let fallbackIdStr = Self.strVal(fallback["id"]),
           let fallbackCvId = Int64(fallbackIdStr),
           fallbackCvId > 0 {
            return try await fetchArticleDetail(cvId: fallbackCvId)
        }

        let item = data["item"] as? [String: Any] ?? [:]
        let resolvedOpusId = Self.strVal(item["id_str"]) ?? trimmedId
        let basic = item["basic"] as? [String: Any] ?? [:]
        let commentType = Self.intVal(basic["comment_type"]) ?? 11
        let commentIdStr = Self.strVal(basic["comment_id_str"]) ?? ""
        let commentOid = Int64(commentIdStr) ?? Int64(resolvedOpusId) ?? 0
        let cvId: Int64 = (commentType == 12 && commentOid > 0) ? commentOid : 0

        var title = ""
        var authorName = ""
        var authorMid: Int64 = 0
        var authorFace = ""
        var pubTimeText = ""
        var topPics: [OpusPicItem] = []
        var blocks: [OpusContentBlock] = []
        var tags: [String] = []
        var collection: OpusCollectionInfo? = nil
        var likeCount: Int64 = 0
        var replyCount: Int64 = 0
        var forwardCount: Int64 = 0
        var favoriteCount: Int64 = 0
        var isLiked = false
        var isFavorited = false
        var hasStatModule = false

        if let modules = item["modules"] as? [[String: Any]] {
            for mod in modules {
                guard let modType = mod["module_type"] as? String else { continue }
                switch modType {
                case "MODULE_TYPE_TOP":
                    if let top = mod["module_top"] as? [String: Any],
                       let display = top["display"] as? [String: Any],
                       let album = display["album"] as? [String: Any],
                       let rawPics = album["pics"] as? [[String: Any]] {
                        topPics = rawPics.compactMap(Self.parsePicItem)
                    }
                case "MODULE_TYPE_TITLE":
                    if let titleMod = mod["module_title"] as? [String: Any],
                       let text = Self.strVal(titleMod["text"]) {
                        title = text
                    }
                case "MODULE_TYPE_AUTHOR":
                    if let author = mod["module_author"] as? [String: Any] {
                        authorMid = Self.int64Val(author["mid"]) ?? 0
                        authorName = Self.strVal(author["name"]) ?? ""
                        authorFace = Self.strVal(author["face"]) ?? ""
                        pubTimeText = Self.strVal(author["pub_time"]) ?? ""
                    }
                case "MODULE_TYPE_COLLECTION":
                    if let col = mod["module_collection"] as? [String: Any],
                       let colId = Self.int64Val(col["id"]), colId > 0 {
                        collection = OpusCollectionInfo(
                            id: colId,
                            name: Self.strVal(col["name"]) ?? "文集",
                            title: Self.strVal(col["title"]) ?? "",
                            countText: Self.strVal(col["count"]) ?? ""
                        )
                    }
                case "MODULE_TYPE_CONTENT":
                    if let content = mod["module_content"] as? [String: Any],
                       let rawParas = content["paragraphs"] as? [[String: Any]] {
                        blocks = rawParas.compactMap(Self.parseParagraphBlock)
                    }
                case "MODULE_TYPE_EXTEND":
                    if let extend = mod["module_extend"] as? [String: Any],
                       let items = extend["items"] as? [[String: Any]] {
                        tags = items.compactMap { Self.strVal($0["text"]) }
                    }
                case "MODULE_TYPE_STAT":
                    if let stat = mod["module_stat"] as? [String: Any] {
                        hasStatModule = true
                        if let like = stat["like"] as? [String: Any] {
                            likeCount = Self.int64Val(like["count"]) ?? 0
                            isLiked = Self.boolVal(like["status"])
                        }
                        if let comment = stat["comment"] as? [String: Any] {
                            replyCount = Self.int64Val(comment["count"]) ?? 0
                        }
                        if let forward = stat["forward"] as? [String: Any] {
                            forwardCount = Self.int64Val(forward["count"]) ?? 0
                        }
                        if let fav = stat["favorite"] as? [String: Any] {
                            favoriteCount = Self.int64Val(fav["count"]) ?? 0
                            isFavorited = Self.boolVal(fav["status"])
                        }
                    }
                default:
                    break
                }
            }
        }

        var viewCount: Int64 = 0
        var coinCount: Int64 = 0
        var bannerURL = topPics.first?.url ?? ""

        // If this opus backs a cv article (commentType == 12), enrich with viewinfo stats & banner
        if cvId > 0, let viewInfo = try? await fetchViewInfo(cvId: cvId) {
            if title.isEmpty, let t = viewInfo.title, !t.isEmpty { title = t }
            if bannerURL.isEmpty, let b = viewInfo.bannerURL, !b.isEmpty { bannerURL = b }
            viewCount = viewInfo.view
            coinCount = viewInfo.coin
            if !hasStatModule {
                likeCount = viewInfo.like
                replyCount = viewInfo.reply
                favoriteCount = viewInfo.favorite
                isFavorited = viewInfo.isFavorited
            }
        }

        let plainParagraphs = Self.extractPlainParagraphs(from: blocks)
        let allImages = Self.extractAllImages(topPics: topPics, blocks: blocks)

        return ArticleDetail(
            cvId: cvId,
            opusId: resolvedOpusId,
            title: title,
            authorName: authorName,
            authorMid: authorMid,
            authorFace: authorFace,
            pubTimeText: pubTimeText,
            bannerURL: bannerURL,
            topPics: topPics,
            blocks: blocks,
            paragraphs: plainParagraphs,
            imageURLs: allImages,
            tags: tags,
            collection: collection,
            commentOid: commentOid,
            commentType: commentType,
            viewCount: viewCount,
            likeCount: likeCount,
            replyCount: replyCount,
            coinCount: coinCount,
            favoriteCount: favoriteCount,
            forwardCount: forwardCount,
            isLiked: isLiked,
            isFavorited: isFavorited
        )
    }

    /// Mirrors PiliPlus `DynamicsHttp.articleView` (`/x/article/view`) + `/x/article/viewinfo`.
    public func fetchArticleDetail(cvId: Int64) async throws -> ArticleDetail {
        guard cvId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的专栏 cv 号")
        }

        async let viewInfoTask: ViewInfoResult? = try? fetchViewInfo(cvId: cvId)
        async let articleViewTask: [String: Any]? = try? fetchArticleViewJSON(cvId: cvId)
        let (viewInfo, viewJSON) = await (viewInfoTask, articleViewTask)

        var title = Self.strVal(viewJSON?["title"]) ?? viewInfo?.title ?? "专栏 cv\(cvId)"
        var authorName = viewInfo?.authorName ?? ""
        var authorMid = viewInfo?.authorMid ?? 0
        var authorFace = ""
        if let author = viewJSON?["author"] as? [String: Any] {
            authorName = Self.strVal(author["name"]) ?? authorName
            authorMid = Self.int64Val(author["mid"]) ?? authorMid
            authorFace = Self.strVal(author["face"]) ?? ""
        }
        let dynIdStr = Self.strVal(viewJSON?["dyn_id_str"]) ?? ""
        var bannerURL = viewInfo?.bannerURL ?? ""
        if bannerURL.isEmpty, let originUrls = viewJSON?["origin_image_urls"] as? [String], let first = originUrls.first {
            bannerURL = first
        }

        var blocks: [OpusContentBlock] = []
        // 1. Prefer structured `opus.content.paragraphs` from `/x/article/view`
        if let opus = viewJSON?["opus"] as? [String: Any],
           let content = opus["content"] as? [String: Any],
           let rawParas = content["paragraphs"] as? [[String: Any]] {
            blocks = rawParas.compactMap(Self.parseParagraphBlock)
        }

        // 2. If empty and dyn_id_str exists, fetch full opus/detail
        if blocks.isEmpty && !dynIdStr.isEmpty,
           let opusDetail = try? await fetchOpusDetail(opusId: dynIdStr),
           !opusDetail.blocks.isEmpty {
            return opusDetail
        }

        // 3. Legacy Quill `ops` delta format
        if blocks.isEmpty, let rawOps = viewJSON?["ops"] as? [[String: Any]] {
            blocks = Self.parseQuillOps(rawOps)
        }

        // 4. HTML content fallback (from `/x/article/view` `content` field or web page)
        var paragraphs: [String] = []
        var extractedImages: [String] = viewInfo?.originImageURLs ?? []
        if blocks.isEmpty {
            if let htmlContent = viewJSON?["content"] as? String, !htmlContent.isEmpty {
                blocks = Self.parseHTMLToBlocks(htmlContent)
                paragraphs = Self.extractParagraphs(from: htmlContent)
                if extractedImages.isEmpty {
                    extractedImages = Self.extractImageURLs(from: htmlContent)
                }
            }
        }
        if blocks.isEmpty && paragraphs.isEmpty,
           let htmlURL = URL(string: "\(BiliHost.web)/read/cv\(cvId)"),
           let (htmlData, _) = try? await client.sendRaw(
                url: htmlURL,
                method: .get,
                headers: ["Referer": BiliHost.web],
                role: .recommend,
                signing: .none
           ),
           let html = String(data: htmlData, encoding: .utf8) {
            paragraphs = Self.extractParagraphs(from: html)
            if extractedImages.isEmpty {
                extractedImages = Self.extractImageURLs(from: html)
            }
        }

        if !blocks.isEmpty {
            paragraphs = Self.extractPlainParagraphs(from: blocks)
            let blockImages = Self.extractAllImages(topPics: [], blocks: blocks)
            if !blockImages.isEmpty {
                extractedImages = blockImages
            }
        } else if paragraphs.isEmpty {
            paragraphs = ["正文内容暂不可解析，可点击右上角在浏览器中打开原文。"]
        }

        if title.isEmpty {
            title = "专栏 cv\(cvId)"
        }

        return ArticleDetail(
            cvId: cvId,
            opusId: dynIdStr,
            title: title,
            authorName: authorName,
            authorMid: authorMid,
            authorFace: authorFace,
            bannerURL: bannerURL,
            blocks: blocks,
            paragraphs: paragraphs,
            imageURLs: extractedImages,
            commentOid: cvId,
            commentType: 12,
            viewCount: viewInfo?.view ?? 0,
            likeCount: viewInfo?.like ?? 0,
            replyCount: viewInfo?.reply ?? 0,
            coinCount: viewInfo?.coin ?? 0,
            favoriteCount: viewInfo?.favorite ?? 0,
            forwardCount: viewInfo?.share ?? 0,
            isFavorited: viewInfo?.isFavorited ?? false
        )
    }

    public func setOpusLike(dynamicId: String, liked: Bool) async throws {
        guard !dynamicId.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的图文 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/operate/thumb") else {
            throw BiliAPIError.invalidURL
        }
        let bodyObj: [String: Any] = [
            "dyn_id_str": dynamicId,
            "up": liked ? 1 : 2,
            "spmid": "333.1365.0.0",
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)
        let _: EmptyPayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: [
                "Content-Type": "application/json",
                "Referer": "https://t.bilibili.com/",
            ],
            body: bodyData,
            role: .main,
            signing: .none
        )
    }

    public func setArticleFavorite(opusId: String, cvId: Int64, favorited: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        if cvId > 0 {
            let path = favorited ? "/x/article/favorites/add" : "/x/article/favorites/del"
            guard let url = URL(string: "\(BiliHost.api)\(path)") else {
                throw BiliAPIError.invalidURL
            }
            let form = "id=\(cvId)&csrf=\(creds.csrf)"
            let _: EmptyPayload = try await client.request(
                url: url,
                method: .post,
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: Data(form.utf8),
                role: .main,
                signing: .none
            )
            return
        }
        guard !opusId.isEmpty,
              let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/opus/community/action") else {
            throw BiliAPIError.invalidURL
        }
        let bodyObj: [String: Any] = [
            "entity": [
                "object_id_str": opusId,
                "type": ["biz": 2],
            ],
            "action": favorited ? 3 : 4,
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)
        let _: EmptyPayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: [
                "Content-Type": "application/json",
                "Referer": "\(BiliHost.web)/opus/\(opusId)",
            ],
            body: bodyData,
            role: .main,
            signing: .none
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

    // MARK: - Internal API helpers

    private struct EmptyPayload: Decodable, Sendable {}

    private struct ViewInfoResult: Sendable {
        let title: String?
        let bannerURL: String?
        let authorMid: Int64
        let authorName: String
        let originImageURLs: [String]
        let view: Int64
        let like: Int64
        let reply: Int64
        let coin: Int64
        let favorite: Int64
        let share: Int64
        let isFavorited: Bool
    }

    private func fetchViewInfo(cvId: Int64) async throws -> ViewInfoResult {
        guard let url = URL(string: "\(BiliHost.api)/x/article/viewinfo") else {
            throw BiliAPIError.invalidURL
        }
        let (data, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "id", value: String(cvId)),
                SignedQueryItem(name: "mobi_app", value: "pc"),
                SignedQueryItem(name: "from", value: "web"),
                SignedQueryItem(name: "gaia_source", value: "main_web"),
            ],
            role: .main,
            signing: .wbi
        )
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Self.intVal(root["code"]) == 0,
              let payload = root["data"] as? [String: Any] else {
            throw BiliAPIError.apiError(code: -1, message: "无法获取专栏信息")
        }
        let stats = payload["stats"] as? [String: Any] ?? [:]
        return ViewInfoResult(
            title: Self.strVal(payload["title"]),
            bannerURL: Self.strVal(payload["banner_url"]),
            authorMid: Self.int64Val(payload["mid"]) ?? 0,
            authorName: Self.strVal(payload["author_name"]) ?? "",
            originImageURLs: (payload["origin_image_urls"] as? [String]) ?? [],
            view: Self.int64Val(stats["view"]) ?? 0,
            like: Self.int64Val(stats["like"]) ?? 0,
            reply: Self.int64Val(stats["reply"]) ?? 0,
            coin: Self.int64Val(stats["coin"]) ?? 0,
            favorite: Self.int64Val(stats["favorite"]) ?? 0,
            share: Self.int64Val(stats["share"]) ?? 0,
            isFavorited: Self.boolVal(payload["favorite"])
        )
    }

    private func fetchArticleViewJSON(cvId: Int64) async throws -> [String: Any] {
        guard let url = URL(string: "\(BiliHost.api)/x/article/view") else {
            throw BiliAPIError.invalidURL
        }
        let (data, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "id", value: String(cvId)),
                SignedQueryItem(name: "gaia_source", value: "main_web"),
                SignedQueryItem(name: "web_location", value: "333.976"),
            ],
            role: .main,
            signing: .wbi
        )
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Self.intVal(root["code"]) == 0,
              let payload = root["data"] as? [String: Any] else {
            throw BiliAPIError.apiError(code: -1, message: "无法获取专栏正文")
        }
        return payload
    }

    // MARK: - Opus Paragraph & Node Parsers (mirroring PiliPlus ArticleContentModel)

    private static func parseParagraphBlock(_ json: [String: Any]) -> OpusContentBlock? {
        let paraType = intVal(json["para_type"]) ?? 1
        let align = intVal(json["align"]) ?? intVal((json["format"] as? [String: Any])?["align"]) ?? 0

        switch paraType {
        case 1:
            let nodes = parseTextNodes((json["text"] as? [String: Any])?["nodes"] as? [[String: Any]])
            guard !nodes.isEmpty else { return nil }
            return .paragraph(nodes: nodes, align: align)

        case 2:
            if let picDict = json["pic"] as? [String: Any],
               let rawPics = picDict["pics"] as? [[String: Any]] {
                let pics = rawPics.compactMap(parsePicItem)
                guard !pics.isEmpty else { return nil }
                return .images(pics: pics)
            }
            return nil

        case 3:
            let linePic = ((json["line"] as? [String: Any])?["pic"] as? [String: Any]).flatMap { strVal($0["url"]) }
            return .divider(imageURL: linePic.map(BiliURLNormalizer.normalizeImageURL))

        case 4:
            var nodes = parseTextNodes((json["text"] as? [String: Any])?["nodes"] as? [[String: Any]])
            if nodes.isEmpty,
               let bq = json["blockquote"] as? [String: Any],
               let children = bq["children"] as? [[String: Any]] {
                for child in children {
                    let childNodes = parseTextNodes((child["text"] as? [String: Any])?["nodes"] as? [[String: Any]])
                    if !nodes.isEmpty && !childNodes.isEmpty {
                        nodes.append(OpusTextNode(id: nodes.count, text: "\n"))
                    }
                    nodes.append(contentsOf: childNodes)
                }
            }
            guard !nodes.isEmpty else { return nil }
            return .blockquote(nodes: nodes)

        case 5:
            if let listDict = json["list"] as? [String: Any] {
                let ordered = (intVal(listDict["style"]) ?? 2) == 1
                var listItems: [[OpusTextNode]] = []
                if let items = listDict["items"] as? [[String: Any]] {
                    for entry in items {
                        let nodes = parseTextNodes(entry["nodes"] as? [[String: Any]])
                        if !nodes.isEmpty { listItems.append(nodes) }
                    }
                } else if let children = listDict["children"] as? [[String: Any]] {
                    for child in children {
                        if let subChildren = child["children"] as? [[String: Any]] {
                            var merged: [OpusTextNode] = []
                            for sc in subChildren {
                                merged.append(contentsOf: parseTextNodes((sc["text"] as? [String: Any])?["nodes"] as? [[String: Any]]))
                            }
                            if !merged.isEmpty { listItems.append(merged) }
                        }
                    }
                }
                guard !listItems.isEmpty else { return nil }
                return .list(ordered: ordered, items: listItems)
            }
            return nil

        case 6:
            if let linkCard = json["link_card"] as? [String: Any],
               let card = linkCard["card"] as? [String: Any],
               let parsed = parseLinkCard(card) {
                return .linkCard(parsed)
            }
            return nil

        case 7:
            if let code = json["code"] as? [String: Any],
               let content = code["content"] as? String, !content.isEmpty {
                let lang = (strVal(code["lang"]) ?? "").replacingOccurrences(of: "language-", with: "")
                return .code(content: content, language: lang)
            }
            return nil

        case 8:
            let nodes = parseTextNodes((json["heading"] as? [String: Any])?["nodes"] as? [[String: Any]])
            guard !nodes.isEmpty else { return nil }
            return .heading(nodes: nodes, align: align)

        default:
            let nodes = parseTextNodes((json["text"] as? [String: Any])?["nodes"] as? [[String: Any]])
            guard !nodes.isEmpty else { return nil }
            return .paragraph(nodes: nodes, align: align)
        }
    }

    private static func parseTextNodes(_ rawNodes: [[String: Any]]?) -> [OpusTextNode] {
        guard let rawNodes else { return [] }
        var result: [OpusTextNode] = []
        for (idx, node) in rawNodes.enumerated() {
            let nodeType = strVal(node["type"]) ?? ""
            if nodeType == "TEXT_NODE_TYPE_RICH", let rich = node["rich"] as? [String: Any] {
                let style = rich["style"] as? [String: Any]
                let richType = strVal(rich["type"]) ?? ""
                if richType == "RICH_TEXT_NODE_TYPE_EMOJI", let emoji = rich["emoji"] as? [String: Any] {
                    let emojiURL = strVal(emoji["webp_url"]) ?? strVal(emoji["gif_url"]) ?? strVal(emoji["icon_url"])
                    let origText = strVal(rich["orig_text"]) ?? strVal(rich["text"]) ?? ""
                    let size = intVal(emoji["size"]) ?? 1
                    result.append(OpusTextNode(
                        id: idx,
                        text: origText,
                        richType: richType,
                        emoteURL: emojiURL,
                        emoteSize: size
                    ))
                } else {
                    let text = strVal(rich["text"]) ?? strVal(rich["orig_text"]) ?? ""
                    guard !text.isEmpty else { continue }
                    result.append(OpusTextNode(
                        id: idx,
                        text: text,
                        isBold: boolVal(style?["bold"]),
                        isItalic: boolVal(style?["italic"]),
                        isStrikethrough: boolVal(style?["strikethrough"]),
                        fontSize: fontSizeFromLevel(strVal(style?["font_level"])),
                        jumpURL: strVal(rich["jump_url"]),
                        richType: richType,
                        rid: strVal(rich["rid"])
                    ))
                }
            } else if nodeType == "TEXT_NODE_TYPE_FORMULA",
                      let formula = node["formula"] as? [String: Any],
                      let latex = strVal(formula["latex_content"]) {
                result.append(OpusTextNode(id: idx, text: latex, latex: latex))
            } else if let word = node["word"] as? [String: Any] {
                guard let words = word["words"] as? String, !words.isEmpty else { continue }
                let style = word["style"] as? [String: Any]
                let rawSize = doubleVal(word["font_size"])
                let effectiveSize: Double = (rawSize != nil && rawSize! > 0)
                    ? rawSize!
                    : fontSizeFromLevel(strVal(word["font_level"]) ?? strVal(style?["font_level"]))
                result.append(OpusTextNode(
                    id: idx,
                    text: words,
                    isBold: boolVal(style?["bold"]),
                    isItalic: boolVal(style?["italic"]),
                    isStrikethrough: boolVal(style?["strikethrough"]),
                    fontSize: effectiveSize,
                    colorHex: strVal(word["color"])
                ))
            }
        }
        return result
    }

    private static func parsePicItem(_ json: [String: Any]) -> OpusPicItem? {
        guard let url = strVal(json["url"]) ?? strVal(json["src"]), !url.isEmpty else { return nil }
        return OpusPicItem(
            url: url,
            width: doubleVal(json["width"]),
            height: doubleVal(json["height"]),
            liveURL: strVal(json["live_url"])
        )
    }

    private static func parseLinkCard(_ card: [String: Any]) -> OpusLinkCard? {
        guard let type = strVal(card["type"]) else { return nil }
        switch type {
        case "LINK_CARD_TYPE_UGC":
            guard let ugc = card["ugc"] as? [String: Any] else { return nil }
            let jump = strVal(ugc["jump_url"]) ?? ""
            return OpusLinkCard(
                cardType: type,
                title: strVal(ugc["title"]) ?? "关联视频",
                subtitle: strVal(ugc["desc_second"]) ?? "",
                cover: strVal(ugc["cover"]) ?? "",
                jumpURL: jump,
                bvid: extractBVID(from: jump) ?? "",
                badge: strVal(ugc["duration"]) ?? "视频"
            )
        case "LINK_CARD_TYPE_EVA3_VIDEO":
            guard let eva = card["eva3_video"] as? [String: Any],
                  let info = eva["info"] as? [String: Any] else { return nil }
            let jump = strVal(info["jump_url"]) ?? ""
            let stats = (info["stat_infos"] as? [[String: Any]])?.compactMap { strVal($0["text"]) }.joined(separator: " · ") ?? ""
            return OpusLinkCard(
                cardType: type,
                title: strVal(info["title"]) ?? "关联视频",
                subtitle: stats,
                cover: strVal(info["cover"]) ?? "",
                jumpURL: jump,
                bvid: extractBVID(from: jump) ?? "",
                badge: ((info["video_ts"] as? [String: Any]).flatMap { strVal($0["duration_text"]) }) ?? "视频"
            )
        case "LINK_CARD_TYPE_OPUS":
            guard let opus = card["opus"] as? [String: Any] else { return nil }
            let jump = strVal(opus["jump_url"]) ?? ""
            let author = (opus["author"] as? [String: Any]).flatMap { strVal($0["name"]) } ?? ""
            return OpusLinkCard(
                cardType: type,
                title: strVal(opus["title"]) ?? "关联专栏",
                subtitle: author,
                cover: strVal(opus["cover"]) ?? "",
                jumpURL: jump,
                opusId: extractOpusID(from: jump) ?? "",
                badge: "专栏"
            )
        case "LINK_CARD_TYPE_EVA3_OPUS":
            guard let eva = card["eva3_opus"] as? [String: Any],
                  let info = eva["info"] as? [String: Any] else { return nil }
            let jump = strVal(info["jump_url"]) ?? ""
            let cover = ((info["pics"] as? [[String: Any]])?.first).flatMap { strVal($0["src"]) ?? strVal($0["url"]) } ?? ""
            return OpusLinkCard(
                cardType: type,
                title: strVal(info["title"]) ?? "关联图文",
                subtitle: strVal(info["content"]) ?? strVal(info["author_name"]) ?? "",
                cover: cover,
                jumpURL: jump,
                opusId: extractOpusID(from: jump) ?? "",
                badge: strVal(info["badge"]) ?? "专栏"
            )
        case "LINK_CARD_TYPE_COMMON":
            guard let common = card["common"] as? [String: Any] else { return nil }
            return OpusLinkCard(
                cardType: type,
                title: strVal(common["title"]) ?? "链接卡片",
                subtitle: [strVal(common["desc1"]), strVal(common["desc2"])].compactMap { $0 }.joined(separator: " · "),
                cover: strVal(common["cover"]) ?? "",
                jumpURL: strVal(common["jump_url"]) ?? "",
                badge: strVal(common["head_text"]) ?? "链接"
            )
        case "LINK_CARD_TYPE_LIVE":
            guard let live = card["live"] as? [String: Any] else { return nil }
            return OpusLinkCard(
                cardType: type,
                title: strVal(live["title"]) ?? "直播间",
                subtitle: [strVal(live["desc_first"]), strVal(live["desc_second"])].compactMap { $0 }.joined(separator: " · "),
                cover: strVal(live["cover"]) ?? "",
                jumpURL: strVal(live["jump_url"]) ?? "",
                badge: (intVal(live["live_state"]) == 1) ? "直播中" : "直播"
            )
        case "LINK_CARD_TYPE_GOODS":
            guard let goods = card["goods"] as? [String: Any],
                  let first = (goods["items"] as? [[String: Any]])?.first else { return nil }
            return OpusLinkCard(
                cardType: type,
                title: strVal(first["name"]) ?? "商品",
                subtitle: [strVal(first["brief"]), strVal(first["price"])].compactMap { $0 }.joined(separator: " · "),
                cover: strVal(first["cover"]) ?? "",
                jumpURL: strVal(first["jump_url"]) ?? "",
                badge: "商品"
            )
        default:
            return nil
        }
    }

    private static func parseQuillOps(_ rawOps: [[String: Any]]) -> [OpusContentBlock] {
        var blocks: [OpusContentBlock] = []
        var textBuffer = ""

        func flushBuffer() {
            let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                for line in trimmed.components(separatedBy: "\n") {
                    let cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        blocks.append(.paragraph(nodes: [OpusTextNode(id: 0, text: cleaned)], align: 0))
                    }
                }
            }
            textBuffer = ""
        }

        for op in rawOps {
            if let str = op["insert"] as? String {
                textBuffer += str
            } else if let insertDict = op["insert"] as? [String: Any],
                      let card = insertDict["native-image"] as? [String: Any] ?? insertDict["card"] as? [String: Any],
                      let url = strVal(card["url"]), !url.isEmpty {
                flushBuffer()
                blocks.append(.images(pics: [
                    OpusPicItem(url: url, width: doubleVal(card["width"]), height: doubleVal(card["height"]))
                ]))
            }
        }
        flushBuffer()
        return blocks
    }

    private static func parseHTMLToBlocks(_ html: String) -> [OpusContentBlock] {
        // Interleave <p> text and <img data-src/src> in document order
        guard let regex = try? NSRegularExpression(
            pattern: #"<h[1-3][^>]*>(.*?)</h[1-3]>|<p[^>]*>(.*?)</p>|<img[^>]+(?:data-src|src)="([^"]+)"[^>]*>"#,
            options: [.dotMatchesLineSeparators, .caseInsensitive]
        ) else { return [] }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var blocks: [OpusContentBlock] = []
        for match in matches {
            if match.range(at: 1).location != NSNotFound {
                let text = cleanHTMLText(ns.substring(with: match.range(at: 1)))
                if !text.isEmpty {
                    blocks.append(.heading(nodes: [OpusTextNode(id: 0, text: text, isBold: true, fontSize: 20)], align: 0))
                }
            } else if match.range(at: 2).location != NSNotFound {
                let raw = ns.substring(with: match.range(at: 2))
                let text = cleanHTMLText(raw)
                if !text.isEmpty {
                    blocks.append(.paragraph(nodes: [OpusTextNode(id: 0, text: text)], align: 0))
                }
            } else if match.range(at: 3).location != NSNotFound {
                let rawURL = ns.substring(with: match.range(at: 3))
                let norm = BiliURLNormalizer.normalizeImageURL(rawURL)
                if !norm.isEmpty {
                    blocks.append(.images(pics: [OpusPicItem(url: norm)]))
                }
            }
        }
        return blocks
    }

    private static func extractPlainParagraphs(from blocks: [OpusContentBlock]) -> [String] {
        var result: [String] = []
        for block in blocks {
            switch block {
            case let .heading(nodes, _), let .paragraph(nodes, _), let .blockquote(nodes):
                let joined = nodes.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty { result.append(joined) }
            case let .list(_, items):
                for item in items {
                    let joined = item.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                    if !joined.isEmpty { result.append("• \(joined)") }
                }
            default:
                break
            }
        }
        return result
    }

    private static func extractAllImages(topPics: [OpusPicItem], blocks: [OpusContentBlock]) -> [String] {
        var urls: [String] = []
        var seen = Set<String>()
        for pic in topPics where seen.insert(pic.url).inserted {
            urls.append(pic.url)
        }
        for block in blocks {
            if case let .images(pics) = block {
                for pic in pics where seen.insert(pic.url).inserted {
                    urls.append(pic.url)
                }
            }
        }
        return urls
    }

    private static func fontSizeFromLevel(_ level: String?) -> Double {
        switch level {
        case "small": return 13
        case "xxLarge": return 22
        case "xLarge": return 20
        case "large": return 18
        default: return 16
        }
    }

    private static func extractBVID(from url: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"BV[0-9A-Za-z]{10}"#) else { return nil }
        let ns = url as NSString
        guard let match = regex.firstMatch(in: url, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range)
    }

    private static func extractOpusID(from url: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"/opus/(\d+)"#) else { return nil }
        let ns = url as NSString
        guard let match = regex.firstMatch(in: url, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func strVal(_ any: Any?) -> String? {
        if let s = any as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let n = any as? NSNumber {
            return n.stringValue
        }
        return nil
    }

    private static func intVal(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private static func int64Val(_ any: Any?) -> Int64? {
        if let i = any as? Int64 { return i }
        if let i = any as? Int { return Int64(i) }
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String { return Int64(s) }
        return nil
    }

    private static func doubleVal(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func boolVal(_ any: Any?) -> Bool {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.intValue != 0 }
        if let s = any as? String { return s == "true" || s == "1" || s == "STATE_LIKE" }
        return false
    }

    private static func cleanHTMLText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
            let cleaned = cleanHTMLText(ns.substring(with: match.range(at: 1)))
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
