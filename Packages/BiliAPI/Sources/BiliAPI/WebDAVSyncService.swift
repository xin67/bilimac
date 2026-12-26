import Foundation

public struct WebDAVConfig: Codable, Equatable, Sendable {
    public var serverURL: String
    public var username: String
    public var password: String
    public var fileName: String

    public init(
        serverURL: String = "",
        username: String = "",
        password: String = "",
        fileName: String = "bilimac_settings.json"
    ) {
        self.serverURL = serverURL
        self.username = username
        self.password = password
        self.fileName = fileName
    }

    public var isConfigured: Bool {
        !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct WebDAVSyncService: Sendable {
    private let session: URLSession

    public init(sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        self.session = URLSession(configuration: sessionConfiguration)
    }

    public func upload(data: Data, config: WebDAVConfig) async throws {
        let targetURL = try buildTargetURL(config: config)
        var request = URLRequest(url: targetURL)
        request.httpMethod = "PUT"
        request.httpBody = data
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        applyAuth(to: &request, config: config)

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BiliAPIError.httpStatus(0)
        }
        guard (200...299).contains(http.statusCode) else {
            throw BiliAPIError.httpStatus(http.statusCode)
        }
    }

    public func download(config: WebDAVConfig) async throws -> Data {
        let targetURL = try buildTargetURL(config: config)
        var request = URLRequest(url: targetURL)
        request.httpMethod = "GET"
        applyAuth(to: &request, config: config)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BiliAPIError.httpStatus(0)
        }
        guard (200...299).contains(http.statusCode) else {
            throw BiliAPIError.httpStatus(http.statusCode)
        }
        return data
    }

    private func buildTargetURL(config: WebDAVConfig) throws -> URL {
        let trimmedBase = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty,
              var baseURL = URL(string: trimmedBase),
              baseURL.scheme?.lowercased() == "https",
              let host = baseURL.host, !host.isEmpty else {
            throw BiliAPIError.invalidURL
        }
        let cleanFile = config.fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFile.isEmpty && !trimmedBase.hasSuffix(cleanFile) {
            baseURL = baseURL.appendingPathComponent(cleanFile)
        }
        return baseURL
    }

    private func applyAuth(to request: inout URLRequest, config: WebDAVConfig) {
        if !config.username.isEmpty || !config.password.isEmpty {
            let token = Data("\(config.username):\(config.password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
    }
}
