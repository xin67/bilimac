import Foundation
import BiliWire

private struct LiveAreaListPayload: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let roomid: Int64?
        let uid: Int64?
        let title: String?
        let uname: String?
        let face: String?
        let cover: String?
        let userCover: String?
        let systemCover: String?
        let areaName: String?
        let parentName: String?
        let online: Int64?

        private enum CodingKeys: String, CodingKey {
            case roomid
            case uid
            case title
            case uname
            case face
            case cover
            case userCover = "user_cover"
            case systemCover = "system_cover"
            case areaName = "area_name"
            case parentName = "parent_name"
            case online
        }
    }

    let list: [Entry]?
}

private struct LiveRoomInfoPayload: Decodable, Sendable {
    struct RoomInfo: Decodable, Sendable {
        let roomId: Int64?
        let shortId: Int64?
        let uid: Int64?
        let title: String?
        let areaName: String?
        let parentAreaName: String?
        let online: Int64?
        let liveStatus: Int?
        let cover: String?
        let keyframe: String?

        private enum CodingKeys: String, CodingKey {
            case roomId = "room_id"
            case shortId = "short_id"
            case uid
            case title
            case areaName = "area_name"
            case parentAreaName = "parent_area_name"
            case online
            case liveStatus = "live_status"
            case cover
            case keyframe
        }
    }

    struct AnchorInfo: Decodable, Sendable {
        struct BaseInfo: Decodable, Sendable {
            let uname: String?
            let face: String?
        }

        let baseInfo: BaseInfo?

        private enum CodingKeys: String, CodingKey {
            case baseInfo = "base_info"
        }
    }

    let roomInfo: RoomInfo?
    let anchorInfo: AnchorInfo?

    private enum CodingKeys: String, CodingKey {
        case roomInfo = "room_info"
        case anchorInfo = "anchor_info"
    }
}

private struct LiveRoomPlayInfoPayload: Decodable, Sendable {
    struct PlayURLInfo: Decodable, Sendable {
        struct PlayURL: Decodable, Sendable {
            struct QnDesc: Decodable, Sendable {
                let qn: Int
                let desc: String?
            }

            struct StreamItem: Decodable, Sendable {
                struct FormatItem: Decodable, Sendable {
                    struct CodecItem: Decodable, Sendable {
                        struct URLInfo: Decodable, Sendable {
                            let host: String?
                            let extra: String?
                        }

                        let codecName: String?
                        let currentQn: Int?
                        let acceptQn: [Int]?
                        let baseUrl: String?
                        let urlInfo: [URLInfo]?

                        private enum CodingKeys: String, CodingKey {
                            case codecName = "codec_name"
                            case currentQn = "current_qn"
                            case acceptQn = "accept_qn"
                            case baseUrl = "base_url"
                            case urlInfo = "url_info"
                        }
                    }

                    let formatName: String?
                    let codec: [CodecItem]?

                    private enum CodingKeys: String, CodingKey {
                        case formatName = "format_name"
                        case codec
                    }
                }

                let protocolName: String?
                let format: [FormatItem]?

                private enum CodingKeys: String, CodingKey {
                    case protocolName = "protocol_name"
                    case format
                }
            }

            let gQnDesc: [QnDesc]?
            let stream: [StreamItem]?

            private enum CodingKeys: String, CodingKey {
                case gQnDesc = "g_qn_desc"
                case stream
            }
        }

        let playurl: PlayURL?
    }

    let roomId: Int64?
    let liveStatus: Int?
    let playurlInfo: PlayURLInfo?

    private enum CodingKeys: String, CodingKey {
        case roomId = "room_id"
        case liveStatus = "live_status"
        case playurlInfo = "playurl_info"
    }
}

