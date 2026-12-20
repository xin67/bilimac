import Foundation

public enum AccountRole: String, Sendable, Codable, CaseIterable, Hashable {
    case main
    case recommend
    case heartbeat
    case video
    case anonymous
}

public struct BiliCredentials: Sendable, Codable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var mid: Int64
    public var accessKey: String?
    public var refreshToken: String?
    public var cookies: [String: String]

    public init(
        mid: Int64 = 0,
        accessKey: String? = nil,
        refreshToken: String? = nil,
        cookies: [String: String] = [:]
    ) {
        self.mid = mid
        self.accessKey = accessKey
        self.refreshToken = refreshToken
        self.cookies = cookies
    }

    public var csrf: String {
        cookies["bili_jct"] ?? ""
    }

    public var isLoggedIn: Bool {
        mid > 0 && !(cookies["SESSDATA"] ?? "").isEmpty
    }

    public var isAnonymousOverride: Bool {
        mid == 0 && (cookies["SESSDATA"] ?? "").isEmpty && (accessKey ?? "").isEmpty
    }

    public static let anonymousOverride = BiliCredentials(
        mid: 0,
        accessKey: nil,
        refreshToken: nil,
        cookies: [:]
    )

    public var cookieHeaderValue: String {
        cookies.keys.sorted()
            .compactMap { key -> String? in
                guard let value = cookies[key], !value.isEmpty else { return nil }
                return "\(key)=\(value)"
            }
            .joined(separator: "; ")
    }

    public var description: String {
        "BiliCredentials(mid: \(mid), hasAccessKey: \(accessKey?.isEmpty == false), cookieKeys: \(cookies.keys.sorted()))"
    }

    public var debugDescription: String {
        description
    }
}

public struct AnonymousFingerprint: Sendable, Codable, Equatable {
    public let buvid3: String
    public let buvid4: String

    private enum CodingKeys: String, CodingKey {
        case buvid3 = "b_3"
        case buvid4 = "b_4"
    }

    public init(buvid3: String, buvid4: String) {
        self.buvid3 = buvid3
        self.buvid4 = buvid4
    }
}
