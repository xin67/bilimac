import Foundation

private struct VideoUgcSeasonPayload: Decodable, Sendable {
    struct EpisodeArcPayload: Decodable, Sendable {
        let aid: Int64?
        let pic: String?
        let title: String?
        let duration: Int?
        let pubdate: Int64?
        let author: VideoOwner?
        let stat: VideoStat?
    }

    struct EpisodePayload: Decodable, Sendable {
        let id: Int64?
        let aid: Int64?
        let cid: Int64?
        let bvid: String?
        let title: String?
        let arc: EpisodeArcPayload?
    }

    struct SectionPayload: Decodable, Sendable {
        let id: Int64?
        let seasonId: Int64?
        let title: String?
        let episodes: [EpisodePayload]?

        private enum CodingKeys: String, CodingKey {
            case id
            case seasonId = "season_id"
            case title
            case episodes
        }
    }

    let id: Int64?
    let title: String?
    let cover: String?
    let mid: Int64?
    let intro: String?
    let epCount: Int?
    let sections: [SectionPayload]?

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case cover
        case mid
        case intro
        case epCount = "ep_count"
        case sections
    }

    func toModel(fallbackOwner: VideoOwner) -> VideoUgcSeason? {
        let seasonID = id ?? 0
        let mappedSections: [VideoUgcSection] = (sections ?? []).compactMap { sec in
            let eps: [VideoUgcEpisode] = (sec.episodes ?? []).compactMap { ep in
                let epAid = ep.aid ?? ep.arc?.aid ?? 0
                let epBvid = ep.bvid ?? ""
                guard !epBvid.isEmpty || epAid > 0 else { return nil }
                let epTitle = (ep.title?.isEmpty == false ? ep.title : ep.arc?.title) ?? ""
                let epOwner = ep.arc?.author ?? fallbackOwner
                return VideoUgcEpisode(
                    id: ep.id ?? (ep.cid ?? epAid),
                    aid: epAid,
                    cid: ep.cid ?? 0,
                    bvid: epBvid,
                    title: epTitle,
                    pic: ep.arc?.pic ?? "",
                    duration: ep.arc?.duration ?? 0,
                    pubdate: ep.arc?.pubdate ?? 0,
                    owner: epOwner,
                    stat: ep.arc?.stat ?? VideoStat()
                )
            }
            guard !eps.isEmpty else { return nil }
            return VideoUgcSection(
                id: sec.id ?? Int64(abs((sec.title ?? "sec").hashValue)),
                seasonId: sec.seasonId ?? seasonID,
                title: sec.title ?? "合集",
                episodes: eps
            )
        }
        guard !mappedSections.isEmpty else { return nil }
        return VideoUgcSeason(
            id: seasonID,
            title: title ?? "视频合集",
            cover: cover ?? "",
            mid: mid ?? fallbackOwner.mid,
            intro: intro ?? "",
            epCount: epCount ?? 0,
            sections: mappedSections
        )
    }
}

private struct VideoDetailPayload: Decodable, Sendable {
    let bvid: String?
    let aid: Int64?
    let cid: Int64?
    let title: String?
    let desc: String?
    let pic: String?
    let duration: Int?
    let pubdate: Int64?
    let owner: VideoOwner?
    let stat: VideoStat?
    let pages: [VideoPage]?
    let ugcSeason: VideoUgcSeasonPayload?
    let staff: [VideoStaffMember]?

    private enum CodingKeys: String, CodingKey {
        case bvid
        case aid
        case cid
        case title
        case desc
        case pic
        case duration
        case pubdate
        case owner
        case stat
        case pages
        case ugcSeason = "ugc_season"
        case staff
    }
}

private struct RelatedVideoPayload: Decodable, Sendable {
    let bvid: String?
    let aid: Int64?
    let cid: Int64?
    let title: String?
    let pic: String?
    let duration: Int?
    let pubdate: Int64?
    let owner: VideoOwner?
    let stat: VideoStat?
}

private struct PlayURLPayload: Decodable, Sendable {
    struct DashStreamPayload: Decodable, Sendable {
        let id: Int
        let baseURL: String
        let backupURL: [String]
        let bandwidth: Int
        let mimeType: String
        let codecs: String
        let width: Int
        let height: Int
        let frameRate: String
        let segmentBase: DashSegmentBase?

