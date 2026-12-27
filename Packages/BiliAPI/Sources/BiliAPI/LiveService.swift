import Foundation
import BiliWire

private struct LiveAreaListPayload: Decodable, Sendable {
    struct WatchedShow: Decodable, Sendable {
        let num: Int64?
    }

    struct Entry: Decodable, Sendable {
        let id: Int64?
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
        let watchedShow: WatchedShow?

        private enum CodingKeys: String, CodingKey {
            case id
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
            case watchedShow = "watched_show"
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
        let areaId: Int?
        let parentAreaId: Int?
        let areaName: String?
        let parentAreaName: String?
        let online: Int64?
        let liveStatus: Int?
        let liveTime: Int64?
        let cover: String?
        let keyframe: String?

        private enum CodingKeys: String, CodingKey {
            case roomId = "room_id"
            case shortId = "short_id"
            case uid
            case title
            case areaId = "area_id"
            case parentAreaId = "parent_area_id"
            case areaName = "area_name"
            case parentAreaName = "parent_area_name"
            case online
            case liveStatus = "live_status"
            case liveTime = "live_time"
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

    struct WatchedShow: Decodable, Sendable {
        let num: Int64?
        let textLarge: String?
        private enum CodingKeys: String, CodingKey {
            case num
            case textLarge = "text_large"
        }
    }

    let roomInfo: RoomInfo?
    let anchorInfo: AnchorInfo?
    let watchedShow: WatchedShow?

    private enum CodingKeys: String, CodingKey {
        case roomInfo = "room_info"
        case anchorInfo = "anchor_info"
        case watchedShow = "watched_show"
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

    private static let androidLiveParams: [SignedQueryItem] = [
        SignedQueryItem(name: "actionKey", value: "appkey"),
        SignedQueryItem(name: "build", value: "8430300"),
        SignedQueryItem(name: "c_locale", value: "zh_CN"),
        SignedQueryItem(name: "channel", value: "master"),
        SignedQueryItem(name: "device", value: "android"),
        SignedQueryItem(name: "disable_rcmd", value: "0"),
        SignedQueryItem(name: "mobi_app", value: "android"),
        SignedQueryItem(name: "platform", value: "android"),
        SignedQueryItem(name: "s_locale", value: "zh_CN"),
        SignedQueryItem(name: "statistics", value: "{\"appId\":1,\"platform\":3,\"version\":\"8.43.0\",\"abtest\":\"\"}"),
        SignedQueryItem(name: "version", value: "8.43.0"),
    ]

    public func fetchRecommendRooms(
        parentAreaId: Int = 0,
        areaId: Int = 0,
        page: Int = 1,
        pageSize: Int = 24
    ) async throws -> [LiveRoomCard] {
        if parentAreaId > 0 || areaId > 0 {
            let pageResult = try await fetchAreaRooms(
                parentAreaId: parentAreaId,
                areaId: areaId,
                sortType: nil,
                page: page,
                pageSize: pageSize
            )
            return pageResult.rooms
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-interface/v1/second/getUserRecommend") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "platform", value: "web"),
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "page_size", value: String(max(1, pageSize))),
            SignedQueryItem(name: "web_location", value: "444.8"),
        ]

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

    public func fetchAreaRooms(
        parentAreaId: Int,
        areaId: Int,
        sortType: String? = nil,
        page: Int = 1,
        pageSize: Int = 24
    ) async throws -> LiveAreaRoomsPage {
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-interface/v2/second/getList") else {
            throw BiliAPIError.invalidURL
        }

        struct AppSecondListPayload: Decodable, Sendable {
            struct SortTagRaw: Decodable, Sendable {
                let name: String?
                let sortType: String?

                private enum CodingKeys: String, CodingKey {
                    case name
                    case sortType = "sort_type"
                }
            }

            let list: [LiveAreaListPayload.Entry]?
            let newTags: [SortTagRaw]?

            private enum CodingKeys: String, CodingKey {
                case list
                case newTags = "new_tags"
            }
        }

