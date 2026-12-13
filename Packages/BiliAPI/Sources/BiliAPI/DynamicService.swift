import Foundation

private struct FlexibleInt64: Decodable, Sendable {
    let value: Int64

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int64.self) {
            self.value = intVal
        } else if let strVal = try? container.decode(String.self) {
            self.value = FlexibleStatParser.parseInt64(from: strVal)
        } else {
            self.value = 0
        }
    }
}

private struct DynamicFeedResponsePayload: Decodable, Sendable {
    final class Item: Decodable, Sendable {
        struct Modules: Decodable, Sendable {
            struct AuthorModule: Decodable, Sendable {
                let mid: Int64?
                let name: String?
                let face: String?
                let pubAction: String?
                let pubTime: String?

                private enum CodingKeys: String, CodingKey {
                    case mid
                    case name
                    case face
                    case pubAction = "pub_action"
                    case pubTime = "pub_time"
                }
            }

            struct DynamicModule: Decodable, Sendable {
                struct RichTextNode: Decodable, Sendable {
                    struct EmojiInfo: Decodable, Sendable {
                        let text: String?
                        let iconURL: String?
                        let size: Int?

                        private enum CodingKeys: String, CodingKey {
                            case text
                            case iconURL = "icon_url"
                            case size
                        }
                    }

                    let type: String?
                    let text: String?
                    let emoji: EmojiInfo?
                }

                struct Desc: Decodable, Sendable {
                    let text: String?
                    let richTextNodes: [RichTextNode]?

                    private enum CodingKeys: String, CodingKey {
                        case text
                        case richTextNodes = "rich_text_nodes"
                    }
                }

                struct Major: Decodable, Sendable {
                    struct Archive: Decodable, Sendable {
                        struct Stat: Decodable, Sendable {
                            let play: FlexibleInt64?
                            let danmaku: FlexibleInt64?
                        }

                        let aid: FlexibleInt64?
                        let bvid: String?
                        let title: String?
                        let desc: String?
                        let cover: String?
                        let durationText: String?
                        let stat: Stat?

                        private enum CodingKeys: String, CodingKey {
                            case aid
                            case bvid
                            case title
                            case desc
                            case cover
                            case durationText = "duration_text"
                            case stat
                        }
                    }

                    struct Draw: Decodable, Sendable {
                        struct DrawItem: Decodable, Sendable {
                            let src: String?
                        }
                        let items: [DrawItem]?
                    }

                    struct Opus: Decodable, Sendable {
                        struct Summary: Decodable, Sendable {
                            let text: String?
                            let richTextNodes: [RichTextNode]?

                            private enum CodingKeys: String, CodingKey {
                                case text
                                case richTextNodes = "rich_text_nodes"
                            }
                        }
                        struct Pic: Decodable, Sendable {
                            let url: String?
                        }
                        let title: String?
                        let summary: Summary?
                        let pics: [Pic]?
                    }

                    let type: String?
                    let archive: Archive?
                    let draw: Draw?
                    let opus: Opus?
                }

                let desc: Desc?
                let major: Major?
            }

            let moduleAuthor: AuthorModule?
            let moduleDynamic: DynamicModule?

            private enum CodingKeys: String, CodingKey {
                case moduleAuthor = "module_author"
                case moduleDynamic = "module_dynamic"
            }
        }

        struct Basic: Decodable, Sendable {
            let commentIdStr: String?
            let commentType: Int?

            private enum CodingKeys: String, CodingKey {
                case commentIdStr = "comment_id_str"
                case commentType = "comment_type"
            }
        }

        let idStr: String?
        let type: String?
        let basic: Basic?
        let modules: Modules?
        let orig: Item?

        private enum CodingKeys: String, CodingKey {
            case idStr = "id_str"
            case type
            case basic
            case modules
            case orig
        }
    }

    let hasMore: Bool?
    let offset: String?
    let items: [Item]?

    private enum CodingKeys: String, CodingKey {
        case hasMore = "has_more"
        case offset
        case items
    }
}