        private enum CodingKeys: String, CodingKey {
            case id
            case baseUrl
            case base_url
            case backupUrl
            case backup_url
            case bandwidth
            case mimeType
            case mime_type
            case codecs
            case width
            case height
            case frameRate
            case frame_rate
            case SegmentBase
            case segment_base
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try container.decode(Int.self, forKey: .id)
            if let base = try container.decodeIfPresent(String.self, forKey: .baseUrl) {
                self.baseURL = base
            } else {
                self.baseURL = try container.decodeIfPresent(String.self, forKey: .base_url) ?? ""
            }
            if let backup = try container.decodeIfPresent([String].self, forKey: .backupUrl) {
                self.backupURL = backup
            } else {
                self.backupURL = try container.decodeIfPresent([String].self, forKey: .backup_url) ?? []
            }
            self.bandwidth = try container.decodeIfPresent(Int.self, forKey: .bandwidth) ?? 0
            if let mime = try container.decodeIfPresent(String.self, forKey: .mimeType) {
                self.mimeType = mime
            } else {
                self.mimeType = try container.decodeIfPresent(String.self, forKey: .mime_type) ?? ""
            }
            self.codecs = try container.decodeIfPresent(String.self, forKey: .codecs) ?? ""
            self.width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 0
            self.height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
            if let fps = try container.decodeIfPresent(String.self, forKey: .frameRate) {
                self.frameRate = fps
            } else {
                self.frameRate = try container.decodeIfPresent(String.self, forKey: .frame_rate) ?? ""
            }
            if let seg = try container.decodeIfPresent(DashSegmentBase.self, forKey: .SegmentBase) {
                self.segmentBase = seg
            } else {
                self.segmentBase = try container.decodeIfPresent(DashSegmentBase.self, forKey: .segment_base)
            }
        }

        func toModel() -> DashMediaStream {
            DashMediaStream(
                id: id,
                baseURL: baseURL,
                backupURL: backupURL,
                bandwidth: bandwidth,
                mimeType: mimeType,
                codecs: codecs,
                width: width,
                height: height,
                frameRate: frameRate,
                segmentBase: segmentBase
            )
        }
    }

    struct DolbyPayload: Decodable, Sendable {
        let type: Int?
        let audio: [DashStreamPayload]?
    }

    struct FlacPayload: Decodable, Sendable {
        let display: Bool?
        let audio: DashStreamPayload?
    }

    struct DashPayload: Decodable, Sendable {
        let duration: Int?
        let video: [DashStreamPayload]?
        let audio: [DashStreamPayload]?
        let dolby: DolbyPayload?
        let flac: FlacPayload?
    }

    struct DurlPayload: Decodable, Sendable {
        let url: String?
        let backupUrl: [String]?
        let size: Int64?
        let length: Int?

        private enum CodingKeys: String, CodingKey {
            case url
            case backupUrl = "backup_url"
            case size
            case length
        }
    }

    struct SupportFormatPayload: Decodable, Sendable {
        let quality: Int?
        let format: String?
        let newDescription: String?
        let displayDesc: String?
        let codecs: [String]?

        private enum CodingKeys: String, CodingKey {
            case quality
            case format
            case newDescription = "new_description"
            case displayDesc = "display_desc"
            case codecs
        }

        func toModel() -> PlaySupportFormat? {
            guard let quality, quality > 0 else { return nil }
            return PlaySupportFormat(
                quality: quality,
                format: format ?? "",
                newDescription: newDescription ?? "",
                displayDesc: displayDesc ?? "",
                codecs: codecs ?? []
            )
        }
    }

    struct ClipInfoPayload: Decodable, Sendable {
        let start: Double?
        let end: Double?
        let clipType: String?
        let toastText: String?

        private enum CodingKeys: String, CodingKey {
            case start
            case end
            case clipType
            case clip_type
            case toastText
            case toast_text
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.start = try container.decodeIfPresent(Double.self, forKey: .start)
            self.end = try container.decodeIfPresent(Double.self, forKey: .end)
            if let rawType = try container.decodeIfPresent(String.self, forKey: .clipType) {
                self.clipType = rawType
            } else {
                self.clipType = try container.decodeIfPresent(String.self, forKey: .clip_type)
            }
            if let rawToast = try container.decodeIfPresent(String.self, forKey: .toastText) {
                self.toastText = rawToast
            } else {
                self.toastText = try container.decodeIfPresent(String.self, forKey: .toast_text)
            }
        }

        func toModel() -> PgcClipSegment? {
            guard let start, let end, end > start + 0.5,
                  let rawType = clipType, !rawType.isEmpty else {
                return nil
            }
            return PgcClipSegment(
                start: max(0, start),
                end: end,
                clipType: rawType,
                toastText: toastText ?? ""
            )
        }
    }

    let quality: Int?
    let acceptQuality: [Int]?
    let acceptDescription: [String]?
    let supportFormats: [SupportFormatPayload]?
    let dash: DashPayload?
    let durl: [DurlPayload]?
    let lastPlayTime: Int64?
    let clipInfoList: [ClipInfoPayload]?

    private enum CodingKeys: String, CodingKey {
        case quality
        case acceptQuality = "accept_quality"
        case acceptDescription = "accept_description"
        case supportFormats = "support_formats"
        case dash
        case durl
        case lastPlayTime = "last_play_time"
        case clipInfoList = "clip_info_list"
    }

