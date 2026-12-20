import Foundation

public struct LiveRoomCard: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: Int64 { roomId }

    public let roomId: Int64
    public let uid: Int64
    public let title: String
    public let uname: String
    public let face: String
    public let cover: String
    public let areaName: String
    public let parentAreaName: String
    public let online: Int64

    public init(
        roomId: Int64,
        uid: Int64 = 0,
        title: String,
        uname: String = "",
        face: String = "",
        cover: String = "",
        areaName: String = "",
        parentAreaName: String = "",
        online: Int64 = 0
    ) {
        self.roomId = roomId
        self.uid = uid
        self.title = title
        self.uname = uname
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.areaName = areaName
        self.parentAreaName = parentAreaName
        self.online = online
    }
}

public struct LiveRoomDetail: Sendable, Equatable {
    public let roomId: Int64
    public let shortId: Int64
    public let uid: Int64
    public let title: String
    public let areaId: Int
    public let parentAreaId: Int
    public let areaName: String
    public let parentAreaName: String
    public let online: Int64
    public let liveStatus: Int
    public let liveTime: Int64
    public let watchedText: String
    public let cover: String
    public let uname: String
    public let face: String

    public var isLive: Bool { liveStatus == 1 }

    public init(
        roomId: Int64,
        shortId: Int64 = 0,
        uid: Int64 = 0,
        title: String = "",
        areaId: Int = 0,
        parentAreaId: Int = 0,
        areaName: String = "",
        parentAreaName: String = "",
        online: Int64 = 0,
        liveStatus: Int = 0,
        liveTime: Int64 = 0,
        watchedText: String = "",
        cover: String = "",
        uname: String = "",
        face: String = ""
    ) {
        self.roomId = roomId
        self.shortId = shortId
        self.uid = uid
        self.title = title
        self.areaId = areaId
        self.parentAreaId = parentAreaId
        self.areaName = areaName
        self.parentAreaName = parentAreaName
        self.online = online
        self.liveStatus = liveStatus
        self.liveTime = liveTime
        self.watchedText = watchedText
        self.cover = BiliURLNormalizer.normalizeImageURL(cover)
        self.uname = uname
        self.face = BiliURLNormalizer.normalizeImageURL(face)
    }
}

public struct LiveQualityOption: Sendable, Equatable, Hashable, Identifiable {
    public var id: Int { qn }
    public let qn: Int
    public let label: String

    public init(qn: Int, label: String) {
        self.qn = qn
        self.label = label
    }
}

public struct LiveStreamRoute: Identifiable, Hashable, Sendable {
    public let id: String
    public let protocolName: String
    public let formatName: String
    public let codecName: String
    public let hostLabel: String
    public let url: URL

    public var isAVPlayerCompatible: Bool {
        protocolName == "http_hls"
    }

    public var displayName: String {
        let proto = protocolName == "http_hls" ? "HLS" : (protocolName == "http_flv" ? "FLV" : protocolName.uppercased())
        let fmt = formatName.uppercased()
        let codec = codecName.uppercased()
        return "\(hostLabel) · \(proto)/\(fmt) · \(codec)"
    }

    public init(
        id: String,
        protocolName: String,
        formatName: String,
        codecName: String,
        hostLabel: String,
        url: URL
    ) {
        self.id = id
        self.protocolName = protocolName
        self.formatName = formatName
        self.codecName = codecName
        self.hostLabel = hostLabel
        self.url = url
    }
}

public struct LiveStreamInfo: Sendable, Equatable {
    public let roomId: Int64
    public let liveStatus: Int
    public let currentQn: Int
    public let qualityOptions: [LiveQualityOption]
    public let streamURLs: [URL]
    public let routes: [LiveStreamRoute]

    public var isLive: Bool { liveStatus == 1 }

    public init(
        roomId: Int64,
        liveStatus: Int,
        currentQn: Int,
        qualityOptions: [LiveQualityOption],
        streamURLs: [URL],
        routes: [LiveStreamRoute] = []
    ) {
        self.roomId = roomId
        self.liveStatus = liveStatus
        self.currentQn = currentQn
        self.qualityOptions = qualityOptions
        self.streamURLs = streamURLs
        self.routes = routes
    }
}

public struct LiveAreaItem: Identifiable, Hashable, Sendable {
    public let id: Int
    public let parentId: Int
    public let name: String
    public let pic: String
    public let parentName: String

    public init(id: Int, parentId: Int, name: String, pic: String = "", parentName: String = "") {
        self.id = id
        self.parentId = parentId
        self.name = name
        self.pic = BiliURLNormalizer.normalizeImageURL(pic)
        self.parentName = parentName
    }
}