public struct DynamicService: Sendable {
    public static let defaultFeatures = "itemOpusStyle,listOnlyfans,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion"

    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchFeed(
        type: DynamicFeedType = .video,
        offset: String? = nil,
        hostMid: Int64? = nil
    ) async throws -> DynamicFeedPage {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/feed/all") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "type", value: type.rawValue),
            SignedQueryItem(name: "features", value: Self.defaultFeatures),
        ]
        if let hostMid, hostMid > 0 {
            queryItems.append(SignedQueryItem(name: "host_mid", value: String(hostMid)))
        }
        if let offset, !offset.isEmpty {
            queryItems.append(SignedQueryItem(name: "offset", value: offset))
        }

        let payload: DynamicFeedResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        return Self.mapDynamicFeedPayload(payload)
    }

    public func fetchUpPortalList() async throws -> [DynamicUpItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/portal") else {
            throw BiliAPIError.invalidURL
        }

        struct PortalPayload: Decodable, Sendable {
            struct UpItem: Decodable, Sendable {
                let mid: FlexibleInt64?
                let uname: String?
                let face: String?
                let hasUpdate: Bool?

                private enum CodingKeys: String, CodingKey {
                    case mid
                    case uname
                    case face
                    case hasUpdate = "has_update"
                }
            }

            enum UpListContainer: Decodable, Sendable {
                case list([UpItem])
                case wrapped([UpItem])

                var items: [UpItem] {
                    switch self {
                    case let .list(arr), let .wrapped(arr):
                        return arr
                    }
                }

                private enum CodingKeys: String, CodingKey {
                    case items
                }

                init(from decoder: Decoder) throws {
                    if let container = try? decoder.container(keyedBy: CodingKeys.self),
                       let wrappedItems = try? container.decodeIfPresent([UpItem].self, forKey: .items) {
                        self = .wrapped(wrappedItems)
                        return
                    }
                    if let single = try? decoder.singleValueContainer(),
                       let array = try? single.decode([UpItem].self) {
                        self = .list(array)
                        return
                    }
                    self = .list([])
                }
            }

            struct LiveUsers: Decodable, Sendable {
                struct LiveItem: Decodable, Sendable {
                    let mid: FlexibleInt64?
                }
                let items: [LiveItem]?
            }

            let upList: UpListContainer?
            let liveUsers: LiveUsers?

            private enum CodingKeys: String, CodingKey {
                case upList = "up_list"
                case liveUsers = "live_users"
            }
        }

        let payload: PortalPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "up_list_more", value: "1"),
                SignedQueryItem(name: "web_location", value: "333.1365"),
            ],
            role: .main,
            signing: .none
        )

        let liveMids = Set((payload.liveUsers?.items ?? []).compactMap { $0.mid?.value })
        var seen = Set<Int64>()
        return (payload.upList?.items ?? []).compactMap { raw in
            guard let mid = raw.mid?.value, mid > 0, seen.insert(mid).inserted else { return nil }
            let uname = (raw.uname ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uname.isEmpty else { return nil }
            return DynamicUpItem(
                mid: mid,
                uname: uname,
                face: raw.face ?? "",
                hasUpdate: raw.hasUpdate ?? false,
                isLive: liveMids.contains(mid)
            )
        }
    }

    public func fetchSpaceFeed(
        mid: Int64,
        offset: String? = nil
    ) async throws -> DynamicFeedPage {
        guard mid > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的用户 UID")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/polymer/web-dynamic/v1/feed/space") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "host_mid", value: String(mid)),
            SignedQueryItem(name: "features", value: Self.defaultFeatures),
        ]
        if let offset, !offset.isEmpty {
            queryItems.append(SignedQueryItem(name: "offset", value: offset))
        }

        let payload: DynamicFeedResponsePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        return Self.mapDynamicFeedPayload(payload)
    }

    public func createTextDynamic(text: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "动态内容不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/create/dyn") else {
            throw BiliAPIError.invalidURL
        }

        let bodyObj: [String: Any] = [
            "dyn_req": [
                "content": [
                    "contents": [
                        [
                            "raw_text": trimmed,
                            "type": 1,
                            "biz_id": "",
                        ],
                    ],
                ],
                "scene": 1,
                "meta": [
                    "app_meta": [
                        "from": "create.dynamic.web",
                        "mobi_app": "web",
                    ],
                ],
            ],
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)

        struct CreateDynPayload: Decodable, Sendable {
            let dynIdStr: String?
            private enum CodingKeys: String, CodingKey {
                case dynIdStr = "dyn_id_str"
            }
        }

        let payload: CreateDynPayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: [
                "Content-Type": "application/json",
                "Referer": "\(BiliHost.web)/",
            ],
            body: bodyData,
            role: .main,
            signing: .none
        )
        return payload.dynIdStr ?? ""
    }

    public func repostDynamic(origDynIdStr: String, content: String = "转发动态") async throws -> String {
        guard !origDynIdStr.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "无效的原动态 ID")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/dynamic/feed/create/dyn") else {
            throw BiliAPIError.invalidURL
        }

        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalText = trimmed.isEmpty ? "转发动态" : trimmed
        let bodyObj: [String: Any] = [
            "dyn_req": [
                "content": [
                    "contents": [
                        [
                            "raw_text": finalText,
                            "type": 1,
                            "biz_id": "",
                        ],
                    ],
                ],
                "scene": 4,
                "meta": [
                    "app_meta": [
                        "from": "create.dynamic.web",
                        "mobi_app": "web",
                    ],
                ],
            ],
            "web_repost_src": [
                "dyn_id_str": origDynIdStr,
            ],
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)

        struct CreateDynPayload: Decodable, Sendable {
            let dynIdStr: String?
            private enum CodingKeys: String, CodingKey {
                case dynIdStr = "dyn_id_str"
            }
        }

        let payload: CreateDynPayload = try await client.request(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: [
                "Content-Type": "application/json",
                "Referer": "\(BiliHost.web)/",
            ],
            body: bodyData,
            role: .main,
            signing: .none
        )
        return payload.dynIdStr ?? ""
    }

    public func fetchUnreadCount() async throws -> Int {
        guard (try? await client.router.hasLoggedInCredentials(for: .main)) == true else {
            return 0
        }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/dynamic/entrance") else {
            throw BiliAPIError.invalidURL
        }

        struct EntrancePayload: Decodable, Sendable {
            struct UpdateInfo: Decodable, Sendable {
                struct Item: Decodable, Sendable {
                    let count: Int?
                }
                let item: Item?
            }
            let updateInfo: UpdateInfo?
            let updateNum: Int?

            private enum CodingKeys: String, CodingKey {
                case updateInfo = "update_info"
                case updateNum = "update_num"
            }
        }

        let payload: EntrancePayload = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )
        return max(0, payload.updateInfo?.item?.count ?? payload.updateNum ?? 0)
    }

    private static func mapDynamicFeedPayload(_ payload: DynamicFeedResponsePayload) -> DynamicFeedPage {
        let items = (payload.items ?? []).compactMap { raw -> DynamicFeedItem? in
            guard let idStr = raw.idStr, !idStr.isEmpty else { return nil }
            let authorRaw = raw.modules?.moduleAuthor
            let author = DynamicAuthor(
                mid: authorRaw?.mid ?? 0,
                name: authorRaw?.name ?? "",
                face: authorRaw?.face ?? "",
                pubAction: authorRaw?.pubAction ?? "",
                pubTime: authorRaw?.pubTime ?? ""
            )

            let dynRaw = raw.modules?.moduleDynamic
            let major = dynRaw?.major

            let textCandidates: [String?] = [
                dynRaw?.desc?.text,
                major?.opus?.summary?.text,
                major?.opus?.title,
                major?.archive?.desc,
            ]
            let bodyText = textCandidates
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? ""

            let emotes = Self.extractEmotes(
                descNodes: dynRaw?.desc?.richTextNodes,
                opusNodes: major?.opus?.summary?.richTextNodes
            )

            var linkedVideo: VideoCardItem?
            if let archive = major?.archive {
                let bvid = archive.bvid ?? ""
                let aid = archive.aid?.value ?? 0
                if !bvid.isEmpty || aid > 0 {
                    linkedVideo = VideoCardItem(
                        bvid: bvid,
                        aid: aid,
                        title: archive.title ?? "",
                        pic: archive.cover ?? "",
                        duration: BiliDurationParser.parse(archive.durationText ?? ""),
                        owner: VideoOwner(mid: author.mid, name: author.name, face: author.face),
                        stat: VideoStat(
                            view: archive.stat?.play?.value ?? 0,
                            danmaku: archive.stat?.danmaku?.value ?? 0
                        )
                    )
                }
            }

            var images: [String] = []
            if let opusPics = major?.opus?.pics {
                images.append(contentsOf: opusPics.compactMap(\.url).filter { !$0.isEmpty })
            } else if let drawItems = major?.draw?.items {
                images.append(contentsOf: drawItems.compactMap(\.src).filter { !$0.isEmpty })
            }

            let origItem = raw.orig.flatMap { Self.mapOrigItem($0) }

            return DynamicFeedItem(
                idStr: idStr,
                type: raw.type ?? "",
                author: author,
                text: bodyText,
                emotes: emotes,
                video: linkedVideo,
                images: images,
                commentIdStr: raw.basic?.commentIdStr ?? "",
                commentType: raw.basic?.commentType ?? (linkedVideo != nil ? 1 : 17),
                orig: origItem
            )
        }

        return DynamicFeedPage(
            items: items,
            offset: payload.offset ?? "",
            hasMore: payload.hasMore ?? false
        )
    }

    private static func mapOrigItem(_ raw: DynamicFeedResponsePayload.Item) -> DynamicOrigItem? {
        let idStr = raw.idStr ?? ""
        let authorRaw = raw.modules?.moduleAuthor
        let author = DynamicAuthor(
            mid: authorRaw?.mid ?? 0,
            name: authorRaw?.name ?? "",
            face: authorRaw?.face ?? "",
            pubAction: authorRaw?.pubAction ?? "",
            pubTime: authorRaw?.pubTime ?? ""
        )

        let dynRaw = raw.modules?.moduleDynamic
        let major = dynRaw?.major

        let textCandidates: [String?] = [
            dynRaw?.desc?.text,
            major?.opus?.summary?.text,
            major?.opus?.title,
            major?.archive?.desc,
        ]
        let bodyText = textCandidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""

        let emotes = Self.extractEmotes(
            descNodes: dynRaw?.desc?.richTextNodes,
            opusNodes: major?.opus?.summary?.richTextNodes
        )

        var linkedVideo: VideoCardItem?
        if let archive = major?.archive {
            let bvid = archive.bvid ?? ""
            let aid = archive.aid?.value ?? 0
            if !bvid.isEmpty || aid > 0 {
                linkedVideo = VideoCardItem(
                    bvid: bvid,
                    aid: aid,
                    title: archive.title ?? "",
                    pic: archive.cover ?? "",
                    duration: BiliDurationParser.parse(archive.durationText ?? ""),
                    owner: VideoOwner(mid: author.mid, name: author.name, face: author.face),
                    stat: VideoStat(
                        view: archive.stat?.play?.value ?? 0,
                        danmaku: archive.stat?.danmaku?.value ?? 0
                    )
                )
            }
        }

        var images: [String] = []
        if let opusPics = major?.opus?.pics {
            images.append(contentsOf: opusPics.compactMap(\.url).filter { !$0.isEmpty })
        } else if let drawItems = major?.draw?.items {
            images.append(contentsOf: drawItems.compactMap(\.src).filter { !$0.isEmpty })
        }

        guard !bodyText.isEmpty || linkedVideo != nil || !images.isEmpty || !author.name.isEmpty else {
            return nil
        }

        return DynamicOrigItem(
            idStr: idStr,
            type: raw.type ?? "",
            author: author,
            text: bodyText,
            emotes: emotes,
            video: linkedVideo,
            images: images
        )
    }

    private static func extractEmotes(
        descNodes: [DynamicFeedResponsePayload.Item.Modules.DynamicModule.RichTextNode]?,
        opusNodes: [DynamicFeedResponsePayload.Item.Modules.DynamicModule.RichTextNode]?
    ) -> [String: ReplyCommentEmote] {
        var result: [String: ReplyCommentEmote] = [:]
        for node in (descNodes ?? []) + (opusNodes ?? []) {
            guard node.type == "RICH_TEXT_NODE_TYPE_EMOJI",
                  let emoji = node.emoji,
                  let rawText = emoji.text ?? node.text,
                  !rawText.isEmpty,
                  let iconURL = emoji.iconURL,
                  !iconURL.isEmpty else {
                continue
            }
            if result[rawText] == nil {
                result[rawText] = ReplyCommentEmote(
                    text: rawText,
                    url: iconURL,
                    size: emoji.size ?? 1
                )
            }
        }
        return result
    }
}
