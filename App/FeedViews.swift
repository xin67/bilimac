import AppKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

enum FeedMode: Sendable {
    case recommended
    case popular

    var title: String {
        switch self {
        case .recommended:
            return "推荐"
        case .popular:
            return "热门"
        }
    }
}

enum PopularSubTab: String, CaseIterable, Identifiable, Sendable {
    case hot = "综合热门"
    case ranking = "排行榜"
    case weekly = "每周必看"
    case precious = "入站必刷"

    var id: String { rawValue }
}

@MainActor
@Observable
final class FeedViewModel {
    private let feedService: FeedService
    private let libraryService: LibraryService
    private let spaceService: SpaceService
    let settings: AppSettings
    let mode: FeedMode
    let toastCenter = BiliToastCenter()

    var items: [VideoCardItem] = []
    var dismissedIDs: Set<String> = []
    var isLoading = false
    var isLoadingMore = false
    var hasCompletedInitialAttempt = false
    var errorMessage: String?
    var scrollToTopToken = UUID()

    var popularSubTab: PopularSubTab = .hot
    var rankingCategory: RankingCategory = .all
    var weeklyIssues: [PopularWeeklyIssue] = []
    var selectedWeeklyNumber: Int = 0

    private var nextPage = 1
    private var cachedHotNextPage = 1
    private var freshIdx = 0
    private var requestGeneration = 0
    private var backgroundPrefetchTask: Task<Void, Never>?
    private var cachedPopularItems: [String: [VideoCardItem]] = [:]

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    private func popularCacheKey(
        subTab: PopularSubTab,
        ranking: RankingCategory,
        weekly: Int
    ) -> String {
        switch subTab {
        case .hot: return "hot"
        case .ranking: return "ranking_\(ranking.rawValue)"
        case .weekly: return "weekly_\(weekly)"
        case .precious: return "precious"
        }
    }

    init(
        feedService: FeedService,
        libraryService: LibraryService,
        spaceService: SpaceService,
        settings: AppSettings,
        mode: FeedMode
    ) {
        self.feedService = feedService
        self.libraryService = libraryService
        self.spaceService = spaceService
        self.settings = settings
        self.mode = mode
    }

    var visibleItems: [VideoCardItem] {
        let blockedSet = settings.blockedUpMidSet
        let filterRecommended = mode == .recommended
        return items.filter { item in
            if dismissedIDs.contains(item.id) { return false }
            if filterRecommended && settings.shouldFilterFeedItem(item) { return false }
            if item.owner.mid > 0 && blockedSet.contains(item.owner.mid) { return false }
            return true
        }
    }

    var canLoadMore: Bool {
        switch mode {
        case .recommended:
            return true
        case .popular:
            return popularSubTab == .hot
        }
    }

    func dismissItem(_ item: VideoCardItem) {
        dismissedIDs.insert(item.id)
        toastCenter.show("已标记不感兴趣，减少类似内容推荐", systemImage: "hand.thumbsdown")
    }

    func addToWatchLater(_ item: VideoCardItem) async {
        do {
            try await libraryService.addToWatchLater(bvid: item.bvid)
            toastCenter.show("已加入稍后再看", systemImage: "clock.badge.checkmark")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先在侧边栏扫码登录账号后再加入稍后再看", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("加入稍后再看失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func blockOwner(_ item: VideoCardItem) async {
        let mid = item.owner.mid
        guard mid > 0 else { return }
        settings.blockUp(mid: mid, name: item.owner.name)
        dismissedIDs.insert(item.id)
        do {
            try await spaceService.modifyRelation(mid: mid, action: .block)
            toastCenter.show("已拉黑 UP 主「\(item.owner.name)」", systemImage: "person.crop.circle.badge.xmark")
        } catch {
            toastCenter.show("已在本地屏蔽 UP 主「\(item.owner.name)」", systemImage: "person.crop.circle.badge.xmark")
        }
    }

    func loadWhenReady(isBootstrapReady: Bool) async {
        guard isBootstrapReady, items.isEmpty, !isLoading else { return }
        await refresh(userInitiated: false)
    }

    func loadIfNeeded() async {
        guard items.isEmpty, !isLoading else { return }
        await refresh(userInitiated: false)
    }

    func switchPopularSelection() async {
        guard mode == .popular else { return }
        let key = popularCacheKey(
            subTab: popularSubTab,
            ranking: rankingCategory,
            weekly: selectedWeeklyNumber
        )
        if let cached = cachedPopularItems[key], !cached.isEmpty {
            backgroundPrefetchTask?.cancel()
            backgroundPrefetchTask = nil
            requestGeneration += 1
            isLoading = false
            isLoadingMore = false
            items = cached
            errorMessage = nil
            hasCompletedInitialAttempt = true
            if popularSubTab == .hot {
                nextPage = max(2, cachedHotNextPage)
            }
            return
        }
        await refresh(userInitiated: false)
    }

    func refresh(userInitiated: Bool = true) async {
        backgroundPrefetchTask?.cancel()
        backgroundPrefetchTask = nil
        requestGeneration += 1
        let gen = requestGeneration
        let targetSubTab = popularSubTab
        let targetRanking = rankingCategory
        let hadExistingItems = !items.isEmpty
        isLoading = true
        errorMessage = nil
        if userInitiated && hadExistingItems {
            scrollToTopToken = UUID()
        }
        defer {
            if gen == requestGeneration {
                isLoading = false
            }
        }

        // 冷启动自动加载时静默重试瞬时网络/风控抖动，避免一打开就误报“加载失败”
        let maxAttempts = (!userInitiated && !hadExistingItems) ? 3 : 1
        let retryDelaysMs: [UInt64] = [450, 1100]
        var lastError: Error?

        for attempt in 0..<maxAttempts {
            do {
                switch mode {
                case .recommended:
                    let requestIdx = hadExistingItems ? max(1, freshIdx) : 0
                    let fetched: [VideoCardItem]
                    if settings.recommendSourceApp {
                        if let appFetched = try? await feedService.fetchRecommendedApp(freshIdx: max(1, requestIdx)),
                           !appFetched.isEmpty {
                            fetched = appFetched
                        } else {
                            fetched = try await feedService.fetchRecommended(
                                ps: 12,
                                freshIdx: requestIdx,
                                desktop: true,
                                isRefresh: userInitiated && hadExistingItems
                            )
                        }
                    } else {
                        fetched = try await feedService.fetchRecommended(
                            ps: 12,
                            freshIdx: requestIdx,
                            desktop: true,
                            isRefresh: userInitiated && hadExistingItems
                        )
                    }
                    guard gen == requestGeneration else { return }
                    freshIdx = requestIdx + 1

                    withAnimation(.easeOut(duration: 0.22)) {
                        if settings.keepRecommendRefresh && hadExistingItems {
                            let existingIDs = Set(items.map(\.id))
                            let freshUnique = fetched.filter { !existingIDs.contains($0.id) }
                            if !freshUnique.isEmpty {
                                items = freshUnique + items
                            } else if !fetched.isEmpty {
                                items = fetched
                            }
                        } else {
                            items = fetched
                        }
                    }
                    hasCompletedInitialAttempt = true
                    if userInitiated && hadExistingItems {
                        toastCenter.show("已刷新 \(fetched.count) 条推荐视频", systemImage: "arrow.clockwise")
                    }
                    if userInitiated {
                        scrollToTopToken = UUID()
                    }
                    // 首批渲染后后台渐进补齐第二批，铺满桌面大屏无需手动滚动
                    if !hadExistingItems && items.count <= 14 {
                        scheduleProgressiveFill(generation: gen)
                    }
                case .popular:
                    switch targetSubTab {
                    case .hot:
                        nextPage = 1
                        let fetched = try await feedService.fetchPopular(page: nextPage, pageSize: 20)
                        guard gen == requestGeneration else { return }
                        withAnimation(.easeOut(duration: 0.2)) { items = fetched }
                        nextPage += 1
                        cachedHotNextPage = nextPage
                        cachedPopularItems["hot"] = fetched
                    case .ranking:
                        let fetched = try await feedService.fetchRanking(rid: targetRanking.rawValue)
                        guard gen == requestGeneration else { return }
                        withAnimation(.easeOut(duration: 0.2)) { items = fetched }
                        cachedPopularItems["ranking_\(targetRanking.rawValue)"] = fetched
                    case .weekly:
                        if weeklyIssues.isEmpty {
                            let issues = try await feedService.fetchWeeklySeriesList()
                            guard gen == requestGeneration else { return }
                            weeklyIssues = issues
                        }
                        if selectedWeeklyNumber == 0, let latest = weeklyIssues.first {
                            selectedWeeklyNumber = latest.number
                        }
                        let targetWeekly = selectedWeeklyNumber
                        if targetWeekly > 0 {
                            let fetched = try await feedService.fetchWeeklyDetail(number: targetWeekly)
                            guard gen == requestGeneration else { return }
                            withAnimation(.easeOut(duration: 0.2)) { items = fetched }
                            cachedPopularItems["weekly_\(targetWeekly)"] = fetched
                        } else {
                            items = []
                        }
                    case .precious:
                        let fetched = try await feedService.fetchPreciousVideos()
                        guard gen == requestGeneration else { return }
                        withAnimation(.easeOut(duration: 0.2)) { items = fetched }
                        cachedPopularItems["precious"] = fetched
                    }
                    hasCompletedInitialAttempt = true
                    if userInitiated && hadExistingItems {
                        scrollToTopToken = UUID()
                        toastCenter.show("已刷新\(targetSubTab.rawValue)", systemImage: "arrow.clockwise")
                    }
                }
                return
            } catch {
                if Self.isCancellationError(error) || Task.isCancelled {
                    return
                }
                guard gen == requestGeneration else { return }
                lastError = error
                if attempt + 1 < maxAttempts {
                    let delayMs = retryDelaysMs[min(attempt, retryDelaysMs.count - 1)]
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    if Task.isCancelled || gen != requestGeneration { return }
                    continue
                }
            }
        }

        guard gen == requestGeneration, let finalError = lastError else { return }
        hasCompletedInitialAttempt = true
        errorMessage = finalError.localizedDescription
        if userInitiated {
            toastCenter.show("刷新失败：\(finalError.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    private func scheduleProgressiveFill(generation: Int) {
        backgroundPrefetchTask?.cancel()
        backgroundPrefetchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self, self.requestGeneration == generation else { return }
            await self.loadMore()
        }
    }

    func loadMore() async {
        guard canLoadMore, !isLoading, !isLoadingMore else { return }
        let gen = requestGeneration
        isLoadingMore = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoadingMore = false
            }
        }

        do {
            let moreItems: [VideoCardItem]
            switch mode {
            case .recommended:
                let requestIdx = max(1, freshIdx)
                if settings.recommendSourceApp {
                    if let appMore = try? await feedService.fetchRecommendedApp(freshIdx: requestIdx),
                       !appMore.isEmpty {
                        moreItems = appMore
                    } else {
                        moreItems = try await feedService.fetchRecommended(
                            ps: 12,
                            freshIdx: requestIdx,
                            desktop: true,
                            isRefresh: false
                        )
                    }
                } else {
                    moreItems = try await feedService.fetchRecommended(
                        ps: 12,
                        freshIdx: requestIdx,
                        desktop: true,
                        isRefresh: false
                    )
                }
                guard gen == requestGeneration else { return }
                freshIdx = requestIdx + 1
            case .popular:
                moreItems = try await feedService.fetchPopular(page: nextPage, pageSize: 20)
                guard gen == requestGeneration else { return }
                nextPage += 1
                cachedHotNextPage = nextPage
            }

            var existingIDs = Set(items.map(\.id))
            let uniqueNew = moreItems.filter { existingIDs.insert($0.id).inserted }
            if !uniqueNew.isEmpty {
                items.append(contentsOf: uniqueNew)
            }
            if mode == .popular && popularSubTab == .hot {
                cachedPopularItems["hot"] = items
            }
        } catch {
            guard gen == requestGeneration else { return }
            if Self.isCancellationError(error) || Task.isCancelled {
                return
            }
            errorMessage = error.localizedDescription
        }
    }
}

struct FeedGridScreen: View {
    @Bindable var viewModel: FeedViewModel
    var onOpenUserSpace: ((UserSpaceRoute) -> Void)? = nil
    var onOpenVideo: ((VideoCardItem, CGRect) -> Void)? = nil
    var isActiveTab: Bool = true
    var isBootstrapReady: Bool = true

