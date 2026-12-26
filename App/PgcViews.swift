import AppKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign
import BiliMedia

enum PgcFeedMode: String, CaseIterable, Identifiable, Sendable {
    case index = "索引发现"
    case timeline = "放送时间表"
    case followAnime = "我的追番"
    case followCinema = "我的追剧"

    var id: String { rawValue }
}

@MainActor
@Observable
final class PgcFeedViewModel {
    let pgcService: PgcService

    var mode: PgcFeedMode = .index
    var selectedSeasonType: PgcSeasonType = .anime
    var items: [PgcCardItem] = []
    var currentPage = 1
    var hasMore = false
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?
    private var requestGeneration = 0

    private struct CachedPgcPage {
        var items: [PgcCardItem]
        var page: Int
        var hasMore: Bool
    }
    private var cachedPages: [String: CachedPgcPage] = [:]

    private func cacheKey(mode: PgcFeedMode, seasonType: PgcSeasonType, userMid: Int64?) -> String {
        switch mode {
        case .index: return "index_\(seasonType.rawValue)"
        case .timeline: return "timeline"
        case .followAnime: return "follow_anime_\(userMid ?? 0)"
        case .followCinema: return "follow_cinema_\(userMid ?? 0)"
        }
    }

    init(pgcService: PgcService) {
        self.pgcService = pgcService
    }

    func loadIfNeeded(userMid: Int64?) async {
        guard items.isEmpty, !isLoading else { return }
        await refresh(userMid: userMid)
    }

    func switchSelection(userMid: Int64?) async {
        let key = cacheKey(mode: mode, seasonType: selectedSeasonType, userMid: userMid)
        if let cached = cachedPages[key] {
            requestGeneration += 1
            isLoading = false
            isLoadingMore = false
            items = cached.items
            currentPage = cached.page
            hasMore = cached.hasMore
            errorMessage = nil
            return
        }
        await refresh(userMid: userMid)
    }

