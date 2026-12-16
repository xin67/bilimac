import Foundation

// MARK: - 实时在看人数（/x/player/online/total）

public struct OnlineWatchingInfo: Sendable, Equatable {
    public let total: String
    public let count: String

    public init(total: String, count: String = "") {
        self.total = total
        self.count = count
    }
}

// MARK: - 视频争议 / 警告信息

public struct VideoArgueInfo: Sendable, Equatable {
    public let message: String
    public let link: String
    public let type: Int

    public init(message: String, link: String = "", type: Int = 0) {
        self.message = message
        self.link = link
        self.type = type
    }
}

// MARK: - 互动视频分支节点（/x/stein/edgeinfo_v2）

public struct InteractiveEdgeOption: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let cid: Int64
    public let title: String
    public let isDefault: Bool

    public init(id: Int64, cid: Int64, title: String, isDefault: Bool = false) {
        self.id = id
        self.cid = cid
        self.title = title
        self.isDefault = isDefault
    }
}

public struct InteractiveGraphMetadata: Sendable, Equatable {
    public let graphVersion: Int64
    public let currentNodeId: Int64

    public init(graphVersion: Int64, currentNodeId: Int64 = 1) {
        self.graphVersion = graphVersion
        self.currentNodeId = currentNodeId > 0 ? currentNodeId : 1
    }
}

public struct InteractiveEdgeInfo: Sendable, Equatable {
    public let title: String
    public let edgeId: Int64
    public let graphVersion: Int64
    public let choices: [InteractiveEdgeOption]
    public let durationSeconds: Double

    public init(
        title: String,
        edgeId: Int64,
        graphVersion: Int64,
        choices: [InteractiveEdgeOption],
        durationSeconds: Double = 10
    ) {
        self.title = title
        self.edgeId = edgeId
        self.graphVersion = graphVersion
        self.choices = choices
        self.durationSeconds = durationSeconds
    }
}

// MARK: - 弹幕防挡蒙版元数据

public struct DanmakuMaskMetadata: Sendable, Equatable {
    public let cid: Int64
    public let maskURL: String
    public let fps: Int
    public let plat: Int

    public init(cid: Int64, maskURL: String, fps: Int = 10, plat: Int = 0) {
        self.cid = cid
        self.maskURL = maskURL
        self.fps = fps
        self.plat = plat
    }
}

// MARK: - libmpv 音量均衡与高级调优配置

public enum MpvLoudnormMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off = "关闭"
    case server = "跟随服务端参数"
    case custom = "自定义参数"

    public var id: String { rawValue }
}

public enum MpvHwdecMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoSafe = "auto-safe"
    case videotape = "videotoolbox"
    case videotapeCopy = "videotoolbox-copy"
    case no = "no"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .autoSafe: return "自动安全 (auto-safe)"
        case .videotape: return "VideoToolbox 直出"
        case .videotapeCopy: return "VideoToolbox 拷贝"
        case .no: return "软件解码 (no)"
        }
    }
}

public struct MpvAdvancedConfig: Codable, Sendable, Equatable {
    public var loudnormMode: MpvLoudnormMode
    public var customLoudnormParams: String
    public var maxVolumePercent: Int
    public var videoBufferMB: Int
    public var videoBufferSeconds: Int
    public var liveBufferMB: Int
    public var liveBufferSeconds: Int
    public var videoSync: String
    public var autosync: Int
    public var hwdecMode: MpvHwdecMode

    public init(
        loudnormMode: MpvLoudnormMode = .off,
        customLoudnormParams: String = "I=-16:TP=-1.5:LRA=11",
        maxVolumePercent: Int = 100,
        videoBufferMB: Int = 32,
        videoBufferSeconds: Int = 60,
        liveBufferMB: Int = 16,
        liveBufferSeconds: Int = 20,
        videoSync: String = "audio",
        autosync: Int = 30,
        hwdecMode: MpvHwdecMode = .autoSafe
    ) {
        self.loudnormMode = loudnormMode
        self.customLoudnormParams = customLoudnormParams
        self.maxVolumePercent = maxVolumePercent
        self.videoBufferMB = videoBufferMB
        self.videoBufferSeconds = videoBufferSeconds
        self.liveBufferMB = liveBufferMB
        self.liveBufferSeconds = liveBufferSeconds
        self.videoSync = videoSync
        self.autosync = autosync
        self.hwdecMode = hwdecMode
    }
}

// MARK: - PlayerM22Service