    @State private var pullTracker = FeedPullToRefreshTracker()

    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 320), spacing: BiliSpacing.md),
    ]

    private var cardActionHandlers: VideoCardActionHandlers {
        VideoCardActionHandlers(
            onOpenOwnerSpace: onOpenUserSpace,
            onAddToWatchLater: { item in
                Task { await viewModel.addToWatchLater(item) }
            },
            onNotInterested: { item in
                viewModel.dismissItem(item)
            },
            onBlockOwner: { item in
                Task { await viewModel.blockOwner(item) }
            }
        )
    }

    private var isShowingInitialSkeleton: Bool {
        viewModel.visibleItems.isEmpty && (
            !isBootstrapReady ||
            viewModel.isLoading ||
            (!viewModel.hasCompletedInitialAttempt && viewModel.errorMessage == nil)
        )
    }

    var body: some View {
        Group {
                if isShowingInitialSkeleton {
                    ScrollView {
                        if viewModel.mode == .popular && hasPopularSecondaryFilter {
                            popularHeaderBar
                        }
                        LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                            ForEach(0..<12, id: \.self) { _ in
                                VideoCardSkeletonView()
                            }
                        }
                        .padding(BiliSpacing.md)
                        .biliHideEnclosingScrollbars()
                    }
                    .scrollIndicators(.hidden)
                    .scrollDisabled(true)
                    .biliScrollEdgeEffect(.soft, for: .top)
                } else if let error = viewModel.errorMessage, viewModel.visibleItems.isEmpty {
                    VStack(spacing: 0) {
                        if viewModel.mode == .popular && hasPopularSecondaryFilter {
                            popularHeaderBar
                        }
                        VStack(spacing: BiliSpacing.md) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.system(size: 34))
                                .foregroundStyle(.secondary)
                            Text("暂时无法连接")
                                .font(.title3)
                                .fontWeight(.semibold)
                            Text(error)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 400)
                            Button("重新加载") {
                                Task { await viewModel.refresh(userInitiated: true) }
                            }
                            .biliGlassButton(prominent: true)
                            .buttonBorderShape(.capsule)
                        }
                        .padding(BiliSpacing.lg)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            FeedScrollViewBridge(tracker: pullTracker)
                                .frame(height: 0)
                                .id("feed-top")

                            if viewModel.mode == .popular && hasPopularSecondaryFilter {
                                popularHeaderBar
                            }

                            if let error = viewModel.errorMessage {
                                HStack(spacing: BiliSpacing.sm) {
                                    Image(systemName: "exclamationmark.circle")
                                        .foregroundStyle(.orange)
                                    Text(error)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("重试") {
                                        Task { await viewModel.refresh(userInitiated: true) }
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.horizontal, BiliSpacing.md)
                                .padding(.top, BiliSpacing.sm)
                            }

                            let visible = viewModel.visibleItems
                            let isRanking = viewModel.mode == .popular && viewModel.popularSubTab == .ranking
                            let triggerID: String? = visible.count >= 6 ? visible[visible.count - 6].id : visible.last?.id
                            LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                                ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                                    FeedHeroVideoCardCell(
                                        item: item,
                                        rankNumber: isRanking ? (index + 1) : nil,
                                        actionHandlers: cardActionHandlers,
                                        onOpenVideo: onOpenVideo
                                    )
                                    .onAppear {
                                        if viewModel.canLoadMore && item.id == triggerID {
                                            Task { await viewModel.loadMore() }
                                        }
                                    }
                                }

                                if viewModel.isLoadingMore && viewModel.canLoadMore {
                                    ForEach(0..<4, id: \.self) { idx in
                                        VideoCardSkeletonView()
                                            .id("feed-more-skeleton-\(idx)")
                                            .transition(.opacity)
                                    }
                                }
                            }
                            .padding(BiliSpacing.md)
                            .biliHideEnclosingScrollbars()

                            if !visible.isEmpty && viewModel.canLoadMore && !viewModel.isLoadingMore {
                                Color.clear
                                    .frame(height: 1)
                                    .onAppear {
                                        Task { await viewModel.loadMore() }
                                    }
                                    .padding(.bottom, BiliSpacing.md)
                            }
                        }
                        .scrollIndicators(.hidden)
                        .biliScrollEdgeEffect(.soft, for: .top)
                        .modifier(
                            FeedPullToRefreshModifier(
                                tracker: pullTracker,
                                isLoading: viewModel.isLoading
                            )
                        )
                        .refreshable {
                            await viewModel.refresh(userInitiated: true)
                        }
                        .onChange(of: viewModel.scrollToTopToken) { _, _ in
                            withAnimation(.easeOut(duration: 0.22)) {
                                proxy.scrollTo("feed-top", anchor: .top)
                            }
                        }
                    }
                }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .toolbar {
            if isActiveTab && viewModel.mode == .popular {
                ToolbarItem(id: "popular-subtab", placement: .principal) {
                    Picker("热门分类", selection: $viewModel.popularSubTab) {
                        ForEach(PopularSubTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: viewModel.popularSubTab) { _, _ in
                        Task { await viewModel.switchPopularSelection() }
                    }
                }
            }
            if isActiveTab {
                ToolbarItem(id: "feed-refresh-\(viewModel.mode.title)", placement: .primaryAction) {
                    Button {
                        Task { await viewModel.refresh(userInitiated: true) }
                    } label: {
                        if viewModel.isLoading {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 16, height: 16)
                        } else {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(viewModel.isLoading)
                    .help("刷新\(viewModel.mode.title) (⌘R)")
                }
            }
        }
        .task(id: isBootstrapReady) {
            await viewModel.loadWhenReady(isBootstrapReady: isBootstrapReady)
        }
    }

    private var hasPopularSecondaryFilter: Bool {
        viewModel.popularSubTab == .ranking || (viewModel.popularSubTab == .weekly && !viewModel.weeklyIssues.isEmpty)
    }

    private var popularHeaderBar: some View {
        HStack(spacing: BiliSpacing.md) {
            if viewModel.popularSubTab == .ranking {
                Picker("排行分区", selection: $viewModel.rankingCategory) {
                    ForEach(RankingCategory.allCases) { cat in
                        Text(cat.displayName).tag(cat)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
                .onChange(of: viewModel.rankingCategory) { _, _ in
                    Task { await viewModel.switchPopularSelection() }
                }
            } else if viewModel.popularSubTab == .weekly && !viewModel.weeklyIssues.isEmpty {
                Picker("每周期数", selection: $viewModel.selectedWeeklyNumber) {
                    ForEach(viewModel.weeklyIssues.prefix(30)) { issue in
                        Text("\(issue.name) · \(issue.subject)").tag(issue.number)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 300)
                .onChange(of: viewModel.selectedWeeklyNumber) { _, _ in
                    Task { await viewModel.switchPopularSelection() }
                }
            }

            Spacer()
        }
        .padding(.horizontal, BiliSpacing.md)
        .padding(.vertical, BiliSpacing.sm)
    }
}

enum SearchTab: String, CaseIterable, Identifiable, Sendable {
    case video = "视频"
    case bangumi = "番剧"
    case mediaFT = "影视"
    case live = "直播间"
    case user = "用户"
    case article = "专栏"

    var id: String { rawValue }
}

@MainActor
@Observable
final class SearchViewModel {
    private static let historyStorageKey = "biliMac.searchHistory"

    private let searchService: SearchService
    private let settings: AppSettings?
    private var suggestTask: Task<Void, Never>?
    let toastCenter = BiliToastCenter()

    var activeTab: SearchTab = .video
    var keyword = ""
    var submittedKeyword = ""

    // 视频筛选
    var order: SearchOrder = .totalrank
    var durationFilter: SearchDurationFilter = .all
    var pubTimeFilter: SearchPubTimeFilter = .all
    var videoZoneFilter: SearchVideoZoneFilter = .all

    // 用户筛选
    var userOrder: SearchUserOrder = .defaultOrder
    var userTypeFilter: SearchUserTypeFilter = .all

    // 专栏筛选
    var articleOrder: SearchArticleOrder = .totalrank
    var articleCategoryFilter: SearchArticleCategoryFilter = .all

    // 发现页数据（热搜、完整榜单、搜索发现、默认词、历史）
    var suggestions: [String] = []
    var trendingItems: [SearchTrendingItem] = []
    var fullTrendingItems: [SearchTrendingItem] = []
    var fullTrendingTopCount: Int = 0
    var recommendItems: [SearchTrendingItem] = []
    var defaultSearchWord: SearchDefaultWordInfo? = nil
    var searchHistory: [String] = []

    var isRefreshingTrending = false
    var isRefreshingRecommend = false
    var isLoadingFullTrending = false

    // 无痕/记录搜索开关（与 AppSettings 双向同步）
    var recordSearchHistory: Bool {
        get { settings?.recordSearchHistory ?? true }
        set {
            settings?.recordSearchHistory = newValue
            toastCenter.show(
                newValue ? "已开启搜索历史记录" : "已切换为无痕搜索（不记录历史）",
                systemImage: newValue ? "clock.arrow.circlepath" : "eye.slash"
            )
        }
    }

    var searchPlaceholder: String {
        if let show = defaultSearchWord?.showName, !show.isEmpty {
            return show
        }
        return "搜索视频、番剧、直播间、用户或 BV/av/cv/ss/UID…"
    }

    // 结果页数据
    var items: [VideoCardItem] = []
    var bangumiItems: [PgcCardItem] = []
    var mediaFTItems: [PgcCardItem] = []
    var liveItems: [LiveRoomCard] = []
    var articleItems: [ArticleCardItem] = []
    var userItems: [SearchUserItem] = []
    var currentPage = 1
    var totalPages = 1
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    init(searchService: SearchService, settings: AppSettings? = nil) {
        self.searchService = searchService
        self.settings = settings
        self.searchHistory = UserDefaults.standard.stringArray(forKey: Self.historyStorageKey) ?? []
    }

    // MARK: - 智能直达解析（BV / av / cv / ss / UID）

    var directBVIDCard: VideoCardItem? {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^BV[0-9A-Za-z]{10}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return VideoCardItem(
            bvid: trimmed,
            aid: 0,
            title: "直达视频 \(trimmed)",
            pic: "",
            duration: 0,
            owner: VideoOwner()
        )
    }

    var directAVCard: VideoCardItem? {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[aA][vV]\d{1,12}$"#, options: .regularExpression) != nil,
              let aid = Int64(trimmed.dropFirst(2)), aid > 0 else {
            return nil
        }
        return VideoCardItem(
            bvid: BiliIdConverter.av2bv(aid),
            aid: aid,
            title: "直达视频 av\(aid)",
            pic: "",
            duration: 0,
            owner: VideoOwner()
        )
    }

    var directArticleCard: ArticleCardItem? {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[cC][vV]\d{1,12}$"#, options: .regularExpression) != nil,
              let cvId = Int64(trimmed.dropFirst(2)), cvId > 0 else {
            return nil
        }
        return ArticleCardItem(cvId: cvId, title: "直达专栏 cv\(cvId)")
    }

    var directPgcCard: PgcCardItem? {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[sS][sS]\d{1,12}$"#, options: .regularExpression) != nil,
              let ssid = Int64(trimmed.dropFirst(2)), ssid > 0 else {
            return nil
        }
        return PgcCardItem(seasonId: ssid, title: "直达番剧 ss\(ssid)", cover: "")
    }

    var directUserRoute: UserSpaceRoute? {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^\d{1,12}$"#, options: .regularExpression) != nil,
              let mid = Int64(trimmed), mid > 0 else {
            return nil
        }
        return UserSpaceRoute(mid: mid, name: "UID \(mid)", face: "")
    }

    // MARK: - 发现页数据加载

    func loadDiscoveryIfNeeded() async {
        if defaultSearchWord == nil {
            defaultSearchWord = try? await SearchM27Service(client: searchService.client).fetchSearchDefaultWord()
        }
        let needTrending = trendingItems.isEmpty
        let needRecommend = recommendItems.isEmpty
        if needTrending {
            await refreshTrending(showToast: false)
        }
        if needRecommend {
            await refreshRecommend(showToast: false)
        }
    }

    func refreshTrending(showToast: Bool = true) async {
        guard !isRefreshingTrending else { return }
        isRefreshingTrending = true
        defer { isRefreshingTrending = false }
        if let result = try? await searchService.fetchTrendingRanking(limit: 10, includeTopList: false),
           !result.items.isEmpty {
            trendingItems = result.items
            if showToast {
                toastCenter.show("已刷新热搜词", systemImage: "arrow.clockwise")
            }
        }
    }

    func refreshRecommend(showToast: Bool = true) async {
        guard !isRefreshingRecommend else { return }
        isRefreshingRecommend = true
        defer { isRefreshingRecommend = false }
        if let fetched = try? await searchService.fetchSearchRecommend(), !fetched.isEmpty {
            recommendItems = fetched
            if showToast {
                toastCenter.show("已刷新搜索发现", systemImage: "sparkles")
            }
        }
    }

    func loadFullTrending(force: Bool = false) async {
        if !force && !fullTrendingItems.isEmpty { return }
        guard !isLoadingFullTrending else { return }
        isLoadingFullTrending = true
        defer { isLoadingFullTrending = false }
        if let result = try? await searchService.fetchTrendingRanking(limit: 30, includeTopList: true),
           !result.items.isEmpty {
            fullTrendingItems = result.items
            fullTrendingTopCount = result.topCount
        }
    }

    func returnToDiscovery() {
        suggestTask?.cancel()
        suggestions = []
        submittedKeyword = ""
        errorMessage = nil
    }

    func handleKeywordChange(_ newValue: String) {
        suggestTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            suggestions = []
            submittedKeyword = ""
            items = []
            bangumiItems = []
            mediaFTItems = []
            liveItems = []
            articleItems = []
            userItems = []
            errorMessage = nil
            currentPage = 1
            totalPages = 1
            return
        }

        guard settings?.enableSearchSuggest != false else {
            suggestions = []
            return
        }

        suggestTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let self else { return }
            do {
                let fetched = try await self.searchService.fetchSuggest(term: trimmed)
                guard !Task.isCancelled else { return }
                self.suggestions = Array(fetched.prefix(10))
            } catch {
                // Ignore transient suggestion errors
            }
        }
    }

    func submitSearch() async {
        var trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, let fallback = defaultSearchWord?.keyword, !fallback.isEmpty {
            trimmed = fallback
            keyword = fallback
        }
        guard !trimmed.isEmpty else { return }

        suggestTask?.cancel()
        suggestions = []
        recordHistory(trimmed)
        submittedKeyword = trimmed
        currentPage = 1
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            switch activeTab {
            case .video:
                let pubRange = pubTimeFilter.timestampRange()
                let result = try await searchService.searchVideos(
                    keyword: trimmed,
                    page: 1,
                    order: order,
                    duration: durationFilter.rawValue,
                    tids: videoZoneFilter.rawValue,
                    pubTimeBegin: pubRange?.begin ?? 0,
                    pubTimeEnd: pubRange?.end ?? 0
                )
                items = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            case .bangumi:
                let result = try await searchService.searchPgc(
                    keyword: trimmed,
                    page: 1,
                    searchType: "media_bangumi"
                )
                bangumiItems = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            case .mediaFT:
                let result = try await searchService.searchPgc(
                    keyword: trimmed,
                    page: 1,
                    searchType: "media_ft"
                )
                mediaFTItems = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            case .live:
                let result = try await searchService.searchLiveRooms(
                    keyword: trimmed,
                    page: 1
                )
                liveItems = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            case .article:
                let result = try await searchService.searchArticles(
                    keyword: trimmed,
                    page: 1,
                    order: articleOrder,
                    categoryId: articleCategoryFilter.rawValue
                )
                articleItems = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            case .user:
                let result = try await searchService.searchUsers(
                    keyword: trimmed,
                    page: 1,
                    order: userOrder,
                    userType: userTypeFilter
                )
                userItems = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            }
        } catch {
            switch activeTab {
            case .video: items = []
            case .bangumi: bangumiItems = []
            case .mediaFT: mediaFTItems = []
            case .live: liveItems = []
            case .article: articleItems = []
            case .user: userItems = []
            }
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard !submittedKeyword.isEmpty,
              !isLoading,
              !isLoadingMore,
              currentPage < totalPages else {
            return
        }
        isLoadingMore = true
        errorMessage = nil
        defer { isLoadingMore = false }

        do {
            let next = currentPage + 1
            switch activeTab {
            case .video:
                let pubRange = pubTimeFilter.timestampRange()
                let result = try await searchService.searchVideos(
                    keyword: submittedKeyword,
                    page: next,
                    order: order,
                    duration: durationFilter.rawValue,
                    tids: videoZoneFilter.rawValue,
                    pubTimeBegin: pubRange?.begin ?? 0,
                    pubTimeEnd: pubRange?.end ?? 0
                )
                var existingIDs = Set(items.map(\.id))
                for item in result.items where existingIDs.insert(item.id).inserted {
                    items.append(item)
                }
                currentPage = result.page
                totalPages = max(result.numPages, currentPage)
            case .bangumi:
                let result = try await searchService.searchPgc(
                    keyword: submittedKeyword,
                    page: next,
                    searchType: "media_bangumi"
                )
                var existingIDs = Set(bangumiItems.map(\.id))
                for item in result.items where existingIDs.insert(item.id).inserted {
                    bangumiItems.append(item)
                }
                currentPage = result.page
                totalPages = max(result.numPages, currentPage)
            case .mediaFT:
                let result = try await searchService.searchPgc(
                    keyword: submittedKeyword,
                    page: next,
                    searchType: "media_ft"
                )
                var existingIDs = Set(mediaFTItems.map(\.id))
                for item in result.items where existingIDs.insert(item.id).inserted {
                    mediaFTItems.append(item)
                }
                currentPage = result.page
                totalPages = max(result.numPages, currentPage)
            case .live:
                let result = try await searchService.searchLiveRooms(
                    keyword: submittedKeyword,
                    page: next
                )
                var existingIDs = Set(liveItems.map(\.id))
                for item in result.items where existingIDs.insert(item.id).inserted {
                    liveItems.append(item)
                }
                currentPage = result.page
                totalPages = max(result.numPages, currentPage)
            case .article:
                let result = try await searchService.searchArticles(
                    keyword: submittedKeyword,
                    page: next,
                    order: articleOrder,
                    categoryId: articleCategoryFilter.rawValue
                )
                var existingIDs = Set(articleItems.map(\.id))
                for item in result.items where existingIDs.insert(item.id).inserted {
                    articleItems.append(item)
                }
                currentPage = result.page
                totalPages = max(result.numPages, currentPage)
            case .user:
                let result = try await searchService.searchUsers(
                    keyword: submittedKeyword,
                    page: next,
                    order: userOrder,
                    userType: userTypeFilter
                )
                var existingIDs = Set(userItems.map(\.id))
                for user in result.items where existingIDs.insert(user.id).inserted {
                    userItems.append(user)
                }
                currentPage = result.page
                totalPages = max(result.numPages, currentPage)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 搜索历史管理（删除 / 清空 / 导入导出）

    func removeHistoryItem(_ item: String) {
        searchHistory.removeAll { $0 == item }
        UserDefaults.standard.set(searchHistory, forKey: Self.historyStorageKey)
    }

    func clearHistory() {
        searchHistory = []
        UserDefaults.standard.removeObject(forKey: Self.historyStorageKey)
        toastCenter.show("已清空搜索历史", systemImage: "trash")
    }

    func exportHistoryJSON() -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: searchHistory,
            options: [.prettyPrinted, .withoutEscapingSlashes]
        ), let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    @discardableResult
    func importHistoryJSON(_ raw: String, replace: Bool) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return false
        }
        let cleaned = parsed
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        let mergedSource = replace ? cleaned : (cleaned + searchHistory)
        let deduplicated = mergedSource.filter { seen.insert($0).inserted }
        searchHistory = Array(deduplicated.prefix(50))
        UserDefaults.standard.set(searchHistory, forKey: Self.historyStorageKey)
        toastCenter.show("已导入 \(cleaned.count) 条搜索历史", systemImage: "square.and.arrow.down")
        return true
    }

    func cancelPendingTasks() {
        suggestTask?.cancel()
        suggestTask = nil
    }

    private func recordHistory(_ term: String) {
        guard recordSearchHistory else { return }
        var updated = searchHistory.filter { $0 != term }
        updated.insert(term, at: 0)
        if updated.count > 40 {
            updated = Array(updated.prefix(40))
        }
        searchHistory = updated
        UserDefaults.standard.set(updated, forKey: Self.historyStorageKey)
    }
}

struct SearchScreen: View {
    @Bindable var viewModel: SearchViewModel
    @State private var showFullTrendingSheet = false
    @State private var showHistoryTransferSheet = false
    @State private var showClearHistoryConfirm = false

    var body: some View {
        searchResultsContent
            .biliToastHost(center: viewModel.toastCenter)
            .task {
                await viewModel.loadDiscoveryIfNeeded()
            }
            .onDisappear {
                viewModel.cancelPendingTasks()
            }
            .sheet(isPresented: $showFullTrendingSheet) {
                SearchFullTrendingSheetView(viewModel: viewModel) { selectedKeyword in
                    showFullTrendingSheet = false
                    viewModel.keyword = selectedKeyword
                    Task { await viewModel.submitSearch() }
                }
            }
            .sheet(isPresented: $showHistoryTransferSheet) {
                SearchHistoryImportExportSheetView(viewModel: viewModel)
            }
            .alert("清空搜索历史？", isPresented: $showClearHistoryConfirm) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    viewModel.clearHistory()
                }
            } message: {
                Text("将移除本地保存的全部 \(viewModel.searchHistory.count) 条搜索记录。")
            }
    }

    private var searchHeaderBar: some View {
        VStack(spacing: 0) {
            VStack(spacing: BiliSpacing.sm) {
                HStack(spacing: BiliSpacing.sm) {
                    if !viewModel.submittedKeyword.isEmpty {
                        Button {
                            viewModel.returnToDiscovery()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.body.weight(.semibold))
                                .frame(width: 18, height: 18)
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.circle)
                        .help("返回搜索发现")
                    }

                    BiliCapsuleSearchField(
                        viewModel.searchPlaceholder,
                        text: $viewModel.keyword,
                        onSubmit: {
                            Task { await viewModel.submitSearch() }
                        }
                    )
                    .onChange(of: viewModel.keyword) { _, newValue in
                        viewModel.handleKeywordChange(newValue)
                    }

                    if let directCard = viewModel.directBVIDCard {
                        NavigationLink(value: directCard) {
                            Label("直达 \(directCard.bvid)", systemImage: "play.circle.fill")
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.capsule)
                    } else if let avCard = viewModel.directAVCard {
                        NavigationLink(value: avCard) {
                            Label("直达 av\(avCard.aid)", systemImage: "play.circle.fill")
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.capsule)
                    } else if let cvCard = viewModel.directArticleCard {
                        NavigationLink(value: cvCard) {
                            Label("直达 cv\(cvCard.cvId)", systemImage: "doc.text.fill")
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.capsule)
                    } else if let pgcCard = viewModel.directPgcCard {
                        NavigationLink(value: pgcCard) {
                            Label("直达 ss\(pgcCard.seasonId)", systemImage: "film.fill")
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.capsule)
                    } else if let userRoute = viewModel.directUserRoute {
                        NavigationLink(value: userRoute) {
                            Label("直达 UID \(userRoute.mid)", systemImage: "person.crop.circle.fill")
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.capsule)
                    }

                    Button("搜索") {
                        Task { await viewModel.submitSearch() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                    .disabled(
                        (viewModel.keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         && (viewModel.defaultSearchWord?.keyword.isEmpty ?? true))
                        || viewModel.isLoading
                    )
                }

                if !viewModel.submittedKeyword.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: BiliSpacing.sm) {
                            BiliFilterChipBar(
                                options: SearchTab.allCases.map { BiliTabOption(id: $0, title: $0.rawValue) },
                                selection: $viewModel.activeTab
                            )
                            .onChange(of: viewModel.activeTab) { _, _ in
                                if !viewModel.submittedKeyword.isEmpty {
                                    Task { await viewModel.submitSearch() }
                                }
                            }

                            Divider()
                                .frame(height: 18)

                            searchTabFilters
                        }
                    }
                }
            }
            .padding(.horizontal, BiliSpacing.md)
            .padding(.vertical, BiliSpacing.sm)

            if !viewModel.suggestions.isEmpty {
                searchSuggestionsPanel
                    .padding(.horizontal, BiliSpacing.md)
                    .padding(.bottom, BiliSpacing.sm)
            }
        }
    }

    @ViewBuilder
    private var searchTabFilters: some View {
        switch viewModel.activeTab {
        case .video:
            Picker("排序", selection: $viewModel.order) {
                ForEach(SearchOrder.allCases) { order in
                    Text(order.displayName).tag(order)
                }
            }
            .labelsHidden()
            .frame(width: 110)
            .onChange(of: viewModel.order) { _, _ in
                Task { await viewModel.submitSearch() }
            }

            Picker("时长", selection: $viewModel.durationFilter) {
                ForEach(SearchDurationFilter.allCases) { filter in
                    Text(filter.displayName).tag(filter)
                }
            }
            .labelsHidden()
            .frame(width: 118)
            .onChange(of: viewModel.durationFilter) { _, _ in
                Task { await viewModel.submitSearch() }
            }

            Picker("发布时间", selection: $viewModel.pubTimeFilter) {
                ForEach(SearchPubTimeFilter.allCases) { filter in
                    Text(filter.displayName).tag(filter)
                }
            }
            .labelsHidden()
            .frame(width: 108)
            .onChange(of: viewModel.pubTimeFilter) { _, _ in
                Task { await viewModel.submitSearch() }
            }

            Picker("分区", selection: $viewModel.videoZoneFilter) {
                ForEach(SearchVideoZoneFilter.allCases) { zone in
                    Text(zone.displayName).tag(zone)
                }
            }
            .labelsHidden()
            .frame(width: 108)
            .onChange(of: viewModel.videoZoneFilter) { _, _ in
                Task { await viewModel.submitSearch() }
            }

        case .user:
            Picker("用户排序", selection: $viewModel.userOrder) {
                ForEach(SearchUserOrder.allCases) { order in
                    Text(order.displayName).tag(order)
                }
            }
            .labelsHidden()
            .frame(width: 146)
            .onChange(of: viewModel.userOrder) { _, _ in
                Task { await viewModel.submitSearch() }
            }

            Picker("用户类型", selection: $viewModel.userTypeFilter) {
                ForEach(SearchUserTypeFilter.allCases) { userType in
                    Text(userType.displayName).tag(userType)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .onChange(of: viewModel.userTypeFilter) { _, _ in
                Task { await viewModel.submitSearch() }
            }

        case .article:
            Picker("专栏排序", selection: $viewModel.articleOrder) {
                ForEach(SearchArticleOrder.allCases) { order in
                    Text(order.displayName).tag(order)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .onChange(of: viewModel.articleOrder) { _, _ in
                Task { await viewModel.submitSearch() }
            }

            Picker("专栏分区", selection: $viewModel.articleCategoryFilter) {
                ForEach(SearchArticleCategoryFilter.allCases) { cat in
                    Text(cat.displayName).tag(cat)
                }
            }
            .labelsHidden()
            .frame(width: 108)
            .onChange(of: viewModel.articleCategoryFilter) { _, _ in
                Task { await viewModel.submitSearch() }
            }

        case .bangumi, .mediaFT, .live:
            EmptyView()
        }
    }

    private var searchSuggestionsPanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(viewModel.suggestions, id: \.self) { suggestion in
                Button {
                    viewModel.keyword = suggestion
                    Task { await viewModel.submitSearch() }
                } label: {
                    HStack(spacing: BiliSpacing.sm) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(highlightedSuggestion(suggestion, query: viewModel.keyword))
                            .font(.callout)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.left")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SearchHoverRowButtonStyle())
            }
        }
        .padding(6)
        .biliFloatingGlass(cornerRadius: 14)
    }

    private func highlightedSuggestion(_ text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let range = attributed.range(of: trimmed, options: .caseInsensitive) else {
            return attributed
        }
        attributed[range].foregroundColor = .biliThemeAccent
        attributed[range].font = .callout.weight(.semibold)
        return attributed
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        let isEmptyResults: Bool = {
            switch viewModel.activeTab {
            case .video: return viewModel.items.isEmpty
            case .bangumi: return viewModel.bangumiItems.isEmpty
            case .mediaFT: return viewModel.mediaFTItems.isEmpty
            case .live: return viewModel.liveItems.isEmpty
            case .article: return viewModel.articleItems.isEmpty
            case .user: return viewModel.userItems.isEmpty
            }
        }()

        if viewModel.isLoading && isEmptyResults {
            ScrollView {
                searchHeaderBar
                VStack(spacing: BiliSpacing.sm) {
                    ProgressView()
                    Text("正在搜索「\(viewModel.submittedKeyword)」…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 100)
                .frame(maxWidth: .infinity)
            }
            .biliScrollEdgeEffect(.soft, for: .top)
        } else if let error = viewModel.errorMessage, isEmptyResults {
            ScrollView {
                searchHeaderBar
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
                        Task { await viewModel.submitSearch() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                }
                .padding(.top, 80)
                .padding(BiliSpacing.lg)
                .frame(maxWidth: .infinity)
            }
            .biliScrollEdgeEffect(.soft, for: .top)
        } else if viewModel.submittedKeyword.isEmpty {
            searchDiscoveryView
        } else if isEmptyResults {
            ScrollView {
                searchHeaderBar
                ContentUnavailableView(
                    "未找到相关\(viewModel.activeTab.rawValue)",
                    systemImage: "magnifyingglass",
                    description: Text("可以尝试更换关键词或调整筛选条件。")
                )
                .padding(.top, 80)
            }
            .biliScrollEdgeEffect(.soft, for: .top)
        } else {
            ScrollView {
                searchHeaderBar
                switch viewModel.activeTab {
                case .video:
                    VideoCardGridView(items: viewModel.items)
                case .bangumi:
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 260, maximum: 380), spacing: BiliSpacing.md)],
                        spacing: BiliSpacing.md
                    ) {
                        ForEach(viewModel.bangumiItems) { pgc in
                            SearchPgcCardView(item: pgc)
                        }
                    }
                    .padding(BiliSpacing.md)
                case .mediaFT:
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 260, maximum: 380), spacing: BiliSpacing.md)],
                        spacing: BiliSpacing.md
                    ) {
                        ForEach(viewModel.mediaFTItems) { pgc in
                            SearchPgcCardView(item: pgc)
                        }
                    }
                    .padding(BiliSpacing.md)
                case .live:
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: BiliSpacing.md)],
                        spacing: BiliSpacing.md
                    ) {
                        ForEach(viewModel.liveItems) { room in
                            SearchLiveRoomCardView(room: room)
                        }
                    }
                    .padding(BiliSpacing.md)
                case .article:
                    LazyVStack(alignment: .leading, spacing: BiliSpacing.sm) {
                        ForEach(viewModel.articleItems) { article in
                            NavigationLink(value: article) {
                                HStack(spacing: BiliSpacing.md) {
                                    if !article.cover.isEmpty {
                                        BiliCachedImage(urlString: article.cover)
                                            .frame(width: 112, height: 70)
                                            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(article.title)
                                            .biliFont(.cardTitle)
                                            .lineLimit(2)
                                        if !article.summary.isEmpty {
                                            Text(article.summary)
                                                .biliFont(.meta)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                        HStack(spacing: BiliSpacing.sm) {
                                            Text("cv\(article.cvId)")
                                            Label(BiliNumberFormatter.formatCount(article.viewCount), systemImage: "eye")
                                            Label(BiliNumberFormatter.formatCount(article.likeCount), systemImage: "hand.thumbsup")
                                        }
                                        .biliFont(.metric)
                                        .foregroundStyle(.tertiary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(12)
                                .biliCardSurface(cornerRadius: BiliRadius.card)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(BiliSpacing.md)
                case .user:
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 280, maximum: 420), spacing: BiliSpacing.md)],
                        spacing: BiliSpacing.md
                    ) {
                        ForEach(viewModel.userItems) { user in
                            SearchUserCardView(user: user)
                        }
                    }
                    .padding(BiliSpacing.md)
                }

                if viewModel.currentPage < viewModel.totalPages {
                    HStack {
                        Spacer()
                        if viewModel.isLoadingMore {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Button("加载更多") {
                                Task { await viewModel.loadMore() }
                            }
                            .biliGlassButton()
                            .buttonBorderShape(.capsule)
                        }
                        Spacer()
                    }
                    .padding(.vertical, BiliSpacing.md)
                }
            }
            .biliScrollEdgeEffect(.soft, for: .top)
        }
    }

    // MARK: - PiliPlus 双栏液态玻璃发现页

    private var searchDiscoveryView: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width >= 760
            ScrollView {
                searchHeaderBar

                Group {
                    if isWide {
                        HStack(alignment: .top, spacing: 14) {
                            VStack(alignment: .leading, spacing: 14) {
                                trendingSectionCard
                                recommendSectionCard
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .layoutPriority(1.25)

                            historySectionCard
                                .frame(width: min(max(proxy.size.width * 0.40, 300), 580), alignment: .topLeading)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            historySectionCard
                            trendingSectionCard
                            recommendSectionCard
                        }
                    }
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.top, 6)
                .padding(.bottom, BiliSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .biliScrollEdgeEffect(.soft, for: .top)
        }
    }

    private var trendingSectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("大家都在搜")
                    .font(.system(size: 16, weight: .semibold))

                Button {
                    showFullTrendingSheet = true
                    Task { await viewModel.loadFullTrending() }
                } label: {
                    HStack(spacing: 2) {
                        Text("完整榜单")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    Task { await viewModel.refreshTrending(showToast: true) }
                } label: {
                    HStack(spacing: 4) {
                        Group {
                            if viewModel.isRefreshingTrending {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .frame(width: 14, height: 14)
                        Text("刷新")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .transaction { $0.animation = nil }
                .disabled(viewModel.isRefreshingTrending)
            }

            if viewModel.trendingItems.isEmpty {
                HStack(spacing: BiliSpacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在加载热搜…")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 10, alignment: .leading),
                        GridItem(.flexible(), spacing: 10, alignment: .leading),
                    ],
                    alignment: .leading,
                    spacing: 2
                ) {
                    ForEach(Array(viewModel.trendingItems.prefix(10))) { item in
                        SearchKeywordRowView(item: item, showReason: false) {
                            viewModel.keyword = item.keyword
                            Task { await viewModel.submitSearch() }
                        }
                    }
                }
            }
        }
        .padding(14)
        .biliCardSurface(cornerRadius: 16)
    }

    private var recommendSectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("搜索发现")
                    .font(.system(size: 16, weight: .semibold))

                Spacer()

                Button {
                    Task { await viewModel.refreshRecommend(showToast: true) }
                } label: {
                    HStack(spacing: 4) {
                        Group {
                            if viewModel.isRefreshingRecommend {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .frame(width: 14, height: 14)
                        Text("刷新")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .transaction { $0.animation = nil }
                .disabled(viewModel.isRefreshingRecommend)
            }

            if viewModel.recommendItems.isEmpty {
                Text("暂无搜索发现推荐，点击右上角刷新重试")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 10, alignment: .leading),
                        GridItem(.flexible(), spacing: 10, alignment: .leading),
                    ],
                    alignment: .leading,
                    spacing: 2
                ) {
                    ForEach(viewModel.recommendItems) { item in
                        SearchKeywordRowView(item: item, showReason: true) {
                            viewModel.keyword = item.keyword
                            Task { await viewModel.submitSearch() }
                        }
                    }
                }
            }
        }
        .padding(14)
        .biliCardSurface(cornerRadius: 16)
    }

    private var historySectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("搜索历史")
                    .font(.system(size: 16, weight: .semibold))

                Button {
                    viewModel.recordSearchHistory.toggle()
                } label: {
                    Image(systemName: viewModel.recordSearchHistory ? "clock.arrow.circlepath" : "eye.slash")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(viewModel.recordSearchHistory ? Color.secondary : Color.orange)
                        .frame(width: 26, height: 26)
                        .background(
                            (viewModel.recordSearchHistory ? Color.primary.opacity(0.05) : Color.orange.opacity(0.14)),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .help(viewModel.recordSearchHistory ? "正在记录搜索历史（点击切换无痕）" : "无痕搜索中（点击恢复记录历史）")

                Button {
                    showHistoryTransferSheet = true
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.05), in: Circle())
                }
                .buttonStyle(.plain)
                .help("导入 / 导出搜索历史 (JSON)")

                Spacer()

                if !viewModel.searchHistory.isEmpty {
                    Button {
                        showClearHistoryConfirm = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                            Text("清空")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !viewModel.recordSearchHistory {
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text("无痕搜索已开启，新的搜索词不会被记录")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if viewModel.searchHistory.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                    Text("暂无搜索记录")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                SearchHistoryFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(viewModel.searchHistory, id: \.self) { term in
                        SearchHistoryChipView(
                            term: term,
                            onSelect: {
                                viewModel.keyword = term
                                Task { await viewModel.submitSearch() }
                            },
                            onRemove: {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    viewModel.removeHistoryItem(term)
                                }
                            }
                        )
                    }
                }
            }
        }
        .padding(14)
        .biliCardSurface(cornerRadius: 16)
    }
}

