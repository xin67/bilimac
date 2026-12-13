import Compression
import Foundation

public actor LiveDanmakuClient {
    private var webSocketTask: URLSessionWebSocketTask?
    private var heartbeatTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var continuation: AsyncStream<LiveRealtimeEvent>.Continuation?
    private let session: URLSession

    public init(sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        self.session = URLSession(configuration: sessionConfiguration)
    }

    public func connect(
        roomId: Int64,
        uid: Int64,
        buvid: String = "",
        serverInfo: LiveDanmakuServerInfo
    ) -> AsyncStream<LiveRealtimeEvent> {
        disconnect()

        let (stream, cont) = AsyncStream<LiveRealtimeEvent>.makeStream()
        self.continuation = cont

        guard let targetHost = serverInfo.hosts.first,
              let wsURL = URL(string: "wss://\(targetHost.host):\(targetHost.wssPort)/sub") else {
            cont.yield(.disconnected("暂无可用的直播弹幕服务器"))
            cont.finish()
            return stream
        }

        var request = URLRequest(url: wsURL)
        request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")

        let task = session.webSocketTask(with: request)
        self.webSocketTask = task
        task.resume()

        var authPayload: [String: Any] = [
            "uid": max(0, uid),
            "roomid": roomId,
            "protover": 3,
            "platform": "web",
            "type": 2,
            "key": serverInfo.token,
        ]
        if !buvid.isEmpty {
            authPayload["buvid"] = buvid
        }
        if let jsonData = try? JSONSerialization.data(withJSONObject: authPayload) {
            let authPacket = Self.encodePacket(operation: 7, body: jsonData)
            task.send(.data(authPacket)) { _ in }
        }

        cont.yield(.connected)

        self.heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                await self?.sendHeartbeat()
            }
        }

        self.receiveTask = Task { [weak self] in
            await self?.receiveLoop()
        }

        return stream
    }

    public func disconnect() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        continuation?.finish()
        continuation = nil
    }

    private func sendHeartbeat() {
        guard let task = webSocketTask else { return }
        let packet = Self.encodePacket(operation: 2, body: Data("[object Object]".utf8))
        task.send(.data(packet)) { _ in }
    }

    private func receiveLoop() async {
        while !Task.isCancelled, let task = webSocketTask {
            do {
                let message = try await task.receive()
                switch message {
                case let .data(data):
                    let events = Self.decodePackets(from: data)
                    for event in events {
                        continuation?.yield(event)
                    }
                case let .string(text):
                    if let data = text.data(using: .utf8) {
                        let events = Self.decodePackets(from: data)
                        for event in events {
                            continuation?.yield(event)
                        }
                    }
                @unknown default:
                    break
                }
            } catch {
                heartbeatTask?.cancel()
                heartbeatTask = nil
                webSocketTask = nil
                if !Task.isCancelled {
                    continuation?.yield(.disconnected(error.localizedDescription))
                    continuation?.finish()
                }
                break
            }
        }
    }

    public static func encodePacket(operation: UInt32, body: Data, protocolVersion: UInt16 = 1) -> Data {
        let headerLength: UInt16 = 16
        let totalLength = UInt32(Int(headerLength) + body.count)
        var data = Data()
        data.reserveCapacity(Int(totalLength))
        data.append(bigEndian: totalLength)
        data.append(bigEndian: headerLength)
        data.append(bigEndian: protocolVersion)
        data.append(bigEndian: operation)
        data.append(bigEndian: UInt32(1))
        data.append(body)
        return data
    }

    public static func decodePackets(from rawData: Data) -> [LiveRealtimeEvent] {
        var events: [LiveRealtimeEvent] = []
        var offset = 0

        while offset + 16 <= rawData.count {
            let packetLength = Int(rawData.readUInt32BigEndian(at: offset))
            let headerLength = Int(rawData.readUInt16BigEndian(at: offset + 4))
            let protoVersion = rawData.readUInt16BigEndian(at: offset + 6)
            let operation = rawData.readUInt32BigEndian(at: offset + 8)

            guard packetLength >= 16, headerLength >= 16, offset + packetLength <= rawData.count else {
                break
            }

            let bodyStart = offset + headerLength
            let bodyEnd = offset + packetLength
            let body = rawData.subdata(in: bodyStart..<bodyEnd)

            switch operation {
            case 3:
                if body.count >= 4 {
                    let popularity = Int(body.readUInt32BigEndian(at: 0))
                    events.append(.popularity(popularity))
                }
            case 5:
                if protoVersion == 2 {
                    if let inflated = decompress(body, algorithm: COMPRESSION_ZLIB) {
                        events.append(contentsOf: decodePackets(from: inflated))
                    }
                } else if protoVersion == 3 {
                    if let inflated = decompress(body, algorithm: COMPRESSION_BROTLI) {
                        events.append(contentsOf: decodePackets(from: inflated))
                    }
                } else {
                    if let event = parseCommandJSON(body) {
                        events.append(event)
                    }
                }
            default:
                break
            }

            offset += packetLength
        }

        return events
    }

    private static func parseCommandJSON(_ data: Data) -> LiveRealtimeEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cmd = obj["cmd"] as? String else {
            return nil
        }

        if cmd.hasPrefix("DANMU_MSG"), let info = obj["info"] as? [Any], info.count >= 3 {
            let text = (info[1] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return nil }
            var uid: Int64 = 0
            var uname = "观众"
            if let userArr = info[2] as? [Any] {
                if let u = userArr.first as? NSNumber {
                    uid = u.int64Value
                }
                if userArr.count > 1, let n = userArr[1] as? String, !n.isEmpty {
                    uname = n
                }
            }
            var colorRGB: UInt32 = 0xFFFFFF
            if let meta = info[0] as? [Any], meta.count > 3, let c = meta[3] as? NSNumber {
                colorRGB = c.uint32Value & 0x00FF_FFFF
            }
            return .danmaku(LiveDanmakuChatMessage(uid: uid, uname: uname, text: text, colorRGB: colorRGB))
        }

        if cmd.hasPrefix("SUPER_CHAT_MESSAGE"), let sc = obj["data"] as? [String: Any] {
            let id = (sc["id"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000)
            let uid = (sc["uid"] as? NSNumber)?.int64Value ?? 0
            let userInfo = sc["user_info"] as? [String: Any]
            let uname = (userInfo?["uname"] as? String) ?? "观众"
            let price = (sc["price"] as? NSNumber)?.intValue ?? 0
            let message = (sc["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bgHex = (sc["background_bottom_color"] as? String) ?? "#2A60B2"
            guard !message.isEmpty else { return nil }
            return .superChat(
                LiveSuperChatItem(
                    id: id,
                    uid: uid,
                    uname: uname,
                    price: price,
                    message: message,
                    backgroundColorHex: bgHex
                )
            )
        }

        return nil
    }

    private static func decompress(_ data: Data, algorithm: compression_algorithm) -> Data? {
        guard !data.isEmpty else { return nil }
        // Strip 2-byte zlib header if using raw COMPRESSION_ZLIB on Apple platforms
        let sourceData: Data
        if algorithm == COMPRESSION_ZLIB && data.count > 2 && data[0] == 0x78 {
            sourceData = data.subdata(in: 2..<data.count)
        } else {
            sourceData = data
        }

        let dummyPointer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummyPointer.deallocate() }

        var stream = compression_stream(
            dst_ptr: dummyPointer,
            dst_size: 0,
            src_ptr: dummyPointer,
            src_size: 0,
            state: nil
        )
        let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, algorithm)
        guard initStatus != COMPRESSION_STATUS_ERROR else { return nil }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 64 * 1024
        let maxOutputBytes = 16 * 1024 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        output.reserveCapacity(min(maxOutputBytes, max(chunkSize, sourceData.count * 4)))

        let succeeded: Bool = sourceData.withUnsafeBytes { rawSrc in
            guard let srcBase = rawSrc.bindMemory(to: UInt8.self).baseAddress else {
                return false
            }
            stream.src_ptr = srcBase
            stream.src_size = sourceData.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        return false
                    }
                    output.append(dstBuffer, count: produced)
                }
                switch status {
                case COMPRESSION_STATUS_OK:
                    continue
                case COMPRESSION_STATUS_END:
                    return true
                default:
                    return false
                }
            }
        }

        return (succeeded && !output.isEmpty) ? output : nil
    }
}

private extension Data {
    mutating func append(bigEndian value: UInt32) {
        var v = value.bigEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func append(bigEndian value: UInt16) {
        var v = value.bigEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    func readUInt32BigEndian(at offset: Int) -> UInt32 {
        let b0 = UInt32(self[offset]) << 24
        let b1 = UInt32(self[offset + 1]) << 16
        let b2 = UInt32(self[offset + 2]) << 8
        let b3 = UInt32(self[offset + 3])
        return b0 | b1 | b2 | b3
    }

    func readUInt16BigEndian(at offset: Int) -> UInt16 {
        (UInt16(self[offset]) << 8) | UInt16(self[offset + 1])
    }
}