public struct PlayerM22Service: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    /// 获取实时同时在看人数（/x/player/online/total）
    public func fetchOnlineWatching(bvid: String, cid: Int64) async throws -> OnlineWatchingInfo {
        guard !bvid.isEmpty, cid > 0 else {
            return OnlineWatchingInfo(total: "")
        }
        guard let url = URL(string: "\(BiliHost.api)/x/player/online/total") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            let total: String?
            let count: String?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "bvid", value: bvid),
                SignedQueryItem(name: "cid", value: String(cid)),
            ],
            role: .anonymous,
            signing: .none
        )
        return OnlineWatchingInfo(
            total: payload.total ?? "",
            count: payload.count ?? ""
        )
    }

    /// 获取视频争议 / 警告信息（从 /x/web-interface/view 提取 argue_info）
    public func fetchVideoArgueInfo(bvid: String) async throws -> VideoArgueInfo? {
        guard !bvid.isEmpty else { return nil }
        guard let url = URL(string: "\(BiliHost.api)/x/web-interface/view") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Argue: Decodable, Sendable {
                let argueMsg: String?
                let argueLink: String?
                let argueType: Int?

                private enum CodingKeys: String, CodingKey {
                    case argueMsg = "argue_msg"
                    case argueLink = "argue_link"
                    case argueType = "argue_type"
                }
            }
            let argueInfo: Argue?

            private enum CodingKeys: String, CodingKey {
                case argueInfo = "argue_info"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [SignedQueryItem(name: "bvid", value: bvid)],
            role: .anonymous,
            signing: .none
        )
        guard let msg = payload.argueInfo?.argueMsg?.trimmingCharacters(in: .whitespacesAndNewlines),
              !msg.isEmpty else {
            return nil
        }
        return VideoArgueInfo(
            message: msg,
            link: payload.argueInfo?.argueLink ?? "",
            type: payload.argueInfo?.argueType ?? 0
        )
    }

    /// 获取互动视频的 graph_version 与当前节点 ID（/x/player/wbi/v2 -> interaction）
    public func fetchInteractiveGraphMetadata(
        bvid: String,
        cid: Int64
    ) async throws -> InteractiveGraphMetadata? {
        guard !bvid.isEmpty, cid > 0 else { return nil }
        guard let url = URL(string: "\(BiliHost.api)/x/player/wbi/v2") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct HistoryNode: Decodable, Sendable {
                let nodeId: Int64?

                private enum CodingKeys: String, CodingKey {
                    case nodeId = "node_id"
                }
            }
            struct Interaction: Decodable, Sendable {
                let graphVersion: Int64?
                let historyNode: HistoryNode?

                private enum CodingKeys: String, CodingKey {
                    case graphVersion = "graph_version"
                    case historyNode = "history_node"
                }
            }
            let interaction: Interaction?
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "bvid", value: bvid),
                SignedQueryItem(name: "cid", value: String(cid)),
            ],
            role: .main,
            signing: .wbi
        )
        guard let graphVersion = payload.interaction?.graphVersion, graphVersion > 0 else {
            return nil
        }
        return InteractiveGraphMetadata(
            graphVersion: graphVersion,
            currentNodeId: payload.interaction?.historyNode?.nodeId ?? 1
        )
    }

    /// 获取互动视频分支节点选项（/x/stein/edgeinfo_v2）
    public func fetchInteractiveEdgeInfo(
        bvid: String,
        graphVersion: Int64,
        edgeId: Int64 = 1
    ) async throws -> InteractiveEdgeInfo? {
        guard !bvid.isEmpty, graphVersion > 0 else { return nil }
        guard let url = URL(string: "\(BiliHost.api)/x/stein/edgeinfo_v2") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Choice: Decodable, Sendable {
                let id: Int64?
                let cid: Int64?
                let option: String?
                let isDefault: Int?

                private enum CodingKeys: String, CodingKey {
                    case id, cid, option
                    case isDefault = "is_default"
                }
            }
            struct Question: Decodable, Sendable {
                let duration: Int?
                let choices: [Choice]?
            }
            struct Edges: Decodable, Sendable {
                let questions: [Question]?
            }
            let title: String?
            let edgeId: Int64?
            let edges: Edges?

            private enum CodingKeys: String, CodingKey {
                case title
                case edgeId = "edge_id"
                case edges
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "bvid", value: bvid),
                SignedQueryItem(name: "graph_version", value: String(graphVersion)),
                SignedQueryItem(name: "edge_id", value: String(edgeId)),
            ],
            role: .main,
            signing: .wbi
        )
        guard let firstQuestion = payload.edges?.questions?.first,
              let rawChoices = firstQuestion.choices, !rawChoices.isEmpty else {
            return nil
        }
        let options = rawChoices.compactMap { item -> InteractiveEdgeOption? in
            guard let id = item.id, let cid = item.cid else { return nil }
            return InteractiveEdgeOption(
                id: id,
                cid: cid,
                title: item.option ?? "继续剧情",
                isDefault: (item.isDefault ?? 0) == 1
            )
        }
        guard !options.isEmpty else { return nil }
        return InteractiveEdgeInfo(
            title: payload.title ?? "剧情分支",
            edgeId: payload.edgeId ?? edgeId,
            graphVersion: graphVersion,
            choices: options,
            durationSeconds: Double(max(3, (firstQuestion.duration ?? 10000) / 1000))
        )
    }

    /// 获取弹幕防挡蒙版元数据（/x/player/wbi/v2 -> dm_mask）
    public func fetchDanmakuMaskMetadata(bvid: String, cid: Int64) async throws -> DanmakuMaskMetadata? {
        guard !bvid.isEmpty, cid > 0 else { return nil }
        guard let url = URL(string: "\(BiliHost.api)/x/player/wbi/v2") else {
            throw BiliAPIError.invalidURL
        }
        struct Payload: Decodable, Sendable {
            struct Mask: Decodable, Sendable {
                let cid: Int64?
                let plat: Int?
                let fps: Int?
                let maskUrl: String?

                private enum CodingKeys: String, CodingKey {
                    case cid, plat, fps
                    case maskUrl = "mask_url"
                }
            }
            let dmMask: Mask?

            private enum CodingKeys: String, CodingKey {
                case dmMask = "dm_mask"
            }
        }
        let payload: Payload = try await client.request(
            url: url,
            method: .get,
            queryItems: [
                SignedQueryItem(name: "bvid", value: bvid),
                SignedQueryItem(name: "cid", value: String(cid)),
            ],
            role: .main,
            signing: .wbi
        )
        guard let rawURL = payload.dmMask?.maskUrl, !rawURL.isEmpty else { return nil }
        let normalized = rawURL.hasPrefix("//") ? "https:\(rawURL)" : rawURL
        return DanmakuMaskMetadata(
            cid: payload.dmMask?.cid ?? cid,
            maskURL: normalized,
            fps: payload.dmMask?.fps ?? 10,
            plat: payload.dmMask?.plat ?? 0
        )
    }
}
