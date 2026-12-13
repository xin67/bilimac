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
    public let areaName: String
    public let parentAreaName: String
    public let online: Int64
    public let liveStatus: Int
    public let cover: String
    public let uname: String
    public let face: String

    public var isLive: Bool { liveStatus == 1 }

    public init(
        roomId: Int64,
        shortId: Int64 = 0,
        uid: Int64 = 0,
        title: String = "",
        areaName: String = "",
        parentAreaName: String = "",
        online: Int64 = 0,
        liveStatus: Int = 0,
        cover: String = "",
        uname: String = "",
        face: String = ""
    ) {
        self.roomId = roomId
        self.shortId = shortId
        self.uid = uid
        self.title = title
        self.areaName = areaName
        self.parentAreaName = parentAreaName
        self.online = online
        self.liveStatus = liveStatus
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

public struct LiveStreamInfo: Sendable, Equatable {
    public let roomId: Int64
    public let liveStatus: Int
    public let currentQn: Int
    public let qualityOptions: [LiveQualityOption]
    public let streamURLs: [URL]

    public var isLive: Bool { liveStatus == 1 }

    public init(
        roomId: Int64,
        liveStatus: Int,
        currentQn: Int,
        qualityOptions: [LiveQualityOption],
        streamURLs: [URL]
    ) {
        self.roomId = roomId
        self.liveStatus = liveStatus
        self.currentQn = currentQn
        self.qualityOptions = qualityOptions
        self.streamURLs = streamURLs
    }
}

public struct LiveAreaItem: Identifiable, Hashable, Sendable {
    public let id: Int
    public let parentId: Int
    public let name: String

    public init(id: Int, parentId: Int, name: String) {
        self.id = id
        self.parentId = parentId
        self.name = name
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
    public let uid: Int64
    public let uname: String
    public let text: String
    public let colorRGB: UInt32
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        uid: Int64 = 0,
        uname: String,
        text: String,
        colorRGB: UInt32 = 0xFFFFFF,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.uid = uid
        self.uname = uname
        self.text = text
        self.colorRGB = colorRGB & 0x00FF_FFFF
        self.timestamp = timestamp
    }
}

public struct LiveSuperChatItem: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let uid: Int64
    public let uname: String
    public let price: Int
    public let message: String
    public let backgroundColorHex: String

    public init(
        id: Int64,
        uid: Int64 = 0,
        uname: String,
        price: Int,
        message: String,
        backgroundColorHex: String = "#2A60B2"
    ) {
        self.id = id
        self.uid = uid
        self.uname = uname
        self.price = price
        self.message = message
        self.backgroundColorHex = backgroundColorHex
    }
}

public enum LiveRealtimeEvent: Equatable, Sendable {
    case connected
    case popularity(Int)
    case danmaku(LiveDanmakuChatMessage)
    case superChat(LiveSuperChatItem)
    case disconnected(String?)
}
