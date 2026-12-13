import Foundation

public struct SignedQueryItem: Sendable, Equatable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public struct AppSignedResult: Sendable, Equatable {
    public let ts: Int
    public let sign: String
    public let encodedQueryWithoutSignature: String
    public let signedQuery: String
    public let signedItems: [SignedQueryItem]

    public init(
        ts: Int,
        sign: String,
        encodedQueryWithoutSignature: String,
        signedQuery: String,
        signedItems: [SignedQueryItem]
    ) {
        self.ts = ts
        self.sign = sign
        self.encodedQueryWithoutSignature = encodedQueryWithoutSignature
        self.signedQuery = signedQuery
        self.signedItems = signedItems
    }
}

public enum AppSigner {
    public static func sign(
        params: [String: String],
        appKey: String = BiliAppCreds.appKey,
        appSec: String = BiliAppCreds.appSec,
        ts: Int = Int(Date().timeIntervalSince1970)
    ) -> AppSignedResult {
        let items = params.map { SignedQueryItem(name: $0.key, value: $0.value) }
        return sign(items: items, appKey: appKey, appSec: appSec, ts: ts)
    }

    public static func sign(
        multiParams: [String: [String]],
        appKey: String = BiliAppCreds.appKey,
        appSec: String = BiliAppCreds.appSec,
        ts: Int = Int(Date().timeIntervalSince1970)
    ) -> AppSignedResult {
        var items: [SignedQueryItem] = []
        for (key, values) in multiParams {
            for value in values {
                items.append(SignedQueryItem(name: key, value: value))
            }
        }
        return sign(items: items, appKey: appKey, appSec: appSec, ts: ts)
    }

    public static func sign(
        items: [SignedQueryItem],
        appKey: String = BiliAppCreds.appKey,
        appSec: String = BiliAppCreds.appSec,
        ts: Int = Int(Date().timeIntervalSince1970)
    ) -> AppSignedResult {
        var filtered = items.filter { $0.name != "appkey" && $0.name != "ts" && $0.name != "sign" }
        filtered.append(SignedQueryItem(name: "appkey", value: appKey))
        filtered.append(SignedQueryItem(name: "ts", value: String(ts)))

        let sortedItems = filtered.sorted { lhs, rhs in
            lhs.name < rhs.name
        }

        let queryWithoutSignature = sortedItems
            .map { item -> String in
                let encodedKey = BiliCrypto.rfc3986Encode(item.name)
                let encodedValue = BiliCrypto.rfc3986Encode(item.value)
                return "\(encodedKey)=\(encodedValue)"
            }
            .joined(separator: "&")

        let signature = BiliCrypto.md5Hex(queryWithoutSignature + appSec)
        let signedQuery = "\(queryWithoutSignature)&sign=\(signature)"

        var signedItems = sortedItems
        signedItems.append(SignedQueryItem(name: "sign", value: signature))

        return AppSignedResult(
            ts: ts,
            sign: signature,
            encodedQueryWithoutSignature: queryWithoutSignature,
            signedQuery: signedQuery,
            signedItems: signedItems
        )
    }
}