        var queryItems = Self.androidLiveParams + [
            SignedQueryItem(name: "area_id", value: String(max(0, areaId))),
            SignedQueryItem(name: "parent_area_id", value: String(max(0, parentAreaId))),
            SignedQueryItem(name: "device_name", value: "android"),
            SignedQueryItem(name: "device_type", value: "0"),
            SignedQueryItem(name: "fnval", value: "912"),
            SignedQueryItem(name: "https_url_req", value: "1"),
            SignedQueryItem(name: "module_select", value: "0"),
            SignedQueryItem(name: "network", value: "wifi"),
            SignedQueryItem(name: "page", value: String(max(1, page))),
            SignedQueryItem(name: "page_size", value: String(max(1, pageSize))),
            SignedQueryItem(name: "qn", value: "0"),
            SignedQueryItem(name: "scale", value: "2"),
            SignedQueryItem(name: "tag_version", value: "1"),
        ]
        if let sortType, !sortType.isEmpty {
            queryItems.append(SignedQueryItem(name: "sort_type", value: sortType))
        }

        let buvid = (try? await client.router.resolvedBuvid(for: .recommend)) ?? ""
        var appHeaders: [String: String] = [
            "app-key": "android",
            "env": "prod",
        ]
        if !buvid.isEmpty {
            appHeaders["buvid"] = buvid
        }

        if let payload: AppSecondListPayload = try? await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: appHeaders,
            role: .recommend,
            signing: .app()
        ) {
            let rooms = (payload.list ?? []).compactMap { entry -> LiveRoomCard? in
                let resolvedId = entry.roomid ?? entry.id ?? 0
                guard resolvedId > 0 else { return nil }
                let cover = entry.cover ?? entry.userCover ?? entry.systemCover ?? ""
                let onlineCount = max(entry.online ?? 0, entry.watchedShow?.num ?? 0)
                return LiveRoomCard(
                    roomId: resolvedId,
                    uid: entry.uid ?? 0,
                    title: entry.title ?? "直播间 \(resolvedId)",
                    uname: entry.uname ?? "",
                    face: entry.face ?? "",
                    cover: cover,
                    areaName: entry.areaName ?? "",
                    parentAreaName: entry.parentName ?? "",
                    online: onlineCount
                )
            }
            let tags = (payload.newTags ?? []).compactMap { raw -> LiveSortTag? in
                guard let name = raw.name, !name.isEmpty else { return nil }
                return LiveSortTag(name: name, sortType: raw.sortType ?? "")
            }
            if !rooms.isEmpty {
                return LiveAreaRoomsPage(rooms: rooms, sortTags: tags)
            }
        }

        guard let webURL = URL(string: "\(BiliHost.live)/xlive/web-interface/v1/second/getList") else {
            throw BiliAPIError.invalidURL
        }
        var webItems = [
            SignedQueryItem(name: "platform", value: "web"),
            SignedQueryItem(name: "parent_area_id", value: String(max(0, parentAreaId))),
            SignedQueryItem(name: "area_id", value: String(max(0, areaId))),
            SignedQueryItem(name: "page", value: String(max(1, page))),
        ]
        if let sortType, !sortType.isEmpty {
            webItems.append(SignedQueryItem(name: "sort_type", value: sortType))
        }
        let webPayload: AppSecondListPayload = try await client.request(
            url: webURL,
            method: .get,
            queryItems: webItems,
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .recommend,
            signing: .none
        )
        let webRooms = (webPayload.list ?? []).compactMap { entry -> LiveRoomCard? in
            let resolvedId = entry.roomid ?? entry.id ?? 0
            guard resolvedId > 0 else { return nil }
            let cover = entry.cover ?? entry.userCover ?? entry.systemCover ?? ""
            let onlineCount = max(entry.online ?? 0, entry.watchedShow?.num ?? 0)
            return LiveRoomCard(
                roomId: resolvedId,
                uid: entry.uid ?? 0,
                title: entry.title ?? "直播间 \(resolvedId)",
                uname: entry.uname ?? "",
                face: entry.face ?? "",
                cover: cover,
                areaName: entry.areaName ?? "",
                parentAreaName: entry.parentName ?? "",
                online: onlineCount
            )
        }
        let webTags = (webPayload.newTags ?? []).compactMap { raw -> LiveSortTag? in
            guard let name = raw.name, !name.isEmpty else { return nil }
            return LiveSortTag(name: name, sortType: raw.sortType ?? "")
        }
        return LiveAreaRoomsPage(rooms: webRooms, sortTags: webTags)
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
        let watched = payload.watchedShow
        return LiveRoomDetail(
            roomId: info?.roomId ?? roomId,
            shortId: info?.shortId ?? 0,
            uid: info?.uid ?? 0,
            title: info?.title ?? "",
            areaId: info?.areaId ?? 0,
            parentAreaId: info?.parentAreaId ?? 0,
            areaName: info?.areaName ?? "",
            parentAreaName: info?.parentAreaName ?? "",
            online: max(info?.online ?? 0, watched?.num ?? 0),
            liveStatus: info?.liveStatus ?? 0,
            liveTime: info?.liveTime ?? 0,
            watchedText: watched?.textLarge ?? "",
            cover: info?.cover ?? info?.keyframe ?? "",
            uname: anchor?.uname ?? "",
            face: anchor?.face ?? ""
        )
    }

