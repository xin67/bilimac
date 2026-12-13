import Foundation

// MARK: - M28 CDN 节点测速与高级网络配置

public struct CDNSpeedTestResult: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let host: String
    public let latencyMs: Int?
    public let throughputMBps: Double?
    public let status: String

    public init(
        name: String,
        host: String,
        latencyMs: Int? = nil,
        throughputMBps: Double? = nil,
        status: String = "待测速"
    ) {
        self.id = host
        self.name = name
        self.host = host
        self.latencyMs = latencyMs
        self.throughputMBps = throughputMBps
        self.status = status
    }
}

public struct NetworkAdvancedConfig: Codable, Sendable, Equatable {
    public var proxyHostPort: String
    public var enableHTTP2: Bool
    public var retryCount: Int
    public var retryIntervalSeconds: Double
    public var customBuvid3: String
    public var customBuvid4: String
    public var liveCDNHost: String

    public init(
        proxyHostPort: String = "",
        enableHTTP2: Bool = true,
        retryCount: Int = 2,
        retryIntervalSeconds: Double = 0.5,
        customBuvid3: String = "",
        customBuvid4: String = "",
        liveCDNHost: String = ""
    ) {
        self.proxyHostPort = proxyHostPort
        self.enableHTTP2 = enableHTTP2
        self.retryCount = retryCount
        self.retryIntervalSeconds = retryIntervalSeconds
        self.customBuvid3 = customBuvid3
        self.customBuvid4 = customBuvid4
        self.liveCDNHost = liveCDNHost
    }
}

public struct CDNSpeedTestService: Sendable {
    public static let defaultNodes: [(name: String, host: String)] = [
        ("腾讯云 COS (mirrorcos)", "upos-sz-mirrorcos.bilivideo.com"),
        ("阿里云 OSS (mirrorali)", "upos-sz-mirrorali.bilivideo.com"),
        ("华为云 OBS (mirrorhw)", "upos-sz-mirrorhw.bilivideo.com"),
        ("网宿 CDN (mirror08c)", "upos-sz-mirror08c.bilivideo.com"),
        ("百度云 BOS (mirrorbd)", "upos-sz-mirrorbd.bilivideo.com"),
    ]

    public init() {}

    public func testNode(name: String, host: String) async -> CDNSpeedTestResult {
        guard let url = URL(string: "https://\(host)/") else {
            return CDNSpeedTestResult(name: name, host: host, status: "地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 4.0
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")

        let start = Date()
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let elapsed = max(0.001, Date().timeIntervalSince(start))
            let latencyMs = Int(elapsed * 1000)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let mbps = data.isEmpty ? nil : (Double(data.count) / 1_048_576.0) / elapsed
            return CDNSpeedTestResult(
                name: name,
                host: host,
                latencyMs: latencyMs,
                throughputMBps: mbps,
                status: statusCode > 0 ? "可用 (HTTP \(statusCode))" : "已响应"
            )
        } catch {
            return CDNSpeedTestResult(
                name: name,
                host: host,
                latencyMs: nil,
                throughputMBps: nil,
                status: "超时/不可达"
            )
        }
    }
}