    func toPlayStreamInfo(
        fallbackQN: Int,
        overrideLastPlayTimeMs: Int64? = nil,
        overrideClipInfoList: [PgcClipSegment]? = nil
    ) -> PlayStreamInfo {
        let dashInfo = dash.map { rawDash -> DashInfo in
            var mergedAudio = (rawDash.audio ?? []).map { $0.toModel() }
            var seenKeys = Set(mergedAudio.map { "\($0.id)|\($0.baseURL)" })

            if let dolbyTracks = rawDash.dolby?.audio {
                for track in dolbyTracks {
                    let model = track.toModel()
                    let key = "\(model.id)|\(model.baseURL)"
                    if !model.baseURL.isEmpty && seenKeys.insert(key).inserted {
                        mergedAudio.append(model)
                    }
                }
            }

            if let flacTrack = rawDash.flac?.audio {
                let model = flacTrack.toModel()
                let key = "\(model.id)|\(model.baseURL)"
                if !model.baseURL.isEmpty && seenKeys.insert(key).inserted {
                    mergedAudio.append(model)
                }
            }

            return DashInfo(
                duration: rawDash.duration ?? 0,
                video: (rawDash.video ?? []).map { $0.toModel() },
                audio: mergedAudio
            )
        }

        let durlStreams = (durl ?? []).compactMap { item -> DurlStream? in
            guard let url = item.url, !url.isEmpty else { return nil }
            return DurlStream(
                url: url,
                backupURL: item.backupUrl ?? [],
                size: item.size ?? 0,
                length: item.length ?? 0
            )
        }

        let resolvedLastPlayTime = overrideLastPlayTimeMs ?? lastPlayTime ?? 0
        let resolvedClips = overrideClipInfoList ?? (clipInfoList ?? []).compactMap { $0.toModel() }
        return PlayStreamInfo(
            quality: quality ?? fallbackQN,
            acceptQuality: acceptQuality ?? [],
            acceptDescription: acceptDescription ?? [],
            supportFormats: (supportFormats ?? []).compactMap { $0.toModel() },
            dash: dashInfo,
            durl: durlStreams,
            lastPlayTimeMs: max(0, resolvedLastPlayTime),
            clipInfoList: resolvedClips
        )
    }
}

private struct PgcPlayURLV2Envelope: Decodable, Sendable {
    struct ArcInfo: Decodable, Sendable {
        let isDrm: Bool?

        private enum CodingKeys: String, CodingKey {
            case isDrm = "is_drm"
        }
    }

    struct WatchProgressInfo: Decodable, Sendable {
        let currentWatchProgress: Int64?
        let currentProgress: Int64?

        private enum CodingKeys: String, CodingKey {
            case currentWatchProgress = "current_watch_progress"
            case currentProgress = "current_progress"
        }

        var resolvedMs: Int64 {
            currentWatchProgress ?? currentProgress ?? 0
        }
    }

    struct BusinessInfo: Decodable, Sendable {
        let clipInfoList: [PlayURLPayload.ClipInfoPayload]?

        private enum CodingKeys: String, CodingKey {
            case clipInfoList = "clip_info_list"
        }
    }

    struct DataBody: Decodable, Sendable {
        let videoInfo: PlayURLPayload?
        let arc: ArcInfo?
        let watchProgress: WatchProgressInfo?
        let playViewBusinessInfo: BusinessInfo?
        let clipInfoList: [PlayURLPayload.ClipInfoPayload]?

        private enum CodingKeys: String, CodingKey {
            case videoInfo = "video_info"
            case arc
            case watchProgress = "watch_progress"
            case playViewBusinessInfo = "play_view_business_info"
            case clipInfoList = "clip_info_list"
        }

        var resolvedClipInfoList: [PgcClipSegment] {
            let candidates: [[PlayURLPayload.ClipInfoPayload]?] = [
                playViewBusinessInfo?.clipInfoList,
                clipInfoList,
                videoInfo?.clipInfoList,
            ]
            for list in candidates {
                let parsed = (list ?? []).compactMap { $0.toModel() }
                if !parsed.isEmpty {
                    return parsed
                }
            }
            return []
        }
    }

    let code: Int
    let message: String?
    let data: DataBody?
    let result: DataBody?
}

private struct PgcPlayURLV1Envelope: Decodable, Sendable {
    struct WatchProgressInfo: Decodable, Sendable {
        let currentWatchProgress: Int64?

        private enum CodingKeys: String, CodingKey {
            case currentWatchProgress = "current_watch_progress"
        }
    }

    struct UserStatusInfo: Decodable, Sendable {
        let watchProgress: WatchProgressInfo?

        private enum CodingKeys: String, CodingKey {
            case watchProgress = "watch_progress"
        }
    }

    struct BusinessInfo: Decodable, Sendable {
        let userStatus: UserStatusInfo?
        let clipInfoList: [PlayURLPayload.ClipInfoPayload]?

        private enum CodingKeys: String, CodingKey {
            case userStatus = "user_status"
            case clipInfoList = "clip_info_list"
        }
    }

    struct ResultBody: Decodable, Sendable {
        let videoInfo: PlayURLPayload?
        let quality: Int?
        let acceptQuality: [Int]?
        let acceptDescription: [String]?
        let supportFormats: [PlayURLPayload.SupportFormatPayload]?
        let dash: PlayURLPayload.DashPayload?
        let durl: [PlayURLPayload.DurlPayload]?
        let lastPlayTime: Int64?
        let playViewBusinessInfo: BusinessInfo?
        let clipInfoList: [PlayURLPayload.ClipInfoPayload]?

