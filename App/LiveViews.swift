import AVFoundation
import AVKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

enum LiveFeedMode: String, CaseIterable, Identifiable, Sendable {
    case recommend = "推荐"
    case following = "关注直播"
    case areas = "分区"
    case search = "搜索"

    var id: String { rawValue }
}

@MainActor
@Observable
final class LiveFeedViewModel {
    private let liveService: LiveService

    var mode: LiveFeedMode = .recommend
    var rooms: [LiveRoomCard] = []
    var areaGroups: [LiveAreaGroup] = []
    var selectedArea: LiveAreaItem?
    var searchKeyword = ""
    var currentPage = 1
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?
    private var requestGeneration = 0

    private struct CachedLivePage {
        var rooms: [LiveRoomCard]
        var page: Int
    }
    private var cachedPages: [String: CachedLivePage] = [:]

    private func cacheKey(mode: LiveFeedMode, area: LiveAreaItem?) -> String {
        switch mode {
        case .recommend: return "recommend"
        case .following: return "following"
        case .areas: return "area_\(area?.parentId ?? 0)_\(area?.id ?? 0)"
        case .search: return "search_\(searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }

    init(liveService: LiveService) {
        self.liveService = liveService
    }

    func loadIfNeeded() async {
        guard rooms.isEmpty, !isLoading else { return }
        await refresh()
    }

    func switchSelection() async {
        if mode == .areas {
            await loadAreasIfNeeded()
        }
        let key = cacheKey(mode: mode, area: selectedArea)
        if let cached = cachedPages[key] {
            rooms = cached.rooms
            currentPage = cached.page
            errorMessage = nil
            return
        }
        if mode == .search && searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rooms = []
            errorMessage = nil
            return
        }
        await refresh()
    }

    func loadAreasIfNeeded() async {
        guard areaGroups.isEmpty else { return }
        if let fetched = try? await liveService.fetchAreas() {
            areaGroups = fetched
            if selectedArea == nil {
                selectedArea = fetched.first?.areas.first
            }
        }
    }

    func refresh() async {
        requestGeneration += 1
        let gen = requestGeneration
        let targetMode = mode
        isLoading = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoading = false
            }
        }

        do {
            currentPage = 1
            let fetched: [LiveRoomCard]
            switch targetMode {
            case .recommend:
                fetched = try await liveService.fetchRecommendRooms(page: 1, pageSize: 24)
            case .following:
                fetched = try await liveService.fetchFollowedLiveRooms(page: 1, pageSize: 24)
            case .areas:
                await loadAreasIfNeeded()
                guard gen == requestGeneration else { return }
                if let area = selectedArea {
                    fetched = try await liveService.fetchRecommendRooms(
                        parentAreaId: area.parentId,
                        areaId: area.id,
                        page: 1,
                        pageSize: 24
                    )
                } else {
                    fetched = try await liveService.fetchRecommendRooms(page: 1, pageSize: 24)
                }
            case .search:
                let trimmed = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    fetched = []
                } else {
                    fetched = try await liveService.searchLiveRooms(keyword: trimmed, page: 1)
                }
            }
            guard gen == requestGeneration else { return }
            rooms = fetched
            let key = cacheKey(mode: targetMode, area: selectedArea)
            cachedPages[key] = CachedLivePage(rooms: fetched, page: 1)
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard !isLoading, !isLoadingMore else { return }
        let targetMode = mode
        let targetArea = selectedArea
        isLoadingMore = true
        errorMessage = nil
        defer { isLoadingMore = false }