private struct SearchKeywordRowView: View {
    let item: SearchTrendingItem
    let showReason: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Text(item.showName)
                    .font(.system(size: 14.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if showReason && !item.recommendReason.isEmpty {
                    Text(item.recommendReason)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(-1)
                }

                if item.showLiveIcon {
                    HStack(spacing: 2) {
                        Image(systemName: "waveform")
                            .font(.system(size: 9, weight: .bold))
                        Text("直播中")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.pink, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .fixedSize()
                } else if !item.icon.isEmpty {
                    BiliCachedImage(urlString: item.icon)
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 16)
                        .fixedSize()
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(SearchHoverRowButtonStyle())
    }
}

private struct SearchHoverRowButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? Color.primary.opacity(0.10)
                            : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                    )
            )
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

private struct SearchHistoryChipView: View {
    let term: String
    let onSelect: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 5) {
            Button(action: onSelect) {
                Text(term)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)

            if isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("删除此条搜索历史")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(isHovered ? Color.primary.opacity(0.10) : Color.primary.opacity(0.055))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(isHovered ? 0.14 : 0.06), lineWidth: 0.5)
        )
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button("搜索「\(term)」", systemImage: "magnifyingglass") {
                onSelect()
            }
            Button("删除记录", systemImage: "trash", role: .destructive) {
                onRemove()
            }
        }
    }
}