public struct LiveService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchRecommendRooms(
        parentAreaId: Int = 0,
        areaId: Int = 0,
        page: Int = 1,
        pageSize: Int = 24
    ) async throws -> [LiveRoomCard] {
        let isAreaFiltered = parentAreaId > 0 || areaId > 0
        let endpointPath = isAreaFiltered
            ? "/xlive/web-interface/v1/second/getListByArea"
            : "/xlive/web-interface/v1/second/getUserRecommend"
        guard let url = URL(string: "\(BiliHost.live)\(endpointPath)") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "platform", value: "web"),
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "page_size", value: String(max(1, pageSize))),
            SignedQueryItem(name: "web_location", value: "444.8"),
        ]
        if isAreaFiltered {
            queryItems.append(SignedQueryItem(name: "parent_area_id", value: String(parentAreaId)))
            queryItems.append(SignedQueryItem(name: "area_id", value: String(areaId)))
            queryItems.append(SignedQueryItem(name: "sort_type", value: "online"))
        }

        let payload: LiveAreaListPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .recommend,
            signing: .wbi
        )

        return (payload.list ?? []).compactMap { entry -> LiveRoomCard? in
            guard let roomId = entry.roomid, roomId > 0 else { return nil }
            let cover = entry.cover ?? entry.userCover ?? entry.systemCover ?? ""
            return LiveRoomCard(
                roomId: roomId,
                uid: entry.uid ?? 0,
                title: entry.title ?? "直播间 \(roomId)",
                uname: entry.uname ?? "",
                face: entry.face ?? "",
                cover: cover,
                areaName: entry.areaName ?? "",
                parentAreaName: entry.parentName ?? "",
                online: entry.online ?? 0
            )
        }
    }

    public func fetchRoomDetail(roomId: Int64) async throws -> LiveRoomDetail {
        guard roomId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的直播间号")
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-room/v1/index/getInfoByRoom") else {
            throw BiliAPIError.invalidURL
        }

        let payload: LiveRoomInfoPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "room_id", value: String(roomId)),
                SignedQueryItem(name: "web_location", value: "444.8"),
            ],
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .main,
            signing: .wbi
        )

        let info = payload.roomInfo
        let anchor = payload.anchorInfo?.baseInfo
        return LiveRoomDetail(
            roomId: info?.roomId ?? roomId,
            shortId: info?.shortId ?? 0,
            uid: info?.uid ?? 0,
            title: info?.title ?? "",
            areaName: info?.areaName ?? "",
            parentAreaName: info?.parentAreaName ?? "",
            online: info?.online ?? 0,
            liveStatus: info?.liveStatus ?? 0,
            cover: info?.cover ?? info?.keyframe ?? "",
            uname: anchor?.uname ?? "",
            face: anchor?.face ?? ""
        )
    }

    public func fetchRoomPlayInfo(roomId: Int64, qn: Int = 10000) async throws -> LiveStreamInfo {
        guard roomId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的直播间号")
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-room/v2/index/getRoomPlayInfo") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "room_id", value: String(roomId)),
            SignedQueryItem(name: "protocol", value: "0,1"),
            SignedQueryItem(name: "format", value: "0,1,2"),
            SignedQueryItem(name: "codec", value: "0,1"),
            SignedQueryItem(name: "qn", value: String(qn)),
            SignedQueryItem(name: "ptype", value: "8"),
            SignedQueryItem(name: "platform", value: "web"),
            SignedQueryItem(name: "dolby", value: "5"),
        ]

        let payload: LiveRoomPlayInfoPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .video,
            signing: .none
        )

        let playurl = payload.playurlInfo?.playurl
        let qnLabels: [Int: String] = Dictionary(
            (playurl?.gQnDesc ?? []).map { ($0.qn, $0.desc ?? "画质 \($0.qn)") },
            uniquingKeysWith: { first, _ in first }
        )

        let streams = playurl?.stream ?? []
        let preferredStreams = streams.sorted { lhs, rhs in
            let lhsHLS = lhs.protocolName == "http_hls" ? 0 : 1
            let rhsHLS = rhs.protocolName == "http_hls" ? 0 : 1
            return lhsHLS < rhsHLS
        }

        var resolvedURLs: [URL] = []
        var resolvedCurrentQn = qn
        var acceptQnList: [Int] = []

        for stream in preferredStreams {
            let formats = (stream.format ?? []).sorted { lhs, rhs in
                func score(_ name: String?) -> Int {
                    switch name {
                    case "fmp4": return 0
                    case "ts": return 1
                    default: return 2
                    }
                }
                return score(lhs.formatName) < score(rhs.formatName)
            }

            for format in formats {
                let codecs = (format.codec ?? []).sorted { lhs, rhs in
                    let lhsAVC = lhs.codecName == "avc" ? 0 : 1
                    let rhsAVC = rhs.codecName == "avc" ? 0 : 1
                    return lhsAVC < rhsAVC
                }

                for codec in codecs {
                    if let current = codec.currentQn, resolvedURLs.isEmpty {
                        resolvedCurrentQn = current
                    }
                    if let accepts = codec.acceptQn, acceptQnList.isEmpty {
                        acceptQnList = accepts
                    }
                    guard let base = codec.baseUrl, !base.isEmpty else { continue }
                    for info in codec.urlInfo ?? [] {
                        guard let host = info.host, !host.isEmpty else { continue }
                        let full = "\(host)\(base)\(info.extra ?? "")"
                        if let constructed = URL(string: full), !resolvedURLs.contains(constructed) {
                            resolvedURLs.append(constructed)
                        }
                    }
                }
            }
        }

        let qualityOptions: [LiveQualityOption]
        if !acceptQnList.isEmpty {
            qualityOptions = acceptQnList.map { code in
                LiveQualityOption(qn: code, label: qnLabels[code] ?? "画质 \(code)")
            }
        } else {
            qualityOptions = (playurl?.gQnDesc ?? []).map {
                LiveQualityOption(qn: $0.qn, label: $0.desc ?? "画质 \($0.qn)")
            }
        }

        return LiveStreamInfo(
            roomId: payload.roomId ?? roomId,
            liveStatus: payload.liveStatus ?? 0,
            currentQn: resolvedCurrentQn,
            qualityOptions: qualityOptions,
            streamURLs: resolvedURLs
        )
    }

    public func fetchAreas() async throws -> [LiveAreaGroup] {
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-interface/v1/index/getWebAreaList") else {
            throw BiliAPIError.invalidURL
        }

        struct AreaListPayload: Decodable, Sendable {
            struct AreaRaw: Decodable, Sendable {
                let id: String?
                let parentId: String?
                let name: String?
                private enum CodingKeys: String, CodingKey {
                    case id
                    case parentId = "parent_id"
                    case name
                }
            }
            struct GroupRaw: Decodable, Sendable {
                let id: Int?
                let name: String?
                let list: [AreaRaw]?
            }
            let data: [GroupRaw]?
        }

        let payload: AreaListPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "source_id", value: "2")],
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .recommend,
            signing: .none
        )

        return (payload.data ?? []).compactMap { group -> LiveAreaGroup? in
            guard let gid = group.id, let gname = group.name, !gname.isEmpty else { return nil }
            let subAreas = (group.list ?? []).compactMap { item -> LiveAreaItem? in
                guard let idStr = item.id, let aid = Int(idStr), let name = item.name, !name.isEmpty else {
                    return nil
                }
                let pid = item.parentId.flatMap(Int.init) ?? gid
                return LiveAreaItem(id: aid, parentId: pid, name: name)
            }
            return LiveAreaGroup(id: gid, name: gname, areas: subAreas)
        }
    }

    public func fetchFollowedLiveRooms(page: Int = 1, pageSize: Int = 24) async throws -> [LiveRoomCard] {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-ucenter/user/following") else {
            throw BiliAPIError.invalidURL
        }

        struct FollowedLivePayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let roomid: Int64?
                let uid: Int64?
                let title: String?
                let uname: String?
                let face: String?
                let roomCover: String?
                let areaNameV2: String?
                let liveStatus: Int?
                let watchingNum: Int64?

                private enum CodingKeys: String, CodingKey {
                    case roomid
                    case uid
                    case title
                    case uname
                    case face
                    case roomCover = "room_cover"
                    case areaNameV2 = "area_name_v2"
                    case liveStatus = "live_status"
                    case watchingNum = "watching_num"
                }
            }
            let list: [Entry]?
        }

        let payload: FollowedLivePayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "page", value: String(max(1, page))),
                SignedQueryItem(name: "page_size", value: String(max(1, pageSize))),
                SignedQueryItem(name: "ignoreRecord", value: "1"),
                SignedQueryItem(name: "hit_ab", value: "true"),
            ],
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .main,
            signing: .none
        )

        return (payload.list ?? []).compactMap { entry -> LiveRoomCard? in
            guard let roomId = entry.roomid, roomId > 0, (entry.liveStatus ?? 1) == 1 else {
                return nil
            }
            return LiveRoomCard(
                roomId: roomId,
                uid: entry.uid ?? 0,
                title: entry.title ?? "直播间 \(roomId)",
                uname: entry.uname ?? "",
                face: entry.face ?? "",
                cover: entry.roomCover ?? "",
                areaName: entry.areaNameV2 ?? "",
                online: entry.watchingNum ?? 0
            )
        }
    }

    public func searchLiveRooms(keyword: String, page: Int = 1) async throws -> [LiveRoomCard] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/search/type") else {
            throw BiliAPIError.invalidURL
        }

        struct LiveSearchPayload: Decodable, Sendable {
            struct ResultGroup: Decodable, Sendable {
                struct RoomEntry: Decodable, Sendable {
                    let roomid: Int64?
                    let uid: Int64?
                    let title: String?
                    let uname: String?
                    let uface: String?
                    let cover: String?
                    let userCover: String?
                    let cateName: String?
                    let online: Int64?

                    private enum CodingKeys: String, CodingKey {
                        case roomid
                        case uid
                        case title
                        case uname
                        case uface
                        case cover
                        case userCover = "user_cover"
                        case cateName = "cate_name"
                        case online
                    }
                }
                let liveRoom: [RoomEntry]?
                private enum CodingKeys: String, CodingKey {
                    case liveRoom = "live_room"
                }
            }
            let result: ResultGroup?
        }

        let payload: LiveSearchPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "search_type", value: "live"),
                SignedQueryItem(name: "keyword", value: trimmed),
                SignedQueryItem(name: "page", value: String(max(1, page))),
            ],
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .recommend,
            signing: .wbi
        )

        return (payload.result?.liveRoom ?? []).compactMap { entry -> LiveRoomCard? in
            guard let roomId = entry.roomid, roomId > 0 else { return nil }
            let cleanTitle = (entry.title ?? "")
                .replacingOccurrences(of: "<em class=\"keyword\">", with: "")
                .replacingOccurrences(of: "</em>", with: "")
            return LiveRoomCard(
                roomId: roomId,
                uid: entry.uid ?? 0,
                title: cleanTitle.isEmpty ? "直播间 \(roomId)" : cleanTitle,
                uname: entry.uname ?? "",
                face: entry.uface ?? "",
                cover: entry.userCover ?? entry.cover ?? "",
                areaName: entry.cateName ?? "",
                online: entry.online ?? 0
            )
        }
    }

    public func fetchDanmuInfo(roomId: Int64) async throws -> LiveDanmakuServerInfo {
        guard roomId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的直播间号")
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-room/v1/index/getDanmuInfo") else {
            throw BiliAPIError.invalidURL
        }

        struct DanmuInfoPayload: Decodable, Sendable {
            struct HostItem: Decodable, Sendable {
                let host: String?
                let wssPort: Int?
                private enum CodingKeys: String, CodingKey {
                    case host
                    case wssPort = "wss_port"
                }
            }
            let token: String?
            let hostList: [HostItem]?
            private enum CodingKeys: String, CodingKey {
                case token
                case hostList = "host_list"
            }
        }

        let payload: DanmuInfoPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "id", value: String(roomId)),
                SignedQueryItem(name: "type", value: "0"),
            ],
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .main,
            signing: .wbi
        )

        let hosts = (payload.hostList ?? []).compactMap { item -> LiveDanmakuHost? in
            guard let host = item.host, !host.isEmpty else { return nil }
            return LiveDanmakuHost(host: host, wssPort: item.wssPort ?? 443)
        }
        return LiveDanmakuServerInfo(token: payload.token ?? "", hosts: hosts)
    }

    public func sendLiveDanmaku(
        roomId: Int64,
        message: String,
        color: UInt32 = 16_777_215,
        mode: Int = 1,
        fontSize: Int = 25
    ) async throws {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard roomId > 0, !trimmed.isEmpty else {
            throw BiliAPIError.apiError(code: -400, message: "弹幕内容不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/msg/send") else {
            throw BiliAPIError.invalidURL
        }

        let rnd = Int64(Date().timeIntervalSince1970)
        let form = [
            "bubble=0",
            "msg=\(BiliCrypto.rfc3986Encode(trimmed))",
            "color=\(color)",
            "mode=\(mode)",
            "fontsize=\(fontSize)",
            "rnd=\(rnd)",
            "roomid=\(roomId)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Referer": "\(BiliHost.web)/",
            ],
            body: Data(form.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }
}