        private enum CodingKeys: String, CodingKey {
            case videoInfo = "video_info"
            case quality
            case acceptQuality = "accept_quality"
            case acceptDescription = "accept_description"
            case supportFormats = "support_formats"
            case dash
            case durl
            case lastPlayTime = "last_play_time"
            case playViewBusinessInfo = "play_view_business_info"
            case clipInfoList = "clip_info_list"
        }

        var resolvedLastPlayTimeMs: Int64 {
            playViewBusinessInfo?.userStatus?.watchProgress?.currentWatchProgress ?? lastPlayTime ?? 0
        }

        var resolvedClipInfoList: [PgcClipSegment] {
            let candidates: [[PlayURLPayload.ClipInfoPayload]?] = [
                playViewBusinessInfo?.clipInfoList,
                clipInfoList,
                videoInfo?.clipInfoList,
            ]
            for list in candidates {
                let parsed = (list ?? []).compactMap { $0.toModel() }
                if !parsed.isEmpty {
                    return parsed
                }
            }
            return []
        }

        var resolvedPayload: PlayURLPayload? {
            if let videoInfo { return videoInfo }
            if dash != nil || (durl?.isEmpty == false) {
                return PlayURLPayload(
                    quality: quality,
                    acceptQuality: acceptQuality,
                    acceptDescription: acceptDescription,
                    supportFormats: supportFormats,
                    dash: dash,
                    durl: durl,
                    lastPlayTime: lastPlayTime,
                    clipInfoList: clipInfoList
                )
            }
            return nil
        }
    }

    let code: Int
    let message: String?
    let result: ResultBody?
}

