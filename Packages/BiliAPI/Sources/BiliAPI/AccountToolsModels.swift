import Foundation

public struct RelationUserItem: Identifiable, Hashable, Sendable {
    public var id: Int64 { mid }

    public let mid: Int64
    public let uname: String
    public let face: String
    public let sign: String
    public let mtime: Int64
    public let isMutual: Bool

    public init(
        mid: Int64,
        uname: String,
        face: String = "",
        sign: String = "",
        mtime: Int64 = 0,
        isMutual: Bool = false
    ) {
        self.mid = mid
        self.uname = uname
        self.face = BiliURLNormalizer.normalizeImageURL(face)
        self.sign = sign
        self.mtime = mtime
        self.isMutual = isMutual
    }

    public func toSpaceRoute() -> UserSpaceRoute {
        UserSpaceRoute(mid: mid, name: uname, face: face)
    }
}

public struct RelationUserPage: Sendable, Equatable {
    public let items: [RelationUserItem]
    public let total: Int
    public let hasMore: Bool

    public init(items: [RelationUserItem], total: Int, hasMore: Bool) {
        self.items = items
        self.total = total
        self.hasMore = hasMore
    }
}

public struct FansMedalItem: Identifiable, Hashable, Sendable {
    public var id: Int64 { medalId }

    public let medalId: Int64
    public let medalName: String
    public let level: Int
    public let targetName: String
    public let targetMid: Int64
    public let isLighted: Bool
    public let isWearing: Bool
    public let intimacy: Int64
    public let nextIntimacy: Int64

    public init(
        medalId: Int64,
        medalName: String,
        level: Int,
        targetName: String,
        targetMid: Int64,
        isLighted: Bool = true,
        isWearing: Bool = false,
        intimacy: Int64 = 0,
        nextIntimacy: Int64 = 0
    ) {
        self.medalId = medalId
        self.medalName = medalName
        self.level = level
        self.targetName = targetName
        self.targetMid = targetMid
        self.isLighted = isLighted
        self.isWearing = isWearing
        self.intimacy = intimacy
        self.nextIntimacy = nextIntimacy
    }
}

public struct AccountLogEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let time: String
    public let deltaText: String
    public let reason: String

    public init(id: String, time: String, deltaText: String, reason: String) {
        self.id = id
        self.time = time
        self.deltaText = deltaText
        self.reason = reason
    }
}

public struct LoginLogEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let time: String
    public let ip: String
    public let geo: String
    public let deviceType: String

    public init(id: String, time: String, ip: String, geo: String, deviceType: String) {
        self.id = id
        self.time = time
        self.ip = ip
        self.geo = geo
        self.deviceType = deviceType
    }
}