    func refresh(userMid: Int64?) async {
        requestGeneration += 1
        let gen = requestGeneration
        let targetMode = mode
        let targetSeasonType = selectedSeasonType
        isLoading = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoading = false
            }
        }

        do {
            currentPage = 1
            switch targetMode {
            case .timeline:
                return
            case .index:
                let page = try await pgcService.fetchIndex(
                    seasonType: targetSeasonType,
                    page: 1,
                    pageSize: 24
                )
                guard gen == requestGeneration else { return }
                items = page.items
                hasMore = page.hasNext
            case .followAnime:
                guard let mid = userMid, mid > 0 else {
                    items = []
                    hasMore = false
                    return
                }
                let page = try await pgcService.fetchFollowList(mid: mid, type: 1, page: 1, pageSize: 24)
                guard gen == requestGeneration else { return }
                items = page.items
                hasMore = page.hasMore
            case .followCinema:
                guard let mid = userMid, mid > 0 else {
                    items = []
                    hasMore = false
                    return
                }
                let page = try await pgcService.fetchFollowList(mid: mid, type: 2, page: 1, pageSize: 24)
                guard gen == requestGeneration else { return }
                items = page.items
                hasMore = page.hasMore
            }
            let key = cacheKey(mode: targetMode, seasonType: targetSeasonType, userMid: userMid)
            cachedPages[key] = CachedPgcPage(items: items, page: 1, hasMore: hasMore)
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadMore(userMid: Int64?) async {
        guard hasMore, !isLoading, !isLoadingMore else { return }
        let gen = requestGeneration
        let targetMode = mode
        let targetSeasonType = selectedSeasonType
        isLoadingMore = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoadingMore = false
            }
        }

        let nextPage = currentPage + 1
        do {
            let newItems: [PgcCardItem]
            let nextHasMore: Bool
            switch targetMode {
            case .timeline:
                return
            case .index:
                let page = try await pgcService.fetchIndex(
                    seasonType: targetSeasonType,
                    page: nextPage,
                    pageSize: 24
                )
                newItems = page.items
                nextHasMore = page.hasNext
            case .followAnime:
                guard let mid = userMid, mid > 0 else { return }
                let page = try await pgcService.fetchFollowList(mid: mid, type: 1, page: nextPage, pageSize: 24)
                newItems = page.items
                nextHasMore = page.hasMore
            case .followCinema:
                guard let mid = userMid, mid > 0 else { return }
                let page = try await pgcService.fetchFollowList(mid: mid, type: 2, page: nextPage, pageSize: 24)
                newItems = page.items
                nextHasMore = page.hasMore
            }

            guard gen == requestGeneration else { return }
            var existingIDs = Set(items.map(\.id))
            for item in newItems where existingIDs.insert(item.id).inserted {
                items.append(item)
            }
            currentPage = nextPage
            hasMore = nextHasMore && !newItems.isEmpty
            let key = cacheKey(mode: targetMode, seasonType: targetSeasonType, userMid: userMid)
            cachedPages[key] = CachedPgcPage(items: items, page: currentPage, hasMore: hasMore)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct PgcFeedScreen: View {
    @Bindable var viewModel: PgcFeedViewModel
    let userMid: Int64?
    let onRequestLogin: () -> Void
    var isActiveTab: Bool = true

    private let columns = [
        GridItem(.adaptive(minimum: 160, maximum: 220), spacing: BiliSpacing.md),
    ]

    var body: some View {
        Group {
            if viewModel.mode == .timeline {
                PgcTimelineView(client: viewModel.pgcService.client)
            } else if viewModel.mode != .index && (userMid ?? 0) <= 0 {
                LoginRequiredPlaceholderView(
                    title: "登录查看追番与追剧",
                    subtitle: "登录后可同步个人追番、追剧列表与观看进度。",
                    onLogin: onRequestLogin
                )
            } else if viewModel.isLoading && viewModel.items.isEmpty {
                ScrollView(showsIndicators: false) {
                    pgcIndexFilterBar
                    LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                        ForEach(0..<12, id: \.self) { _ in
                            PgcCardSkeletonView()
                        }
                    }
                    .padding(BiliSpacing.md)
                    .biliHideEnclosingScrollbars()
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(true)
                .biliScrollEdgeEffect(.soft, for: .top)
            } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
                VStack(spacing: 0) {
                    pgcIndexFilterBar
                    VStack(spacing: BiliSpacing.md) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        Button("重试") {
                            Task { await viewModel.refresh(userMid: userMid) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.items.isEmpty {
                VStack(spacing: 0) {
                    pgcIndexFilterBar
                    ContentUnavailableView("暂无番剧影视内容", systemImage: "film.stack")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    pgcIndexFilterBar
                    LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                        ForEach(viewModel.items) { item in
                            NavigationLink(value: item) {
                                PgcCardView(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(BiliSpacing.md)

                    if viewModel.hasMore {
                        HStack {
                            Spacer()
                            if viewModel.isLoadingMore {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Button("加载更多") {
                                    Task { await viewModel.loadMore(userMid: userMid) }
                                }
                                .buttonStyle(.bordered)
                            }
                            Spacer()
                        }
                        .padding(.bottom, BiliSpacing.lg)
                    }
                }
                .biliScrollEdgeEffect(.soft, for: .top)
            }
        }
        .toolbar {
            if isActiveTab {
                ToolbarItem(placement: .principal) {
                    Picker("模式", selection: $viewModel.mode) {
                        ForEach(PgcFeedMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: viewModel.mode) { _, _ in
                        Task { await viewModel.switchSelection(userMid: userMid) }
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await viewModel.refresh(userMid: userMid) }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
        .task(id: userMid) {
            await viewModel.loadIfNeeded(userMid: userMid)
        }
    }

    @ViewBuilder
    private var pgcIndexFilterBar: some View {
        if viewModel.mode == .index {
            ScrollView(.horizontal, showsIndicators: false) {
                BiliFilterChipBar(
                    options: PgcSeasonType.allCases.map { BiliTabOption(id: $0, title: $0.displayName) },
                    selection: Binding(
                        get: { viewModel.selectedSeasonType },
                        set: { next in
                            guard viewModel.selectedSeasonType != next else { return }
                            viewModel.selectedSeasonType = next
                            Task { await viewModel.switchSelection(userMid: userMid) }
                        }
                    ),
                    fullWidth: false,
                    useGlass: true
                )
                .padding(.horizontal, BiliSpacing.md)
                .padding(.top, BiliSpacing.sm)
                .padding(.bottom, BiliSpacing.xs)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

func pgcBadgeBackgroundColor(for badge: String) -> Color {
    if badge.contains("会员") || badge.contains("付费") {
        return BiliPalette.biliPink.opacity(0.92)
    }
    if badge.contains("限免") || badge.contains("免费") {
        return Color(red: 0.14, green: 0.66, blue: 0.42).opacity(0.92)
    }
    if badge.contains("预告") || badge.contains("抢先") {
        return Color.orange.opacity(0.92)
    }
    if badge.contains("独家") {
        return Color.accentColor.opacity(0.92)
    }
    return Color.black.opacity(0.72)
}

struct PgcCardView: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    let item: PgcCardItem

    nonisolated static func == (lhs: PgcCardView, rhs: PgcCardView) -> Bool {
        lhs.item == rhs.item
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay {
                        BiliCachedImage(urlString: item.cover)
                            .scaleEffect(isHovered && !reduceMotion ? 1.035 : 1.0)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: isHovered)
                    }
                    .overlay {
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHovered ? 0.20 : 0.0),
                                Color.white.opacity(isHovered ? 0.06 : 0.0),
                                Color.clear,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: isHovered)
                        .allowsHitTesting(false)
                    }
                    .clipped()
                    .biliConcentricClip(fallbackRadius: BiliRadius.cardInner)
                    .overlay {
                        RoundedRectangle(cornerRadius: BiliRadius.cardInner, style: .continuous)
                            .strokeBorder(
                                Color.white.opacity(isHovered ? 0.24 : 0.0),
                                lineWidth: 0.8
                            )
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: isHovered)
                            .allowsHitTesting(false)
                    }

                if !item.badge.isEmpty {
                    Text(item.badge)
                        .biliFont(.badge)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(pgcBadgeBackgroundColor(for: item.badge), in: Capsule())
                        .padding(6)
                }
            }

            Text(item.title)
                .biliFont(.cardTitle)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)

            HStack(spacing: 4) {
                if !item.indexShow.isEmpty {
                    Text(item.indexShow)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if !item.score.isEmpty {
                    Text(item.score)
                        .biliFont(.metric)
                        .foregroundStyle(.orange)
                }
            }
            .biliFont(.meta)
            .foregroundStyle(.secondary)
            .frame(minHeight: 16)
        }
        .padding(6)
        .frame(maxHeight: .infinity, alignment: .top)
        .biliCardSurface(cornerRadius: BiliRadius.card, isHovered: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
    }
}

enum PgcInspectorTab: String, CaseIterable, Identifiable, Sendable {
    case comments = "评论"
    case playlist = "播放列表"

    var id: String { rawValue }
}

@MainActor
@Observable
final class PgcSeasonDetailViewModel {
    private let pgcService: PgcService
    let seedItem: PgcCardItem
    let playerViewModel: VideoDetailViewModel

    var detail: PgcSeasonDetail?
    var currentEpisode: PgcEpisode?
    var activeSectionIndex: Int = 0
    var isPlayingFromSection: Bool = false
    var isReverseOrder: Bool = false
    var isFollowed = false
    var followStatus: Int = 2
    var isLoading = false
    var isUpdatingFollow = false
    var errorMessage: String?

    var toastCenter: BiliToastCenter { playerViewModel.toastCenter }

    var activePlaylistEpisodes: [PgcEpisode] {
        guard let detail else { return [] }
        let base: [PgcEpisode]
        if isPlayingFromSection, detail.sections.indices.contains(activeSectionIndex) {
            base = detail.sections[activeSectionIndex].episodes
        } else if !detail.episodes.isEmpty {
            base = detail.episodes
        } else if detail.sections.indices.contains(activeSectionIndex) {
            base = detail.sections[activeSectionIndex].episodes
        } else {
            base = []
        }
        return isReverseOrder ? Array(base.reversed()) : base
    }

    init(seedItem: PgcCardItem, client: BiliClient, settings: AppSettings) {
        self.seedItem = seedItem
        self.pgcService = PgcService(client: client)
        let placeholderVideo = VideoCardItem(
            bvid: "",
            aid: 0,
            cid: 0,
            title: seedItem.title,
            pic: seedItem.cover,
            duration: 0,
            owner: VideoOwner(mid: 0, name: seedItem.title, face: ""),
            stat: VideoStat(),
            epId: seedItem.epId,
            seasonId: seedItem.seasonId
        )
        self.playerViewModel = VideoDetailViewModel(
            seedItem: placeholderVideo,
            client: client,
            settings: settings
        )
        self.playerViewModel.onPlaybackEndedNext = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.playNextEpisode()
            }
        }
    }

    func load(seasonId: Int64? = nil, preferredEpId: Int64? = nil) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let targetSeasonId = seasonId ?? (seedItem.seasonId > 0 ? seedItem.seasonId : nil)
        let explicitEpId = preferredEpId ?? (seedItem.epId > 0 ? seedItem.epId : nil)

        do {
            let fetched = try await pgcService.fetchSeasonDetail(
                seasonId: targetSeasonId,
                epId: targetSeasonId == nil ? explicitEpId : nil
            )
            detail = fetched
            playerViewModel.pgcType = fetched.type
            isFollowed = fetched.isFollowed
            followStatus = fetched.followStatus

            let localSeasonMem = PlaybackMemoryStore.shared.pgcMemory(forSeasonId: fetched.seasonId)
            let nowTs = Date().timeIntervalSince1970
            let resolvedTargetEpId: Int64? = {
                if let explicitEpId, explicitEpId > 0 {
                    return explicitEpId
                }
                if let local = localSeasonMem, local.epId > 0 {
                    // Prefer local record when server has no history yet, or when local was updated
                    // within the last 2 minutes (before Bilibili's server cache reflects the heartbeat).
                    if fetched.lastEpId <= 0 || (nowTs - local.updatedAt) < 120 {
                        return local.epId
                    }
                }
                if fetched.lastEpId > 0 {
                    return fetched.lastEpId
                }
                return localSeasonMem?.epId
            }()

            let initial = fetched.findInitialEpisode(preferredEpId: resolvedTargetEpId)
            if let secIdx = initial.sectionIndex {
                activeSectionIndex = secIdx
                isPlayingFromSection = true
            } else {
                activeSectionIndex = 0
                isPlayingFromSection = false
            }

            if let ep = initial.episode {
                var resumeTime: Double = 0
                if playerViewModel.settings.autoResumePlayback {
                    if ep.epId == fetched.lastEpId && fetched.lastTime >= 5 {
                        resumeTime = Double(fetched.lastTime)
                    }
                    if let local = localSeasonMem,
                       local.epId == ep.epId,
                       local.timeSeconds >= 5,
                       (resumeTime < 5 || (nowTs - local.updatedAt) < 120) {
                        resumeTime = local.timeSeconds
                    } else if resumeTime < 5,
                              let cidMem = PlaybackMemoryStore.shared.progress(forCid: ep.cid),
                              cidMem.timeSeconds >= 5 {
                        resumeTime = cidMem.timeSeconds
                    }
                    let maxValid = Double(max(0, ep.durationSeconds - 5))
                    if maxValid > 0 && resumeTime >= maxValid {
                        resumeTime = 0
                    }
                }
                await selectEpisode(
                    ep,
                    fromSectionIndex: initial.sectionIndex,
                    preferredStartTime: resumeTime
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func switchSeason(_ season: PgcSeasonBrief) async {
        guard season.seasonId != detail?.seasonId else { return }
        await load(seasonId: season.seasonId, preferredEpId: nil)
    }

    func selectEpisode(
        _ episode: PgcEpisode,
        fromSectionIndex: Int? = nil,
        preferredStartTime: Double = 0
    ) async {
        currentEpisode = episode
        if let secIdx = fromSectionIndex {
            activeSectionIndex = secIdx
            isPlayingFromSection = true
        } else {
            isPlayingFromSection = false
        }
        let seasonTitle = detail?.title ?? seedItem.title
        let seasonId = detail?.seasonId ?? seedItem.seasonId
        let cardItem = episode.toVideoCardItem(seasonTitle: seasonTitle, seasonId: seasonId)
        await playerViewModel.switchToEpisode(
            cardItem,
            preferredStartTime: preferredStartTime,
            pgcType: detail?.type,
            sectionIndex: fromSectionIndex
        )
    }

    func playNextEpisode() async {
        guard let detail, let current = currentEpisode else { return }
        if let idx = detail.episodes.firstIndex(where: { $0.epId == current.epId }) {
            guard idx + 1 < detail.episodes.count else { return }
            await selectEpisode(detail.episodes[idx + 1], fromSectionIndex: nil)
            return
        }
        for (secIdx, section) in detail.sections.enumerated() {
            if let idx = section.episodes.firstIndex(where: { $0.epId == current.epId }) {
                guard idx + 1 < section.episodes.count else { return }
                await selectEpisode(section.episodes[idx + 1], fromSectionIndex: secIdx)
                return
            }
        }
    }

    func toggleFollow() async {
        guard let seasonId = detail?.seasonId ?? (seedItem.seasonId > 0 ? seedItem.seasonId : nil),
              !isUpdatingFollow else {
            return
        }
        isUpdatingFollow = true
        defer { isUpdatingFollow = false }

        let target = !isFollowed
        let label = detail?.pgcTypeLabel ?? "追番"
        do {
            try await pgcService.setFollow(seasonId: seasonId, follow: target)
            isFollowed = target
            if target { followStatus = 2 }
            toastCenter.show(target ? "已\(label)" : "已取消\(label)", systemImage: target ? "heart.fill" : "heart.slash")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再\(label)", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("\(label)操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func updateFollowStatus(_ status: Int) async {
        guard let seasonId = detail?.seasonId ?? (seedItem.seasonId > 0 ? seedItem.seasonId : nil),
              !isUpdatingFollow else {
            return
        }
        isUpdatingFollow = true
        defer { isUpdatingFollow = false }

        let statusName: String
        switch status {
        case 1: statusName = "想看"
        case 2: statusName = "在看"
        case 3: statusName = "看过"
        default: statusName = "已更新"
        }
        do {
            try await pgcService.updateFollowStatus(seasonId: seasonId, status: status)
            isFollowed = true
            followStatus = status
            toastCenter.show("已标记为「\(statusName)」", systemImage: "checkmark.circle.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再操作", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("更新状态失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

/// PiliPlus-modeled Bangumi / PGC direct playback page redesigned with macOS 27 Liquid Glass:
/// - Left column: pinned 16:9 live player stage + clean semantic PGC info card (poster with
///   rating badge, title, follow menu, stats, synopsis), 6-button action bar, season switcher,
///   and extra sections horizontal carousel (特别花絮 / 预告 / etc.).
/// - Right column: native macOS `.inspector` Liquid Glass panel with `评论 N | 播放列表` tabs,
///   quick `发弹幕` + danmaku toggle, and PiliPlus-style episode list with scroll-to-top/bottom/current
///   and reverse-order controls.
struct PgcSeasonDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(PlayerFullscreenState.self) private var fullscreenState

    @State private var viewModel: PgcSeasonDetailViewModel
    @State private var activeInspectorTab: PgcInspectorTab = .playlist
    @State private var hasVisitedCommentsTab = false
    @State private var isInspectorPresented = true
    @State private var isSynopsisExpanded = false
    @State private var isPresentingReviewsSheet = false

    private let onGoHome: (() -> Void)?

    private var isPlayerFullscreen: Bool {
        fullscreenState.isActive(for: viewModel.playerViewModel)
    }

    init(
        item: PgcCardItem,
        client: BiliClient,
        settings: AppSettings = AppSettings(),
        onGoHome: (() -> Void)? = nil
    ) {
        _viewModel = State(
            initialValue: PgcSeasonDetailViewModel(
                seedItem: item,
                client: client,
                settings: settings
            )
        )
        self.onGoHome = onGoHome
    }

    var body: some View {
        GeometryReader { proxy in
            let horizontalPad: CGFloat = 8
            let topPad: CGFloat = 4
            let bottomPad: CGFloat = 10
            let playerCornerRadius: CGFloat = 10
            let availableWidth = max(320, proxy.size.width - horizontalPad * 2)
            let maxWindowedHeight = max(260, proxy.size.height * 0.76)
            let windowedPlayerHeight = min(availableWidth / (16.0 / 9.0), maxWindowedHeight)

            VStack(spacing: 0) {
                Group {
                    if isPlayerFullscreen {
                        ZStack {
                            Color.black
                            VStack(spacing: 10) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 26, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.75))
                                Text("正在全屏窗口中播放")
                                    .biliFont(.controlLabel)
                                    .foregroundStyle(.white.opacity(0.85))
                                Button("退出全屏") {
                                    fullscreenState.exitFullscreen()
                                }
                                .biliGlassButton(prominent: true)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                            }
                        }
                    } else {
                        VideoPlayerStageView(
                            viewModel: viewModel.playerViewModel,
                            isPlayerFullscreen: false,
                            onToggleFullscreen: { fullscreenState.toggleFullscreen(for: viewModel.playerViewModel, inAppOnly: false) },
                            onToggleInAppFullscreen: { fullscreenState.toggleFullscreen(for: viewModel.playerViewModel, inAppOnly: true) },
                            onGoHome: onGoHome
                        )
                        .biliToastHost(center: viewModel.toastCenter)
                    }
                }
                .frame(
                    maxWidth: .infinity,
                    minHeight: windowedPlayerHeight,
                    maxHeight: windowedPlayerHeight
                )
                .clipShape(RoundedRectangle(cornerRadius: playerCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: playerCornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
                        .allowsHitTesting(false)
                }
                .background {
                    pgcVideoAmbientGlow
                }
                .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
                .padding(.horizontal, horizontalPad)
                .padding(.top, topPad)
                .padding(.bottom, bottomPad)

                ScrollView {
                    leftBelowPlayerContent
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                        .padding(.bottom, 18)
                        .biliHideEnclosingScrollbars()
                }
                .scrollIndicators(.hidden)
                .biliScrollEdgeEffect(.soft, for: .all)
                .biliSafeAreaBar(edge: .top, spacing: 0) {
                    pgcDanmakuComposerBar
                        .padding(.horizontal, 8)
                        .padding(.top, 2)
                        .padding(.bottom, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .inspector(isPresented: $isInspectorPresented) {
            pgcInspectorContent
                .inspectorColumnWidth(min: 320, ideal: 360, max: 420)
        }
        .navigationTitle(navigationTitleText)
        .focusedSceneValue(
            \.playbackCommandTarget,
            viewModel.playerViewModel.settings.enableKeyboardControl
                ? viewModel.playerViewModel.makeCommandTarget(
                    toggleFullscreen: { fullscreenState.toggleFullscreen(for: viewModel.playerViewModel, inAppOnly: false) },
                    toggleInAppFullscreen: { fullscreenState.toggleFullscreen(for: viewModel.playerViewModel, inAppOnly: true) }
                )
                : nil
        )
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willMiniaturizeNotification)) { _ in
            if viewModel.playerViewModel.settings.pauseOnMinimize && viewModel.playerViewModel.isCurrentlyPlaying {
                viewModel.playerViewModel.togglePlayPause()
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                if let mediaId = viewModel.detail?.mediaId, mediaId > 0 {
                    Button {
                        isPresentingReviewsSheet = true
                    } label: {
                        Label("番剧点评", systemImage: "star.bubble")
                    }
                    .help("查看番剧短评与长评")
                }
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.playerViewModel.reloadCurrentStream()
                } label: {
                    Label("重新加载播放流", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isLoading || viewModel.playerViewModel.isLoadingStream)
                .accessibilityLabel("重新加载播放流")
            }

            BiliToolbarSpacer(.fixed)

            ToolbarItem(placement: .automatic) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        isInspectorPresented.toggle()
                    }
                } label: {
                    Label(
                        isInspectorPresented ? "隐藏右侧栏" : "显示右侧栏",
                        systemImage: "sidebar.trailing"
                    )
                }
                .accessibilityLabel(isInspectorPresented ? "隐藏评论与播放列表" : "显示评论与播放列表")
                .help(isInspectorPresented ? "收起右侧栏（影院宽幅模式）" : "展开评论与播放列表")
            }
        }
        .sheet(isPresented: $isPresentingReviewsSheet) {
            if let detail = viewModel.detail, detail.mediaId > 0 {
                PgcReviewsSheetView(
                    service: PgcReviewService(client: viewModel.playerViewModel.client),
                    mediaId: detail.mediaId,
                    title: detail.title
                )
            }
        }
        .modifier(VideoPlayerModalSheetsModifier(viewModel: viewModel.playerViewModel))
        .background(WindowLevelSetterView(isFloating: viewModel.playerViewModel.isFloatingWindow))
        .task {
            viewModel.playerViewModel.onPlaybackCompletedStop = { [weak fullscreenState] in
                if viewModel.playerViewModel.settings.autoExitFullscreen, fullscreenState?.isPlayerFullscreen == true {
                    fullscreenState?.exitFullscreen()
                }
            }
            await viewModel.load()
        }
        .onDisappear {
            if fullscreenState.isActive(for: viewModel.playerViewModel) {
                fullscreenState.exitFullscreen()
            }
            viewModel.playerViewModel.shutdown()
        }
    }

    private var navigationTitleText: String {
        let base = viewModel.detail?.title ?? viewModel.seedItem.title
        if let ep = viewModel.currentEpisode {
            return "\(base) · \(ep.displayTitle)"
        }
        return base
    }

    @ViewBuilder
    private var pgcVideoAmbientGlow: some View {
        let playerVM = viewModel.playerViewModel
        if playerVM.settings.enableVideoAmbientGlow
            && !isPlayerFullscreen
            && !playerVM.isAudioOnlyMode
            && !reduceTransparency
            && !reduceMotion {
            Group {
                if playerVM.selectedEngineKind == .avplayer {
                    BiliVideoAmbientGlowView(
                        engine: playerVM.avPlayerEngine,
                        saturation: colorScheme == .dark ? 2.0 : 1.9
                    )
                    .scaleEffect(x: 1.52, y: 1.88)
                } else {
                    BiliCachedImage(
                        urlString: viewModel.currentEpisode?.cover ?? viewModel.detail?.cover ?? viewModel.seedItem.cover,
                        variant: .thumbnail
                    ) {
                        Color.clear
                    }
                    .saturation(colorScheme == .dark ? 2.0 : 1.9)
                    .blur(radius: 42)
                    .scaleEffect(x: 1.12, y: 1.18)
                }
            }
            .opacity(colorScheme == .dark ? 0.85 : 0.72)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    // MARK: - Left Below-Player Content (PiliPlus PgcIntroPage + macOS 27 Semantic Cards)

    private var pgcDanmakuComposerBar: some View {
        @Bindable var playerVM = viewModel.playerViewModel
        return DanmakuComposerBarView(
            isDanmakuEnabled: $playerVM.isDanmakuEnabled,
            draftText: $playerVM.danmakuDraftText,
            sendMode: $playerVM.danmakuSendMode,
            sendFontSize: $playerVM.danmakuSendFontSize,
            sendColorRGB: $playerVM.danmakuSendColorRGB,
            sendColorful: $playerVM.danmakuSendColorful,
            isSending: playerVM.isSendingDanmaku,
            onToggleDanmaku: { playerVM.toggleDanmaku() },
            onOpenSettings: { playerVM.isPresentingDanmakuSettings = true },
            onSend: { Task { await playerVM.sendCurrentDanmaku() } }
        )
    }

    private var leftBelowPlayerContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = viewModel.errorMessage, viewModel.detail == nil {
                HStack(spacing: BiliSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(error)
                        .biliFont(.body)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重试") {
                        Task { await viewModel.load() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(14)
                .biliCardSurface(cornerRadius: BiliRadius.card)
            }

            pgcHeaderInfoCard
            pgcActionBarCard

            if let seasons = viewModel.detail?.seasons, seasons.count > 1 {
                pgcSeasonsStrip(seasons: seasons)
            }
        }
    }

    private var pgcHeaderInfoCard: some View {
        let detail = viewModel.detail
        let coverURL = detail?.cover ?? viewModel.seedItem.cover
        let title = detail?.title ?? viewModel.seedItem.title
        let stat = detail?.stat ?? PgcStat()

        return HStack(alignment: .top, spacing: 14) {
            // Vertical poster with bottom-right rating badge (matches PiliPlus 115x153)
            ZStack(alignment: .bottomTrailing) {
                BiliCachedImage(urlString: coverURL)
                .frame(width: 112, height: 150)
                .biliConcentricClip(fallbackRadius: BiliRadius.cardInner)

                if let score = detail?.ratingScore, score > 0 {
                    Text(String(format: "评分 %.1f", score))
                        .biliFont(.badge)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.92), in: Capsule())
                        .padding(6)
                }
            }
            .shadow(color: .black.opacity(0.16), radius: 8, y: 3)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .center, spacing: 12) {
                    Text(title)
                        .biliFont(.pageTitle)
                        .lineLimit(1)
                        .textSelection(.enabled)

                    Spacer(minLength: 8)

                    pgcFollowButton
                }

                // Meta strip: views · danmaku · schedule · area · pubTimeShow
                HStack(spacing: 10) {
                    if stat.views > 0 {
                        Label(BiliNumberFormatter.formatCount(stat.views), systemImage: "play.circle")
                    }
                    if stat.danmakus > 0 {
                        Label(BiliNumberFormatter.formatCount(stat.danmakus), systemImage: "text.bubble")
                    }
                    if let newEpDesc = detail?.newEpDesc, !newEpDesc.isEmpty {
                        Text(newEpDesc)
                    }
                    if let firstArea = detail?.areas.first, !firstArea.isEmpty {
                        Text(firstArea)
                    }
                    if let pubShow = detail?.pubTimeShow, !pubShow.isEmpty {
                        Text(pubShow)
                    }
                }
                .biliFont(.metric)
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if let evaluate = detail?.evaluate, !evaluate.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("简介：\(evaluate)")
                            .biliFont(.body)
                            .foregroundStyle(.primary.opacity(0.86))
                            .lineLimit(isSynopsisExpanded ? nil : 3)
                            .textSelection(.enabled)

                        if evaluate.count > 90 || evaluate.contains("\n") {
                            Button(isSynopsisExpanded ? "收起简介" : "展开全部") {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                    isSynopsisExpanded.toggle()
                                }
                            }
                            .buttonStyle(.plain)
                            .biliFont(.controlLabel)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                }

                if isSynopsisExpanded {
                    if let styles = detail?.styles, !styles.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(styles.prefix(6), id: \.self) { style in
                                Text(style)
                                    .biliFont(.badge)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(BiliPalette.subtleFill, in: Capsule())
                            }
                        }
                        .padding(.top, 2)
                    }

                    if let actors = detail?.actors, !actors.isEmpty {
                        Text("声优 / 演职员：\(actors.replacingOccurrences(of: "\n", with: " · "))")
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    @ViewBuilder
    private var pgcFollowButton: some View {
        let label = viewModel.detail?.pgcTypeLabel ?? "追番"
        let statusTag: String = {
            switch viewModel.followStatus {
            case 1: return "想看"
            case 2: return "在看"
            case 3: return "看过"
            default: return ""
            }
        }()
        if viewModel.isFollowed {
            Menu {
                Button {
                    Task { await viewModel.updateFollowStatus(1) }
                } label: {
                    if viewModel.followStatus == 1 {
                        Label("想看", systemImage: "checkmark")
                    } else {
                        Text("想看")
                    }
                }
                Button {
                    Task { await viewModel.updateFollowStatus(2) }
                } label: {
                    if viewModel.followStatus == 2 {
                        Label("在看", systemImage: "checkmark")
                    } else {
                        Text("在看")
                    }
                }
                Button {
                    Task { await viewModel.updateFollowStatus(3) }
                } label: {
                    if viewModel.followStatus == 3 {
                        Label("看过", systemImage: "checkmark")
                    } else {
                        Text("看过")
                    }
                }
                Divider()
                Button(role: .destructive) {
                    Task { await viewModel.toggleFollow() }
                } label: {
                    Label("取消\(label)", systemImage: "heart.slash")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                    Text(statusTag.isEmpty ? "已\(label)" : "已\(label) · \(statusTag)")
                        .biliFont(.controlLabel)
                }
                .foregroundStyle(.primary.opacity(0.88))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .biliGlass(.regular, in: Capsule(), interactive: true)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(viewModel.isUpdatingFollow)
        } else {
            Button {
                Task { await viewModel.toggleFollow() }
            } label: {
                Label(label, systemImage: "heart.fill")
                    .biliFont(.controlLabel)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 2)
            }
            .biliGlassButton(prominent: true)
            .tint(BiliPalette.biliPink)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
            .disabled(viewModel.isUpdatingFollow)
        }
    }

    /// 7-button Liquid Glass action bar (点赞 / 投币 / 收藏 / 三连 / 缓存 / 再看 / 分享)
    /// Prefers per-episode stats when fetched, falling back to season stats.
    private var pgcActionBarCard: some View {
        let playerVM = viewModel.playerViewModel
        let seasonStat = viewModel.detail?.stat ?? PgcStat()
        let epStat = playerVM.detail?.stat ?? VideoStat()
        let likeCount = epStat.like > 0 ? epStat.like : seasonStat.likes
        let coinCount = epStat.coin > 0 ? epStat.coin : seasonStat.coins
        let favCount = epStat.favorite > 0 ? epStat.favorite : seasonStat.favorites
        let shareCount = epStat.share > 0 ? epStat.share : seasonStat.share
        let isTripled = playerVM.relation.liked && playerVM.relation.coinCount > 0 && playerVM.relation.favorited

        return BiliGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                pgcActionButton(
                    icon: playerVM.relation.liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                    label: likeCount > 0 ? BiliNumberFormatter.formatCount(likeCount) : "点赞",
                    isActive: playerVM.relation.liked,
                    disabled: playerVM.isUpdatingInteraction,
                    animationTrigger: playerVM.tripleAnimationTrigger
                ) {
                    Task { await playerVM.toggleLike() }
                }
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.85).onEnded { _ in
                        guard !playerVM.isUpdatingInteraction else { return }
                        Task { await playerVM.performTriple() }
                    }
                )
                .help("点击点赞，长按一键三连")

                pgcActionButton(
                    icon: playerVM.relation.coinCount > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle",
                    label: coinCount > 0 ? BiliNumberFormatter.formatCount(coinCount) : "投币",
                    isActive: playerVM.relation.coinCount > 0,
                    disabled: playerVM.isUpdatingInteraction,
                    animationTrigger: playerVM.coinAnimationTrigger
                ) {
                    playerVM.isPresentingCoinSheet = true
                }

                pgcActionButton(
                    icon: playerVM.relation.favorited ? "star.fill" : "star",
                    label: favCount > 0 ? BiliNumberFormatter.formatCount(favCount) : "收藏",
                    isActive: playerVM.relation.favorited,
                    disabled: playerVM.isUpdatingInteraction,
                    animationTrigger: playerVM.tripleAnimationTrigger
                ) {
                    playerVM.openFavSheet()
                }

                pgcActionButton(
                    icon: "sparkles",
                    label: "三连",
                    isActive: isTripled,
                    disabled: playerVM.isUpdatingInteraction,
                    animationTrigger: playerVM.tripleAnimationTrigger
                ) {
                    Task { await playerVM.performTriple() }
                }

                pgcActionButton(
                    icon: "arrow.down.circle",
                    label: "缓存",
                    isActive: false
                ) {
                    playerVM.enqueueOfflineDownload()
                }

                pgcActionButton(
                    icon: "clock",
                    label: "再看",
                    isActive: false,
                    disabled: playerVM.isUpdatingInteraction
                ) {
                    Task { await playerVM.addToWatchLater() }
                }

                pgcActionButton(
                    icon: "square.and.arrow.up",
                    label: shareCount > 0 ? BiliNumberFormatter.formatCount(shareCount) : "分享",
                    isActive: false
                ) {
                    playerVM.isPresentingShareSheet = true
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    private func pgcActionButton(
        icon: String,
        label: String,
        isActive: Bool,
        disabled: Bool = false,
        animationTrigger: Int = 0,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .symbolEffect(.bounce, value: reduceMotion ? false : isActive)
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : animationTrigger)
                Text(label)
                    .biliFont(.metric)
                    .contentTransition(.numericText())
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? BiliPalette.biliPink : Color.primary.opacity(0.78))
            .frame(maxWidth: .infinity, minHeight: 46)
            .biliGlass(
                .regular,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous),
                interactive: true,
                tint: isActive ? BiliPalette.biliPink.opacity(0.35) : nil
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    /// Series / Seasons switcher with native Liquid Glass capsules
    private func pgcSeasonsStrip(seasons: [PgcSeasonBrief]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            BiliGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(seasons) { season in
                        let isSelected = season.seasonId == viewModel.detail?.seasonId
                        Button {
                            Task { await viewModel.switchSeason(season) }
                        } label: {
                            Text(season.seasonTitle)
                                .biliFont(.controlLabel)
                                .fontWeight(isSelected ? .semibold : .regular)
                                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6)
                                .biliGlass(
                                    .regular,
                                    in: Capsule(),
                                    interactive: true,
                                    tint: isSelected ? Color.accentColor.opacity(0.35) : nil
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    // MARK: - Right Native macOS Liquid Glass Inspector (评论 N | 播放列表)

    private var pgcInspectorContent: some View {
        let playerVM = viewModel.playerViewModel
        let activeAid = viewModel.currentEpisode?.aid ?? playerVM.detail?.aid ?? 0
        let replyCount = viewModel.detail?.stat.reply ?? 0
        let replyBadge = replyCount > 0 ? BiliNumberFormatter.formatCount(replyCount) : nil
        let showingComments = activeInspectorTab == .comments

        return ZStack {
            pgcPlaylistPanel
                .opacity(showingComments ? 0 : 1)
                .allowsHitTesting(!showingComments)
                .accessibilityHidden(showingComments)

            if hasVisitedCommentsTab || showingComments {
                Group {
                    if activeAid > 0 {
                        CommentsPanelView(
                            oid: activeAid,
                            viewModel: playerVM.commentsViewModel,
                            currentUserMid: playerVM.currentUserMid,
                            toastCenter: viewModel.toastCenter,
                            isCompactSidebar: true,
                            onSeekTimestamp: { seconds in
                                Task { await playerVM.seek(to: seconds) }
                            }
                        )
                        .id(activeAid)
                    } else {
                        ContentUnavailableView("正在加载当前剧集评论…", systemImage: "text.bubble")
                    }
                }
                .opacity(showingComments ? 1 : 0)
                .allowsHitTesting(showingComments)
                .accessibilityHidden(!showingComments)
            }
        }
        .transaction { $0.animation = nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: activeInspectorTab) { _, newTab in
            if newTab == .comments {
                hasVisitedCommentsTab = true
            }
        }
        .biliSafeAreaBar(edge: .top, spacing: 0) {
            BiliFilterChipBar(
                options: [
                    BiliTabOption(id: PgcInspectorTab.comments, title: "评论", badge: replyBadge),
                    BiliTabOption(id: PgcInspectorTab.playlist, title: "播放列表"),
                ],
                selection: $activeInspectorTab,
                fullWidth: true,
                useGlass: true
            )
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
    }

    private var pgcPlaylistPanel: some View {
        let episodes = viewModel.activePlaylistEpisodes
        let mainEpisodes = viewModel.detail?.episodes ?? []
        let sections = viewModel.detail?.sections ?? []
        let showSourceSwitcher = (!mainEpisodes.isEmpty && !sections.isEmpty) || sections.count > 1

        return ScrollViewReader { proxy in
            Group {
                if viewModel.isLoading && episodes.isEmpty {
                    VStack(spacing: BiliSpacing.sm) {
                        ProgressView()
                        Text("正在加载剧集列表…")
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if episodes.isEmpty {
                    ContentUnavailableView("暂无可播放剧集", systemImage: "play.slash")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(episodes) { ep in
                                pgcPlaylistRow(ep)
                                    .id(ep.epId)
                            }
                        }
                        .padding(10)
                        .biliHideEnclosingScrollbars()
                    }
                    .scrollIndicators(.hidden)
                    .biliScrollEdgeEffect(.soft, for: .all)
                    .onAppear {
                        if let firstId = episodes.first?.epId {
                            DispatchQueue.main.async {
                                proxy.scrollTo(firstId, anchor: .top)
                            }
                        }
                    }
                    .onChange(of: viewModel.isReverseOrder) { _, _ in
                        if let firstId = viewModel.activePlaylistEpisodes.first?.epId {
                            DispatchQueue.main.async {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                    proxy.scrollTo(firstId, anchor: .top)
                                }
                            }
                        }
                    }
                    .onChange(of: viewModel.isPlayingFromSection) { _, _ in
                        if let firstId = viewModel.activePlaylistEpisodes.first?.epId {
                            DispatchQueue.main.async {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                    proxy.scrollTo(firstId, anchor: .top)
                                }
                            }
                        }
                    }
                    .onChange(of: viewModel.activeSectionIndex) { _, _ in
                        if let firstId = viewModel.activePlaylistEpisodes.first?.epId {
                            DispatchQueue.main.async {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                    proxy.scrollTo(firstId, anchor: .top)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .biliSafeAreaBar(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if showSourceSwitcher {
                        ScrollView(.horizontal, showsIndicators: false) {
                            BiliGlassGroup(spacing: 6) {
                                HStack(spacing: 6) {
                                    if !mainEpisodes.isEmpty {
                                        let isMainSelected = !viewModel.isPlayingFromSection
                                        Button {
                                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                                viewModel.isPlayingFromSection = false
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Text("正片")
                                                    .biliFont(.meta)
                                                    .fontWeight(isMainSelected ? .semibold : .regular)
                                                    .lineLimit(1)
                                                Text("\(mainEpisodes.count)")
                                                    .biliFont(.badge)
                                                    .foregroundStyle(isMainSelected ? Color.accentColor.opacity(0.85) : Color.secondary)
                                                    .lineLimit(1)
                                            }
                                            .fixedSize(horizontal: true, vertical: false)
                                            .foregroundStyle(isMainSelected ? Color.accentColor : Color.primary.opacity(0.82))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4.5)
                                            .biliGlass(
                                                .regular,
                                                in: Capsule(),
                                                interactive: true,
                                                tint: isMainSelected ? Color.accentColor.opacity(0.32) : nil
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    ForEach(Array(sections.enumerated()), id: \.element.id) { idx, section in
                                        let isSelected = (viewModel.isPlayingFromSection || mainEpisodes.isEmpty) && viewModel.activeSectionIndex == idx
                                        Button {
                                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                                viewModel.activeSectionIndex = idx
                                                viewModel.isPlayingFromSection = true
                                            }
                                        } label: {
                                            Text(section.title)
                                                .biliFont(.meta)
                                                .fontWeight(isSelected ? .semibold : .regular)
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                                .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.82))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 4.5)
                                                .biliGlass(
                                                    .regular,
                                                    in: Capsule(),
                                                    interactive: true,
                                                    tint: isSelected ? Color.accentColor.opacity(0.32) : nil
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                        }
                    }

                    // Liquid Glass playlist utility bar: top / bottom / locate-current + sort order
                    BiliGlassGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            HStack(spacing: 2) {
                                Button {
                                    if let firstId = episodes.first?.epId {
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                            proxy.scrollTo(firstId, anchor: .top)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "arrow.up.to.line")
                                        .font(.system(size: 12, weight: .medium))
                                        .frame(width: 26, height: 24)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help("回到顶部")

                                Button {
                                    if let lastId = episodes.last?.epId {
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                            proxy.scrollTo(lastId, anchor: .bottom)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "arrow.down.to.line")
                                        .font(.system(size: 12, weight: .medium))
                                        .frame(width: 26, height: 24)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help("滚到底部")

                                Button {
                                    if let activeId = viewModel.currentEpisode?.epId {
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                            proxy.scrollTo(activeId, anchor: .center)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "scope")
                                        .font(.system(size: 12, weight: .medium))
                                        .frame(width: 26, height: 24)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help("定位到当前播放集")
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .biliGlass(.regular, in: Capsule(), interactive: true)

                            Spacer()

                            Button {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                    viewModel.isReverseOrder.toggle()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: viewModel.isReverseOrder ? "arrow.up" : "arrow.down")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(viewModel.isReverseOrder ? "倒序" : "正序")
                                        .biliFont(.meta)
                                }
                                .foregroundStyle(viewModel.isReverseOrder ? Color.accentColor : Color.primary.opacity(0.8))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .biliGlass(
                                    .regular,
                                    in: Capsule(),
                                    interactive: true,
                                    tint: viewModel.isReverseOrder ? Color.accentColor.opacity(0.32) : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .help(viewModel.isReverseOrder ? "当前倒序（最新在前），点击切换为正序" : "当前正序（第1集在前），点击切换为倒序")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                }
            }
        }
    }

    private func pgcPlaylistRow(_ ep: PgcEpisode) -> some View {
        let isPlaying = viewModel.currentEpisode?.epId == ep.epId
        return Button {
            Task {
                await viewModel.selectEpisode(
                    ep,
                    fromSectionIndex: viewModel.isPlayingFromSection ? viewModel.activeSectionIndex : nil
                )
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    BiliCachedImage(urlString: ep.cover)
                    .frame(width: 128, height: 72)
                    .biliConcentricClip(fallbackRadius: BiliRadius.cardInner)

                    if !ep.badge.isEmpty {
                        VStack {
                            HStack {
                                Spacer()
                                pgcEpisodeBadge(ep.badge)
                            }
                            Spacer()
                        }
                        .padding(4)
                    }

                    if ep.durationSeconds > 0 {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Text(BiliDurationParser.format(ep.durationSeconds))
                                    .biliFont(.badge)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        .padding(4)
                    }
                }
                .overlay {
                    if isPlaying {
                        RoundedRectangle(cornerRadius: BiliRadius.cardInner, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 1.75)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(ep.displayTitle)
                        .biliFont(.controlLabel)
                        .fontWeight(isPlaying ? .semibold : .medium)
                        .foregroundStyle(isPlaying ? Color.accentColor : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    if ep.pubTime > 0 {
                        Text(formatPgcPubTime(ep.pubTime))
                            .biliFont(.metric)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
            }
            .padding(7)
            .background(
                isPlaying ? Color.accentColor.opacity(0.10) : Color.clear,
                in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
            )
            .biliCardSurface(cornerRadius: BiliRadius.thumb)
        }
        .buttonStyle(.plain)
    }

    private func pgcEpisodeBadge(_ text: String) -> some View {
        let isVip = text.contains("会员") || text.contains("付费")
        return Text(text)
            .biliFont(.badge)
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                isVip ? Color.accentColor.opacity(0.92) : Color.black.opacity(0.68),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
    }

    private func formatPgcPubTime(_ timestamp: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return date.formatted(
            Date.FormatStyle()
                .year().month(.twoDigits).day(.twoDigits)
                .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        )
    }
}