    public func fetchRoomPlayInfo(
        roomId: Int64,
        qn: Int = 10000,
        preferredCDNHost: String = "auto",
        onlyAudio: Bool = false
    ) async throws -> LiveStreamInfo {
        guard roomId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的直播间号")
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-room/v2/index/getRoomPlayInfo") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "room_id", value: String(roomId)),
            SignedQueryItem(name: "protocol", value: "0,1"),
            SignedQueryItem(name: "format", value: "0,1,2"),
            SignedQueryItem(name: "codec", value: "0,1"),
            SignedQueryItem(name: "qn", value: String(qn)),
            SignedQueryItem(name: "ptype", value: "8"),
            SignedQueryItem(name: "platform", value: "web"),
            SignedQueryItem(name: "dolby", value: "5"),
            SignedQueryItem(name: "panorama", value: "1"),
            SignedQueryItem(name: "web_location", value: "444.8"),
        ]
        if onlyAudio {
            queryItems.append(SignedQueryItem(name: "only_audio", value: "1"))
        }

        let payload: LiveRoomPlayInfoPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["Referer": "\(BiliHost.web)/"],
            role: .video,
            signing: .wbi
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
        var resolvedRoutes: [LiveStreamRoute] = []
        var resolvedCurrentQn = qn
        var acceptQnList: [Int] = []

