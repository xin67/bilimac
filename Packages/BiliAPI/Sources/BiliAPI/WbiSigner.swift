import CryptoKit
import Foundation

enum BiliCrypto {
    private static let hexLower: [UInt8] = Array("0123456789abcdef".utf8)
    private static let hexUpper: [UInt8] = Array("0123456789ABCDEF".utf8)

    static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        for byte in digest {
            bytes.append(hexLower[Int(byte >> 4)])
            bytes.append(hexLower[Int(byte & 0x0F)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func rfc3986Encode(_ string: String) -> String {
        var output: [UInt8] = []
        output.reserveCapacity(string.utf8.count)
        for byte in string.utf8 {
            let isUnreserved =
                (byte >= 0x41 && byte <= 0x5A) || // A-Z
                (byte >= 0x61 && byte <= 0x7A) || // a-z
                (byte >= 0x30 && byte <= 0x39) || // 0-9
                byte == 0x2D ||                   // -
                byte == 0x2E ||                   // .
                byte == 0x5F ||                   // _
                byte == 0x7E                      // ~
            if isUnreserved {
                output.append(byte)
            } else {
                output.append(0x25) // %
                output.append(hexUpper[Int(byte >> 4)])
                output.append(hexUpper[Int(byte & 0x0F)])
            }
        }
        return String(decoding: output, as: UTF8.self)
    }
}

public struct WbiSignedResult: Sendable, Equatable {
    public let wts: Int
    public let wRid: String
    public let encodedQueryWithoutSignature: String
    public let signedQuery: String
    public let signedParams: [String: String]

    public init(
        wts: Int,
        wRid: String,
        encodedQueryWithoutSignature: String,
        signedQuery: String,
        signedParams: [String: String]
    ) {
        self.wts = wts
        self.wRid = wRid
        self.encodedQueryWithoutSignature = encodedQueryWithoutSignature
        self.signedQuery = signedQuery
        self.signedParams = signedParams
    }
}

public actor WbiSigner {
    public static let mixinKeyEncTab: [Int] = [
        46, 47, 18, 2, 53, 8, 23, 32,
        15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19,
        29, 28, 14, 39, 12, 38, 41, 13,
    ]

    private static let filteredCharacters: Set<Character> = ["!", "'", "(", ")", "*"]

    private var cachedMixinKey: String?
    private var cachedDate: Date?
    private let calendar: Calendar

    public init(calendar: Calendar? = nil) {
        if let calendar {
            self.calendar = calendar
        } else {
            var beijingCalendar = Calendar(identifier: .gregorian)
            beijingCalendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
            self.calendar = beijingCalendar
        }
    }

    public static func extractKey(from urlString: String) -> String {
        if let url = URL(string: urlString), !url.lastPathComponent.isEmpty {
            return url.deletingPathExtension().lastPathComponent
        }
        let filename = urlString.split(separator: "/").last.map(String.init) ?? urlString
        if let dotIndex = filename.lastIndex(of: ".") {
            return String(filename[..<dotIndex])
        }
        return filename
    }

    public static func mixinKey(imgKey: String, subKey: String) -> String {
        let orig = Array(imgKey + subKey)
        var result = ""
        result.reserveCapacity(mixinKeyEncTab.count)
        for index in mixinKeyEncTab where index < orig.count {
            result.append(orig[index])
        }
        return result
    }

    public static func filterValue(_ value: String) -> String {
        String(value.filter { !filteredCharacters.contains($0) })
    }

    public static func sign(
        params: [String: String],
        mixinKey: String,
        wts: Int
    ) -> WbiSignedResult {
        var prepared: [String: String] = [:]
        prepared.reserveCapacity(params.count + 1)
        for (key, value) in params {
            prepared[key] = filterValue(value)
        }
        prepared["wts"] = String(wts)

        let sortedKeys = prepared.keys.sorted()
        let encodedPairs = sortedKeys.map { key -> String in
            let encodedKey = BiliCrypto.rfc3986Encode(key)
            let encodedValue = BiliCrypto.rfc3986Encode(prepared[key] ?? "")
            return "\(encodedKey)=\(encodedValue)"
        }
        let queryWithoutSignature = encodedPairs.joined(separator: "&")
        let wRid = BiliCrypto.md5Hex(queryWithoutSignature + mixinKey)
        let signedQuery = "\(queryWithoutSignature)&w_rid=\(wRid)"

        var signedParams = prepared
        signedParams["w_rid"] = wRid

        return WbiSignedResult(
            wts: wts,
            wRid: wRid,
            encodedQueryWithoutSignature: queryWithoutSignature,
            signedQuery: signedQuery,
            signedParams: signedParams
        )
    }

    @discardableResult
    public func updateKeys(imgURL: String, subURL: String, now: Date = Date()) -> String {
        let imgKey = Self.extractKey(from: imgURL)
        let subKey = Self.extractKey(from: subURL)
        return updateKeys(imgKey: imgKey, subKey: subKey, now: now)
    }

    @discardableResult
    public func updateKeys(imgKey: String, subKey: String, now: Date = Date()) -> String {
        let key = Self.mixinKey(imgKey: imgKey, subKey: subKey)
        if key.count == 32 {
            cachedMixinKey = key
            cachedDate = now
        } else {
            cachedMixinKey = nil
            cachedDate = nil
        }
        return key
    }

    public func currentMixinKey(now: Date = Date()) -> String? {
        guard let key = cachedMixinKey, let date = cachedDate else {
            return nil
        }
        guard calendar.isDate(date, inSameDayAs: now) else {
            cachedMixinKey = nil
            cachedDate = nil
            return nil
        }
        return key
    }

    public func invalidate() {
        cachedMixinKey = nil
        cachedDate = nil
    }

    public func sign(
        params: [String: String],
        wts: Int? = nil,
        now: Date = Date()
    ) -> WbiSignedResult? {
        guard let mixinKey = currentMixinKey(now: now) else {
            return nil
        }
        let timestamp = wts ?? Int(now.timeIntervalSince1970)
        return Self.sign(params: params, mixinKey: mixinKey, wts: timestamp)
    }
}
