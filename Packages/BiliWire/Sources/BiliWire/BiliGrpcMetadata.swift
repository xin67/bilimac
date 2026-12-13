import Foundation

public struct BiliGrpcMetadata: Sendable, Equatable {
    public let accessKey: String
    public let buvid: String
    public let sessionId: String
    public let mobiApp: String
    public let device: String
    public let platform: String
    public let channel: String
    public let appId: Int32
    public let build: Int32
    public let versionName: String
    public let timezone: String

    public init(
        accessKey: String = "",
        buvid: String = "",
        sessionId: String = BiliGrpcMetadata.generateSessionId(),
        mobiApp: String = "android_hd",
        device: String = "android",
        platform: String = "android",
        channel: String = "master",
        appId: Int32 = 5,
        build: Int32 = 2_001_100,
        versionName: String = "2.0.1",
        timezone: String = "Asia/Shanghai"
    ) {
        self.accessKey = accessKey
        self.buvid = buvid
        self.sessionId = sessionId
        self.mobiApp = mobiApp
        self.device = device
        self.platform = platform
        self.channel = channel
        self.appId = appId
        self.build = build
        self.versionName = versionName
        self.timezone = timezone
    }

    public static func generateSessionId() -> String {
        let value = UInt32.random(in: 0...UInt32.max)
        return String(format: "%08x", value)
    }

    /// NetworkHeader (type = 2 WIFI) -> x-bili-network-bin
    public func encodeNetworkHeader() -> Data {
        var writer = ProtoWriter()
        writer.int32(field: 1, value: 2)
        return writer.data
    }

    /// LocaleHeader (zh-Hans-CN, Asia/Shanghai) -> x-bili-locale-bin
    public func encodeLocaleHeader() -> Data {
        var writer = ProtoWriter()
        writer.message(field: 1) { locale in
            locale.string(field: 1, value: "zh")
            locale.string(field: 2, value: "Hans")
            locale.string(field: 3, value: "CN")
        }
        writer.message(field: 2) { locale in
            locale.string(field: 1, value: "zh")
            locale.string(field: 2, value: "Hans")
            locale.string(field: 3, value: "CN")
        }
        writer.string(field: 4, value: timezone)
        return writer.data
    }

    /// FawkesReqHeader (appkey = "android_hd", env = "prod", sessionId) -> x-bili-fawkes-req-bin
    public func encodeFawkesReqHeader() -> Data {
        var writer = ProtoWriter()
        writer.string(field: 1, value: mobiApp)
        writer.string(field: 2, value: "prod")
        if !sessionId.isEmpty {
            writer.string(field: 3, value: sessionId)
        }
        return writer.data
    }

    /// DeviceHeader -> x-bili-device-bin
    public func encodeDeviceHeader() -> Data {
        var writer = ProtoWriter()
        writer.int32(field: 1, value: appId)
        writer.int32(field: 2, value: build)
        if !buvid.isEmpty {
            writer.string(field: 3, value: buvid)
        }
        writer.string(field: 4, value: mobiApp)
        writer.string(field: 5, value: platform)
        writer.string(field: 6, value: device)
        writer.string(field: 7, value: channel)
        writer.string(field: 10, value: "15")
        writer.string(field: 14, value: versionName)
        return writer.data
    }

    /// MetadataHeader -> x-bili-metadata-bin
    public func encodeMetadataHeader() -> Data {
        var writer = ProtoWriter()
        if !accessKey.isEmpty {
            writer.string(field: 1, value: accessKey)
        }
        writer.string(field: 2, value: mobiApp)
        writer.string(field: 3, value: device)
        writer.int32(field: 4, value: build)
        writer.string(field: 5, value: channel)
        if !buvid.isEmpty {
            writer.string(field: 6, value: buvid)
        }
        writer.string(field: 7, value: platform)
        return writer.data
    }

    public func makeHeaders() -> [String: String] {
        [
            "x-bili-network-bin": encodeNetworkHeader().base64EncodedString(),
            "x-bili-locale-bin": encodeLocaleHeader().base64EncodedString(),
            "x-bili-fawkes-req-bin": encodeFawkesReqHeader().base64EncodedString(),
            "x-bili-device-bin": encodeDeviceHeader().base64EncodedString(),
            "x-bili-metadata-bin": encodeMetadataHeader().base64EncodedString(),
        ]
    }
}
