import Foundation
import BiliWire

public enum DanmakuMode: Sendable, Equatable, Hashable {
    case scroll
    case bottom
    case top
    case reverse
    case other(Int)

    public init(rawMode: Int) {
        switch rawMode {
        case 1, 2, 3:
            self = .scroll
        case 4:
            self = .bottom
        case 5:
            self = .top
        case 6:
            self = .reverse
        default:
            self = .other(rawMode)
        }
    }
}

public struct DanmakuItem: Sendable, Equatable, Hashable, Identifiable {
    public let id: Int64
    public let progressMs: Int
    public let mode: DanmakuMode
    public let fontSize: Int
    public let colorRGB: UInt32
    public let content: String
    public let weight: Int
    public let ctime: Int64
    public let midHash: String
    public let idStr: String
    /// VIP gradual colorful danmaku (protobuf field 24 == 60001, matching PiliPlus DmColorfulType.VipGradualColor)
    public let isColorful: Bool

    public var progressSeconds: Double {
        Double(progressMs) / 1000.0
    }

    public init(
        id: Int64,
        progressMs: Int,
        mode: DanmakuMode,
        fontSize: Int = 25,
        colorRGB: UInt32 = 0xFFFFFF,
        content: String,
        weight: Int = 0,
        ctime: Int64 = 0,
        midHash: String = "",
        idStr: String = "",
        isColorful: Bool = false
    ) {
        self.id = id
        self.progressMs = max(0, progressMs)
        self.mode = mode
        self.fontSize = fontSize > 0 ? fontSize : 25
        self.colorRGB = colorRGB
        self.content = content
        self.weight = weight
        self.ctime = ctime
        self.midHash = midHash
        self.idStr = idStr
        self.isColorful = isColorful
    }
}

public struct DanmakuSegmentPage: Sendable, Equatable {
    public let segmentIndex: Int64
    public let isClosed: Bool
    public let items: [DanmakuItem]

    public init(segmentIndex: Int64, isClosed: Bool, items: [DanmakuItem]) {
        self.segmentIndex = segmentIndex
        self.isClosed = isClosed
        self.items = items
    }
}

public struct DanmakuService: Sendable {
    public static let segmentDurationSeconds: Double = 360

    public static func segmentIndex(for seconds: Double) -> Int64 {
        guard seconds.isFinite else { return 1 }
        let clamped = min(max(0, seconds), 86_400_000.0)
        return max(1, Int64(floor(clamped / segmentDurationSeconds)) + 1)
    }

    public let client: BiliClient
    public let grpcClient: GrpcClient

    public init(client: BiliClient) {
        self.client = client
        self.grpcClient = GrpcClient(client: client)
    }

