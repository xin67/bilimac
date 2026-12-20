import Foundation

public struct AccountToolsService: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func fetchFollowings(mid: Int64, page: Int = 1, pageSize: Int = 30) async throws -> RelationUserPage {
        try await fetchRelationUsers(
            endpoint: "\(BiliHost.api)/x/relation/followings",
            mid: mid,
            page: page,
            pageSize: pageSize
        )
    }

    public func fetchFollowers(mid: Int64, page: Int = 1, pageSize: Int = 30) async throws -> RelationUserPage {
        try await fetchRelationUsers(
            endpoint: "\(BiliHost.api)/x/relation/followers",
            mid: mid,
            page: page,
            pageSize: pageSize
        )
    }

    private func fetchRelationUsers(
        endpoint: String,
        mid: Int64,
        page: Int,
        pageSize: Int
    ) async throws -> RelationUserPage {
        guard mid > 0 else {
            return RelationUserPage(items: [], total: 0, hasMore: false)
        }
        guard let url = URL(string: endpoint) else {
            throw BiliAPIError.invalidURL
        }

        struct RelationListPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let mid: Int64
                let uname: String?
                let face: String?
                let sign: String?
                let mtime: Int64?
                let attribute: Int?
            }

            let list: [Entry]?
            let total: Int?
        }

        let payload: RelationListPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "vmid", value: String(mid)),
                SignedQueryItem(name: "pn", value: String(max(1, page))),
                SignedQueryItem(name: "ps", value: String(max(1, pageSize))),
            ],
            role: .main,
            signing: .none
        )

        let items = (payload.list ?? []).map { entry in
            RelationUserItem(
                mid: entry.mid,
                uname: entry.uname ?? "UID \(entry.mid)",
                face: entry.face ?? "",
                sign: entry.sign ?? "",
                mtime: entry.mtime ?? 0,
                isMutual: (entry.attribute ?? 0) == 6
            )
        }
        let total = payload.total ?? items.count
        return RelationUserPage(
            items: items,
            total: total,
            hasMore: page * pageSize < total && !items.isEmpty
        )
    }

    public func fetchFansMedals(page: Int = 1, pageSize: Int = 30) async throws -> [FansMedalItem] {
        guard let url = URL(string: "\(BiliHost.live)/xlive/app-ucenter/v1/fansMedal/panel") else {
            throw BiliAPIError.invalidURL
        }

        struct MedalPanelPayload: Decodable, Sendable {
            struct Item: Decodable, Sendable {
                struct Medal: Decodable, Sendable {
                    let medalId: Int64?
                    let medalName: String?
                    let level: Int?
                    let targetId: Int64?
                    let isLighted: Int?
                    let wearingStatus: Int?
                    let intimacy: Int64?
                    let nextIntimacy: Int64?

                    private enum CodingKeys: String, CodingKey {
                        case medalId = "medal_id"
                        case medalName = "medal_name"
                        case level
                        case targetId = "target_id"
                        case isLighted = "is_lighted"
                        case wearingStatus = "wearing_status"
                        case intimacy
                        case nextIntimacy = "next_intimacy"
                    }
                }
                struct AnchorInfo: Decodable, Sendable {
                    let nickName: String?

                    private enum CodingKeys: String, CodingKey {
                        case nickName = "nick_name"
                    }
                }

                let medal: Medal?
                let anchorInfo: AnchorInfo?

                private enum CodingKeys: String, CodingKey {
                    case medal
                    case anchorInfo = "anchor_info"
                }
            }

            let list: [Item]?
            let specialList: [Item]?

            private enum CodingKeys: String, CodingKey {
                case list
                case specialList = "special_list"
            }
        }

        let payload: MedalPanelPayload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "page", value: String(max(1, page))),
                SignedQueryItem(name: "page_size", value: String(max(1, pageSize))),
            ],
            role: .main,
            signing: .none
        )

        let combined = (payload.specialList ?? []) + (payload.list ?? [])
        var seen = Set<Int64>()
        return combined.compactMap { entry -> FansMedalItem? in
            guard let medal = entry.medal,
                  let medalId = medal.medalId,
                  medalId > 0,
                  seen.insert(medalId).inserted else { return nil }
            return FansMedalItem(
                medalId: medalId,
                medalName: medal.medalName ?? "勋章",
                level: medal.level ?? 1,
                targetName: entry.anchorInfo?.nickName ?? "",
                targetMid: medal.targetId ?? 0,
                isLighted: (medal.isLighted ?? 1) == 1,
                isWearing: (medal.wearingStatus ?? 0) == 1,
                intimacy: medal.intimacy ?? 0,
                nextIntimacy: medal.nextIntimacy ?? 0
            )
        }
    }

    public func fetchCoinLogs() async throws -> [AccountLogEntry] {
        guard let url = URL(string: "\(BiliHost.api)/x/member/web/coin/log") else {
            throw BiliAPIError.invalidURL
        }

        struct CoinLogPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let time: String?
                let delta: Double?
                let reason: String?
            }
            let list: [Entry]?
        }

        let payload: CoinLogPayload = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )

        return (payload.list ?? []).enumerated().map { idx, entry in
            let delta = entry.delta ?? 0
            let sign = delta > 0 ? "+" : ""
            return AccountLogEntry(
                id: "coin_\(idx)_\(entry.time ?? "")",
                time: entry.time ?? "",
                deltaText: "\(sign)\(delta == floor(delta) ? String(Int(delta)) : String(format: "%.1f", delta)) 币",
                reason: entry.reason ?? ""
            )
        }
    }

    public func fetchExpLogs() async throws -> [AccountLogEntry] {
        guard let url = URL(string: "\(BiliHost.api)/x/member/web/exp/log") else {
            throw BiliAPIError.invalidURL
        }

        struct ExpLogPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let time: String?
                let delta: Int?
                let reason: String?
            }
            let list: [Entry]?
        }

        let payload: ExpLogPayload = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )

        return (payload.list ?? []).enumerated().map { idx, entry in
            let delta = entry.delta ?? 0
            return AccountLogEntry(
                id: "exp_\(idx)_\(entry.time ?? "")",
                time: entry.time ?? "",
                deltaText: "\(delta > 0 ? "+" : "")\(delta) 经验",
                reason: entry.reason ?? ""
            )
        }
    }

    public func fetchLoginLogs() async throws -> [LoginLogEntry] {
        guard let url = URL(string: "\(BiliHost.api)/x/member/web/login/log") else {
            throw BiliAPIError.invalidURL
        }

        struct LoginLogPayload: Decodable, Sendable {
            struct Entry: Decodable, Sendable {
                let timeAt: String?
                let ip: String?
                let geo: String?
                let type: String?

                private enum CodingKeys: String, CodingKey {
                    case timeAt = "time_at"
                    case ip
                    case geo
                    case type
                }
            }
            let list: [Entry]?
        }

        let payload: LoginLogPayload = try await client.request(
            url: url,
            method: .get,
            role: .main,
            signing: .none
        )

        return (payload.list ?? []).enumerated().map { idx, entry in
            LoginLogEntry(
                id: "login_\(idx)_\(entry.timeAt ?? "")",
                time: entry.timeAt ?? "",
                ip: entry.ip ?? "",
                geo: entry.geo ?? "",
                deviceType: entry.type ?? "设备"
            )
        }
    }
}