        for stream in preferredStreams {
            let protoName = stream.protocolName ?? "http_hls"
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
                let fmtName = format.formatName ?? "fmp4"
                let codecs = (format.codec ?? []).sorted { lhs, rhs in
                    let lhsAVC = lhs.codecName == "avc" ? 0 : 1
                    let rhsAVC = rhs.codecName == "avc" ? 0 : 1
                    return lhsAVC < rhsAVC
                }

                for codec in codecs {
                    let codecName = codec.codecName ?? "avc"
                    if let current = codec.currentQn, resolvedURLs.isEmpty {
                        resolvedCurrentQn = current
                    }
                    if let accepts = codec.acceptQn, acceptQnList.isEmpty {
                        acceptQnList = accepts
                    }
                    guard let base = codec.baseUrl, !base.isEmpty else { continue }
                    for (idx, info) in (codec.urlInfo ?? []).enumerated() {
                        guard let host = info.host, !host.isEmpty else { continue }
                        let full = "\(host)\(base)\(info.extra ?? "")"
                        if let constructed = URL(string: full), !resolvedURLs.contains(constructed) {
                            resolvedURLs.append(constructed)
                            resolvedRoutes.append(
                                LiveStreamRoute(
                                    id: "\(protoName)_\(fmtName)_\(codecName)_\(idx)",
                                    protocolName: protoName,
                                    formatName: fmtName,
                                    codecName: codecName,
                                    hostLabel: "线路 \(idx + 1)",
                                    url: constructed
                                )
                            )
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

        let trimmedCDN = preferredCDNHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCDN.isEmpty && trimmedCDN.lowercased() != "auto" {
            let normalizedHost = trimmedCDN
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .lowercased()
            if !normalizedHost.isEmpty {
                let matchedRoutes = resolvedRoutes.filter { route in
                    let routeHost = (route.url.host ?? "").lowercased()
                    return routeHost == normalizedHost || routeHost.contains(normalizedHost)
                }
                if !matchedRoutes.isEmpty {
                    let matchedIDs = Set(matchedRoutes.map(\.id))
                    let restRoutes = resolvedRoutes.filter { !matchedIDs.contains($0.id) }
                    resolvedRoutes = matchedRoutes + restRoutes
                    resolvedURLs = resolvedRoutes.map(\.url)
                } else if normalizedHost.contains("."),
                          !normalizedHost.contains(" "),
                          let firstRoute = resolvedRoutes.first,
                          var comps = URLComponents(url: firstRoute.url, resolvingAgainstBaseURL: false) {
                    comps.host = normalizedHost
                    if let customURL = comps.url, !resolvedURLs.contains(customURL) {
                        let preferredRoute = LiveStreamRoute(
                            id: "preferred_cdn_\(firstRoute.id)",
                            protocolName: firstRoute.protocolName,
                            formatName: firstRoute.formatName,
                            codecName: firstRoute.codecName,
                            hostLabel: "优选节点 (\(normalizedHost))",
                            url: customURL
                        )
                        resolvedRoutes.insert(preferredRoute, at: 0)
                        resolvedURLs.insert(customURL, at: 0)
                    }
                }
            }
        }

        return LiveStreamInfo(
            roomId: payload.roomId ?? roomId,
            liveStatus: payload.liveStatus ?? 0,
            currentQn: resolvedCurrentQn,
            qualityOptions: qualityOptions,
            streamURLs: resolvedURLs,
            routes: resolvedRoutes
        )
    }

    public func fetchAreas() async throws -> [LiveAreaGroup] {
        if let appURL = URL(string: "\(BiliHost.live)/xlive/app-interface/v2/index/getAreaList") {
            struct AppAreaListPayload: Decodable, Sendable {
                struct AreaRaw: Decodable, Sendable {
                    let id: Int?
                    let parentId: Int?
                    let name: String?
                    let pic: String?
                    let parentName: String?

                    private enum CodingKeys: String, CodingKey {
                        case id
                        case parentId = "parent_id"
                        case name
                        case pic
                        case parentName = "parent_name"
                    }
                }
                struct GroupRaw: Decodable, Sendable {
                    let id: Int?
                    let name: String?
                    let areaList: [AreaRaw]?

                    private enum CodingKeys: String, CodingKey {
                        case id
                        case name
                        case areaList = "area_list"
                    }
                }
                let list: [GroupRaw]?
            }

            if let payload: AppAreaListPayload = try? await client.request(
                url: appURL,
                method: .get,
                queryItems: Self.androidLiveParams,
                role: .recommend,
                signing: .app()
            ) {
                let groups = (payload.list ?? []).compactMap { group -> LiveAreaGroup? in
                    guard let gid = group.id, let gname = group.name, !gname.isEmpty else { return nil }
                    let subAreas = (group.areaList ?? []).compactMap { item -> LiveAreaItem? in
                        guard let aid = item.id, let name = item.name, !name.isEmpty else { return nil }
                        return LiveAreaItem(
                            id: aid,
                            parentId: item.parentId ?? gid,
                            name: name,
                            pic: item.pic ?? "",
                            parentName: item.parentName ?? gname
                        )
                    }
                    return LiveAreaGroup(id: gid, name: gname, areas: subAreas)
                }
                if !groups.isEmpty {
                    return groups
                }
            }
        }

        guard let url = URL(string: "\(BiliHost.live)/xlive/web-interface/v1/index/getWebAreaList") else {
            throw BiliAPIError.invalidURL
        }

        struct AreaListPayload: Decodable, Sendable {
            struct AreaRaw: Decodable, Sendable {
                let id: String?
                let parentId: String?
                let name: String?
                let pic: String?
                let parentName: String?
                private enum CodingKeys: String, CodingKey {
                    case id
                    case parentId = "parent_id"
                    case name
                    case pic
                    case parentName = "parent_name"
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
                return LiveAreaItem(id: aid, parentId: pid, name: name, pic: item.pic ?? "", parentName: item.parentName ?? gname)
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
        fontSize: Int = 25,
        replyMid: Int64? = nil,
        replayDmid: String? = nil,
        replyUname: String? = nil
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
        var formItems = [
            "bubble=0",
            "msg=\(BiliCrypto.rfc3986Encode(trimmed))",
            "color=\(color)",
            "mode=\(mode)",
            "fontsize=\(fontSize)",
            "rnd=\(rnd)",
            "roomid=\(roomId)",
            "room_type=0",
            "jumpfrom=0",
            "statistics=\(BiliCrypto.rfc3986Encode("{\"appId\":100,\"platform\":5}"))",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ]
        if let replyMid, replyMid > 0 {
            formItems.append("reply_mid=\(replyMid)")
            formItems.append("reply_attr=0")
            formItems.append("reply_type=0")
            if let replayDmid, !replayDmid.isEmpty {
                formItems.append("replay_dmid=\(BiliCrypto.rfc3986Encode(replayDmid))")
            }
            if let replyUname, !replyUname.isEmpty {
                formItems.append("reply_uname=\(BiliCrypto.rfc3986Encode(replyUname))")
            }
        }
        let form = formItems.joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "web_location", value: "444.8")],
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Referer": "\(BiliHost.live)/\(roomId)",
            ],
            body: Data(form.utf8),
            role: .main,
            signing: .wbi
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    // MARK: - 常用分区收藏（PiliPlus get_fav_tag / set_fav_tag）

    public func fetchFavAreaTags() async throws -> [LiveAreaItem] {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn else {
            return []
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-interface/v2/second/get_fav_tag") else {
            throw BiliAPIError.invalidURL
        }
        struct FavTagPayload: Decodable, Sendable {
            struct TagRaw: Decodable, Sendable {
                let id: Int?
                let parentId: Int?
                let name: String?
                let pic: String?
                let parentName: String?
                private enum CodingKeys: String, CodingKey {
                    case id
                    case parentId = "parent_id"
                    case name
                    case pic
                    case parentName = "parent_name"
                }
            }
            let tags: [TagRaw]?
        }
        var queryItems = Self.androidLiveParams
        if let accessKey = creds.accessKey, !accessKey.isEmpty {
            queryItems.append(SignedQueryItem(name: "access_key", value: accessKey))
        }
        let payload: FavTagPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            headers: ["app-key": "android", "env": "prod"],
            role: .main,
            signing: .app()
        )
        return (payload.tags ?? []).compactMap { raw in
            guard let id = raw.id, let name = raw.name, !name.isEmpty else { return nil }
            return LiveAreaItem(
                id: id,
                parentId: raw.parentId ?? 0,
                name: name,
                pic: raw.pic ?? "",
                parentName: raw.parentName ?? ""
            )
        }
    }

    public func setFavAreaTags(ids: [Int]) async throws {
        guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-interface/v2/second/set_fav_tag") else {
            throw BiliAPIError.invalidURL
        }
        var items = Self.androidLiveParams + [
            SignedQueryItem(name: "tags", value: ids.map(String.init).joined(separator: ",")),
        ]
        if let accessKey = creds.accessKey, !accessKey.isEmpty {
            items.append(SignedQueryItem(name: "access_key", value: accessKey))
        }
        let signed = AppSigner.sign(
            items: items,
            appKey: BiliAppCreds.appKey,
            appSec: BiliAppCreds.appSec,
            ts: Int(Date().timeIntervalSince1970)
        )
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "app-key": "android",
                "env": "prod",
            ],
            body: Data(signed.signedQuery.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    // MARK: - 历史弹幕预取（PiliPlus dM/gethistory）

    public func fetchHistoryDanmaku(roomId: Int64) async throws -> [LiveDanmakuChatMessage] {
        guard roomId > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-room/v1/dM/gethistory") else {
            throw BiliAPIError.invalidURL
        }
        let (rawData, _) = try await client.sendRaw(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "roomid", value: String(roomId))],
            headers: ["Referer": "\(BiliHost.live)/\(roomId)"],
            role: .main,
            signing: .none
        )
        guard let root = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any],
              let data = root["data"] as? [String: Any],
              let roomList = data["room"] as? [[String: Any]] else {
            return []
        }
        return roomList.compactMap { item -> LiveDanmakuChatMessage? in
            let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return nil }
            let uid: Int64 = (item["uid"] as? NSNumber)?.int64Value ?? 0
            let uname = (item["nickname"] as? String) ?? "观众"
            let isAdmin = ((item["isadmin"] as? NSNumber)?.intValue ?? 0) == 1
            var medalName = ""
            var medalLevel = 0
            var medalColor: UInt32 = 0xFB7299
            if let medal = item["medal"] as? [Any], medal.count >= 2 {
                medalLevel = (medal[0] as? NSNumber)?.intValue ?? 0
                medalName = (medal[1] as? String) ?? ""
                if medal.count >= 5, let mc = (medal[4] as? NSNumber)?.uint32Value, mc > 0 {
                    medalColor = mc
                }
            }
            var emoteURL = ""
            if let emoticon = item["emoticon"] as? [String: Any], let u = emoticon["url"] as? String {
                emoteURL = u
            }
            let dmid = (item["id_str"] as? String) ?? ""
            return LiveDanmakuChatMessage(
                dmid: dmid,
                uid: uid,
                uname: uname,
                text: text,
                medalName: medalName,
                medalLevel: medalLevel,
                medalColorRGB: medalColor,
                isAdmin: isAdmin,
                emoteURL: emoteURL
            )
        }
    }

