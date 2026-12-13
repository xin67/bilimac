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
    private var cachedPopularItems: [String: [VideoCardItem]] = [:]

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
        items.filter { item in
            if dismissedIDs.contains(item.id) { return false }
            if mode == .recommended && settings.shouldFilterFeedItem(item) { return false }
            if item.owner.mid > 0 && settings.blockedUpMids.contains(item.owner.mid) { return false }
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
            items = cached
            errorMessage = nil
            if popularSubTab == .hot {
                nextPage = max(2, cachedHotNextPage)
            }
            return
        }
        await refresh(userInitiated: false)
    }

    func refresh(userInitiated: Bool = true) async {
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

        do {
            switch mode {
            case .recommended:
                let requestIdx = hadExistingItems ? max(1, freshIdx) : 0
                let fetched = try await feedService.fetchRecommended(
                    ps: 12,
                    freshIdx: requestIdx,
                    desktop: true,
                    isRefresh: userInitiated && hadExistingItems
                )
                guard gen == requestGeneration else { return }
                freshIdx = requestIdx + 1

                if settings.keepRecommendRefresh && hadExistingItems {
                    let existingIDs = Set(items.map(\.id))
                    let freshUnique = fetched.filter { !existingIDs.contains($0.id) }
                    if !freshUnique.isEmpty {
                        items = freshUnique + items
                    } else if !fetched.isEmpty {
                        items = fetched
                    }
                    if userInitiated {
                        let count = freshUnique.isEmpty ? fetched.count : freshUnique.count
                        toastCenter.show("已刷新 \(count) 条推荐视频", systemImage: "arrow.clockwise")
                    }
                } else {
                    items = fetched
                    if userInitiated && hadExistingItems {
                        toastCenter.show("已刷新 \(fetched.count) 条推荐视频", systemImage: "arrow.clockwise")
                    }
                }
                if userInitiated {
                    scrollToTopToken = UUID()
                }
            case .popular:
                switch targetSubTab {
                case .hot:
                    nextPage = 1
                    let fetched = try await feedService.fetchPopular(page: nextPage, pageSize: 20)
                    guard gen == requestGeneration else { return }
                    items = fetched
                    nextPage += 1
                    cachedHotNextPage = nextPage
                    cachedPopularItems["hot"] = fetched
                case .ranking:
                    let fetched = try await feedService.fetchRanking(rid: targetRanking.rawValue)
                    guard gen == requestGeneration else { return }
                    items = fetched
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
                        items = fetched
                        cachedPopularItems["weekly_\(targetWeekly)"] = fetched
                    } else {
                        items = []
                    }
                case .precious:
                    let fetched = try await feedService.fetchPreciousVideos()
                    guard gen == requestGeneration else { return }
                    items = fetched
                    cachedPopularItems["precious"] = fetched
                }
                if userInitiated && hadExistingItems {
                    scrollToTopToken = UUID()
                    toastCenter.show("已刷新\(targetSubTab.rawValue)", systemImage: "arrow.clockwise")
                }
            }
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
            if userInitiated {
                toastCenter.show("刷新失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
            }
        }
    }

    func loadMore() async {
        guard canLoadMore, !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        errorMessage = nil
        defer { isLoadingMore = false }

        do {
            let moreItems: [VideoCardItem]
            switch mode {
            case .recommended:
                let requestIdx = max(1, freshIdx)
                moreItems = try await feedService.fetchRecommended(
                    ps: 12,
                    freshIdx: requestIdx,
                    desktop: true,
                    isRefresh: false
                )
                freshIdx = requestIdx + 1
            case .popular:
                moreItems = try await feedService.fetchPopular(page: nextPage, pageSize: 20)
                nextPage += 1
                cachedHotNextPage = nextPage
            }

            var existingIDs = Set(items.map(\.id))
            for item in moreItems where existingIDs.insert(item.id).inserted {
                items.append(item)
            }
            if mode == .popular && popularSubTab == .hot {
                cachedPopularItems["hot"] = items
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct FeedGridScreen: View {
    @Bindable var viewModel: FeedViewModel
    var onOpenUserSpace: ((UserSpaceRoute) -> Void)? = nil
    var isActiveTab: Bool = true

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

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.mode == .popular && hasPopularSecondaryFilter {
                popularHeaderBar
                Divider()
            }

            Group {
                if viewModel.isLoading && viewModel.visibleItems.isEmpty {
                    VStack(spacing: BiliSpacing.sm) {
                        ProgressView()
                        Text("正在加载\(viewModel.mode.title)视频…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = viewModel.errorMessage, viewModel.visibleItems.isEmpty {
                    VStack(spacing: BiliSpacing.md) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text("加载失败")
                            .font(.title3)
                            .fontWeight(.semibold)
                        Text(error)
                            .font(.callout)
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
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            Color.clear
                                .frame(height: 0)
                                .id("feed-top")

                            if let error = viewModel.errorMessage {
                                HStack(spacing: BiliSpacing.sm) {
                                    Image(systemName: "exclamationmark.circle")
                                        .foregroundStyle(.orange)
                                    Text(error)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("重试") {
                                        Task { await viewModel.refresh() }
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.horizontal, BiliSpacing.md)
                                .padding(.top, BiliSpacing.sm)
                            }

                            let visible = viewModel.visibleItems
                            let isRanking = viewModel.mode == .popular && viewModel.popularSubTab == .ranking
                            let triggerID: String? = visible.count >= 4 ? visible[visible.count - 4].id : visible.last?.id
                            LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                                ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                                    NavigationLink(value: item) {
                                        VideoCardView(
                                            item: item,
                                            rankNumber: isRanking ? (index + 1) : nil,
                                            actionHandlers: cardActionHandlers
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .onAppear {
                                        let nextStart = index + 1
                                        if nextStart < visible.count {
                                            let nextEnd = min(visible.count, nextStart + 8)
                                            let upcoming = visible[nextStart..<nextEnd].map(\.pic)
                                            BiliImageCache.shared.prefetch(urls: upcoming, variant: .card, maxCount: 6)
                                        }
                                        if viewModel.canLoadMore && item.id == triggerID {
                                            Task { await viewModel.loadMore() }
                                        }
                                    }
                                }
                            }
                            .padding(BiliSpacing.md)

                            if !visible.isEmpty && viewModel.canLoadMore {
                                HStack(spacing: 8) {
                                    Spacer()
                                    if viewModel.isLoadingMore {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("正在加载更多视频…")
                                            .biliFont(.meta)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Color.clear
                                            .frame(height: 1)
                                            .onAppear {
                                                Task { await viewModel.loadMore() }
                                            }
                                    }
                                    Spacer()
                                }
                                .padding(.bottom, BiliSpacing.lg)
                            }
                        }
                        .biliScrollEdgeEffect(.soft, for: .top)
                        .onChange(of: viewModel.scrollToTopToken) { _, _ in
                            withAnimation(.easeOut(duration: 0.22)) {
                                proxy.scrollTo("feed-top", anchor: .top)
                            }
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
        .task {
            await viewModel.loadIfNeeded()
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
    case pgc = "番剧"
    case article = "专栏"
    case user = "UP 主"

    var id: String { rawValue }
}

@MainActor
@Observable
final class SearchViewModel {
    private static let historyStorageKey = "biliMac.searchHistory"

    private let searchService: SearchService
    private let settings: AppSettings?
    private var suggestTask: Task<Void, Never>?

    var activeTab: SearchTab = .video
    var keyword = ""
    var submittedKeyword = ""
    var order: SearchOrder = .totalrank
    var durationFilter: SearchDurationFilter = .all
    var suggestions: [String] = []
    var trendingItems: [SearchTrendingItem] = []
    var defaultSearchWord: SearchDefaultWordInfo? = nil
    var searchHistory: [String] = []

    var searchPlaceholder: String {
        if let show = defaultSearchWord?.showName, !show.isEmpty {
            return show
        }
        return "搜索视频、番剧、UP 主或 BV 号…"
    }

    var items: [VideoCardItem] = []
    var pgcItems: [PgcCardItem] = []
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

    func loadTrendingIfNeeded() async {
        if defaultSearchWord == nil {
            defaultSearchWord = try? await SearchM27Service(client: searchService.client).fetchSearchDefaultWord()
        }
        guard trendingItems.isEmpty else { return }
        if let fetched = try? await searchService.fetchTrending(limit: 12) {
            trendingItems = fetched
        }
    }

    func handleKeywordChange(_ newValue: String) {
        suggestTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            suggestions = []
            submittedKeyword = ""
            items = []
            pgcItems = []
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
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            do {
                let fetched = try await self.searchService.fetchSuggest(term: trimmed)
                guard !Task.isCancelled else { return }
                self.suggestions = Array(fetched.prefix(8))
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
                let result = try await searchService.searchVideos(
                    keyword: trimmed,
                    page: 1,
                    order: order,
                    duration: durationFilter.rawValue
                )
                items = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            case .pgc:
                let result = try await searchService.searchPgc(
                    keyword: trimmed,
                    page: 1
                )
                pgcItems = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            case .article:
                let result = try await searchService.searchArticles(
                    keyword: trimmed,
                    page: 1
                )
                articleItems = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            case .user:
                let result = try await searchService.searchUsers(
                    keyword: trimmed,
                    page: 1
                )
                userItems = result.items
                currentPage = result.page
                totalPages = max(result.numPages, 1)
            }
        } catch {
            switch activeTab {
            case .video: items = []
            case .pgc: pgcItems = []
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
                let result = try await searchService.searchVideos(
                    keyword: submittedKeyword,
                    page: next,
                    order: order,
                    duration: durationFilter.rawValue
                )
                var existingIDs = Set(items.map(\.id))
                for item in result.items where existingIDs.insert(item.id).inserted {
                    items.append(item)
                }
                currentPage = result.page
                totalPages = max(result.numPages, currentPage)
            case .pgc:
                let result = try await searchService.searchPgc(
                    keyword: submittedKeyword,
                    page: next
                )
                var existingIDs = Set(pgcItems.map(\.id))
                for item in result.items where existingIDs.insert(item.id).inserted {
                    pgcItems.append(item)
                }
                currentPage = result.page
                totalPages = max(result.numPages, currentPage)
            case .article:
                let result = try await searchService.searchArticles(
                    keyword: submittedKeyword,
                    page: next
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
                    page: next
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

    func removeHistoryItem(_ item: String) {
        searchHistory.removeAll { $0 == item }
        UserDefaults.standard.set(searchHistory, forKey: Self.historyStorageKey)
    }

    func clearHistory() {
        searchHistory = []
        UserDefaults.standard.removeObject(forKey: Self.historyStorageKey)
    }

    func cancelPendingTasks() {
        suggestTask?.cancel()
        suggestTask = nil
    }

    private func recordHistory(_ term: String) {
        guard settings?.recordSearchHistory != false else { return }
        var updated = searchHistory.filter { $0 != term }
        updated.insert(term, at: 0)
        if updated.count > 12 {
            updated = Array(updated.prefix(12))
        }
        searchHistory = updated
        UserDefaults.standard.set(updated, forKey: Self.historyStorageKey)
    }
}

struct SearchScreen: View {
    @Bindable var viewModel: SearchViewModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: BiliSpacing.sm) {
                HStack(spacing: BiliSpacing.sm) {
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
                            Label("直达 \(directCard.bvid)", systemImage: "arrow.right.circle.fill")
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.capsule)
                    }

                    Button("搜索") {
                        Task { await viewModel.submitSearch() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                    .disabled((viewModel.keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (viewModel.defaultSearchWord?.keyword.isEmpty ?? true)) || viewModel.isLoading)
                }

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

                    if viewModel.activeTab == .video {
                        Picker("排序", selection: $viewModel.order) {
                            ForEach(SearchOrder.allCases) { order in
                                Text(order.displayName).tag(order)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 118)
                        .onChange(of: viewModel.order) { _, _ in
                            if !viewModel.submittedKeyword.isEmpty {
                                Task { await viewModel.submitSearch() }
                            }
                        }

                        Picker("时长", selection: $viewModel.durationFilter) {
                            ForEach(SearchDurationFilter.allCases) { filter in
                                Text(filter.displayName).tag(filter)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 126)
                        .onChange(of: viewModel.durationFilter) { _, _ in
                            if !viewModel.submittedKeyword.isEmpty {
                                Task { await viewModel.submitSearch() }
                            }
                        }
                    }

                    Spacer()
                }
            }
            .padding(BiliSpacing.md)

            if !viewModel.suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BiliSpacing.sm) {
                        ForEach(viewModel.suggestions, id: \.self) { suggestion in
                            Button(suggestion) {
                                viewModel.keyword = suggestion
                                Task { await viewModel.submitSearch() }
                            }
                            .biliGlassButton()
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, BiliSpacing.md)
                    .padding(.bottom, BiliSpacing.sm)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            searchResultsContent
        }
        .task {
            await viewModel.loadTrendingIfNeeded()
        }
        .onDisappear {
            viewModel.cancelPendingTasks()
        }
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        let isEmptyResults: Bool = {
            switch viewModel.activeTab {
            case .video: return viewModel.items.isEmpty
            case .pgc: return viewModel.pgcItems.isEmpty
            case .article: return viewModel.articleItems.isEmpty
            case .user: return viewModel.userItems.isEmpty
            }
        }()

        if viewModel.isLoading && isEmptyResults {
            VStack(spacing: BiliSpacing.sm) {
                ProgressView()
                Text("正在搜索…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, isEmptyResults {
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
                .buttonStyle(.borderedProminent)
            }
            .padding(BiliSpacing.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.submittedKeyword.isEmpty {
            searchDiscoveryView
        } else if isEmptyResults {
            ContentUnavailableView(
                "未找到相关\(viewModel.activeTab.rawValue)",
                systemImage: "magnifyingglass"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                switch viewModel.activeTab {
                case .video:
                    VideoCardGridView(items: viewModel.items)
                case .pgc:
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 260, maximum: 380), spacing: BiliSpacing.md)],
                        spacing: BiliSpacing.md
                    ) {
                        ForEach(viewModel.pgcItems) { pgc in
                            SearchPgcCardView(item: pgc)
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

    private var searchDiscoveryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BiliSpacing.lg) {
                if !viewModel.searchHistory.isEmpty {
                    VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                        HStack {
                            Label("搜索历史", systemImage: "clock.arrow.circlepath")
                                .font(.headline)
                            Spacer()
                            Button("清空") {
                                viewModel.clearHistory()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 110, maximum: 220), spacing: BiliSpacing.sm)],
                            alignment: .leading,
                            spacing: BiliSpacing.sm
                        ) {
                            ForEach(viewModel.searchHistory, id: \.self) { term in
                                HStack(spacing: 4) {
                                    Button(term) {
                                        viewModel.keyword = term
                                        Task { await viewModel.submitSearch() }
                                    }
                                    .buttonStyle(.plain)
                                    .lineLimit(1)

                                    Spacer(minLength: 2)

                                    Button {
                                        viewModel.removeHistoryItem(term)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .font(.callout)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.05), in: Capsule())
                            }
                        }
                    }
                }

                if !viewModel.trendingItems.isEmpty {
                    VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                        Label("B 站热搜", systemImage: "flame.fill")
                            .font(.headline)
                            .foregroundStyle(.primary)

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 200, maximum: 320), spacing: BiliSpacing.sm)],
                            alignment: .leading,
                            spacing: BiliSpacing.sm
                        ) {
                            ForEach(viewModel.trendingItems) { item in
                                Button {
                                    viewModel.keyword = item.keyword
                                    Task { await viewModel.submitSearch() }
                                } label: {
                                    HStack(spacing: BiliSpacing.sm) {
                                        Text("\(item.position)")
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .foregroundStyle(item.position <= 3 ? Color.orange : Color.secondary)
                                            .frame(width: 20, alignment: .trailing)
                                        Text(item.showName)
                                            .font(.callout)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        Color.primary.opacity(0.04),
                                        in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if viewModel.searchHistory.isEmpty && viewModel.trendingItems.isEmpty {
                    ContentUnavailableView(
                        "输入关键词开始搜索",
                        systemImage: "magnifyingglass",
                        description: Text("支持搜索视频、番剧、UP 主，或直接输入 BV 号直达播放。")
                    )
                    .padding(.top, BiliSpacing.lg)
                }
            }
            .padding(BiliSpacing.lg)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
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
                                .background(Color.accentColor, in: Capsule())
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