public struct VideoService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    private static func randomBase64String(byteLength: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: max(8, byteLength))
        for idx in bytes.indices {
            bytes[idx] = UInt8.random(in: 0...255)
        }
        return Data(bytes).base64EncodedString()
    }

    private static func dmImgQueryItems() -> [SignedQueryItem] {
        [
            SignedQueryItem(name: "dm_img_list", value: "[]"),
            SignedQueryItem(name: "dm_img_str", value: randomBase64String(byteLength: Int.random(in: 16...48))),
            SignedQueryItem(name: "dm_cover_img_str", value: randomBase64String(byteLength: Int.random(in: 32...96))),
            SignedQueryItem(name: "dm_img_inter", value: #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#),
        ]
    }

    public static func decodeDetail(from data: Data, fallbackBvid: String = "") throws -> VideoDetail {
        let payload = try JSONDecoder().decode(VideoDetailPayload.self, from: data)
        let owner = payload.owner ?? VideoOwner()
        return VideoDetail(
            bvid: payload.bvid ?? fallbackBvid,
            aid: payload.aid ?? 0,
            cid: payload.cid ?? payload.pages?.first?.cid ?? 0,
            title: payload.title ?? "",
            desc: payload.desc ?? "",
            pic: payload.pic ?? "",
            duration: payload.duration ?? 0,
            pubdate: payload.pubdate ?? 0,
            owner: owner,
            stat: payload.stat ?? VideoStat(),
            pages: payload.pages ?? [],
            ugcSeason: payload.ugcSeason?.toModel(fallbackOwner: owner),
            staff: payload.staff ?? []
        )
    }

    public func fetchDetail(bvid: String, aid: Int64 = 0) async throws -> VideoDetail {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/wbi/view") else {
            throw BiliAPIError.invalidURL
        }

        let resolvedBvid = BiliIdConverter.resolveBvid(bvid: bvid, aid: aid)
        var queryItems: [SignedQueryItem] = []
        if !resolvedBvid.isEmpty {
            queryItems.append(SignedQueryItem(name: "bvid", value: resolvedBvid))
        } else if aid > 0 {
            queryItems.append(SignedQueryItem(name: "aid", value: String(aid)))
        }

        let payload: VideoDetailPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .heartbeat,
            signing: .wbi
        )

        let owner = payload.owner ?? VideoOwner()
        let finalAid = payload.aid ?? aid
        let finalBvid = BiliIdConverter.resolveBvid(bvid: payload.bvid ?? resolvedBvid, aid: finalAid)
        return VideoDetail(
            bvid: finalBvid,
            aid: finalAid,
            cid: payload.cid ?? payload.pages?.first?.cid ?? 0,
            title: payload.title ?? "",
            desc: payload.desc ?? "",
            pic: payload.pic ?? "",
            duration: payload.duration ?? 0,
            pubdate: payload.pubdate ?? 0,
            owner: owner,
            stat: payload.stat ?? VideoStat(),
            pages: payload.pages ?? [],
            ugcSeason: payload.ugcSeason?.toModel(fallbackOwner: owner),
            staff: payload.staff ?? []
        )
    }

    public func fetchRelated(bvid: String, aid: Int64 = 0) async throws -> [VideoCardItem] {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/archive/related") else {
            throw BiliAPIError.invalidURL
        }

        let resolvedBvid = BiliIdConverter.resolveBvid(bvid: bvid, aid: aid)
        let queryItems: [SignedQueryItem] = !resolvedBvid.isEmpty
            ? [SignedQueryItem(name: "bvid", value: resolvedBvid)]
            : (aid > 0 ? [SignedQueryItem(name: "aid", value: String(aid))] : [])

        let payload: [RelatedVideoPayload] = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .recommend,
            signing: .none
        )

        return payload.compactMap { item -> VideoCardItem? in
            let aid = item.aid ?? 0
            let itemBvid = BiliIdConverter.resolveBvid(bvid: item.bvid ?? "", aid: aid)
            guard !itemBvid.isEmpty || aid > 0 else { return nil }
            return VideoCardItem(
                bvid: itemBvid,
                aid: aid,
                cid: item.cid ?? 0,
                title: item.title ?? "",
                pic: item.pic ?? "",
                duration: item.duration ?? 0,
                pubdate: item.pubdate ?? 0,
                owner: item.owner ?? VideoOwner(),
                stat: item.stat ?? VideoStat()
            )
        }
    }

    public func fetchPlayURL(
        bvid: String,
        cid: Int64,
        qn: Int = 80,
        tryLook: Bool = true,
        epId: Int64 = 0,
        seasonId: Int64 = 0,
        aid: Int64 = 0
    ) async throws -> PlayStreamInfo {
        let resolvedBvid = BiliIdConverter.resolveBvid(bvid: bvid, aid: aid)
        if epId > 0 {
            do {
                return try await fetchPgcPlayURL(
                    epId: epId,
                    seasonId: seasonId,
                    cid: cid,
                    qn: qn,
                    tryLook: tryLook
                )
            } catch {
                if resolvedBvid.isEmpty && aid <= 0 {
                    throw error
                }
            }
        }

        return try await fetchUgcPlayURL(
            bvid: resolvedBvid,
            aid: aid,
            cid: cid,
            qn: qn,
            tryLook: tryLook
        )
    }

    private func fetchUgcPlayURL(
        bvid: String,
        aid: Int64 = 0,
        cid: Int64,
        qn: Int,
        tryLook: Bool
    ) async throws -> PlayStreamInfo {
        guard let url = URL(string: "\(BiliHost.api)/x/player/wbi/playurl") else {
            throw BiliAPIError.invalidURL
        }

        let resolvedBvid = BiliIdConverter.resolveBvid(bvid: bvid, aid: aid)
        let resolvedAid = BiliIdConverter.resolveAid(bvid: resolvedBvid, aid: aid)
        var queryItems: [SignedQueryItem] = []
        if resolvedAid > 0 {
            queryItems.append(SignedQueryItem(name: "avid", value: String(resolvedAid)))
        }
        if !resolvedBvid.isEmpty {
            queryItems.append(SignedQueryItem(name: "bvid", value: resolvedBvid))
        }
        queryItems.append(contentsOf: [
            SignedQueryItem(name: "cid", value: String(cid)),
            SignedQueryItem(name: "qn", value: String(qn)),
            SignedQueryItem(name: "fnval", value: "4048"),
            SignedQueryItem(name: "fourk", value: "1"),
            SignedQueryItem(name: "fnver", value: "0"),
            SignedQueryItem(name: "gaia_source", value: "pre-load"),
            SignedQueryItem(name: "isGaiaAvoided", value: "true"),
            SignedQueryItem(name: "web_location", value: "1315873"),
        ])
        queryItems.append(contentsOf: Self.dmImgQueryItems())

        let isLoggedIn = try await client.router.hasLoggedInCredentials(for: .video)
        if !isLoggedIn && tryLook {
            queryItems.append(SignedQueryItem(name: "try_look", value: "1"))
        }

        let payload: PlayURLPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .video,
            signing: .wbi
        )

        return payload.toPlayStreamInfo(fallbackQN: qn)
    }

    public func fetchPgcPlayURL(
        epId: Int64,
        seasonId: Int64 = 0,
        cid: Int64 = 0,
        qn: Int = 80,
        tryLook: Bool = true
    ) async throws -> PlayStreamInfo {
        guard let v2URL = URL(string: "\(BiliHost.api)/pgc/player/web/v2/playurl") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems: [SignedQueryItem] = [
            SignedQueryItem(name: "ep_id", value: String(epId)),
            SignedQueryItem(name: "qn", value: String(qn)),
            SignedQueryItem(name: "fnval", value: "4048"),
            SignedQueryItem(name: "fourk", value: "1"),
            SignedQueryItem(name: "fnver", value: "0"),
            SignedQueryItem(name: "gaia_source", value: "pre-load"),
            SignedQueryItem(name: "isGaiaAvoided", value: "true"),
            SignedQueryItem(name: "web_location", value: "1315873"),
            SignedQueryItem(name: "biz_type", value: "1"),
            SignedQueryItem(name: "scene", value: "normal"),
            SignedQueryItem(name: "from_client", value: "BROWSER"),
            SignedQueryItem(name: "drm_tech_type", value: "0"),
            SignedQueryItem(name: "app_id", value: "100"),
        ] + Self.dmImgQueryItems()

        if seasonId > 0 {
            queryItems.append(SignedQueryItem(name: "season_id", value: String(seasonId)))
        }
        if cid > 0 {
            queryItems.append(SignedQueryItem(name: "cid", value: String(cid)))
        }
        let isLoggedIn = try await client.router.hasLoggedInCredentials(for: .video)
        if !isLoggedIn && tryLook {
            queryItems.append(SignedQueryItem(name: "try_look", value: "1"))
        }

        let headers = [
            "Origin": BiliHost.web,
            "Referer": "\(BiliHost.web)/bangumi/play/ep\(epId)",
        ]

        let (v2Data, _) = try await client.sendRaw(
            url: v2URL,
            method: .get,
            queryItems: queryItems,
            headers: headers,
            role: .video,
            signing: .wbi
        )

        if let v2Envelope = try? JSONDecoder().decode(PgcPlayURLV2Envelope.self, from: v2Data),
           v2Envelope.code == 0 {
            let body = v2Envelope.data ?? v2Envelope.result
            let isDrm = body?.arc?.isDrm ?? false
            if !isDrm, let videoInfo = body?.videoInfo,
               (videoInfo.dash?.video?.isEmpty == false || videoInfo.durl?.isEmpty == false) {
                return videoInfo.toPlayStreamInfo(
                    fallbackQN: qn,
                    overrideLastPlayTimeMs: body?.watchProgress?.resolvedMs,
                    overrideClipInfoList: body?.resolvedClipInfoList
                )
            }
        }

        // DRM or v2 fallback: /pgc/player/web/playurl
        guard let v1URL = URL(string: "\(BiliHost.api)/pgc/player/web/playurl") else {
            throw BiliAPIError.invalidURL
        }
        var v1Items: [SignedQueryItem] = [
            SignedQueryItem(name: "ep_id", value: String(epId)),
            SignedQueryItem(name: "qn", value: String(qn)),
            SignedQueryItem(name: "fnval", value: "4048"),
            SignedQueryItem(name: "fourk", value: "1"),
            SignedQueryItem(name: "fnver", value: "0"),
            SignedQueryItem(name: "support_multi_audio", value: "true"),
        ]
        if cid > 0 {
            v1Items.append(SignedQueryItem(name: "cid", value: String(cid)))
        }
        if !isLoggedIn && tryLook {
            v1Items.append(SignedQueryItem(name: "try_look", value: "1"))
        }

        let (v1Data, _) = try await client.sendRaw(
            url: v1URL,
            method: .get,
            queryItems: v1Items,
            headers: headers,
            role: .video,
            signing: .none
        )

        let v1Envelope = try JSONDecoder().decode(PgcPlayURLV1Envelope.self, from: v1Data)
        guard v1Envelope.code == 0, let resolved = v1Envelope.result?.resolvedPayload else {
            throw BiliAPIError.apiError(
                code: v1Envelope.code,
                message: v1Envelope.message ?? "番剧播放地址解析失败（可能需要大会员或受地区/DRM 限制）"
            )
        }
        return resolved.toPlayStreamInfo(
            fallbackQN: qn,
            overrideLastPlayTimeMs: v1Envelope.result?.resolvedLastPlayTimeMs,
            overrideClipInfoList: v1Envelope.result?.resolvedClipInfoList
        )
    }

    /// Fetches a single-file muxed MP4 (`durl`) stream URL suitable for DLNA / AirPlay TV casting.
    public func fetchCastableStreamURL(
        bvid: String,
        cid: Int64,
        qn: Int = 80
    ) async throws -> String? {
        guard !bvid.isEmpty, cid > 0 else { return nil }
        guard let url = URL(string: "\(BiliHost.api)/x/player/wbi/playurl") else {
            throw BiliAPIError.invalidURL
        }

        let queryItems = [
            SignedQueryItem(name: "bvid", value: bvid),
            SignedQueryItem(name: "cid", value: String(cid)),
            SignedQueryItem(name: "qn", value: String(qn)),
            SignedQueryItem(name: "fnval", value: "1"),
            SignedQueryItem(name: "fnver", value: "0"),
            SignedQueryItem(name: "platform", value: "html5"),
            SignedQueryItem(name: "high_quality", value: "1"),
        ]

        let payload: PlayURLPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .video,
            signing: .wbi
        )

        return payload.toPlayStreamInfo(fallbackQN: qn).durl.first?.url
    }

    public func fetchRelation(bvid: String) async throws -> VideoRelationStatus {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/archive/relation") else {
            throw BiliAPIError.invalidURL
        }

        struct RelationPayload: Decodable, Sendable {
            let like: Bool?
            let coin: Int?
            let favorite: Bool?
        }

        let payload: RelationPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "bvid", value: bvid)],
            role: .main,
            signing: .none
        )

        return VideoRelationStatus(
            liked: payload.like ?? false,
            coinCount: payload.coin ?? 0,
            favorited: payload.favorite ?? false
        )
    }

    public func setLike(bvid: String, like: Bool) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/archive/like") else {
            throw BiliAPIError.invalidURL
        }

        let likeFlag = like ? "1" : "2"
        let formBody = "bvid=\(BiliCrypto.rfc3986Encode(bvid))&like=\(likeFlag)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": BiliHost.web,
                "Referer": "\(BiliHost.web)/video/\(bvid)/",
            ],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )

        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func tripleAction(bvid: String) async throws -> TripleActionResult {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/archive/like/triple") else {
            throw BiliAPIError.invalidURL
        }

        struct TriplePayload: Decodable, Sendable {
            let like: Bool?
            let coin: Bool?
            let fav: Bool?
        }

        let formBody = [
            "bvid=\(BiliCrypto.rfc3986Encode(bvid))",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
            "source=web_normal",
            "eab_x=2",
            "ramval=0",
            "ga=1",
        ].joined(separator: "&")

        let payload: TriplePayload = try await client.request(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": BiliHost.web,
                "Referer": "\(BiliHost.web)/video/\(bvid)/",
            ],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )

        return TripleActionResult(
            liked: payload.like ?? false,
            coined: payload.coin ?? false,
            favorited: payload.fav ?? false
        )
    }

    public func addCoin(bvid: String, multiply: Int = 1, selectLike: Bool = false) async throws {
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/coin/add") else {
            throw BiliAPIError.invalidURL
        }

        let clampedMultiply = min(2, max(1, multiply))
        let likeFlag = selectLike ? "1" : "0"
        let formBody = [
            "bvid=\(BiliCrypto.rfc3986Encode(bvid))",
            "multiply=\(clampedMultiply)",
            "select_like=\(likeFlag)",
            "cross_domain=true",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ].joined(separator: "&")

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": BiliHost.web,
                "Referer": "\(BiliHost.web)/video/\(bvid)/",
            ],
            body: Data(formBody.utf8),
            role: .main,
            signing: .none
        )

        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func fetchPlaybackProgress(bvid: String, cid: Int64) async throws -> VideoPlaybackProgress {
        guard (try? await client.router.hasLoggedInCredentials(for: .heartbeat)) == true else {
            return VideoPlaybackProgress()
        }

        guard let url = URL(string: "\(BiliHost.api)/x/player/wbi/v2") else {
            throw BiliAPIError.invalidURL
        }

        struct PlayerV2Payload: Decodable, Sendable {
            let lastPlayTime: Int64?
            let lastPlayCid: Int64?

            private enum CodingKeys: String, CodingKey {
                case lastPlayTime = "last_play_time"
                case lastPlayCid = "last_play_cid"
            }
        }

        let payload: PlayerV2Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "bvid", value: bvid),
                SignedQueryItem(name: "cid", value: String(cid)),
            ],
            role: .heartbeat,
            signing: .wbi
        )

        return VideoPlaybackProgress(
            lastPlayTimeMs: payload.lastPlayTime ?? 0,
            lastPlayCid: payload.lastPlayCid ?? 0
        )
    }

    public func reportHeartbeat(
        aid: Int64,
        cid: Int64,
        playedTime: Int,
        playType: Int = 0,
        bvid: String = "",
        epId: Int64 = 0,
        seasonId: Int64 = 0,
        pgcType: Int = 0
    ) async throws {
        guard let creds = try await client.router.resolvedCredentials(for: .heartbeat),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        guard let url = URL(string: "\(BiliHost.api)/x/click-interface/web/heartbeat") else {
            throw BiliAPIError.invalidURL
        }

        let isPgc = epId > 0 || seasonId > 0
        let videoType = isPgc ? 4 : 3
        let reportedPlayedTime = playedTime < 0 ? -1 : playedTime
        let reportedRealtime = max(0, playedTime)

        var fields: [String] = []
        if !bvid.isEmpty {
            fields.append("bvid=\(BiliCrypto.rfc3986Encode(bvid))")
        }
        if aid > 0 {
            fields.append("aid=\(aid)")
        }
        fields.append("cid=\(cid)")
        if epId > 0 {
            fields.append("epid=\(epId)")
        }
        if seasonId > 0 {
            fields.append("sid=\(seasonId)")
        }
        fields.append("type=\(videoType)")
        if isPgc && pgcType > 0 {
            fields.append("sub_type=\(pgcType)")
        }
        fields.append("played_time=\(reportedPlayedTime)")
        fields.append("realtime=\(reportedRealtime)")
        fields.append("play_type=\(playType)")
        fields.append("dt=2")
        fields.append("csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))")
        let formBody = fields.joined(separator: "&")

        let referer: String = {
            if epId > 0 {
                return "\(BiliHost.web)/bangumi/play/ep\(epId)"
            }
            if !bvid.isEmpty {
                return "\(BiliHost.web)/video/\(bvid)/"
            }
            return "\(BiliHost.web)/"
        }()

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": BiliHost.web,
                "Referer": referer,
            ],
            body: Data(formBody.utf8),
            role: .heartbeat,
            signing: .none
        )

        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func reportHistory(aid: Int64, type: Int) async throws {
        guard aid > 0 else { return }
        guard let creds = try await client.router.resolvedCredentials(for: .heartbeat),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            return
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/history/report") else {
            throw BiliAPIError.invalidURL
        }
        let formBody = "aid=\(aid)&type=\(type)&csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))"
        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": BiliHost.web,
                "Referer": "\(BiliHost.web)/",
            ],
            body: Data(formBody.utf8),
            role: .heartbeat,
            signing: .none
        )
        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }
    }

    public func fetchVideoshot(bvid: String, cid: Int64) async throws -> VideoShotInfo {
        guard let url = URL(string: "\(BiliHost.api)/x/player/videoshot") else {
            throw BiliAPIError.invalidURL
        }

        struct VideoShotPayload: Decodable, Sendable {
            let pvdata: String?
            let imgXLen: Int?
            let imgYLen: Int?
            let imgXSize: Int?
            let imgYSize: Int?
            let image: [String]?
            let index: [Int]?

            private enum CodingKeys: String, CodingKey {
                case pvdata
                case imgXLen = "img_x_len"
                case imgYLen = "img_y_len"
                case imgXSize = "img_x_size"
                case imgYSize = "img_y_size"
                case image
                case index
            }
        }

        let payload: VideoShotPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "bvid", value: bvid),
                SignedQueryItem(name: "cid", value: String(cid)),
                SignedQueryItem(name: "index", value: "1"),
            ],
            role: .video,
            signing: .none
        )

        return VideoShotInfo(
            pvdata: payload.pvdata ?? "",
            imgXLen: payload.imgXLen ?? 10,
            imgYLen: payload.imgYLen ?? 10,
            imgXSize: payload.imgXSize ?? 160,
            imgYSize: payload.imgYSize ?? 90,
            images: payload.image ?? [],
            indices: payload.index ?? []
        )
    }

    public func fetchVideoTags(bvid: String, aid: Int64 = 0) async throws -> [VideoTag] {
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/view/detail/tag") else {
            throw BiliAPIError.invalidURL
        }

        struct TagPayload: Decodable, Sendable {
            let tagId: Int64?
            let tagName: String?
            let tagType: String?

            private enum CodingKeys: String, CodingKey {
                case tagId = "tag_id"
                case tagName = "tag_name"
                case tagType = "tag_type"
            }
        }

        var queryItems: [SignedQueryItem] = []
        if !bvid.isEmpty {
            queryItems.append(SignedQueryItem(name: "bvid", value: bvid))
        }
        if aid > 0 {
            queryItems.append(SignedQueryItem(name: "aid", value: String(aid)))
        }
        guard !queryItems.isEmpty else { return [] }

        let payload: [TagPayload] = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .none
        )

        return payload.compactMap { raw in
            guard let name = raw.tagName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else {
                return nil
            }
            return VideoTag(
                tagId: raw.tagId ?? Int64(abs(name.hashValue)),
                tagName: name,
                tagType: raw.tagType ?? ""
            )
        }
    }

    public func fetchHighEnergyCurve(aid: Int64, bvid: String, cid: Int64) async throws -> HighEnergyCurve {
        guard cid > 0 else { return HighEnergyCurve() }
        var components = URLComponents(string: "https://bvc.bilivideo.com/pbp/data")
        components?.queryItems = [
            URLQueryItem(name: "aid", value: String(aid)),
            URLQueryItem(name: "bvid", value: bvid),
            URLQueryItem(name: "cid", value: String(cid)),
            URLQueryItem(name: "r", value: "loader"),
        ]
        guard let url = components?.url else {
            throw BiliAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(BiliHost.web, forHTTPHeaderField: "Origin")
        request.setValue("\(BiliHost.web)/video/\(bvid)", forHTTPHeaderField: "Referer")

        let (data, _) = try await client.performRawRequest(request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return HighEnergyCurve()
        }

        let targetDict: [String: Any]
        if let modules = json["modules"] as? [[String: Any]],
           let first = modules.first,
           let params = first["params"] as? [String: Any],
           let nestedData = params["data"] as? [String: Any] {
            targetDict = nestedData
        } else {
            targetDict = json
        }

        let stepSec: Double
        if let intStep = targetDict["step_sec"] as? Int {
            stepSec = Double(intStep)
        } else if let doubleStep = targetDict["step_sec"] as? Double {
            stepSec = doubleStep
        } else {
            stepSec = 0
        }

        let events = targetDict["events"] as? [String: Any]
        let rawList = events?["default"] as? [Any] ?? []
        let values: [Double] = rawList.compactMap { item in
            if let d = item as? Double { return d }
            if let i = item as? Int { return Double(i) }
            return nil
        }

        guard stepSec > 0, values.count >= 2 else {
            return HighEnergyCurve()
        }
        return HighEnergyCurve(stepSeconds: stepSec, values: values)
    }
}