    // MARK: - 醒目留言列表与举报（PiliPlus SuperChat/getMessageList & report）

    public func fetchSuperChatMessages(roomId: Int64) async throws -> [LiveSuperChatItem] {
        guard roomId > 0 else { return [] }
        guard let url = URL(string: "\(BiliHost.live)/av/v1/SuperChat/getMessageList") else {
            throw BiliAPIError.invalidURL
        }
        struct SCListPayload: Decodable, Sendable {
            struct UserInfo: Decodable, Sendable {
                let uname: String?
                let face: String?
            }
            struct Entry: Decodable, Sendable {
                let id: Int64?
                let uid: Int64?
                let price: Int?
                let message: String?
                let backgroundColor: String?
                let backgroundBottomColor: String?
                let messageFontColor: String?
                let startTime: Int64?
                let endTime: Int64?
                let time: Int64?
                let token: String?
                let userInfo: UserInfo?
                private enum CodingKeys: String, CodingKey {
                    case id, uid, price, message, time, token
                    case backgroundColor = "background_color"
                    case backgroundBottomColor = "background_bottom_color"
                    case messageFontColor = "message_font_color"
                    case startTime = "start_time"
                    case endTime = "end_time"
                    case userInfo = "user_info"
                }
            }
            let list: [Entry]?
        }
        let payload: SCListPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "room_id", value: String(roomId))],
            headers: ["Referer": "\(BiliHost.live)/\(roomId)"],
            role: .main,
            signing: .none
        )
        let nowTs = Int64(Date().timeIntervalSince1970)
        return (payload.list ?? []).compactMap { entry in
            guard let id = entry.id, let msg = entry.message, !msg.isEmpty else { return nil }
            let start = entry.startTime ?? nowTs
            let end = entry.endTime ?? (entry.time.map { start + $0 } ?? 0)
            return LiveSuperChatItem(
                id: id,
                uid: entry.uid ?? 0,
                uname: entry.userInfo?.uname ?? "观众",
                face: entry.userInfo?.face ?? "",
                price: entry.price ?? 0,
                message: msg,
                backgroundColorHex: entry.backgroundBottomColor ?? "#2A60B2",
                backgroundHeaderHex: entry.backgroundColor ?? "#EDF5FF",
                messageFontColorHex: entry.messageFontColor ?? "#FFFFFF",
                startTime: start,
                endTime: end,
                token: entry.token ?? ""
            )
        }
    }

    public func reportSuperChat(
        id: Int64,
        roomId: Int64,
        uid: Int64,
        message: String,
        reason: String,
        reasonId: Int,
        token: String,
        ts: Int64
    ) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.live)/av/v1/SuperChat/report") else {
            throw BiliAPIError.invalidURL
        }
        let form = [
            "id=\(id)",
            "roomid=\(roomId)",
            "uid=\(uid)",
            "msg=\(BiliCrypto.rfc3986Encode(message))",
            "reason=\(BiliCrypto.rfc3986Encode(reason))",
            "ts=\(ts)",
            "sign=",
            "reason_id=\(reasonId)",
            "token=\(BiliCrypto.rfc3986Encode(token))",
            "id_str=\(id)",
            "csrf_token=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "visit_id=",
        ].joined(separator: "&")
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Referer": "\(BiliHost.live)/\(roomId)",
            ],
            body: Data(form.utf8),
            role: .main,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    // MARK: - 进房浏览历史上报（PiliPlus roomEntryAction）

    public func reportRoomEntry(roomId: Int64) async throws {
        guard roomId > 0 else { return }
        guard let creds = try await client.router.resolvedCredentials(for: .heartbeat),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            return
        }
        guard let url = URL(string: "\(BiliHost.live)/xlive/web-room/v1/index/roomEntryAction") else {
            throw BiliAPIError.invalidURL
        }
        let body = "room_id=\(roomId)&platform=pc"
        let liveWebOrigin = BiliHost.live.replacingOccurrences(of: "api.", with: "")
        let _: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            queryItems: [SignedQueryItem(name: "csrf", value: creds.csrf)],
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": liveWebOrigin,
                "Referer": "\(liveWebOrigin)/\(roomId)",
            ],
            body: Data(body.utf8),
            role: .heartbeat,
            signing: .none
        )
    }
}