private struct SearchHistoryFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxLineWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                maxLineWidth = max(maxLineWidth, currentX - spacing)
                currentX = 0
                currentY += rowHeight + lineSpacing
                rowHeight = 0
            }
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        maxLineWidth = max(maxLineWidth, max(0, currentX - spacing))
        return CGSize(
            width: proposal.width ?? maxLineWidth,
            height: currentY + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct SearchFullTrendingSheetView: View {
    @Bindable var viewModel: SearchViewModel
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("B 站热搜完整榜单", systemImage: "flame.fill")
                    .font(.headline)
                    .foregroundStyle(.primary)

                Spacer()

                Button {
                    Task { await viewModel.loadFullTrending(force: true) }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                        .font(.callout)
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)
                .disabled(viewModel.isLoadingFullTrending)

                Button("关闭") {
                    dismiss()
                }
                .biliGlassButton(prominent: true)
                .buttonBorderShape(.capsule)
            }
            .padding(BiliSpacing.md)

            Divider()

            if viewModel.isLoadingFullTrending && viewModel.fullTrendingItems.isEmpty {
                VStack(spacing: BiliSpacing.sm) {
                    ProgressView()
                    Text("正在获取完整热搜榜…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.fullTrendingItems.isEmpty {
                ContentUnavailableView("暂无热搜数据", systemImage: "flame")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(viewModel.fullTrendingItems.enumerated()), id: \.element.id) { index, item in
                            let rank = index - viewModel.fullTrendingTopCount + 1
                            Button {
                                onSelect(item.keyword)
                            } label: {
                                HStack(spacing: BiliSpacing.sm) {
                                    if item.isTopPinned {
                                        Image(systemName: "arrow.up.to.line")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.red)
                                            .frame(width: 26)
                                    } else {
                                        Text("\(max(1, rank))")
                                            .font(.callout.monospacedDigit().weight(.bold))
                                            .foregroundStyle(rank <= 3 ? Color.orange : Color.secondary)
                                            .frame(width: 26)
                                    }

                                    Text(item.showName)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    if item.showLiveIcon {
                                        HStack(spacing: 2) {
                                            Image(systemName: "waveform")
                                                .font(.system(size: 9, weight: .bold))
                                            Text("直播中")
                                                .font(.system(size: 10, weight: .semibold))
                                        }
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.pink, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    } else if !item.icon.isEmpty {
                                        BiliCachedImage(urlString: item.icon)
                                            .aspectRatio(contentMode: .fit)
                                            .frame(height: 15)
                                    }

                                    Spacer()

                                    Image(systemName: "magnifyingglass")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(SearchHoverRowButtonStyle())
                        }
                    }
                    .padding(BiliSpacing.md)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 540)
    }
}

