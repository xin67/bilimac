import Foundation
import BiliWire

public struct GrpcClient: Sendable {
    public let client: BiliClient

    public init(client: BiliClient) {
        self.client = client
    }

    public func unaryCall(
        path: String,
        requestPayload: Data,
        role: AccountRole = .main,
        compressThreshold: Int = 64,
        sessionId: String? = nil
    ) async throws -> Data {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: "\(BiliHost.app)\(normalizedPath)") else {
            throw BiliAPIError.invalidURL
        }

        let accessKey = try await client.router.resolvedAccessKey(for: role) ?? ""
        let buvid = try await client.router.resolvedBuvid(for: role)

        let framedBody: Data
        do {
            framedBody = try GrpcFrameCodec.encode(requestPayload, compressThreshold: compressThreshold)
        } catch {
            throw BiliAPIError.decodingFailed("Failed to encode gRPC frame: \(error)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = HTTPMethod.post.rawValue
        request.httpBody = framedBody

        request.setValue("application/grpc", forHTTPHeaderField: "Content-Type")
        request.setValue("gzip", forHTTPHeaderField: "grpc-encoding")
        request.setValue("gzip,identity", forHTTPHeaderField: "gzip-accept-encoding")
        request.setValue("trailers", forHTTPHeaderField: "te")
        request.setValue(BiliAppCreds.userAgentHD, forHTTPHeaderField: "user-agent")
        request.setValue(nil, forHTTPHeaderField: "Cookie")

        if !buvid.isEmpty {
            request.setValue(buvid, forHTTPHeaderField: "buvid")
        }
        if !accessKey.isEmpty {
            request.setValue("identify_v1 \(accessKey)", forHTTPHeaderField: "authorization")
        }

        let metadata = BiliGrpcMetadata(
            accessKey: accessKey,
            buvid: buvid,
            sessionId: sessionId ?? BiliGrpcMetadata.generateSessionId()
        )
        for (headerKey, headerValue) in metadata.makeHeaders() {
            request.setValue(headerValue, forHTTPHeaderField: headerKey)
        }

        let (data, httpResponse) = try await client.performRawRequest(request)

        let grpcStatus = httpResponse.value(forHTTPHeaderField: "Grpc-Status")?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if grpcStatus == "0" {
            if data.isEmpty {
                return Data()
            }
            do {
                return try GrpcFrameCodec.decode(data)
            } catch {
                throw BiliAPIError.decodingFailed("Failed to decode gRPC response frame: \(error)")
            }
        }

        if let detailsBin = httpResponse.value(forHTTPHeaderField: "Grpc-Status-Details-Bin"),
           !detailsBin.isEmpty,
           let status = try? BiliGrpcStatus.decode(base64: detailsBin) {
            throw BiliAPIError.apiError(code: status.effectiveCode, message: status.effectiveMessage)
        }

        let fallbackCode = grpcStatus.flatMap(Int.init) ?? -1
        let rawMessage = httpResponse.value(forHTTPHeaderField: "Grpc-Message") ?? "gRPC error"
        let decodedMessage = rawMessage.removingPercentEncoding ?? rawMessage
        throw BiliAPIError.apiError(code: fallbackCode, message: decodedMessage)
    }
}
