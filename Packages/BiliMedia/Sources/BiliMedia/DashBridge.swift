import Foundation
import Network
import os

public protocol MediaByteFetching: Sendable {
    func fetch(
        urls: [URL],
        byteRange: ByteSpan,
        referer: URL,
        userAgent: String
    ) async throws -> Data
}

/// Packet-level bounded `URLSessionDataDelegate` that aborts oversized responses
/// during download (on `expectedContentLength` or cumulative chunk size) without
/// per-byte async iteration overhead.
private final class BoundedURLSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class TaskBox: @unchecked Sendable {
        let maxBytes: Int
        var response: URLResponse?
        var buffer = Data()
        var exceededLimit = false
        var continuation: CheckedContinuation<(Data, URLResponse), Error>?

        init(maxBytes: Int, continuation: CheckedContinuation<(Data, URLResponse), Error>) {
            self.maxBytes = maxBytes
            self.continuation = continuation
        }
    }

    private let boxes = OSAllocatedUnfairLock<[Int: TaskBox]>(initialState: [:])

    func register(task: URLSessionDataTask, maxBytes: Int, continuation: CheckedContinuation<(Data, URLResponse), Error>) {
        boxes.withLock { $0[task.taskIdentifier] = TaskBox(maxBytes: maxBytes, continuation: continuation) }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let shouldCancel = boxes.withLock { map -> Bool in
            guard let box = map[dataTask.taskIdentifier] else { return false }
            box.response = response
            if response.expectedContentLength > Int64(box.maxBytes) {
                box.exceededLimit = true
                return true
            }
            if response.expectedContentLength > 0 {
                box.buffer.reserveCapacity(min(Int(response.expectedContentLength), box.maxBytes))
            }
            return false
        }
        completionHandler(shouldCancel ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let shouldCancel = boxes.withLock { map -> Bool in
            guard let box = map[dataTask.taskIdentifier] else { return false }
            if box.buffer.count + data.count > box.maxBytes {
                box.exceededLimit = true
                box.buffer.removeAll(keepingCapacity: false)
                return true
            }
            box.buffer.append(data)
            return false
        }
        if shouldCancel {
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: (CheckedContinuation<(Data, URLResponse), Error>?, Result<(Data, URLResponse), Error>) = boxes.withLock { map in
            guard let box = map.removeValue(forKey: task.taskIdentifier) else {
                return (nil, .failure(CancellationError()))
            }
            let cont = box.continuation
            box.continuation = nil
            if box.exceededLimit {
                return (cont, .failure(BiliMediaError.upstreamFailed("Upstream response exceeded \(box.maxBytes) byte cap")))
            }
            if let error {
                if (error as NSError).code == NSURLErrorCancelled {
                    return (cont, .failure(CancellationError()))
                }
                return (cont, .failure(error))
            }
            guard let response = box.response ?? task.response else {
                return (cont, .failure(BiliMediaError.upstreamFailed("Missing URLResponse from upstream")))
            }
            return (cont, .success((box.buffer, response)))
        }
        result.0?.resume(with: result.1)
    }
}

public final class URLSessionMediaByteFetcher: MediaByteFetching, Sendable {
    private static let maxSingleFetchBytes = 24 * 1024 * 1024
    private let session: URLSession
    private let sessionDelegate: BoundedURLSessionDelegate
    /// Tracks the last CDN host that succeeded quickly so subsequent segments try it first.
    private let stickyFastHost = OSAllocatedUnfairLock<String?>(initialState: nil)

    public init(sessionConfiguration: URLSessionConfiguration? = nil) {
        let config = (sessionConfiguration?.copy() as? URLSessionConfiguration) ?? .ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 8
        config.timeoutIntervalForRequest = 12.0
        config.timeoutIntervalForResource = 30.0
        config.waitsForConnectivity = false
        let delegate = BoundedURLSessionDelegate()
        self.sessionDelegate = delegate
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    private func fetchBoundedData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                sessionDelegate.register(task: task, maxBytes: Self.maxSingleFetchBytes, continuation: continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    public func fetch(
        urls: [URL],
        byteRange: ByteSpan,
        referer: URL,
        userAgent: String
    ) async throws -> Data {
        guard !urls.isEmpty else {
            throw BiliMediaError.invalidSource("No upstream URLs provided for track")
        }

        let orderedURLs: [URL] = {
            guard urls.count > 1, let fastHost = stickyFastHost.withLock({ $0 }) else { return urls }
            if let idx = urls.firstIndex(where: { $0.host?.lowercased() == fastHost }), idx > 0 {
                var promoted = urls
                let winner = promoted.remove(at: idx)
                promoted.insert(winner, at: 0)
                return promoted
            }
            return urls
        }()

        var lastError: Error = BiliMediaError.upstreamFailed("All upstream URLs failed")

        for (index, url) in orderedURLs.enumerated() {
            try Task.checkCancellation()

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            // Fail fast on slow/stalled primary edges when backup CDN URLs are available
            // so AVPlayer never hits its 5s CoreMedia -12889 timeout.
            let isLastCandidate = (index == orderedURLs.count - 1)
            request.timeoutInterval = isLastCandidate ? 12.0 : 4.0
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(byteRange.rangeHeaderValue, forHTTPHeaderField: "Range")
            request.setValue("keep-alive", forHTTPHeaderField: "Connection")

            do {
                let (data, response) = try await fetchBoundedData(for: request)
                guard let http = response as? HTTPURLResponse else {
                    lastError = BiliMediaError.upstreamFailed("Non-HTTP response from \(url.host ?? "upstream")")
                    continue
                }
                if http.statusCode == 206 {
                    if data.count > Self.maxSingleFetchBytes {
                        lastError = BiliMediaError.upstreamFailed("Upstream HTTP 206 body (\(data.count) bytes) exceeds limit for \(url.host ?? "cdn")")
                        continue
                    }
                    if byteRange.count > 0 && data.isEmpty {
                        lastError = BiliMediaError.upstreamFailed("Upstream HTTP 206 returned empty body for \(url.host ?? "cdn")")
                        continue
                    }
                    if let contentRange = http.value(forHTTPHeaderField: "Content-Range")?.trimmingCharacters(in: .whitespacesAndNewlines),
                       contentRange.lowercased().hasPrefix("bytes ") {
                        let rangeSpec = contentRange.dropFirst("bytes ".count)
                        if let dashIdx = rangeSpec.firstIndex(of: "-"),
                           let parsedStart = Int64(rangeSpec[..<dashIdx]),
                           parsedStart != byteRange.lower {
                            lastError = BiliMediaError.upstreamFailed("Upstream Content-Range start \(parsedStart) != \(byteRange.lower) for \(url.host ?? "cdn")")
                            continue
                        }
                    }
                    if let host = url.host?.lowercased() {
                        stickyFastHost.withLock { $0 = host }
                    }
                    return data
                }
                if http.statusCode == 200 {
                    if data.count > Self.maxSingleFetchBytes || http.expectedContentLength > Int64(Self.maxSingleFetchBytes) {
                        lastError = BiliMediaError.upstreamFailed("Upstream HTTP 200 body (\(data.count) bytes) exceeds limit for \(url.host ?? "cdn")")
                        continue
                    }
                    let start = Int(byteRange.lower)
                    let end = Int(byteRange.upper)
                    guard start >= 0 && start < data.count else {
                        lastError = BiliMediaError.upstreamFailed("Upstream HTTP 200 body (\(data.count) bytes) shorter than range start \(start) for \(url.host ?? "cdn")")
                        continue
                    }
                    if let host = url.host?.lowercased() {
                        stickyFastHost.withLock { $0 = host }
                    }
                    return Data(data[start...min(end, data.count - 1)])
                }
                lastError = BiliMediaError.upstreamFailed("Upstream HTTP \(http.statusCode) for \(url.host ?? "cdn")")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }

        throw BiliMediaError.upstreamFailed(lastError.localizedDescription)
    }
}

private struct IndexedTrack: Sendable {
    let descriptor: MediaTrackDescriptor
    let mimeType: String
    let initSpan: ByteSpan
    let segments: [IndexedSegment]
    let playlist: String
}

private struct BridgeSession: Sendable {
    let token: String
    let source: MediaPlaybackSource
    let video: IndexedTrack
    let audio: IndexedTrack?
    let masterPlaylist: String
}

private struct ParsedHTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
}

private enum ParsedByteRange: Sendable, Equatable {
    case satisfied(lower: Int64, upper: Int64)
    case unsatisfiable
}

public final class DashBridge: Sendable {
    private struct MutableState: @unchecked Sendable {
        var isClosed = false
        var sessionGeneration: UInt64 = 0
        var listener: NWListener?
        var port: UInt16?
        var pendingStartResume: (@Sendable (Result<UInt16, Error>) -> Void)?
        var session: BridgeSession?
        var connections: [UUID: NWConnection] = [:]
        var tasks: [UUID: Task<Void, Never>] = [:]
        var initCache: [String: Data] = [:]
        /// Bounded rolling in-memory segment cache (`"v/0.m4s"`, `"a/0.m4s"`, etc.) for zero-RTT playback.
        var segmentCache: [String: Data] = [:]
        var segmentCacheOrder: [String] = []
        var segmentCacheBytes: Int = 0
        var inFlightPrefetches: [String: Task<Data, Error>] = [:]
    }

    private static let maxSegmentCacheBytes = 24 * 1024 * 1024

    private let fetcher: any MediaByteFetching
    private let queue: DispatchQueue
    private let state = OSAllocatedUnfairLock(initialState: MutableState())

    public var listeningPort: UInt16? {
        state.withLock { $0.port }
    }

    public init(fetcher: any MediaByteFetching = URLSessionMediaByteFetcher()) {
        self.fetcher = fetcher
        self.queue = DispatchQueue(label: "com.bilimac.dashbridge.\(UUID().uuidString)")
    }

    deinit {
        close()
    }

    public func start(source: MediaPlaybackSource, allowHDRVideoRange: Bool = true) async throws -> URL {
        close()
        let gen = state.withLock { st -> UInt64 in
            st.isClosed = false
            st.sessionGeneration &+= 1
            return st.sessionGeneration
        }

        guard !source.video.urls.isEmpty else {
            throw BiliMediaError.invalidSource("Video track has no URLs")
        }
        guard let videoInitStr = source.video.initializationRange,
              let videoIndexStr = source.video.indexRange else {
            throw BiliMediaError.invalidSource("Video track is missing initializationRange or indexRange")
        }

        let videoInitSpan = try ByteSpan(parsing: videoInitStr)
        let videoIndexSpan = try ByteSpan(parsing: videoIndexStr)

        let audioRanges: (ByteSpan, ByteSpan)?
        if let audio = source.audio,
           !audio.urls.isEmpty,
           let aInit = audio.initializationRange,
           let aIndex = audio.indexRange {
            audioRanges = (try ByteSpan(parsing: aInit), try ByteSpan(parsing: aIndex))
        } else {
            audioRanges = nil
        }

        async let videoInitData = fetcher.fetch(
            urls: source.video.urls,
            byteRange: videoInitSpan,
            referer: source.referer,
            userAgent: source.userAgent
        )

        async let videoSidxData = fetcher.fetch(
            urls: source.video.urls,
            byteRange: videoIndexSpan,
            referer: source.referer,
            userAgent: source.userAgent
        )

        async let audioInitData: Data? = { [fetcher] in
            guard let audio = source.audio, let (aInitSpan, _) = audioRanges else {
                return nil
            }
            return try? await fetcher.fetch(
                urls: audio.urls,
                byteRange: aInitSpan,
                referer: source.referer,
                userAgent: source.userAgent
            )
        }()

        async let audioSidxData: Data? = { [fetcher] in
            guard let audio = source.audio, let (_, aIndexSpan) = audioRanges else {
                return nil
            }
            return try await fetcher.fetch(
                urls: audio.urls,
                byteRange: aIndexSpan,
                referer: source.referer,
                userAgent: source.userAgent
            )
        }()

        let (vInitBytes, vBytes, aInitBytes, aBytes) = try await (videoInitData, videoSidxData, audioInitData, audioSidxData)
        guard state.withLock({ !$0.isClosed && $0.sessionGeneration == gen }) else {
            throw CancellationError()
        }
        let videoInitInspection = MP4InitPatcher.inspectAndPatchVideoInit(vInitBytes)
        let (_, videoSegments) = try SegmentIndexParser.parse(vBytes, beginning: videoIndexSpan.lower)
        let videoPlaylist = Self.buildMediaPlaylist(segments: videoSegments)
        let videoTrack = IndexedTrack(
            descriptor: source.video,
            mimeType: "video/mp4",
            initSpan: videoInitSpan,
            segments: videoSegments,
            playlist: videoPlaylist
        )

        let audioTrack: IndexedTrack?
        if let audio = source.audio, let (aInitSpan, aIndexSpan) = audioRanges, let aBytes {
            let (_, audioSegments) = try SegmentIndexParser.parse(aBytes, beginning: aIndexSpan.lower)
            let audioPlaylist = Self.buildMediaPlaylist(segments: audioSegments)
            audioTrack = IndexedTrack(
                descriptor: audio,
                mimeType: "audio/mp4",
                initSpan: aInitSpan,
                segments: audioSegments,
                playlist: audioPlaylist
            )
        } else {
            audioTrack = nil
        }

        let token = UUID().uuidString.lowercased()
        let masterPlaylist = Self.buildMasterPlaylist(
            video: videoTrack,
            audio: audioTrack,
            detectedVideoRange: videoInitInspection.detectedVideoRange,
            allowHDRVideoRange: allowHDRVideoRange
        )
        let session = BridgeSession(
            token: token,
            source: source,
            video: videoTrack,
            audio: audioTrack,
            masterPlaylist: masterPlaylist
        )

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw BiliMediaError.bridgeFailed("Failed to create NWListener: \(error.localizedDescription)")
        }

        let installed = state.withLock { st -> Bool in
            guard !st.isClosed, st.sessionGeneration == gen else { return false }
            st.listener = listener
            st.session = session
            st.initCache.removeAll()
            st.initCache["v/init.mp4"] = videoInitInspection.patchedData
            if let aInitBytes {
                st.initCache["a/init.mp4"] = aInitBytes
            }
            st.segmentCache.removeAll()
            st.segmentCacheOrder.removeAll()
            st.segmentCacheBytes = 0
            return true
        }
        guard installed else {
            listener.cancel()
            throw CancellationError()
        }

        // Proactively warm the first 2 video & audio segments in parallel while AVPlayer parses master.m3u8
        prefetchSegments(trackPrefix: "v", track: videoTrack, indices: [0, 1], source: source, generation: gen)
        if let audioTrack {
            prefetchSegments(trackPrefix: "a", track: audioTrack, indices: [0, 1], source: source, generation: gen)
        }

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let resumeOnce: @Sendable (Result<UInt16, Error>) -> Void = { [weak self] result in
                let shouldResume = resumed.withLock { already -> Bool in
                    if already { return false }
                    already = true
                    return true
                }
                guard shouldResume else { return }
                self?.state.withLock { st in
                    if st.sessionGeneration == gen {
                        st.pendingStartResume = nil
                    }
                }
                continuation.resume(with: result)
            }

            let registeredStart = state.withLock { st -> Bool in
                guard !st.isClosed, st.sessionGeneration == gen else { return false }
                st.pendingStartResume = resumeOnce
                return true
            }
            guard registeredStart else {
                listener.cancel()
                resumeOnce(.failure(CancellationError()))
                return
            }

            listener.stateUpdateHandler = { [weak self] newState in
                switch newState {
                case .ready:
                    if let assignedPort = listener.port?.rawValue, assignedPort > 0 {
                        let accepted = self?.state.withLock { st -> Bool in
                            guard !st.isClosed, st.sessionGeneration == gen else { return false }
                            st.port = assignedPort
                            return true
                        } ?? false
                        if accepted {
                            resumeOnce(.success(assignedPort))
                        } else {
                            listener.cancel()
                            resumeOnce(.failure(CancellationError()))
                        }
                    } else {
                        resumeOnce(.failure(BiliMediaError.bridgeFailed("NWListener ready without port")))
                    }
                case let .failed(error):
                    resumeOnce(.failure(BiliMediaError.bridgeFailed("NWListener failed: \(error.localizedDescription)")))
                case .cancelled:
                    resumeOnce(.failure(BiliMediaError.bridgeFailed("NWListener cancelled before ready")))
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleNewConnection(connection)
            }

            listener.start(queue: queue)
        }

        guard state.withLock({ !$0.isClosed && $0.sessionGeneration == gen }) else {
            listener.cancel()
            throw CancellationError()
        }

        guard let masterURL = URL(string: "http://127.0.0.1:\(port)/\(token)/master.m3u8") else {
            close()
            throw BiliMediaError.bridgeFailed("Failed to compose loopback master.m3u8 URL")
        }
        return masterURL
    }

    public func close() {
        let resources: (NWListener?, [NWConnection], [Task<Void, Never>], [Task<Data, Error>], (@Sendable (Result<UInt16, Error>) -> Void)?) = state.withLock { st in
            st.isClosed = true
            st.sessionGeneration &+= 1
            let listener = st.listener
            let connections = Array(st.connections.values)
            let tasks = Array(st.tasks.values)
            let prefetches = Array(st.inFlightPrefetches.values)
            let pendingStartResume = st.pendingStartResume
            st.listener = nil
            st.port = nil
            st.session = nil
            st.pendingStartResume = nil
            st.connections.removeAll()
            st.tasks.removeAll()
            st.initCache.removeAll()
            st.segmentCache.removeAll()
            st.segmentCacheOrder.removeAll()
            st.segmentCacheBytes = 0
            st.inFlightPrefetches.removeAll()
            return (listener, connections, tasks, prefetches, pendingStartResume)
        }

        resources.4?(.failure(CancellationError()))
        resources.0?.stateUpdateHandler = nil
        resources.0?.newConnectionHandler = nil
        resources.0?.cancel()

        for task in resources.2 {
            task.cancel()
        }
        for prefetch in resources.3 {
            prefetch.cancel()
        }
        for connection in resources.1 {
            connection.cancel()
        }
    }

    // MARK: - Rolling Segment Prefetch Cache

    private func prefetchSegments(
        trackPrefix: String,
        track: IndexedTrack,
        indices: [Int],
        source: MediaPlaybackSource,
        generation: UInt64
    ) {
        for idx in indices {
            guard idx >= 0, idx < track.segments.count else { continue }
            let key = "\(trackPrefix)/\(idx).m4s"
            let span = track.segments[idx].bytes
            // Skip prefetching abnormally huge single segments (> 10 MB)
            guard span.count <= 10 * 1024 * 1024 else { continue }

            let shouldStart = state.withLock { st -> Bool in
                guard !st.isClosed, st.sessionGeneration == generation else { return false }
                if st.segmentCache[key] != nil || st.inFlightPrefetches[key] != nil {
                    return false
                }
                return true
            }
            guard shouldStart else { continue }

            let prefetchTask = Task<Data, Error> { [weak self, fetcher] in
                let data = try await fetcher.fetch(
                    urls: track.descriptor.urls,
                    byteRange: span,
                    referer: source.referer,
                    userAgent: source.userAgent
                )
                self?.storeSegmentInCache(key: key, data: data, generation: generation)
                return data
            }

            state.withLock { st in
                if st.isClosed || st.sessionGeneration != generation {
                    prefetchTask.cancel()
                } else {
                    st.inFlightPrefetches[key] = prefetchTask
                }
            }

            // Clean up inFlightPrefetches entry upon completion
            Task { [weak self] in
                _ = try? await prefetchTask.value
                self?.state.withLock { st in
                    if st.sessionGeneration == generation {
                        _ = st.inFlightPrefetches.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func storeSegmentInCache(key: String, data: Data, generation: UInt64) {
        state.withLock { st in
            guard !st.isClosed, st.sessionGeneration == generation else { return }
            if let existing = st.segmentCache[key] {
                st.segmentCacheBytes -= existing.count
                st.segmentCacheOrder.removeAll { $0 == key }
            }
            st.segmentCache[key] = data
            st.segmentCacheOrder.append(key)
            st.segmentCacheBytes += data.count

            while st.segmentCacheBytes > Self.maxSegmentCacheBytes, !st.segmentCacheOrder.isEmpty {
                let oldestKey = st.segmentCacheOrder.removeFirst()
                if let removed = st.segmentCache.removeValue(forKey: oldestKey) {
                    st.segmentCacheBytes -= removed.count
                }
            }
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        let connectionID = UUID()
        let accepted = state.withLock { st -> Bool in
            guard !st.isClosed else { return false }
            st.connections[connectionID] = connection
            return true
        }
        guard accepted else {
            connection.cancel()
            return
        }

        connection.stateUpdateHandler = { [weak self] newState in
            switch newState {
            case .failed, .cancelled:
                self?.removeConnection(connectionID)
            default:
                break
            }
        }

        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, connectionID: connectionID, accumulated: Data())
    }

    private func receiveHTTPRequest(
        on connection: NWConnection,
        connectionID: UUID,
        accumulated: Data
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] content, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                self.finishConnection(connection, connectionID: connectionID)
                return
            }

            var buffer = accumulated
            if let content {
                buffer.append(content)
            }

            let headerDelimiter = Data("\r\n\r\n".utf8)
            if let delimiterRange = buffer.range(of: headerDelimiter) {
                let headerData = buffer[..<delimiterRange.lowerBound]
                guard let parsed = Self.parseHTTPRequest(headerData) else {
                    self.sendPlainResponse(
                        on: connection,
                        connectionID: connectionID,
                        statusLine: "400 Bad Request",
                        contentType: "text/plain",
                        body: Data("Bad Request".utf8),
                        headOnly: false
                    )
                    return
                }
                self.dispatchRequest(parsed, on: connection, connectionID: connectionID)
                return
            }

            if isComplete || buffer.count > 65_536 {
                self.sendPlainResponse(
                    on: connection,
                    connectionID: connectionID,
                    statusLine: "400 Bad Request",
                    contentType: "text/plain",
                    body: Data("Malformed HTTP Request".utf8),
                    headOnly: false
                )
                return
            }

            self.receiveHTTPRequest(on: connection, connectionID: connectionID, accumulated: buffer)
        }
    }

    private func dispatchRequest(
        _ request: ParsedHTTPRequest,
        on connection: NWConnection,
        connectionID: UUID
    ) {
        let headOnly = (request.method == "HEAD")
        guard request.method == "GET" || headOnly else {
            sendPlainResponse(
                on: connection,
                connectionID: connectionID,
                statusLine: "405 Method Not Allowed",
                contentType: "text/plain",
                body: Data("Method Not Allowed".utf8),
                headOnly: false
            )
            return
        }

        guard let (session, generation) = state.withLock({ st -> (BridgeSession, UInt64)? in
            guard !st.isClosed, let s = st.session else { return nil }
            return (s, st.sessionGeneration)
        }) else {
            sendPlainResponse(
                on: connection,
                connectionID: connectionID,
                statusLine: "503 Service Unavailable",
                contentType: "text/plain",
                body: Data("Bridge Closed".utf8),
                headOnly: headOnly
            )
            return
        }

        let prefix = "/\(session.token)/"
        guard request.path.hasPrefix(prefix) else {
            sendPlainResponse(
                on: connection,
                connectionID: connectionID,
                statusLine: "403 Forbidden",
                contentType: "text/plain",
                body: Data("Forbidden".utf8),
                headOnly: headOnly
            )
            return
        }

        let relativePath = String(request.path.dropFirst(prefix.count))

        switch relativePath {
        case "master.m3u8":
            sendPlainResponse(
                on: connection,
                connectionID: connectionID,
                statusLine: "200 OK",
                contentType: "application/vnd.apple.mpegurl",
                body: Data(session.masterPlaylist.utf8),
                headOnly: headOnly
            )

        case "v/index.m3u8":
            sendPlainResponse(
                on: connection,
                connectionID: connectionID,
                statusLine: "200 OK",
                contentType: "application/vnd.apple.mpegurl",
                body: Data(session.video.playlist.utf8),
                headOnly: headOnly
            )

        case "a/index.m3u8":
            guard let audio = session.audio else {
                sendNotFound(on: connection, connectionID: connectionID, headOnly: headOnly)
                return
            }
            sendPlainResponse(
                on: connection,
                connectionID: connectionID,
                statusLine: "200 OK",
                contentType: "application/vnd.apple.mpegurl",
                body: Data(audio.playlist.utf8),
                headOnly: headOnly
            )

        case "v/init.mp4":
            serveTrackSpan(
                track: session.video,
                span: session.video.initSpan,
                cacheKey: "v/init.mp4",
                segmentKey: nil,
                source: session.source,
                rangeHeader: request.headers["range"],
                headOnly: headOnly,
                generation: generation,
                on: connection,
                connectionID: connectionID
            )

        case "a/init.mp4":
            guard let audio = session.audio else {
                sendNotFound(on: connection, connectionID: connectionID, headOnly: headOnly)
                return
            }
            serveTrackSpan(
                track: audio,
                span: audio.initSpan,
                cacheKey: "a/init.mp4",
                segmentKey: nil,
                source: session.source,
                rangeHeader: request.headers["range"],
                headOnly: headOnly,
                generation: generation,
                on: connection,
                connectionID: connectionID
            )

        default:
            if relativePath.hasPrefix("v/"), relativePath.hasSuffix(".m4s") {
                let indexStr = relativePath.dropFirst(2).dropLast(4)
                guard let segIdx = Int(indexStr),
                      segIdx >= 0, segIdx < session.video.segments.count else {
                    sendNotFound(on: connection, connectionID: connectionID, headOnly: headOnly)
                    return
                }
                if !headOnly {
                    prefetchSegments(
                        trackPrefix: "v",
                        track: session.video,
                        indices: [segIdx + 1, segIdx + 2],
                        source: session.source,
                        generation: generation
                    )
                }
                serveTrackSpan(
                    track: session.video,
                    span: session.video.segments[segIdx].bytes,
                    cacheKey: nil,
                    segmentKey: "v/\(segIdx).m4s",
                    source: session.source,
                    rangeHeader: request.headers["range"],
                    headOnly: headOnly,
                    generation: generation,
                    on: connection,
                    connectionID: connectionID
                )
            } else if relativePath.hasPrefix("a/"), relativePath.hasSuffix(".m4s") {
                let indexStr = relativePath.dropFirst(2).dropLast(4)
                guard let audio = session.audio,
                      let segIdx = Int(indexStr),
                      segIdx >= 0, segIdx < audio.segments.count else {
                    sendNotFound(on: connection, connectionID: connectionID, headOnly: headOnly)
                    return
                }
                if !headOnly {
                    prefetchSegments(
                        trackPrefix: "a",
                        track: audio,
                        indices: [segIdx + 1, segIdx + 2],
                        source: session.source,
                        generation: generation
                    )
                }
                serveTrackSpan(
                    track: audio,
                    span: audio.segments[segIdx].bytes,
                    cacheKey: nil,
                    segmentKey: "a/\(segIdx).m4s",
                    source: session.source,
                    rangeHeader: request.headers["range"],
                    headOnly: headOnly,
                    generation: generation,
                    on: connection,
                    connectionID: connectionID
                )
            } else {
                sendNotFound(on: connection, connectionID: connectionID, headOnly: headOnly)
            }
        }
    }

    private func serveTrackSpan(
        track: IndexedTrack,
        span: ByteSpan,
        cacheKey: String?,
        segmentKey: String?,
        source: MediaPlaybackSource,
        rangeHeader: String?,
        headOnly: Bool,
        generation: UInt64,
        on connection: NWConnection,
        connectionID: UUID
    ) {
        let totalLength = span.count

        let requestedRange: (lower: Int64, upper: Int64, isPartial: Bool)
        if let rangeHeader, !rangeHeader.isEmpty {
            switch Self.parseByteRange(header: rangeHeader, totalLength: totalLength) {
            case let .satisfied(low, high):
                requestedRange = (low, high, true)
            case .unsatisfiable:
                let headers = [
                    "HTTP/1.1 416 Range Not Satisfiable",
                    "Content-Range: bytes */\(totalLength)",
                    "Content-Length: 0",
                    "Connection: close",
                    "",
                    "",
                ].joined(separator: "\r\n")
                sendRaw(Data(headers.utf8), on: connection, connectionID: connectionID)
                return
            }
        } else {
            requestedRange = (0, totalLength - 1, false)
        }

        let responseLength = requestedRange.upper - requestedRange.lower + 1
        if headOnly {
            sendMediaResponse(
                body: Data(),
                contentLength: responseLength,
                totalLength: totalLength,
                range: requestedRange,
                mimeType: track.mimeType,
                on: connection,
                connectionID: connectionID
            )
            return
        }

        if let cacheKey, let cached = state.withLock({ st -> Data? in
            guard !st.isClosed, st.sessionGeneration == generation else { return nil }
            return st.initCache[cacheKey]
        }) {
            let sliced = Self.sliceData(cached, lower: requestedRange.lower, upper: requestedRange.upper)
            sendMediaResponse(
                body: sliced,
                contentLength: Int64(sliced.count),
                totalLength: totalLength,
                range: requestedRange,
                mimeType: track.mimeType,
                on: connection,
                connectionID: connectionID
            )
            return
        }

        if let segmentKey, let cachedSegment = state.withLock({ st -> Data? in
            guard !st.isClosed, st.sessionGeneration == generation else { return nil }
            return st.segmentCache[segmentKey]
        }) {
            let sliced = Self.sliceData(cachedSegment, lower: requestedRange.lower, upper: requestedRange.upper)
            sendMediaResponse(
                body: sliced,
                contentLength: Int64(sliced.count),
                totalLength: totalLength,
                range: requestedRange,
                mimeType: track.mimeType,
                on: connection,
                connectionID: connectionID
            )
            return
        }

        let inFlightTask: Task<Data, Error>? = segmentKey.flatMap { key in
            state.withLock { st -> Task<Data, Error>? in
                guard !st.isClosed, st.sessionGeneration == generation else { return nil }
                return st.inFlightPrefetches[key]
            }
        }

        let taskID = UUID()
        let task = Task { [weak self, fetcher] in
            defer { self?.removeTask(taskID) }
            guard let self else { return }

            do {
                let upstreamData: Data
                if let cacheKey {
                    let rawInit = try await fetcher.fetch(
                        urls: track.descriptor.urls,
                        byteRange: span,
                        referer: source.referer,
                        userAgent: source.userAgent
                    )
                    let fullInit = (cacheKey == "v/init.mp4")
                        ? MP4InitPatcher.inspectAndPatchVideoInit(rawInit).patchedData
                        : rawInit
                    self.state.withLock { st in
                        if !st.isClosed && st.sessionGeneration == generation {
                            st.initCache[cacheKey] = fullInit
                        }
                    }
                    upstreamData = Self.sliceData(
                        fullInit,
                        lower: requestedRange.lower,
                        upper: requestedRange.upper
                    )
                } else if let inFlightTask {
                    let fullSegment = try await inFlightTask.value
                    upstreamData = Self.sliceData(
                        fullSegment,
                        lower: requestedRange.lower,
                        upper: requestedRange.upper
                    )
                } else {
                    let upstreamSpan = try ByteSpan(
                        lower: span.lower + requestedRange.lower,
                        upper: span.lower + requestedRange.upper
                    )
                    upstreamData = try await fetcher.fetch(
                        urls: track.descriptor.urls,
                        byteRange: upstreamSpan,
                        referer: source.referer,
                        userAgent: source.userAgent
                    )
                    if let segmentKey, !requestedRange.isPartial {
                        self.storeSegmentInCache(key: segmentKey, data: upstreamData, generation: generation)
                    }
                }

                guard !Task.isCancelled else { return }
                self.sendMediaResponse(
                    body: upstreamData,
                    contentLength: Int64(upstreamData.count),
                    totalLength: totalLength,
                    range: requestedRange,
                    mimeType: track.mimeType,
                    on: connection,
                    connectionID: connectionID
                )
            } catch is CancellationError {
                self.finishConnection(connection, connectionID: connectionID)
            } catch {
                self.sendPlainResponse(
                    on: connection,
                    connectionID: connectionID,
                    statusLine: "502 Bad Gateway",
                    contentType: "text/plain",
                    body: Data("Upstream fetch failed".utf8),
                    headOnly: false
                )
            }
        }

        let registered = state.withLock { st -> Bool in
            guard !st.isClosed, st.sessionGeneration == generation else { return false }
            st.tasks[taskID] = task
            return true
        }
        if !registered {
            task.cancel()
        }
    }

    private func sendMediaResponse(
        body: Data,
        contentLength: Int64,
        totalLength: Int64,
        range: (lower: Int64, upper: Int64, isPartial: Bool),
        mimeType: String,
        on connection: NWConnection,
        connectionID: UUID
    ) {
        var lines: [String] = [
            range.isPartial ? "HTTP/1.1 206 Partial Content" : "HTTP/1.1 200 OK",
            "Content-Type: \(mimeType)",
            "Accept-Ranges: bytes",
            "Content-Length: \(contentLength)",
        ]
        if range.isPartial {
            lines.append("Content-Range: bytes \(range.lower)-\(range.upper)/\(totalLength)")
        }
        lines.append("Connection: close")
        lines.append("")
        lines.append("")

        var payload = Data(lines.joined(separator: "\r\n").utf8)
        payload.append(body)
        sendRaw(payload, on: connection, connectionID: connectionID)
    }

    private func sendPlainResponse(
        on connection: NWConnection,
        connectionID: UUID,
        statusLine: String,
        contentType: String,
        body: Data,
        headOnly: Bool
    ) {
        let headerString = [
            "HTTP/1.1 \(statusLine)",
            "Content-Type: \(contentType)",
            "Accept-Ranges: bytes",
            "Content-Length: \(body.count)",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")

        var payload = Data(headerString.utf8)
        if !headOnly {
            payload.append(body)
        }
        sendRaw(payload, on: connection, connectionID: connectionID)
    }

    private func sendNotFound(on connection: NWConnection, connectionID: UUID, headOnly: Bool) {
        sendPlainResponse(
            on: connection,
            connectionID: connectionID,
            statusLine: "404 Not Found",
            contentType: "text/plain",
            body: Data("Not Found".utf8),
            headOnly: headOnly
        )
    }

    private func sendRaw(_ data: Data, on connection: NWConnection, connectionID: UUID) {
        connection.send(
            content: data,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] _ in
                self?.finishConnection(connection, connectionID: connectionID)
            }
        )
    }

    private func finishConnection(_ connection: NWConnection, connectionID: UUID) {
        removeConnection(connectionID)
        connection.cancel()
    }

    private func removeConnection(_ id: UUID) {
        state.withLock { _ = $0.connections.removeValue(forKey: id) }
    }

    private func removeTask(_ id: UUID) {
        state.withLock { _ = $0.tasks.removeValue(forKey: id) }
    }

    private static func buildMasterPlaylist(
        video: IndexedTrack,
        audio: IndexedTrack?,
        detectedVideoRange: MP4VideoRange? = nil,
        allowHDRVideoRange: Bool = true
    ) -> String {
        var lines: [String] = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-INDEPENDENT-SEGMENTS",
        ]

        var totalBandwidth = max(video.descriptor.bandwidth, 1)
        var codecsParts: [String] = []
        let normalizedVideoCodec = MP4InitPatcher.normalizeHLSCodecString(video.descriptor.codecs)
        if !normalizedVideoCodec.isEmpty {
            codecsParts.append(normalizedVideoCodec)
        }

        if let audio {
            totalBandwidth += max(audio.descriptor.bandwidth, 0)
            if !audio.descriptor.codecs.isEmpty {
                codecsParts.append(audio.descriptor.codecs)
            }
            lines.append(#"#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Audio",DEFAULT=YES,AUTOSELECT=YES,URI="a/index.m3u8""#)
        }

        var attrs: [String] = ["BANDWIDTH=\(totalBandwidth)"]
        if video.descriptor.width > 0 && video.descriptor.height > 0 {
            attrs.append("RESOLUTION=\(video.descriptor.width)x\(video.descriptor.height)")
        }
        if !codecsParts.isEmpty {
            attrs.append("CODECS=\"\(codecsParts.joined(separator: ","))\"")
        }
        let resolvedVideoRange: String? = {
            guard allowHDRVideoRange else { return nil }
            if let detectedVideoRange {
                switch detectedVideoRange {
                case .pq: return "PQ"
                case .hlg: return "HLG"
                case .sdr: return nil
                }
            }
            if let explicit = video.descriptor.videoRange, !explicit.isEmpty {
                return explicit
            }
            let lower = normalizedVideoCodec.lowercased()
            if lower.hasPrefix("dvh1") || lower.hasPrefix("dvhe") || lower.hasPrefix("dav1")
                || lower.hasPrefix("hev1.2.") || lower.hasPrefix("hvc1.2.") {
                return "PQ"
            }
            return nil
        }()
        if let resolvedVideoRange {
            attrs.append("VIDEO-RANGE=\(resolvedVideoRange)")
        }
        if audio != nil {
            attrs.append(#"AUDIO="audio""#)
        }

        lines.append("#EXT-X-STREAM-INF:\(attrs.joined(separator: ","))")
        lines.append("v/index.m3u8")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func buildMediaPlaylist(segments: [IndexedSegment]) -> String {
        let maxDuration = max(1, Int(ceil(segments.map(\.seconds).max() ?? 1)))
        var lines: [String] = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(maxDuration)",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-MAP:URI=\"init.mp4\"",
        ]
        for (index, segment) in segments.enumerated() {
            lines.append(String(format: "#EXTINF:%.6f,", segment.seconds))
            lines.append("\(index).m4s")
        }
        lines.append("#EXT-X-ENDLIST")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func parseHTTPRequest(_ data: Data) -> ParsedHTTPRequest? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        return ParsedHTTPRequest(method: method, path: path, headers: headers)
    }

    private static func parseByteRange(header: String, totalLength: Int64) -> ParsedByteRange {
        guard totalLength > 0 else { return .unsatisfiable }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes=") else {
            return .unsatisfiable
        }
        let spec = String(trimmed.dropFirst("bytes=".count))
            .split(separator: ",")
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return .unsatisfiable }

        let startPart = parts[0]
        let endPart = parts[1]

        if startPart.isEmpty {
            // Suffix range: bytes=-N
            guard let suffix = Int64(endPart), suffix > 0 else {
                return .unsatisfiable
            }
            let lower = max(0, totalLength - suffix)
            return .satisfied(lower: lower, upper: totalLength - 1)
        }

        guard let lower = Int64(startPart), lower >= 0, lower < totalLength else {
            return .unsatisfiable
        }

        if endPart.isEmpty {
            return .satisfied(lower: lower, upper: totalLength - 1)
        }

        guard let rawUpper = Int64(endPart), rawUpper >= lower else {
            return .unsatisfiable
        }
        let clampedUpper = min(rawUpper, totalLength - 1)
        return .satisfied(lower: lower, upper: clampedUpper)
    }

    private static func sliceData(_ data: Data, lower: Int64, upper: Int64) -> Data {
        guard !data.isEmpty else { return Data() }
        let low = max(0, Int(lower))
        let high = min(data.count - 1, Int(upper))
        guard low <= high else { return Data() }
        return Data(data[low...high])
    }
}