private struct SearchHistoryImportExportSheetView: View {
    @Bindable var viewModel: SearchViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var jsonText = ""
    @State private var importError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            HStack {
                Label("导入 / 导出搜索历史", systemImage: "arrow.up.arrow.down")
                    .font(.headline)
                Spacer()
                Button("完成") {
                    dismiss()
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)
            }

            Text("导出为 JSON 字符串数组，或粘贴 JSON 数组（如 [\"关键词1\", \"关键词2\"]）进行合并或覆盖导入。")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextEditor(text: $jsonText)
                .font(.system(.callout, design: .monospaced))
                .frame(minHeight: 220)
                .padding(8)
                .background(
                    Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                )

            if let importError {
                Text(importError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: BiliSpacing.sm) {
                Button("复制导出 JSON", systemImage: "doc.on.doc") {
                    let exported = viewModel.exportHistoryJSON()
                    jsonText = exported
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(exported, forType: .string)
                    viewModel.toastCenter.show("已复制搜索历史 JSON 到剪贴板", systemImage: "doc.on.doc")
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)

                Spacer()

                Button("合并导入") {
                    if viewModel.importHistoryJSON(jsonText, replace: false) {
                        importError = nil
                        dismiss()
                    } else {
                        importError = "JSON 格式无效，请输入字符串数组（例如 [\"词1\", \"词2\"]）。"
                    }
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)

                Button("覆盖导入") {
                    if viewModel.importHistoryJSON(jsonText, replace: true) {
                        importError = nil
                        dismiss()
                    } else {
                        importError = "JSON 格式无效，请输入字符串数组（例如 [\"词1\", \"词2\"]）。"
                    }
                }
                .biliGlassButton(prominent: true)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(minWidth: 480, minHeight: 380)
        .onAppear {
            jsonText = viewModel.exportHistoryJSON()
        }
    }
}

private struct SearchLiveRoomCardView: View {
    let room: LiveRoomCard