    public func sendDanmaku(
        aid: Int64,
        cid: Int64,
        message: String,
        progressMs: Int,
        mode: Int = 1,
        colorRGB: UInt32 = 0xFFFFFF,
        fontSize: Int = 25,
        colorful: Bool = false
    ) async throws -> DanmakuItem {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, cid > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "弹幕内容不能为空")
        }
        guard let creds = try await client.router.credentials(for: .main),
              creds.isLoggedIn,
              !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }
        guard let url = URL(string: "\(BiliHost.api)/x/v2/dm/post") else {
            throw BiliAPIError.invalidURL
        }

        let clampedProgress = max(0, progressMs)
        let rnd = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let resolvedColor: UInt32 = colorful ? 0xFFFFFF : (colorRGB & 0x00FF_FFFF)
        var parts = [
            "type=1",
            "oid=\(cid)",
            "msg=\(BiliCrypto.rfc3986Encode(trimmed))",
            "progress=\(clampedProgress)",
            "color=\(resolvedColor)",
            "fontsize=\(fontSize)",
            "pool=0",
            "mode=\(mode)",
            "rnd=\(rnd)",
            "csrf=\(BiliCrypto.rfc3986Encode(creds.csrf))",
        ]
        if colorful {
            parts.append("colorful=60001")
        }
        if aid > 0 {
            parts.append("aid=\(aid)")
        }

        let envelope: BiliEnvelope<EmptyResponseData> = try await client.sendEnvelope(
            url: url,
            method: .post,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Referer": "\(BiliHost.web)/",
            ],
            body: Data(parts.joined(separator: "&").utf8),
            role: .main,
            signing: .none
        )

        guard envelope.code == 0 else {
            throw BiliAPIError.apiError(code: envelope.code, message: envelope.message)
        }

        return DanmakuItem(
            id: rnd,
            progressMs: clampedProgress,
            mode: DanmakuMode(rawMode: mode),
            fontSize: fontSize,
            colorRGB: resolvedColor,
            content: trimmed,
            ctime: Int64(Date().timeIntervalSince1970),
            isColorful: colorful
        )
    }

    public func fetchSegment(
        cid: Int64,
        aid: Int64 = 0,
        segmentIndex: Int64,
        type: Int = 1
    ) async throws -> DanmakuSegmentPage {
        let normalizedSegment = max(1, segmentIndex)
        var writer = ProtoWriter()
        if aid > 0 {
            writer.int64(field: 1, value: aid)
        }
        writer.int64(field: 2, value: cid)
        writer.int32(field: 3, value: Int32(type))
        writer.int64(field: 4, value: normalizedSegment)

        let responseBytes = try await grpcClient.unaryCall(
            path: "/bilibili.community.service.dm.v1.DM/DmSegMobile",
            requestPayload: writer.data,
            role: .recommend
        )

        var reader = ProtoReader(data: responseBytes)
        var items: [DanmakuItem] = []
        var isClosed = false

        do {
            try reader.forEachField { field in
                switch field.fieldNumber {
                case 1:
                    if let elemData = field.bytesValue,
                       let elem = try Self.parseDanmakuElem(elemData) {
                        items.append(elem)
                    }
                case 2:
                    if let state = field.int32Value {
                        isClosed = (state == 1)
                    }
                default:
                    break
                }
            }
        } catch {
            throw BiliAPIError.decodingFailed("Failed to decode DmSegMobileReply: \(error)")
        }

        items.sort { lhs, rhs in
            if lhs.progressMs != rhs.progressMs {
                return lhs.progressMs < rhs.progressMs
            }
            return lhs.id < rhs.id
        }

        return DanmakuSegmentPage(
            segmentIndex: normalizedSegment,
            isClosed: isClosed,
            items: items
        )
    }

    private static func parseDanmakuElem(_ data: Data) throws -> DanmakuItem? {
        var reader = ProtoReader(data: data)
        var id: Int64 = 0
        var progressMs = 0
        var rawMode = 1
        var fontSize = 25
        var colorRGB: UInt32 = 0xFFFFFF
        var midHash = ""
        var content = ""
        var ctime: Int64 = 0
        var weight = 0
        var idStr = ""
        var colorfulType = 0

        try reader.forEachField { field in
            switch field.fieldNumber {
            case 1:
                id = field.int64Value ?? id
            case 2:
                progressMs = Int(field.int32Value ?? Int32(progressMs))
            case 3:
                rawMode = Int(field.int32Value ?? Int32(rawMode))
            case 4:
                fontSize = Int(field.int32Value ?? Int32(fontSize))
            case 5:
                if let rawColor = field.varintValue {
                    colorRGB = UInt32(truncatingIfNeeded: rawColor) & 0x00FF_FFFF
                }
            case 6:
                midHash = field.stringValue ?? midHash
            case 7:
                content = field.stringValue ?? content
            case 8:
                ctime = field.int64Value ?? ctime
            case 9:
                weight = Int(field.int32Value ?? Int32(weight))
            case 12:
                idStr = field.stringValue ?? idStr
            case 24:
                colorfulType = Int(field.int32Value ?? Int32(colorfulType))
            default:
                break
            }
        }

        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedContent.isEmpty else {
            return nil
        }

        let resolvedID = id != 0 ? id : (Int64(idStr) ?? Int64(abs(trimmedContent.hashValue)))
        return DanmakuItem(
            id: resolvedID,
            progressMs: progressMs,
            mode: DanmakuMode(rawMode: rawMode),
            fontSize: fontSize,
            colorRGB: colorRGB,
            content: trimmedContent,
            weight: weight,
            ctime: ctime,
            midHash: midHash,
            idStr: idStr,
            isColorful: colorfulType == 60001
        )
    }
}
