import Compression
import Foundation

public actor LiveDanmakuClient {
    private var webSocketTask: URLSessionWebSocketTask?
    private var heartbeatTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var continuation: AsyncStream<LiveRealtimeEvent>.Continuation?
    private var connectionID: UInt64 = 0
    private let session: URLSession

    public init(sessionConfiguration: URLSessionConfiguration = .ephemeral) {
        self.session = URLSession(configuration: sessionConfiguration)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func connect(
        roomId: Int64,
        uid: Int64,
        buvid: String = "",
        serverInfo: LiveDanmakuServerInfo
    ) -> AsyncStream<LiveRealtimeEvent> {
        disconnect()

        connectionID &+= 1
        let activeConnectionID = connectionID

        let (stream, cont) = AsyncStream<LiveRealtimeEvent>.makeStream()
        self.continuation = cont
        cont.onTermination = { [weak self] _ in
            Task { await self?.disconnect(ifConnectionID: activeConnectionID) }
        }

        guard !serverInfo.hosts.isEmpty else {
            cont.yield(.disconnected("暂无可用的直播弹幕服务器"))
            cont.finish()
            return stream
        }

        self.receiveTask = Task { [weak self] in
            await self?.connectWithFailoverAndReconnect(
                connectionID: activeConnectionID,
                roomId: roomId,
                uid: uid,
                buvid: buvid,
                serverInfo: serverInfo
            )
        }

        return stream
    }

    private func connectWithFailoverAndReconnect(
        connectionID activeConnectionID: UInt64,
        roomId: Int64,
        uid: Int64,
        buvid: String,
        serverInfo: LiveDanmakuServerInfo
    ) async {
        let hosts = serverInfo.hosts
        let maxReconnectRounds = 5
        var hostCursor = 0
        var reconnectAttempt = 0

        while !Task.isCancelled && self.connectionID == activeConnectionID {
            let targetHost = hosts[hostCursor % hosts.count]
            hostCursor += 1

            guard let wsURL = URL(string: "wss://\(targetHost.host):\(targetHost.wssPort)/sub") else {
                if hostCursor >= hosts.count, self.connectionID == activeConnectionID {
                    continuation?.yield(.disconnected("弹幕服务器地址无效"))
                    continuation?.finish()
                    return
                }
                continue
            }

            var request = URLRequest(url: wsURL)
            request.setValue(BiliAppCreds.webUserAgent, forHTTPHeaderField: "User-Agent")

            let task = session.webSocketTask(with: request)
            guard !Task.isCancelled && self.connectionID == activeConnectionID else {
                task.cancel(with: .normalClosure, reason: nil)
                return
            }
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
                let initialHeartbeat = Self.encodePacket(operation: 2, body: Data("[object Object]".utf8))
                task.send(.data(initialHeartbeat)) { _ in }
            }

            heartbeatTask?.cancel()
            heartbeatTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    guard !Task.isCancelled else { return }
                    await self?.sendHeartbeat(for: activeConnectionID)
                }
            }

            var receivedAnyPacket = false
            var lastError: Error?

            while !Task.isCancelled && self.connectionID == activeConnectionID {
                do {
                    let message = try await task.receive()
                    guard !Task.isCancelled && self.connectionID == activeConnectionID else { break }
                    if !receivedAnyPacket {
                        receivedAnyPacket = true
                        reconnectAttempt = 0
                        continuation?.yield(.connected)
                    }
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
                    lastError = error
                    break
                }
            }

            task.cancel(with: .normalClosure, reason: nil)
            guard self.connectionID == activeConnectionID else { return }
            heartbeatTask?.cancel()
            heartbeatTask = nil
            if webSocketTask === task {
                webSocketTask = nil
            }

            guard !Task.isCancelled else { return }

            continuation?.yield(.disconnected(lastError?.localizedDescription))

            if !receivedAnyPacket && hostCursor < hosts.count {
                continue
            }

            reconnectAttempt += 1
            if reconnectAttempt > maxReconnectRounds {
                continuation?.finish()
                return
            }

            let backoffSeconds = min(15, 2 * reconnectAttempt)
            try? await Task.sleep(for: .seconds(backoffSeconds))
        }
    }

    public func disconnect() {
        connectionID &+= 1
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        continuation?.finish()
        continuation = nil
    }

    private func disconnect(ifConnectionID targetID: UInt64) {
        guard connectionID == targetID else { return }
        disconnect()
    }

    private func sendHeartbeat(for activeConnectionID: UInt64) {
        guard connectionID == activeConnectionID, let task = webSocketTask else { return }
        let packet = Self.encodePacket(operation: 2, body: Data("[object Object]".utf8))
        task.send(.data(packet)) { _ in }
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

    public static func decodePackets(from rawData: Data, depth: Int = 0) -> [LiveRealtimeEvent] {
        guard depth < 3 else { return [] }
        var events: [LiveRealtimeEvent] = []
        var offset = 0

        while offset + 16 <= rawData.count {
            let packetLength = Int(rawData.readUInt32BigEndian(at: offset))
            let headerLength = Int(rawData.readUInt16BigEndian(at: offset + 4))
            let protoVersion = rawData.readUInt16BigEndian(at: offset + 6)
            let operation = rawData.readUInt32BigEndian(at: offset + 8)

            guard packetLength >= 16,
                  headerLength >= 16,
                  headerLength <= packetLength,
                  offset + packetLength <= rawData.count else {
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
                        events.append(contentsOf: decodePackets(from: inflated, depth: depth + 1))
                    }
                } else if protoVersion == 3 {
                    if let inflated = decompress(body, algorithm: COMPRESSION_BROTLI) {
                        events.append(contentsOf: decodePackets(from: inflated, depth: depth + 1))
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
            var isAdmin = false
            if let userArr = info[2] as? [Any] {
                if let u = userArr.first as? NSNumber {
                    uid = u.int64Value
                }
                if userArr.count > 1, let n = userArr[1] as? String, !n.isEmpty {
                    uname = n
                }
                if userArr.count > 2, let adm = userArr[2] as? NSNumber {
                    isAdmin = adm.intValue == 1
                }
            }
            var colorRGB: UInt32 = 0xFFFFFF
            var mode = 1
            var fontSize = 25
            var emoteURL = ""
            var replyName = ""
            var dmid = ""
            if let meta = info[0] as? [Any] {
                if meta.count > 1, let m = meta[1] as? NSNumber { mode = m.intValue }
                if meta.count > 2, let f = meta[2] as? NSNumber { fontSize = f.intValue }
                if meta.count > 3, let c = meta[3] as? NSNumber {
                    colorRGB = c.uint32Value & 0x00FF_FFFF
                }
                if meta.count > 13, let uemote = meta[13] as? [String: Any], let url = uemote["url"] as? String {
                    emoteURL = url
                }
                if meta.count > 15, let extObj = meta[15] as? [String: Any], let extraStr = extObj["extra"] as? String,
                   let extraData = extraStr.data(using: .utf8),
                   let extraDict = try? JSONSerialization.jsonObject(with: extraData) as? [String: Any] {
                    if let r = extraDict["reply_uname"] as? String {
                        replyName = r
                    }
                    if let idStr = extraDict["id_str"] as? String {
                        dmid = idStr
                    }
                }
            }
            var medalName = ""
            var medalLevel = 0
            var medalColorRGB: UInt32 = 0xFB7299
            if info.count > 3, let medalArr = info[3] as? [Any], medalArr.count >= 2 {
                medalLevel = (medalArr[0] as? NSNumber)?.intValue ?? 0
                medalName = (medalArr[1] as? String) ?? ""
                if medalArr.count > 4, let mc = medalArr[4] as? NSNumber {
                    medalColorRGB = mc.uint32Value & 0x00FF_FFFF
                }
            }
            return .danmaku(
                LiveDanmakuChatMessage(
                    dmid: dmid,
                    uid: uid,
                    uname: uname,
                    text: text,
                    colorRGB: colorRGB,
                    fontSize: fontSize,
                    mode: mode,
                    medalName: medalName,
                    medalLevel: medalLevel,
                    medalColorRGB: medalColorRGB,
                    isAdmin: isAdmin,
                    replyName: replyName,
                    emoteURL: emoteURL
                )
            )
        }

        if cmd == "WATCHED_CHANGE", let dataObj = obj["data"] as? [String: Any] {
            let num = (dataObj["num"] as? NSNumber)?.int64Value ?? 0
            let textLarge = (dataObj["text_large"] as? String) ?? ""
            return .watchedCount(num, textLarge)
        }

        if cmd == "ONLINE_RANK_COUNT", let dataObj = obj["data"] as? [String: Any] {
            if let count = (dataObj["count"] as? NSNumber)?.intValue {
                return .popularity(count)
            }
        }

        if cmd == "ROOM_CHANGE", let dataObj = obj["data"] as? [String: Any] {
            if let title = dataObj["title"] as? String, !title.isEmpty {
                return .roomTitleChanged(title)
            }
        }

        if cmd == "LIVE" {
            return .liveStatusChanged(1)
        }

        if cmd == "PREPARING" {
            return .liveStatusChanged(0)
        }

        if cmd == "SUPER_CHAT_MESSAGE_DELETE", let dataObj = obj["data"] as? [String: Any] {
            if let rawIds = dataObj["ids"] as? [Any] {
                let ids = rawIds.compactMap { ($0 as? NSNumber)?.int64Value }
                if !ids.isEmpty {
                    return .superChatDeleted(ids)
                }
            }
            return nil
        }

        if cmd == "SUPER_CHAT_MESSAGE" || cmd == "SUPER_CHAT_MESSAGE_JPN", let sc = obj["data"] as? [String: Any] {
            let id = (sc["id"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000)
            let uid = (sc["uid"] as? NSNumber)?.int64Value ?? 0
            let userInfo = sc["user_info"] as? [String: Any]
            let uname = (userInfo?["uname"] as? String) ?? "观众"
            let face = (userInfo?["face"] as? String) ?? ""
            let price = (sc["price"] as? NSNumber)?.intValue ?? 0
            let message = (sc["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bgHex = (sc["background_bottom_color"] as? String) ?? "#2A60B2"
            let headerHex = (sc["background_color"] as? String) ?? "#EDF5FF"
            let fontHex = (sc["message_font_color"] as? String) ?? "#FFFFFF"
            let startTime = (sc["start_time"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970)
            let timeSec = (sc["time"] as? NSNumber)?.int64Value ?? 60
            let endTime = (sc["end_time"] as? NSNumber)?.int64Value ?? (startTime + timeSec)
            let token = (sc["token"] as? String) ?? ""
            guard !message.isEmpty else { return nil }
            return .superChat(
                LiveSuperChatItem(
                    id: id,
                    uid: uid,
                    uname: uname,
                    face: face,
                    price: price,
                    message: message,
                    backgroundColorHex: bgHex,
                    backgroundHeaderHex: headerHex,
                    messageFontColorHex: fontHex,
                    startTime: startTime,
                    endTime: endTime,
                    token: token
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