    var body: some View {
        NavigationLink(value: room) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    BiliCachedImage(urlString: room.cover)
                        .aspectRatio(16 / 9, contentMode: .fill)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))

                    HStack(spacing: 4) {
                        Image(systemName: "waveform")
                            .font(.system(size: 9, weight: .bold))
                        Text("直播中")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.pink.opacity(0.9), in: Capsule())
                    .padding(8)

                    VStack {
                        Spacer()
                        HStack {
                            if !room.areaName.isEmpty {
                                Text(room.areaName)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.55), in: Capsule())
                            }
                            Spacer()
                            if room.online > 0 {
                                Label(BiliNumberFormatter.formatCount(room.online), systemImage: "eye.fill")
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.55), in: Capsule())
                            }
                        }
                        .padding(8)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(room.title.isEmpty ? "直播间 \(room.roomId)" : room.title)
                        .biliFont(.cardTitle)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        BiliAvatarView(urlString: room.face, size: 18)
                        Text(room.uname.isEmpty ? "UID \(room.uid)" : room.uname)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
            }
            .padding(8)
            .biliCardSurface(cornerRadius: BiliRadius.card)
        }
        .buttonStyle(.plain)
    }
}

private struct SearchPgcCardView: View {
    let item: PgcCardItem

    var body: some View {
        NavigationLink(value: item) {
            HStack(spacing: BiliSpacing.md) {
                BiliCachedImage(urlString: item.cover)
                    .frame(width: 72, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                        if !item.badge.isEmpty {
                            Text(item.badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.biliThemeAccent, in: Capsule())
                        }
                    }

                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: BiliSpacing.sm) {
                        if !item.score.isEmpty {
                            Text(item.score)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                        if !item.indexShow.isEmpty {
                            Text(item.indexShow)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .biliCardSurface(cornerRadius: BiliRadius.card)
        }
        .buttonStyle(.plain)
    }
}

private struct SearchUserCardView: View {
    let user: SearchUserItem

    var body: some View {
        NavigationLink(value: user.toSpaceRoute()) {
            HStack(spacing: BiliSpacing.md) {
                BiliAvatarView(urlString: user.upic, size: 48)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(user.uname.isEmpty ? "UID \(user.mid)" : user.uname)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .lineLimit(1)

                        if user.level > 0 {
                            Text("Lv.\(user.level)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }

                        if user.isLive {
                            Text("直播中")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.pink, in: Capsule())
                        }
                    }

                    if !user.usign.isEmpty {
                        Text(user.usign)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: BiliSpacing.sm) {
                        Text("\(BiliNumberFormatter.formatCount(user.fans)) 粉丝")
                        Text("\(user.videos) 投稿")
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .biliCardSurface(cornerRadius: BiliRadius.card)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - macOS NSScrollView + SwiftUI .refreshable 下拉刷新桥接（参考 mikeyclarke/RefreshableScrollView）

@MainActor
@Observable
private final class FeedPullToRefreshTracker {
    let revealThreshold: CGFloat = 3
    let triggerThreshold: CGFloat = 20
    private let cooldownInterval: TimeInterval = 0.75

    var pullDistance: CGFloat = 0
    var isArmed = false
    var isRefreshingByPull = false
    var refreshRequestToken = UUID()

    var isIdle: Bool {
        pullDistance == 0 && !isArmed && !isRefreshingByPull
    }

    var isLoading = false {
        didSet {
            if !isLoading && isRefreshingByPull {
                isRefreshingByPull = false
                pullDistance = 0
                isArmed = false
                lastRefreshFinishedAt = Date()
            }
        }
    }

    private var startedNearTop = true
    private var fallbackGesturePull: CGFloat = 0
    private var wheelPull: CGFloat = 0
    private var wheelResetTask: Task<Void, Never>?
    private var lastRefreshFinishedAt: Date = .distantPast

    private var canTriggerNow: Bool {
        !isLoading && !isRefreshingByPull && Date().timeIntervalSince(lastRefreshFinishedAt) >= cooldownInterval
    }

    func beginScrollSession(distanceFromTop: CGFloat) {
        startedNearTop = distanceFromTop <= 16
        fallbackGesturePull = 0
        if !startedNearTop {
            isArmed = false
            pullDistance = 0
        }
    }

    func updateFromScrollView(overscroll: CGFloat, distanceFromTop: CGFloat) {
        if distanceFromTop > 8 {
            startedNearTop = false
            fallbackGesturePull = 0
            wheelPull = 0
            if isArmed { isArmed = false }
            if pullDistance > 0 { pullDistance = 0 }
            return
        }

        let effectivePull = max(overscroll, fallbackGesturePull, wheelPull)
        pullDistance = effectivePull

        guard canTriggerNow, startedNearTop else { return }
        if !isArmed && effectivePull >= triggerThreshold {
            isArmed = true
            BiliHaptics.perform(.alignment)
        }
    }

    func handlePreciseScrollDelta(
        _ deltaY: CGFloat,
        phase: NSEvent.Phase,
        distanceFromTop: CGFloat,
        currentOverscroll: CGFloat
    ) {
        if phase == .began {
            beginScrollSession(distanceFromTop: distanceFromTop)
        }

        if distanceFromTop <= 4 && startedNearTop {
            if deltaY > 0 {
                // 若 NSScrollView 未产生足够弹性偏移，则用双指下滑累计量作为兜底，确保轻拉即可触发
                fallbackGesturePull = min(44, fallbackGesturePull + deltaY * 0.45)
            } else if deltaY < -2 {
                fallbackGesturePull = max(0, fallbackGesturePull + deltaY * 0.6)
                if fallbackGesturePull < 6 && currentOverscroll < 6 && isArmed {
                    isArmed = false
                }
            }
            updateFromScrollView(overscroll: currentOverscroll, distanceFromTop: distanceFromTop)
        } else if distanceFromTop > 8 {
            fallbackGesturePull = 0
            if isArmed { isArmed = false }
        }

        if phase == .ended || phase == .cancelled {
            completePullInteraction()
        }
    }

    func handleDiscreteWheelDelta(_ deltaY: CGFloat, distanceFromTop: CGFloat) {
        guard distanceFromTop <= 4 else {
            wheelPull = 0
            if isArmed { isArmed = false }
            return
        }
        guard canTriggerNow else { return }

        if deltaY > 0 {
            startedNearTop = true
            wheelPull = min(40, wheelPull + max(6, deltaY * 5.0))
            pullDistance = max(pullDistance, wheelPull)
            if !isArmed && wheelPull >= triggerThreshold {
                isArmed = true
                BiliHaptics.perform(.alignment)
            }
            wheelResetTask?.cancel()
            wheelResetTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                if self.isArmed {
                    self.triggerRefresh()
                } else {
                    self.wheelPull = 0
                    self.pullDistance = 0
                }
            }
        } else if deltaY < 0 {
            wheelResetTask?.cancel()
            wheelPull = 0
            isArmed = false
            pullDistance = 0
        }
    }

    func completePullInteraction() {
        fallbackGesturePull = 0
        if isArmed && canTriggerNow {
            triggerRefresh()
        } else {
            isArmed = false
            if !isRefreshingByPull {
                pullDistance = 0
            }
        }
    }

    func finishRefresh() {
        isRefreshingByPull = false
        isArmed = false
        pullDistance = 0
        fallbackGesturePull = 0
        wheelPull = 0
        lastRefreshFinishedAt = Date()
    }

    private func triggerRefresh() {
        wheelResetTask?.cancel()
        isArmed = false
        fallbackGesturePull = 0
        wheelPull = 0
        isRefreshingByPull = true
        refreshRequestToken = UUID()
    }
}

private struct FeedScrollViewBridge: NSViewRepresentable {
    let tracker: FeedPullToRefreshTracker

    func makeNSView(context: Context) -> FeedScrollProbeNSView {
        let view = FeedScrollProbeNSView()
        view.tracker = tracker
        return view
    }

    func updateNSView(_ nsView: FeedScrollProbeNSView, context: Context) {
        nsView.tracker = tracker
        nsView.attachToEnclosingScrollViewIfNeeded()
    }
}

@MainActor
private final class FeedScrollProbeNSView: NSView {
    weak var tracker: FeedPullToRefreshTracker?
    private weak var observedScrollView: NSScrollView?
    nonisolated(unsafe) private var wheelMonitor: Any?

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachToEnclosingScrollViewIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            detach()
        } else {
            attachToEnclosingScrollViewIfNeeded()
        }
    }

    deinit {
        if let monitor = wheelMonitor {
            NSEvent.removeMonitor(monitor)
        }
        NotificationCenter.default.removeObserver(self)
    }

    func attachToEnclosingScrollViewIfNeeded() {
        guard window != nil else { return }
        guard let scrollView = findEnclosingScrollView() else { return }
        if observedScrollView === scrollView && wheelMonitor != nil {
            return
        }

        detach()
        observedScrollView = scrollView
        scrollView.verticalScrollElasticity = .allowed
        scrollView.contentView.postsBoundsChangedNotifications = true

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleWillStartLiveScroll(_:)), name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
        nc.addObserver(self, selector: #selector(handleDidLiveScroll(_:)), name: NSScrollView.didLiveScrollNotification, object: scrollView)
        nc.addObserver(self, selector: #selector(handleDidEndLiveScroll(_:)), name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
        nc.addObserver(self, selector: #selector(handleClipViewBoundsChanged(_:)), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)

        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleScrollWheelEvent(event)
            }
            return event
        }
    }

    private func detach() {
        NotificationCenter.default.removeObserver(self)
        if let monitor = wheelMonitor {
            NSEvent.removeMonitor(monitor)
            wheelMonitor = nil
        }
        observedScrollView = nil
    }

    private func findEnclosingScrollView() -> NSScrollView? {
        if let direct = enclosingScrollView {
            return direct
        }
        var cursor: NSView? = superview
        while let view = cursor {
            if let sv = view as? NSScrollView {
                return sv
            }
            cursor = view.superview
        }
        return nil
    }

    private func scrollMetrics(for scrollView: NSScrollView) -> (overscroll: CGFloat, distanceFromTop: CGFloat) {
        let clipBounds = scrollView.contentView.bounds
        let topInset = scrollView.contentInsets.top
        let isFlipped = scrollView.documentView?.isFlipped ?? true
        if isFlipped {
            let restTopY = -topInset
            let overscroll = max(0, restTopY - clipBounds.origin.y)
            let distanceFromTop = max(0, clipBounds.origin.y - restTopY)
            return (overscroll, distanceFromTop)
        } else {
            let docHeight = scrollView.documentView?.frame.height ?? 0
            let restTopY = max(0, docHeight - clipBounds.height) + topInset
            let overscroll = max(0, clipBounds.origin.y - restTopY)
            let distanceFromTop = max(0, restTopY - clipBounds.origin.y)
            return (overscroll, distanceFromTop)
        }
    }

    @objc private func handleWillStartLiveScroll(_ notification: Notification) {
        guard let scrollView = observedScrollView else { return }
        let metrics = scrollMetrics(for: scrollView)
        tracker?.beginScrollSession(distanceFromTop: metrics.distanceFromTop)
    }

    @objc private func handleDidLiveScroll(_ notification: Notification) {
        guard let scrollView = observedScrollView, let tracker else { return }
        let metrics = scrollMetrics(for: scrollView)
        if metrics.distanceFromTop > 16 && tracker.isIdle { return }
        tracker.updateFromScrollView(overscroll: metrics.overscroll, distanceFromTop: metrics.distanceFromTop)
    }

    @objc private func handleClipViewBoundsChanged(_ notification: Notification) {
        guard let scrollView = observedScrollView, let tracker else { return }
        let metrics = scrollMetrics(for: scrollView)
        if metrics.distanceFromTop > 16 && tracker.isIdle { return }
        tracker.updateFromScrollView(overscroll: metrics.overscroll, distanceFromTop: metrics.distanceFromTop)
    }

    @objc private func handleDidEndLiveScroll(_ notification: Notification) {
        guard let tracker, !tracker.isIdle else { return }
        tracker.completePullInteraction()
    }

    private func handleScrollWheelEvent(_ event: NSEvent) {
        guard let scrollView = observedScrollView,
              let tracker,
              let myWindow = self.window,
              event.window === myWindow,
              !isHiddenOrHasHiddenAncestor else {
            return
        }
        // 惯性滑行阶段无需触发下拉刷新计算
        if event.phase == [] && event.momentumPhase != [] && tracker.isIdle {
            return
        }
        let metrics = scrollMetrics(for: scrollView)
        if metrics.distanceFromTop > 16 && tracker.isIdle && event.phase != .began {
            return
        }
        let pointInScrollView = scrollView.convert(event.locationInWindow, from: nil)
        guard scrollView.bounds.contains(pointInScrollView) else { return }

        if event.hasPreciseScrollingDeltas {
            tracker.handlePreciseScrollDelta(
                event.scrollingDeltaY,
                phase: event.phase,
                distanceFromTop: metrics.distanceFromTop,
                currentOverscroll: metrics.overscroll
            )
        } else {
            tracker.handleDiscreteWheelDelta(
                event.scrollingDeltaY,
                distanceFromTop: metrics.distanceFromTop
            )
        }
    }
}

private struct FeedPullToRefreshModifier: ViewModifier {
    let tracker: FeedPullToRefreshTracker
    let isLoading: Bool

    @Environment(\.refresh) private var refreshAction

    func body(content: Content) -> some View {
        content
            .onAppear {
                tracker.isLoading = isLoading
            }
            .onChange(of: isLoading) { _, nowLoading in
                tracker.isLoading = nowLoading
            }
            .onChange(of: tracker.refreshRequestToken) { _, _ in
                guard let refreshAction else {
                    tracker.finishRefresh()
                    return
                }
                Task {
                    await refreshAction()
                    tracker.finishRefresh()
                }
            }
    }
}
