import Foundation

private struct PlayerV2ExtrasPayload: Decodable, Sendable {
    struct SubtitleContainer: Decodable, Sendable {
        struct Track: Decodable, Sendable {
            let idStr: String?
            let id: Int64?
            let lan: String?
            let lanDoc: String?
            let subtitleUrl: String?
            let aiType: Int?

            private enum CodingKeys: String, CodingKey {
                case idStr = "id_str"
                case id
                case lan
                case lanDoc = "lan_doc"
                case subtitleUrl = "subtitle_url"
                case aiType = "ai_type"
            }
        }

        let subtitles: [Track]?
    }

    struct ViewPointRaw: Decodable, Sendable {
        let content: String?
        let from: Double?
        let to: Double?
        let imgUrl: String?

        private enum CodingKeys: String, CodingKey {
            case content
            case from
            case to
            case imgUrl = "imgUrl"
        }
    }

    let subtitle: SubtitleContainer?
    let viewPoints: [ViewPointRaw]?

    private enum CodingKeys: String, CodingKey {
        case subtitle
        case viewPoints = "view_points"
    }
}

private struct SubtitleFilePayload: Decodable, Sendable {
    struct CueRaw: Decodable, Sendable {
        let from: Double?
        let to: Double?
        let content: String?
    }

    let body: [CueRaw]?
}

private struct AIConclusionPayload: Decodable, Sendable {
    struct ModelResult: Decodable, Sendable {
        struct OutlineRaw: Decodable, Sendable {
            struct PartRaw: Decodable, Sendable {
                let timestamp: Double?
                let content: String?
            }

            let title: String?
            let timestamp: Double?
            let partOutline: [PartRaw]?

            private enum CodingKeys: String, CodingKey {
                case title
                case timestamp
                case partOutline = "part_outline"
            }
        }

        let summary: String?
        let outline: [OutlineRaw]?
    }

    let code: Int?
    let modelResult: ModelResult?

    private enum CodingKeys: String, CodingKey {
        case code
        case modelResult = "model_result"
    }
}

public struct PlayerExtrasService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchPlayerV2Extras(bvid: String, cid: Int64) async throws -> PlayerV2Extras {
        guard !bvid.isEmpty, cid > 0 else {
            return PlayerV2Extras()
        }
        guard let url = URL(string: "\(BiliHost.api)/x/player/wbi/v2") else {
            throw BiliAPIError.invalidURL
        }

        let payload: PlayerV2ExtrasPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "bvid", value: bvid),
                SignedQueryItem(name: "cid", value: String(cid)),
            ],
            role: .main,
            signing: .wbi
        )

        let tracks = (payload.subtitle?.subtitles ?? []).compactMap { raw -> SubtitleTrack? in
            guard let subURL = raw.subtitleUrl, !subURL.isEmpty else { return nil }
            let id = raw.idStr ?? String(raw.id ?? Int64(abs(subURL.hashValue)))
            let lan = raw.lan ?? "zh"
            let doc = raw.lanDoc ?? lan
            let isAI = (raw.aiType ?? 0) > 0 || lan.hasPrefix("ai-")
            return SubtitleTrack(id: id, lan: lan, lanDoc: doc, subtitleURL: subURL, isAI: isAI)
        }

        let points = (payload.viewPoints ?? []).compactMap { raw -> VideoViewPoint? in
            guard let title = raw.content?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let from = raw.from else {
                return nil
            }
            return VideoViewPoint(
                title: title,
                from: from,
                to: raw.to ?? from,
                imgURL: raw.imgUrl ?? ""
            )
        }

        return PlayerV2Extras(subtitles: tracks, viewPoints: points)
    }

    public func fetchSubtitleCues(urlString: String) async throws -> [SubtitleCue] {
        let normalized = BiliURLNormalizer.normalizeImageURL(urlString)
        guard let url = URL(string: normalized) else {
            throw BiliAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("\(BiliHost.web)/", forHTTPHeaderField: "Referer")

        let (data, _) = try await client.performRawRequest(request)
        let payload = try JSONDecoder().decode(SubtitleFilePayload.self, from: data)
        return (payload.body ?? []).enumerated().compactMap { index, raw in
            guard let content = raw.content?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !content.isEmpty,
                  let from = raw.from,
                  let to = raw.to else {
                return nil
            }
            return SubtitleCue(id: index, from: from, to: to, content: content)
        }
    }

    public func fetchAIConclusion(bvid: String, cid: Int64, upMid: Int64) async throws -> VideoAIConclusion {
        guard !bvid.isEmpty, cid > 0 else {
            return VideoAIConclusion(summary: "")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/view/conclusion/get") else {
            throw BiliAPIError.invalidURL
        }

        var queryItems = [
            SignedQueryItem(name: "bvid", value: bvid),
            SignedQueryItem(name: "cid", value: String(cid)),
        ]
        if upMid > 0 {
            queryItems.append(SignedQueryItem(name: "up_mid", value: String(upMid)))
        }

        let payload: AIConclusionPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: queryItems,
            role: .main,
            signing: .wbi
        )

        let summary = payload.modelResult?.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let outlines = (payload.modelResult?.outline ?? []).map { raw in
            VideoAIConclusion.Outline(
                title: raw.title ?? "",
                timestamp: raw.timestamp ?? 0,
                parts: (raw.partOutline ?? []).compactMap { part in
                    guard let text = part.content?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !text.isEmpty else {
                        return nil
                    }
                    return VideoAIConclusion.PartOutline(
                        timestamp: part.timestamp ?? raw.timestamp ?? 0,
                        content: text
                    )
                }
            )
        }

        return VideoAIConclusion(summary: summary, outlines: outlines)
    }
}