        do {
            let nextPage = currentPage + 1
            let fetched: [LiveRoomCard]
            switch targetMode {
            case .recommend:
                fetched = try await liveService.fetchRecommendRooms(page: nextPage, pageSize: 24)
            case .following:
                fetched = try await liveService.fetchFollowedLiveRooms(page: nextPage, pageSize: 24)
            case .areas:
                if let area = targetArea {
                    fetched = try await liveService.fetchRecommendRooms(
                        parentAreaId: area.parentId,
                        areaId: area.id,
                        page: nextPage,
                        pageSize: 24
                    )
                } else {
                    fetched = try await liveService.fetchRecommendRooms(page: nextPage, pageSize: 24)
                }
            case .search:
                let trimmed = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                fetched = try await liveService.searchLiveRooms(keyword: trimmed, page: nextPage)
            }

            var existingIDs = Set(rooms.map(\.id))
            for room in fetched where existingIDs.insert(room.id).inserted {
                rooms.append(room)
            }
            currentPage = nextPage
            let key = cacheKey(mode: targetMode, area: targetArea)
            cachedPages[key] = CachedLivePage(rooms: rooms, page: currentPage)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct LiveFeedScreen: View {
    @Bindable var viewModel: LiveFeedViewModel
    var isActiveTab: Bool = true

    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 320), spacing: BiliSpacing.md),
    ]

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.mode == .areas && !viewModel.areaGroups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BiliSpacing.sm) {
                        ForEach(viewModel.areaGroups.prefix(8)) { group in
                            Menu {
                                ForEach(group.areas.prefix(20)) { area in
                                    Button(area.name) {
                                        viewModel.selectedArea = area
                                        Task { await viewModel.switchSelection() }
                                    }
                                }
                            } label: {
                                let isActive = viewModel.selectedArea?.parentId == group.id
                                Text(isActive ? "\(group.name)·\(viewModel.selectedArea?.name ?? "")" : group.name)
                                    .font(.caption.weight(isActive ? .semibold : .regular))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        isActive ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                                        in: Capsule()
                                    )
                            }
                            .menuStyle(.borderlessButton)
                        }
                    }
                    .padding(.horizontal, BiliSpacing.md)
                    .padding(.vertical, BiliSpacing.sm)
                }
                .fixedSize(horizontal: false, vertical: true)
                Divider()
            } else if viewModel.mode == .search {
                HStack(spacing: BiliSpacing.sm) {
                    TextField("搜索直播间或主播…", text: $viewModel.searchKeyword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task { await viewModel.refresh() }
                        }
                    Button("搜索") {
                        Task { await viewModel.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.vertical, BiliSpacing.sm)
                Divider()
            }

            Group {
                if viewModel.isLoading && viewModel.rooms.isEmpty {
                    VStack(spacing: BiliSpacing.sm) {
                        ProgressView()
                        Text("正在加载直播列表…")
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = viewModel.errorMessage, viewModel.rooms.isEmpty {
                    VStack(spacing: BiliSpacing.md) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text(error)
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        Button("重试") {
                            Task { await viewModel.refresh() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(BiliSpacing.lg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if viewModel.rooms.isEmpty {
                    ContentUnavailableView(
                        viewModel.mode == .search ? "输入关键词搜索直播间" : "暂无在线直播间",
                        systemImage: "dot.radiowaves.left.and.right"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                            ForEach(viewModel.rooms) { room in
                                NavigationLink(value: room) {
                                    LiveRoomCardView(room: room)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(BiliSpacing.md)

                        HStack {
                            Spacer()
                            if viewModel.isLoadingMore {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Button("加载更多直播间") {
                                    Task { await viewModel.loadMore() }
                                }
                                .buttonStyle(.bordered)
                            }
                            Spacer()
                        }
                        .padding(.bottom, BiliSpacing.lg)
                    }
                    .biliScrollEdgeEffect(.soft, for: .top)
                }
            }
        }
        .toolbar {
            if isActiveTab {
                ToolbarItem(placement: .principal) {
                    Picker("直播分类", selection: $viewModel.mode) {
                        ForEach(LiveFeedMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: viewModel.mode) { _, _ in
                        Task { await viewModel.switchSelection() }
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
        .task {
            await viewModel.loadIfNeeded()
        }
    }
}

private struct LiveRoomCardView: View {
    let room: LiveRoomCard

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            ZStack(alignment: .bottomLeading) {
                Color.secondary.opacity(0.12)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        BiliCachedImage(
                            urlString: room.cover,
                            placeholderSymbol: "dot.radiowaves.left.and.right"
                        )
                    }
                    .clipped()

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.68)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                HStack {
                    if !room.areaName.isEmpty {
                        Text(room.areaName)
                            .biliFont(.badge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.45), in: Capsule())
                    }
                    Spacer()
                    Label(BiliNumberFormatter.formatCount(room.online), systemImage: "eye.fill")
                        .biliFont(.metric)
                        .foregroundStyle(.white)
                }
                .padding(8)
            }
            .biliConcentricClip(fallbackRadius: BiliRadius.thumb)

            Text(room.title)
                .biliFont(.cardTitle)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                BiliAvatarView(urlString: room.face, size: 18)

                Text(room.uname.isEmpty ? "主播" : room.uname)
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(6)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }
}

private struct LiveAVPlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = false
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player = nil
    }
}

@MainActor
@Observable
final class LiveRoomDetailViewModel {
    let client: BiliClient
    let liveService: LiveService
    private let danmakuClient = LiveDanmakuClient()

    let seedRoom: LiveRoomCard
    let player = AVPlayer()
    let toastCenter = BiliToastCenter()

    var detail: LiveRoomDetail?
    var streamInfo: LiveStreamInfo?
    var selectedQn: Int = 10000
    var isLoading = false
    var errorMessage: String?

    var liveMessages: [LiveDanmakuChatMessage] = []
    var superChats: [LiveSuperChatItem] = []
    var isDanmakuConnected = false
    var livePopularity: Int = 0
    var draftDanmaku = ""
    var isSendingDanmaku = false

    private var isDisappeared = false
    private var activeReloadTask: Task<Void, Never>?
    private var danmakuListenTask: Task<Void, Never>?

    init(seedRoom: LiveRoomCard, client: BiliClient) {
        self.client = client
        self.seedRoom = seedRoom
        self.liveService = LiveService(client: client)
    }

    var displayTitle: String {
        if let title = detail?.title, !title.isEmpty {
            return title
        }
        return seedRoom.title
    }

    var displayUname: String {
        if let uname = detail?.uname, !uname.isEmpty {
            return uname
        }
        return seedRoom.uname
    }

    var displayFace: String {
        if let face = detail?.face, !face.isEmpty {
            return face
        }
        return seedRoom.face
    }

    var displayUID: Int64 {
        let uid = detail?.uid ?? 0
        return uid > 0 ? uid : seedRoom.uid
    }

    var isLive: Bool {
        if let streamInfo {
            return streamInfo.isLive
        }
        if let detail {
            return detail.isLive
        }
        return true
    }

    func loadInitial() async {
        isDisappeared = false
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let detailTask = liveService.fetchRoomDetail(roomId: seedRoom.roomId)
            async let streamTask = liveService.fetchRoomPlayInfo(roomId: seedRoom.roomId, qn: selectedQn)
            let fetchedDetail = try? await detailTask
            let info = try await streamTask
            guard !isDisappeared, !Task.isCancelled else { return }
            detail = fetchedDetail
            applyStream(info)
            startLiveDanmakuStream(roomId: fetchedDetail?.roomId ?? seedRoom.roomId)
        } catch is CancellationError {
            return
        } catch {
            guard !isDisappeared, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    func selectQuality(_ qn: Int) {
        guard selectedQn != qn else { return }
        selectedQn = qn
        triggerReloadStream()
    }

    func triggerReloadStream() {
        activeReloadTask?.cancel()
        activeReloadTask = Task { [weak self] in
            guard let self else { return }
            await self.reloadStream()
        }
    }

    func reloadStream() async {
        guard !isDisappeared else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let info = try await liveService.fetchRoomPlayInfo(roomId: seedRoom.roomId, qn: selectedQn)
            guard !isDisappeared, !Task.isCancelled else { return }
            applyStream(info)
        } catch is CancellationError {
            return
        } catch {
            guard !isDisappeared, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    func sendDanmaku() async {
        let trimmed = draftDanmaku.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSendingDanmaku else { return }
        isSendingDanmaku = true
        defer { isSendingDanmaku = false }

        let targetRoomId = detail?.roomId ?? seedRoom.roomId
        do {
            try await liveService.sendLiveDanmaku(roomId: targetRoomId, message: trimmed)
            draftDanmaku = ""
            appendLiveMessage(LiveDanmakuChatMessage(uname: "我", text: trimmed))
            toastCenter.show("弹幕已发送", systemImage: "paperplane.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再发送直播弹幕", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("发送弹幕失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func shutdown() {
        isDisappeared = true
        activeReloadTask?.cancel()
        activeReloadTask = nil
        danmakuListenTask?.cancel()
        danmakuListenTask = nil
        let wsClient = danmakuClient
        Task { await wsClient.disconnect() }
        isDanmakuConnected = false
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func startLiveDanmakuStream(roomId: Int64) {
        danmakuListenTask?.cancel()
        danmakuListenTask = Task { [weak self] in
            guard let self else { return }
            do {
                let serverInfo = try await liveService.fetchDanmuInfo(roomId: roomId)
                let uid = (try? await client.router.credentials(for: .main)?.mid) ?? 0
                let buvid = (try? await client.router.resolvedBuvid(for: .main)) ?? ""
                guard !isDisappeared, !Task.isCancelled else { return }

                let stream = await danmakuClient.connect(
                    roomId: roomId,
                    uid: uid,
                    buvid: buvid,
                    serverInfo: serverInfo
                )
                for await event in stream {
                    guard !isDisappeared, !Task.isCancelled else { break }
                    switch event {
                    case .connected:
                        isDanmakuConnected = true
                    case let .popularity(pop):
                        livePopularity = pop
                    case let .danmaku(msg):
                        appendLiveMessage(msg)
                    case let .superChat(sc):
                        superChats.insert(sc, at: 0)
                        if superChats.count > 12 {
                            superChats = Array(superChats.prefix(12))
                        }
                    case .disconnected:
                        isDanmakuConnected = false
                    }
                }
            } catch {
                isDanmakuConnected = false
            }
        }
    }

    private func appendLiveMessage(_ message: LiveDanmakuChatMessage) {
        liveMessages.append(message)
        if liveMessages.count > 120 {
            liveMessages.removeFirst(liveMessages.count - 120)
        }
    }

    private func applyStream(_ info: LiveStreamInfo) {
        streamInfo = info
        selectedQn = info.currentQn

        guard info.isLive else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            errorMessage = "主播当前未开播"
            return
        }

        guard let targetURL = info.streamURLs.first else {
            errorMessage = "未获取到可用的直播播放地址"
            return
        }

        let headers: [String: String] = [
            "Referer": "\(BiliHost.web)/",
            "User-Agent": BiliAppCreds.webUserAgent,
        ]
        let asset = AVURLAsset(
            url: targetURL,
            options: ["AVURLAssetHTTPHeaderFieldsKey": headers]
        )
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        player.play()
    }
}

private struct LivePlayerAspectModifier: ViewModifier {
    let isFullscreen: Bool

    func body(content: Content) -> some View {
        if isFullscreen {
            content
        } else {
            content.aspectRatio(16 / 9, contentMode: .fit)
        }
    }
}

struct LiveRoomDetailView: View {
    @Environment(PlayerFullscreenState.self) private var fullscreenState
    @AppStorage("bilimac.pref.liveFullscreenSCScale") private var scScale: Double = 1.0
    @AppStorage("bilimac.pref.liveFullscreenSCOpacity") private var scOpacity: Double = 0.9
    @State private var viewModel: LiveRoomDetailViewModel
    @State private var isInspectorPresented = true
    @State private var isPresentingLiveTools = false
    @State private var isPresentingLiveExtras = false
    @State private var likeTapCount = 0

    init(room: LiveRoomCard, client: BiliClient) {
        _viewModel = State(initialValue: LiveRoomDetailViewModel(seedRoom: room, client: client))
    }

    private var isPlayerFullscreen: Bool {
        fullscreenState.isActive(for: viewModel.player)
    }

    var body: some View {
        VStack(spacing: 0) {
            playerBox
                .frame(maxWidth: 1080)
                .padding(.horizontal, BiliSpacing.lg)
                .padding(.top, BiliSpacing.lg)

            ScrollView {
                VStack(alignment: .leading, spacing: BiliSpacing.md) {
                    controlBar

                    if let error = viewModel.errorMessage {
                        HStack(spacing: BiliSpacing.sm) {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                            Text(error)
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                        Text(viewModel.displayTitle)
                            .biliFont(.pageTitle)
                            .textSelection(.enabled)

                        HStack(spacing: BiliSpacing.sm) {
                            if viewModel.displayUID > 0 {
                                NavigationLink(
                                    value: UserSpaceRoute(
                                        mid: viewModel.displayUID,
                                        name: viewModel.displayUname,
                                        face: viewModel.displayFace
                                    )
                                ) {
                                    anchorIdentityRow
                                }
                                .buttonStyle(.plain)
                            } else {
                                anchorIdentityRow
                            }

                            Spacer()

                            if let area = viewModel.detail?.areaName, !area.isEmpty {
                                Text(area)
                                    .biliFont(.badge)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                        }
                    }
                }
                .padding(.horizontal, BiliSpacing.lg)
                .padding(.top, BiliSpacing.md)
                .padding(.bottom, BiliSpacing.lg)
                .frame(maxWidth: 1080, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .biliScrollEdgeEffect(.soft, for: .top)
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .inspector(isPresented: $isInspectorPresented) {
            liveChatInspector
                .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
        }
        .sheet(isPresented: $isPresentingLiveTools) {
            LiveAdvancedToolsSheetView(
                roomId: viewModel.detail?.roomId ?? viewModel.seedRoom.roomId,
                service: viewModel.liveService
            )
        }
        .sheet(isPresented: $isPresentingLiveExtras) {
            LiveExtrasSheetView(
                roomId: viewModel.detail?.roomId ?? viewModel.seedRoom.roomId,
                anchorUid: viewModel.displayUID,
                client: viewModel.client
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task {
                        likeTapCount += 1
                        do {
                            let service = LiveRoomExtrasService(client: viewModel.client)
                            try await service.reportLike(
                                roomId: viewModel.detail?.roomId ?? viewModel.seedRoom.roomId,
                                anchorId: viewModel.displayUID,
                                clickTime: 1
                            )
                            viewModel.toastCenter.show("已为直播间点赞 (\(likeTapCount))", systemImage: "hand.thumbsup.fill")
                        } catch {
                            viewModel.toastCenter.show("点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
                        }
                    }
                } label: {
                    Label("点赞", systemImage: "hand.thumbsup")
                }
                .help("为当前直播间点赞")

                Button {
                    isPresentingLiveExtras = true
                } label: {
                    Label("榜单与勋章", systemImage: "trophy")
                }
                .help("查看高能榜/贡献榜与切换佩戴粉丝牌")

                Button {
                    isPresentingLiveTools = true
                } label: {
                    Label("表情与屏蔽", systemImage: "face.smiling")
                }
                .help("直播表情与屏蔽词管理")

                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        isInspectorPresented.toggle()
                    }
                } label: {
                    Label("实时弹幕", systemImage: "sidebar.trailing")
                }
                .help(isInspectorPresented ? "隐藏实时弹幕" : "显示实时弹幕")
            }
        }
        .focusedSceneValue(\.playbackCommandTarget, makeLiveCommandTarget())
        .biliToastHost(center: viewModel.toastCenter)
        .navigationTitle(viewModel.displayTitle)
        .task(id: viewModel.seedRoom.roomId) {
            await viewModel.loadInitial()
        }
        .onDisappear {
            if fullscreenState.isActive(for: viewModel.player) {
                fullscreenState.exitFullscreen()
            }
            viewModel.shutdown()
        }
    }

    private func makeLiveCommandTarget() -> PlaybackCommandTarget {
        PlaybackCommandTarget(
            togglePlayPause: {
                if viewModel.player.timeControlStatus == .playing {
                    viewModel.player.pause()
                } else {
                    viewModel.player.play()
                }
            },
            seekRelative: { _ in },
            adjustVolume: { delta in
                let next = max(0, min(1, viewModel.player.volume + delta))
                viewModel.player.volume = next
                if next > 0 { viewModel.player.isMuted = false }
            },
            toggleMute: {
                viewModel.player.isMuted.toggle()
            },
            setRate: { _ in },
            stepRate: { _ in },
            toggleDanmaku: {
                withAnimation(.snappy(duration: 0.22)) {
                    isInspectorPresented.toggle()
                }
            },
            skipCurrentSponsorSegment: {},
            canSkipSponsorSegment: { false },
            toggleFullscreen: {
                fullscreenState.toggleLiveFullscreen(for: viewModel.player, inAppOnly: false)
            },
            toggleInAppFullscreen: {
                fullscreenState.toggleLiveFullscreen(for: viewModel.player, inAppOnly: true)
            }
        )
    }

    private var playerBox: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if isPlayerFullscreen {
                    Color.black
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay {
                            VStack(spacing: 10) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 24, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                                Text("正在全屏窗口中播放")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.75))
                                Button("退出全屏") {
                                    fullscreenState.exitFullscreen()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                } else {
                    LiveAVPlayerRepresentable(player: viewModel.player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .background(Color.black)
                        .onTapGesture(count: 2) {
                            fullscreenState.toggleLiveFullscreen(for: viewModel.player, inAppOnly: false)
                        }
                }
            }

            if !isPlayerFullscreen {
                BiliGlassGroup(spacing: 8) {
                    HStack(spacing: BiliSpacing.sm) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(viewModel.isLive ? Color.green : Color.secondary)
                                .frame(width: 7, height: 7)
                            Text(viewModel.isLive ? "直播中" : "未开播")
                                .biliFont(.badge)
                        }
                        let online = viewModel.detail?.online ?? (viewModel.seedRoom.online > 0 ? viewModel.seedRoom.online : Int64(viewModel.livePopularity))
                        if online > 0 {
                            Label(BiliNumberFormatter.formatCount(online), systemImage: "eye.fill")
                                .biliFont(.metric)
                        }

                        Divider()
                            .frame(height: 12)
                            .overlay(Color.white.opacity(0.25))

                        Button {
                            fullscreenState.toggleLiveFullscreen(for: viewModel.player, inAppOnly: false)
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .help("系统全屏 (F) · 无边框全屏 (Shift+F)")
                        .contextMenu {
                            Button {
                                fullscreenState.toggleLiveFullscreen(for: viewModel.player, inAppOnly: false)
                            } label: {
                                Label("系统全屏 (F)", systemImage: "arrow.up.left.and.arrow.down.right")
                            }
                            Button {
                                fullscreenState.toggleLiveFullscreen(for: viewModel.player, inAppOnly: true)
                            } label: {
                                Label("无边框全屏 (Shift+F)", systemImage: "rectangle.inset.filled")
                            }
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .biliGlass(.clear, in: Capsule(), dimming: 0.14)
                    .environment(\.colorScheme, .dark)
                    .padding(BiliSpacing.sm)

                    if !viewModel.superChats.isEmpty {
                        LiveFullscreenSuperChatOverlay(
                            superChats: viewModel.superChats,
                            scale: scScale,
                            opacity: scOpacity
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(BiliSpacing.sm)
                    }

                    if viewModel.isLoading {
                        HStack(spacing: BiliSpacing.sm) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在连接直播流…")
                                .biliFont(.meta)
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .biliGlass(.clear, in: Capsule(), dimming: 0.18)
                        .environment(\.colorScheme, .dark)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .clipShape(
            RoundedRectangle(
                cornerRadius: BiliRadius.card,
                style: .continuous
            )
        )
    }

    private var controlBar: some View {
        HStack(spacing: BiliSpacing.sm) {
            if let options = viewModel.streamInfo?.qualityOptions, !options.isEmpty {
                Menu {
                    ForEach(options) { option in
                        Button {
                            viewModel.selectQuality(option.qn)
                        } label: {
                            if option.qn == viewModel.selectedQn {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                } label: {
                    let label = options.first(where: { $0.qn == viewModel.selectedQn })?.label ?? "清晰度"
                    Label(label, systemImage: "slider.horizontal.3")
                }
            }

            Button {
                viewModel.triggerReloadStream()
            } label: {
                Label("刷新直播流", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()

            Text("房间号 \(viewModel.seedRoom.roomId)")
                .biliFont(.metric)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    private var liveChatInspector: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            HStack {
                Label("实时弹幕", systemImage: "bubble.left.and.bubble.right")
                    .biliFont(.sectionTitle)
                Spacer()
                Circle()
                    .fill(viewModel.isDanmakuConnected ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(viewModel.isDanmakuConnected ? "已连接" : "未连接")
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
            }

            if !viewModel.superChats.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(viewModel.superChats.prefix(5)) { sc in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(sc.uname)
                                        .biliFont(.badge)
                                    Spacer(minLength: 4)
                                    Text("¥\(sc.price)")
                                        .biliFont(.metric)
                                }
                                Text(sc.message)
                                    .biliFont(.meta)
                                    .lineLimit(2)
                            }
                            .foregroundStyle(.white)
                            .padding(8)
                            .frame(width: 170, alignment: .leading)
                            .background(Color.accentColor.opacity(0.88), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if viewModel.liveMessages.isEmpty {
                            Text("等待直播弹幕中…")
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, BiliSpacing.md)
                        } else {
                            ForEach(viewModel.liveMessages) { msg in
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text("\(msg.uname)：")
                                        .biliFont(.meta)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Color.accentColor)
                                    Text(msg.text)
                                        .biliFont(.meta)
                                        .foregroundStyle(.primary)
                                }
                                .id(msg.id)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .biliScrollEdgeEffect(.soft, for: .top)
                .onChange(of: viewModel.liveMessages.last?.id) { _, lastID in
                    if let lastID {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 6) {
                TextField("发条弹幕互动…", text: $viewModel.draftDanmaku)
                    .textFieldStyle(.plain)
                    .biliFont(.meta)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Color.primary.opacity(0.06),
                        in: Capsule()
                    )
                    .onSubmit {
                        Task { await viewModel.sendDanmaku() }
                    }

                Button {
                    Task { await viewModel.sendDanmaku() }
                } label: {
                    if viewModel.isSendingDanmaku {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(viewModel.draftDanmaku.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSendingDanmaku)
            }
        }
        .padding(BiliSpacing.md)
    }

    private var anchorIdentityRow: some View {
        HStack(spacing: BiliSpacing.sm) {
            BiliAvatarView(urlString: viewModel.displayFace, size: 30)

            Text(viewModel.displayUname.isEmpty ? "直播主播" : viewModel.displayUname)
                .biliFont(.cardTitle)

            if viewModel.displayUID > 0 {
                Image(systemName: "chevron.right")
                    .biliFont(.meta)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
