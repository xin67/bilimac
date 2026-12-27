import CommonCrypto
import Foundation

public struct LiveTraceHeartbeatResult: Sendable, Equatable {
    public let timestamp: Int64
    public let heartbeatInterval: Int
    public let secretKey: String
    public let secretRule: [Int]

    public init(
        timestamp: Int64,
        heartbeatInterval: Int,
        secretKey: String,
        secretRule: [Int]
    ) {
        self.timestamp = timestamp
        self.heartbeatInterval = heartbeatInterval
        self.secretKey = secretKey
        self.secretRule = secretRule
    }
}

/// Reports periodic Bilibili live room heartbeats (`x25Kn/E` and `x25Kn/X`) so watching
/// live streams increments fans medal intimacy / affinity (matching PiliPlus #2073).
public struct LiveTraceService: Sendable {
    public let client: BiliClient

    private static var traceHost: String {
        BiliHost.live.replacingOccurrences(of: "api.live.", with: "live-trace.")
    }

    private static var liveWebHost: String {
        BiliHost.live.replacingOccurrences(of: "api.", with: "")
    }

    public init(client: BiliClient) {
        self.client = client
    }

    public func sendHeartbeat(
        roomId: Int64,
        ruid: Int64 = 0,
        parentAreaId: Int,
        areaId: Int,
        seqId: Int,
        buvid: String,
        deviceUUID: String,
        previous: LiveTraceHeartbeatResult?
    ) async throws -> LiveTraceHeartbeatResult {
        guard roomId > 0 else {
            throw BiliAPIError.apiError(code: -400, message: "无效的直播间号")
        }
        guard let creds = try await client.router.resolvedCredentials(for: .heartbeat),
              creds.isLoggedIn, !creds.csrf.isEmpty else {
            throw BiliAPIError.unauthenticated
        }

        let isInitial = (seqId == 0 || previous == nil)
        let endpointPath = isInitial
            ? "/xlive/data-interface/v1/x25Kn/E"
            : "/xlive/data-interface/v1/x25Kn/X"
        guard let url = URL(string: "\(Self.traceHost)\(endpointPath)") else {
            throw BiliAPIError.invalidURL
        }

        let effectiveBuvid: String = {
            if let liveBuvid = creds.cookies["LIVE_BUVID"], !liveBuvid.isEmpty {
                return liveBuvid
            }
            return buvid
        }()

        let idJSON = "[\(parentAreaId),\(areaId),\(seqId),\(roomId)]"
        let deviceJSON = Self.encodeJSONStringArray([effectiveBuvid, deviceUUID])
        let tsMs = Int64(Date().timeIntervalSince1970 * 1000)

        var params: [SignedQueryItem] = [
            SignedQueryItem(name: "id", value: idJSON),
            SignedQueryItem(name: "device", value: deviceJSON),
            SignedQueryItem(name: "ruid", value: String(max(0, ruid))),
            SignedQueryItem(name: "ts", value: String(tsMs)),
            SignedQueryItem(name: "ua", value: BiliAppCreds.webUserAgent),
            SignedQueryItem(name: "web_location", value: "444.8"),
            SignedQueryItem(name: "csrf", value: creds.csrf),
        ]

        if isInitial {
            params.append(contentsOf: [
                SignedQueryItem(name: "is_patch", value: "0"),
                SignedQueryItem(name: "heart_beat", value: "[]"),
            ])
        } else if let prev = previous {
            let ets = prev.timestamp
            let interval = max(15, prev.heartbeatInterval)
            let sig = Self.computeSignature(
                parentAreaId: parentAreaId,
                areaId: areaId,
                seqId: seqId,
                roomId: roomId,
                buvid: effectiveBuvid,
                uuid: deviceUUID,
                ets: ets,
                interval: interval,
                tsMs: tsMs,
                secretKey: prev.secretKey,
                secretRule: prev.secretRule
            )
            params.append(contentsOf: [
                SignedQueryItem(name: "s", value: sig),
                SignedQueryItem(name: "ets", value: String(ets)),
                SignedQueryItem(name: "benchmark", value: prev.secretKey),
                SignedQueryItem(name: "time", value: String(interval)),
                SignedQueryItem(name: "trackid", value: "-99998"),
            ])
        }

        struct TracePayload: Decodable, Sendable {
            let timestamp: Int64?
            let heartbeatInterval: Int?
            let secretKey: String?
            let secretRule: [Int]?

            private enum CodingKeys: String, CodingKey {
                case timestamp
                case heartbeatInterval = "heartbeat_interval"
                case secretKey = "secret_key"
                case secretRule = "secret_rule"
            }
        }

        let payload: TracePayload = try await client.request(
            url: url,
            method: .post,
            queryItems: params,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": Self.liveWebHost,
                "Referer": "\(Self.liveWebHost)/\(roomId)",
            ],
            role: .heartbeat,
            signing: .wbi
        )