public struct LiveAreaGroup: Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let areas: [LiveAreaItem]

    public init(id: Int, name: String, areas: [LiveAreaItem]) {
        self.id = id
        self.name = name
        self.areas = areas
    }
}

public struct LiveSortTag: Identifiable, Hashable, Sendable {
    public var id: String { "\(name)_\(sortType)" }
    public let name: String
    public let sortType: String

    public init(name: String, sortType: String) {
        self.name = name
        self.sortType = sortType
    }
}

public struct LiveAreaRoomsPage: Sendable, Equatable {
    public let rooms: [LiveRoomCard]
    public let sortTags: [LiveSortTag]

    public init(rooms: [LiveRoomCard], sortTags: [LiveSortTag] = []) {
        self.rooms = rooms
        self.sortTags = sortTags
    }
}

public struct LiveDanmakuHost: Hashable, Sendable {
    public let host: String
    public let wssPort: Int

    public init(host: String, wssPort: Int = 443) {
        self.host = host
        self.wssPort = wssPort > 0 ? wssPort : 443
    }
}

public struct LiveDanmakuServerInfo: Equatable, Sendable {
    public let token: String
    public let hosts: [LiveDanmakuHost]

    public init(token: String, hosts: [LiveDanmakuHost]) {
        self.token = token
        self.hosts = hosts
    }
}

public struct LiveDanmakuChatMessage: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let dmid: String
    public let uid: Int64
    public let uname: String
    public let text: String
    public let colorRGB: UInt32
    public let fontSize: Int
    public let mode: Int
    public let medalName: String
    public let medalLevel: Int
    public let medalColorRGB: UInt32
    public let isAdmin: Bool
    public let replyName: String
    public let emoteURL: String
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        dmid: String = "",
        uid: Int64 = 0,
        uname: String,
        text: String,
        colorRGB: UInt32 = 0xFFFFFF,
        fontSize: Int = 25,
        mode: Int = 1,
        medalName: String = "",
        medalLevel: Int = 0,
        medalColorRGB: UInt32 = 0xFB7299,
        isAdmin: Bool = false,
        replyName: String = "",
        emoteURL: String = "",
        timestamp: Date = Date()
    ) {
        self.id = id
        self.dmid = dmid
        self.uid = uid
        self.uname = uname
        self.text = text
        self.colorRGB = colorRGB & 0x00FF_FFFF
        self.fontSize = fontSize
        self.mode = mode
        self.medalName = medalName
        self.medalLevel = medalLevel
        self.medalColorRGB = medalColorRGB & 0x00FF_FFFF
        self.isAdmin = isAdmin
        self.replyName = replyName
        self.emoteURL = BiliURLNormalizer.normalizeImageURL(emoteURL)
        self.timestamp = timestamp
    }
}

public struct LiveSuperChatItem: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let uid: Int64
    public let uname: String
    public let face: String
    public let price: Int
    public let message: String
    public let backgroundColorHex: String
    public let backgroundHeaderHex: String
    public let messageFontColorHex: String
    public let startTime: Int64
    public let endTime: Int64
    public let token: String

    public init(
        id: Int64,
        uid: Int64 = 0,
        uname: String,
        face: String = "",
        price: Int,
        message: String,
        backgroundColorHex: String = "#2A60B2",
        backgroundHeaderHex: String = "#EDF5FF",
        messageFontColorHex: String = "#FFFFFF",
        startTime: Int64 = 0,
        endTime: Int64 = 0,
        token: String = ""
    ) {
        self.id = id
        self.uid = uid
        self.uname = uname
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.price = price
        self.message = message
        self.backgroundColorHex = backgroundColorHex
        self.backgroundHeaderHex = backgroundHeaderHex
        self.messageFontColorHex = messageFontColorHex
        self.startTime = startTime
        self.endTime = endTime
        self.token = token
    }

    public func remainingSeconds(at now: Date = Date()) -> Int? {
        guard endTime > 0 else { return nil }
        return max(0, Int(endTime) - Int(now.timeIntervalSince1970))
    }

    public func isExpired(at now: Date = Date()) -> Bool {
        guard endTime > 0 else { return false }
        return Int64(now.timeIntervalSince1970) >= endTime
    }
}

public enum LiveRealtimeEvent: Equatable, Sendable {
    case connected
    case popularity(Int)
    case watchedCount(Int64, String)
    case liveStatusChanged(Int)
    case roomTitleChanged(String)
    case danmaku(LiveDanmakuChatMessage)
    case superChat(LiveSuperChatItem)
    case superChatDeleted([Int64])
    case disconnected(String?)
}