        return LiveTraceHeartbeatResult(
            timestamp: payload.timestamp ?? Int64(Date().timeIntervalSince1970),
            heartbeatInterval: max(15, payload.heartbeatInterval ?? 60),
            secretKey: payload.secretKey ?? previous?.secretKey ?? "",
            secretRule: payload.secretRule ?? previous?.secretRule ?? []
        )
    }

    /// Computes Bilibili's iterative HMAC signature across `secret_rule`:
    /// 0 = MD5, 1 = SHA1, 2 = SHA256, 3 = SHA224, 4 = SHA512, 5 = SHA384.
    public static func computeSignature(
        parentAreaId: Int,
        areaId: Int,
        seqId: Int,
        roomId: Int64,
        buvid: String,
        uuid: String,
        ets: Int64,
        interval: Int,
        tsMs: Int64,
        secretKey: String,
        secretRule: [Int]
    ) -> String {
        let escapedBuvid = escapeJSONString(buvid)
        let escapedUUID = escapeJSONString(uuid)
        var current = "{\"platform\":\"web\",\"parent_id\":\(parentAreaId),\"area_id\":\(areaId),\"seq_id\":\(seqId),\"room_id\":\(roomId),\"buvid\":\"\(escapedBuvid)\",\"uuid\":\"\(escapedUUID)\",\"ets\":\(ets),\"time\":\(interval),\"ts\":\(tsMs)}"
        let keyData = Data(secretKey.utf8)
        for rule in secretRule {
            guard let (alg, digestLen) = hmacAlgorithm(for: rule) else { continue }
            current = hmacHex(algorithm: alg, digestLength: digestLen, key: keyData, message: Data(current.utf8))
        }
        return current
    }

    private static func hmacAlgorithm(for rule: Int) -> (CCHmacAlgorithm, Int)? {
        switch rule {
        case 0: return (CCHmacAlgorithm(kCCHmacAlgMD5), Int(CC_MD5_DIGEST_LENGTH))
        case 1: return (CCHmacAlgorithm(kCCHmacAlgSHA1), Int(CC_SHA1_DIGEST_LENGTH))
        case 2: return (CCHmacAlgorithm(kCCHmacAlgSHA256), Int(CC_SHA256_DIGEST_LENGTH))
        case 3: return (CCHmacAlgorithm(kCCHmacAlgSHA224), Int(CC_SHA224_DIGEST_LENGTH))
        case 4: return (CCHmacAlgorithm(kCCHmacAlgSHA512), Int(CC_SHA512_DIGEST_LENGTH))
        case 5: return (CCHmacAlgorithm(kCCHmacAlgSHA384), Int(CC_SHA384_DIGEST_LENGTH))
        default: return nil
        }
    }

    private static func hmacHex(
        algorithm: CCHmacAlgorithm,
        digestLength: Int,
        key: Data,
        message: Data
    ) -> String {
        var digest = [UInt8](repeating: 0, count: digestLength)
        key.withUnsafeBytes { keyPtr in
            message.withUnsafeBytes { msgPtr in
                CCHmac(
                    algorithm,
                    keyPtr.baseAddress,
                    key.count,
                    msgPtr.baseAddress,
                    message.count,
                    &digest
                )
            }
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func encodeJSONStringArray(_ values: [String]) -> String {
        let items = values.map { "\"\(escapeJSONString($0))\"" }
        return "[\(items.joined(separator: ","))]"
    }

    private static func escapeJSONString(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
