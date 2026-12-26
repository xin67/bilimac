import Observation
import SwiftUI
import BiliAPI
import BiliDesign

struct LoginRequiredPlaceholderView: View {
    let title: String
    let subtitle: String
    let onLogin: () -> Void

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title2)
                .fontWeight(.semibold)
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button {
                onLogin()
            } label: {
                Label("登录账号", systemImage: "person.crop.circle.badge.plus")
            }
            .biliGlassButton(prominent: true)
        }
        .padding(BiliSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 观看历史

@MainActor
@Observable
final class HistoryViewModel {
    private let libraryService: LibraryService
    let toastCenter = BiliToastCenter()

    var items: [HistoryVideoItem] = []
    var searchKeyword = ""
    var activeServerSearchKeyword: String? = nil
    var serverSearchItems: [HistoryVideoItem] = []
    var serverSearchPage = 1
    var serverSearchHasMore = false
    var isSearchingServer = false
    var isHistoryPaused = false
    var isUpdatingHistoryState = false
    var cursorMax: Int64 = 0
    var cursorViewAt: Int64 = 0
    var hasMore = false
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    init(libraryService: LibraryService) {
        self.libraryService = libraryService
    }

    var isShowingServerSearch: Bool {
        activeServerSearchKeyword != nil
    }

    var filteredItems: [HistoryVideoItem] {
        if isShowingServerSearch {
            return serverSearchItems
        }
        let kw = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return items }
        return items.filter {
            $0.title.localizedCaseInsensitiveContains(kw)
                || $0.authorName.localizedCaseInsensitiveContains(kw)
                || $0.bvid.localizedCaseInsensitiveContains(kw)
        }
    }

    func loadIfNeeded() async {
        guard items.isEmpty, !isLoading else { return }
        async let listTask: Void = refresh()
        async let pausedTask: Void = loadHistoryPaused()
        _ = await (listTask, pausedTask)
    }

    func loadHistoryPaused() async {
        if let paused = try? await libraryService.fetchHistoryPaused() {
            isHistoryPaused = paused
        }
    }

    func toggleHistoryPaused() async {
        guard !isUpdatingHistoryState else { return }
        let target = !isHistoryPaused
        isUpdatingHistoryState = true
        defer { isUpdatingHistoryState = false }

        do {
            try await libraryService.setHistoryPaused(target)
            isHistoryPaused = target
            toastCenter.show(
                target ? "已暂停记录观看历史" : "已恢复记录观看历史",
                systemImage: target ? "pause.circle.fill" : "play.circle.fill"
            )
        } catch {
            toastCenter.show("切换失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func performServerSearch() async {
        let kw = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else {
            clearServerSearch()
            return
        }
        isSearchingServer = true
        errorMessage = nil
        activeServerSearchKeyword = kw
        serverSearchPage = 1
        defer { isSearchingServer = false }

        do {
            let page = try await libraryService.searchHistory(keyword: kw, page: 1)
            serverSearchItems = page.items
            serverSearchHasMore = page.items.count >= 20
        } catch {
            serverSearchItems = []
            serverSearchHasMore = false
            toastCenter.show("搜索历史失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func loadMoreServerSearch() async {
        guard let kw = activeServerSearchKeyword, serverSearchHasMore, !isSearchingServer, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let nextPage = serverSearchPage + 1
        do {
            let page = try await libraryService.searchHistory(keyword: kw, page: nextPage)
            var existingIDs = Set(serverSearchItems.map(\.id))
            for item in page.items where existingIDs.insert(item.id).inserted {
                serverSearchItems.append(item)
            }
            serverSearchPage = nextPage
            serverSearchHasMore = page.items.count >= 20
        } catch {
            toastCenter.show("加载更多搜索结果失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func clearServerSearch() {
        activeServerSearchKeyword = nil
        serverSearchItems = []
        serverSearchPage = 1
        serverSearchHasMore = false
    }

    func refresh() async {
        if isShowingServerSearch {
            await performServerSearch()
            return
        }
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let page = try await libraryService.fetchHistory(max: 0, viewAt: 0, pageSize: 20)
            items = page.items
            cursorMax = page.cursorMax
            cursorViewAt = page.cursorViewAt
            hasMore = page.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        if isShowingServerSearch {
            await loadMoreServerSearch()
            return
        }
        guard hasMore, !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        errorMessage = nil
        defer { isLoadingMore = false }

        do {
            let page = try await libraryService.fetchHistory(
                max: cursorMax,
                viewAt: cursorViewAt,
                pageSize: 20
            )
            var existingIDs = Set(items.map(\.id))
            for item in page.items where existingIDs.insert(item.id).inserted {
                items.append(item)
            }
            cursorMax = page.cursorMax
            cursorViewAt = page.cursorViewAt
            hasMore = page.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteEntry(_ entry: HistoryVideoItem) async {
        guard entry.aid > 0 else { return }
        do {
            try await libraryService.deleteHistory(aid: entry.aid)
            items.removeAll { $0.id == entry.id }
            serverSearchItems.removeAll { $0.id == entry.id }
            toastCenter.show("已删除观看历史", systemImage: "trash")
        } catch {
            toastCenter.show("删除失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func clearAllHistory() async {
        guard !isUpdatingHistoryState else { return }
        isUpdatingHistoryState = true
        defer { isUpdatingHistoryState = false }

        do {
            try await libraryService.clearHistory()
            items = []
            serverSearchItems = []
            hasMore = false
            serverSearchHasMore = false
            toastCenter.show("已清空全部观看历史", systemImage: "trash.fill")
        } catch {
            toastCenter.show("清空失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

struct HistoryScreen: View {
    @Bindable var viewModel: HistoryViewModel
    let isLoggedIn: Bool
    let onRequestLogin: () -> Void
    var isActiveTab: Bool = true
    @State private var isConfirmingClear = false

    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 320), spacing: BiliSpacing.md),
    ]

    var body: some View {
        Group {
            if !isLoggedIn {
                LoginRequiredPlaceholderView(
                    title: "登录查看观看历史",
                    subtitle: "登录后可同步你在各端的 B 站观看记录与播放进度。",
                    onLogin: onRequestLogin
                )
            } else {
                Group {
                    if (viewModel.isLoading && viewModel.items.isEmpty) || viewModel.isSearchingServer {
                        VStack(spacing: 0) {
                            historyHeaderBar
                            VStack(spacing: BiliSpacing.sm) {
                                ProgressView()
                                Text(viewModel.isSearchingServer ? "正在云端搜索观看历史…" : "正在加载观看历史…")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let error = viewModel.errorMessage, viewModel.items.isEmpty && !viewModel.isShowingServerSearch {
                        VStack(spacing: 0) {
                            historyHeaderBar
                            VStack(spacing: BiliSpacing.md) {
                                Text(error)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                Button("重试") {
                                    Task { await viewModel.refresh() }
                                }
                                .biliGlassButton(prominent: true)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if viewModel.filteredItems.isEmpty {
                        VStack(spacing: 0) {
                            historyHeaderBar
                            ContentUnavailableView(
                                viewModel.searchKeyword.isEmpty ? "暂无观看历史" : "未找到匹配的历史记录",
                                systemImage: "clock.arrow.circlepath"
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            historyHeaderBar
                            LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                                ForEach(viewModel.filteredItems) { entry in
                                    let card = entry.toVideoCardItem()
                                    NavigationLink(value: card) {
                                        VideoCardView(
                                            item: card,
                                            badgeText: progressBadge(for: entry),
                                            extraContextAction: VideoCardContextAction(
                                                title: "删除该条历史记录",
                                                systemImage: "trash",
                                                role: .destructive
                                            ) {
                                                Task { await viewModel.deleteEntry(entry) }
                                            }
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(BiliSpacing.md)

                            let canLoadMore = viewModel.isShowingServerSearch
                                ? viewModel.serverSearchHasMore
                                : (viewModel.hasMore && viewModel.searchKeyword.isEmpty)
                            if canLoadMore {
                                HStack {
                                    Spacer()
                                    if viewModel.isLoadingMore {
                                        ProgressView()
                                            .controlSize(.small)
                                    } else {
                                        Button(viewModel.isShowingServerSearch ? "加载更多搜索结果" : "加载更多历史") {
                                            Task { await viewModel.loadMore() }
                                        }
                                        .biliGlassButton()
                                    }
                                    Spacer()
                                }
                                .padding(.bottom, BiliSpacing.lg)
                            }
                        }
                        .biliScrollEdgeEffect(.soft, for: .top)
                    }
                }
            }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .confirmationDialog("确定要清空全部观看历史吗？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("清空历史", role: .destructive) {
                Task { await viewModel.clearAllHistory() }
            }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: viewModel.searchKeyword) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && viewModel.isShowingServerSearch {
                viewModel.clearServerSearch()
            }
        }
        .toolbar {
            if isActiveTab && isLoggedIn {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        Task { await viewModel.toggleHistoryPaused() }
                    } label: {
                        Label(
                            viewModel.isHistoryPaused ? "恢复记录" : "暂停记录",
                            systemImage: viewModel.isHistoryPaused ? "play.circle" : "pause.circle"
                        )
                    }
                    .disabled(viewModel.isUpdatingHistoryState)

                    Button(role: .destructive) {
                        isConfirmingClear = true
                    } label: {
                        Label("清空历史", systemImage: "trash")
                    }
                    .disabled(viewModel.items.isEmpty || viewModel.isUpdatingHistoryState)

                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading || viewModel.isSearchingServer)
                }
            }
        }
        .task(id: isLoggedIn) {
            if isLoggedIn {
                await viewModel.loadIfNeeded()
            }
        }
    }

    private var historyHeaderBar: some View {
        HStack(spacing: BiliSpacing.sm) {
            BiliCapsuleSearchField(
                "搜索观看历史（回车云端全量搜索）…",
                text: $viewModel.searchKeyword,
                onSubmit: {
                    Task { await viewModel.performServerSearch() }
                }
            )
            .frame(maxWidth: 320)

            if !viewModel.searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    Task { await viewModel.performServerSearch() }
                } label: {
                    Label("云端搜索", systemImage: "magnifyingglass")
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(viewModel.isSearchingServer)
            }

            if let serverKw = viewModel.activeServerSearchKeyword {
                Button {
                    viewModel.searchKeyword = ""
                    viewModel.clearServerSearch()
                } label: {
                    Label("云端结果「\(serverKw)」· 返回全部", systemImage: "xmark.circle.fill")
                        .biliFont(.meta)
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }

            if viewModel.isHistoryPaused {
                Label("历史记录已暂停", systemImage: "pause.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Spacer()
        }
        .padding(.horizontal, BiliSpacing.md)
        .padding(.top, BiliSpacing.sm)
        .padding(.bottom, BiliSpacing.xs)
    }

    private func progressBadge(for entry: HistoryVideoItem) -> String? {
        if entry.progress < 0 {
            return "已看完"
        }
        if entry.progress > 0 && entry.duration > 0 {
            return "\(BiliDurationParser.format(entry.progress)) / \(BiliDurationParser.format(entry.duration))"
        }
        return entry.duration > 0 ? BiliDurationParser.format(entry.duration) : nil
    }
}

// MARK: - 稍后再看

enum WatchLaterFilter: Int, CaseIterable, Identifiable, Sendable {
    case all = 0
    case unwatched = 3
    case unfinished = 1
    case watched = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .unwatched: return "未看"
        case .unfinished: return "未看完"
        case .watched: return "已看完"
        }
    }
}

@MainActor
@Observable
final class WatchLaterViewModel {
    private let libraryService: LibraryService
    let toastCenter = BiliToastCenter()

    var totalCount = 0
    var items: [VideoCardItem] = []
    var filter: WatchLaterFilter = .all
    var searchKeyword = ""
    var isSelectionMode = false
    var selectedAids: Set<Int64> = []
    var isLoading = false
    var isClearing = false
    var errorMessage: String?

    init(libraryService: LibraryService) {
        self.libraryService = libraryService
    }

    var filteredItems: [VideoCardItem] {
        let kw = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return items }
        return items.filter {
            $0.title.localizedCaseInsensitiveContains(kw)
                || $0.owner.name.localizedCaseInsensitiveContains(kw)
                || $0.bvid.localizedCaseInsensitiveContains(kw)
        }
    }

    func loadIfNeeded() async {
        guard items.isEmpty, !isLoading else { return }
        await refresh()
    }

    func switchFilter(_ newFilter: WatchLaterFilter) async {
        guard filter != newFilter else { return }
        filter = newFilter
        selectedAids.removeAll()
        await refresh()
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let page = try await libraryService.fetchWatchLater(
                page: 1,
                pageSize: 40,
                viewed: filter.rawValue
            )
            totalCount = page.count
            items = page.items
            selectedAids = selectedAids.intersection(Set(items.map(\.aid)))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleSelection(aid: Int64) {
        guard aid > 0 else { return }
        if selectedAids.contains(aid) {
            selectedAids.remove(aid)
        } else {
            selectedAids.insert(aid)
        }
    }

    func toggleSelectAll() {
        let visibleAids = Set(filteredItems.map(\.aid).filter { $0 > 0 })
        if selectedAids.isSuperset(of: visibleAids) && !visibleAids.isEmpty {
            selectedAids.removeAll()
        } else {
            selectedAids = visibleAids
        }
    }

    func removeItem(_ item: VideoCardItem) async {
        guard item.aid > 0 else { return }
        do {
            try await libraryService.deleteFromWatchLater(aid: item.aid)
            items.removeAll { $0.id == item.id }
            selectedAids.remove(item.aid)
            totalCount = max(0, totalCount - 1)
            toastCenter.show("已移出稍后再看", systemImage: "trash")
        } catch {
            toastCenter.show("移除失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func batchRemoveSelected() async {
        let aids = Array(selectedAids)
        guard !aids.isEmpty, !isClearing else { return }
        isClearing = true
        defer { isClearing = false }

        do {
            try await libraryService.batchDeleteFromWatchLater(aids: aids)
            let removedSet = Set(aids)
            items.removeAll { removedSet.contains($0.aid) }
            selectedAids.removeAll()
            totalCount = max(0, totalCount - aids.count)
            isSelectionMode = false
            toastCenter.show("已批量移出 \(aids.count) 个视频", systemImage: "trash.fill")
        } catch {
            toastCenter.show("批量移出失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func clearByType(_ cleanType: Int?) async {
        guard !isClearing else { return }
        isClearing = true
        defer { isClearing = false }

        do {
            try await libraryService.clearWatchLater(cleanType: cleanType)
            selectedAids.removeAll()
            if cleanType == nil {
                items = []
                totalCount = 0
                toastCenter.show("已清空稍后再看列表", systemImage: "trash.fill")
            } else {
                let label = cleanType == 2 ? "已清除已看完视频" : "已清除失效视频"
                toastCenter.show(label, systemImage: "sparkles")
                await refresh()
            }
        } catch {
            toastCenter.show("清除失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

struct WatchLaterScreen: View {
    @Bindable var viewModel: WatchLaterViewModel
    let isLoggedIn: Bool
    let onRequestLogin: () -> Void
    var isActiveTab: Bool = true
    @State private var isConfirmingClearAll = false

    var body: some View {
        Group {
            if !isLoggedIn {
                LoginRequiredPlaceholderView(
                    title: "登录查看稍后再看",
                    subtitle: "登录后可访问你的稍后再看视频清单。",
                    onLogin: onRequestLogin
                )
            } else {
                ZStack(alignment: .bottom) {
                    Group {
                        if viewModel.isLoading && viewModel.items.isEmpty {
                            VStack(spacing: 0) {
                                watchLaterHeaderBar
                                VStack(spacing: BiliSpacing.sm) {
                                    ProgressView()
                                    Text("正在加载稍后再看…")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
                            VStack(spacing: 0) {
                                watchLaterHeaderBar
                                VStack(spacing: BiliSpacing.md) {
                                    Text(error)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    Button("重试") {
                                        Task { await viewModel.refresh() }
                                    }
                                    .biliGlassButton(prominent: true)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if viewModel.filteredItems.isEmpty {
                            VStack(spacing: 0) {
                                watchLaterHeaderBar
                                ContentUnavailableView(
                                    viewModel.searchKeyword.isEmpty ? "当前筛选下暂无稍后再看视频" : "未找到匹配的视频",
                                    systemImage: "clock"
                                )
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollView {
                                watchLaterHeaderBar
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 240, maximum: 320), spacing: BiliSpacing.md)],
                                    spacing: BiliSpacing.md
                                ) {
                                    ForEach(viewModel.filteredItems) { item in
                                        let isSelected = viewModel.selectedAids.contains(item.aid)
                                        if viewModel.isSelectionMode {
                                            Button {
                                                viewModel.toggleSelection(aid: item.aid)
                                            } label: {
                                                selectableVideoCard(item: item, isSelected: isSelected)
                                            }
                                            .buttonStyle(.plain)
                                        } else {
                                            NavigationLink(value: item) {
                                                VideoCardView(
                                                    item: item,
                                                    extraContextAction: VideoCardContextAction(
                                                        title: "移出稍后再看",
                                                        systemImage: "trash",
                                                        role: .destructive
                                                    ) {
                                                        Task { await viewModel.removeItem(item) }
                                                    }
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(BiliSpacing.md)
                                .padding(.bottom, viewModel.isSelectionMode ? 76 : 0)
                            }
                            .biliScrollEdgeEffect(.soft, for: .top)
                        }
                    }

                    if viewModel.isSelectionMode {
                        watchLaterBatchActionBar
                            .padding(.bottom, 18)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.22), value: viewModel.isSelectionMode)
            }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .confirmationDialog("确定要清空全部稍后再看列表吗？", isPresented: $isConfirmingClearAll, titleVisibility: .visible) {
            Button("清空全部", role: .destructive) {
                Task { await viewModel.clearByType(nil) }
            }
            Button("取消", role: .cancel) {}
        }
        .toolbar {
            if isActiveTab && isLoggedIn {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            viewModel.isSelectionMode.toggle()
                            if !viewModel.isSelectionMode {
                                viewModel.selectedAids.removeAll()
                            }
                        }
                    } label: {
                        Label(
                            viewModel.isSelectionMode ? "完成多选" : "多选",
                            systemImage: viewModel.isSelectionMode ? "checkmark.circle.fill" : "checklist"
                        )
                    }
                    .disabled(viewModel.items.isEmpty)

                    Menu {
                        Button {
                            Task { await viewModel.clearByType(2) }
                        } label: {
                            Label("清除已看完视频", systemImage: "checkmark.circle")
                        }
                        Button {
                            Task { await viewModel.clearByType(1) }
                        } label: {
                            Label("清除失效视频", systemImage: "exclamationmark.triangle")
                        }
                        Divider()
                        Button(role: .destructive) {
                            isConfirmingClearAll = true
                        } label: {
                            Label("清空全部稍后再看…", systemImage: "trash")
                        }
                    } label: {
                        Label("清理", systemImage: "trash")
                    }
                    .disabled(viewModel.isClearing)

                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
        .task(id: isLoggedIn) {
            if isLoggedIn {
                await viewModel.loadIfNeeded()
            }
        }
    }

    private var watchLaterHeaderBar: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            HStack(spacing: BiliSpacing.sm) {
                BiliFilterChipBar(
                    options: WatchLaterFilter.allCases.map {
                        BiliTabOption(id: $0, title: $0.title)
                    },
                    selection: Binding(
                        get: { viewModel.filter },
                        set: { newFilter in
                            Task { await viewModel.switchFilter(newFilter) }
                        }
                    ),
                    useGlass: true
                )

                BiliCapsuleSearchField(
                    "搜索稍后再看…",
                    text: $viewModel.searchKeyword
                )
                .frame(maxWidth: 240)

                Spacer()

                if !viewModel.filteredItems.isEmpty && !viewModel.isSelectionMode {
                    Button {
                        let added = PlaybackQueueManager.shared.appendBatch(
                            viewModel.filteredItems,
                            title: "稍后再看"
                        )
                        if added > 0 {
                            viewModel.toastCenter.show("已将 \(added) 个视频加入播放队列", systemImage: "list.bullet.rectangle")
                        } else {
                            viewModel.toastCenter.show("当前列表视频均已在播放队列中", systemImage: "checkmark.circle")
                        }
                    } label: {
                        Label("全部加入队列", systemImage: "text.badge.plus")
                    }
                    .biliGlassButton()
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)

                    NavigationLink(
                        value: PlaylistQueueRoute(
                            title: "稍后再看（倒序）",
                            items: Array(viewModel.filteredItems.reversed()),
                            startIndex: 0
                        )
                    ) {
                        Label("倒序播放", systemImage: "arrow.up.arrow.down")
                    }
                    .biliGlassButton()
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)

                    NavigationLink(
                        value: PlaylistQueueRoute(
                            title: "稍后再看",
                            items: viewModel.filteredItems,
                            startIndex: 0
                        )
                    ) {
                        Label("全部播放（\(viewModel.filteredItems.count)）", systemImage: "play.fill")
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, BiliSpacing.md)
        .padding(.top, BiliSpacing.sm)
        .padding(.bottom, BiliSpacing.xs)
    }

    private var watchLaterBatchActionBar: some View {
        BiliGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                Text("已选 \(viewModel.selectedAids.count) 项")
                    .biliFont(.controlLabel)
                    .fontWeight(.semibold)
                    .padding(.leading, 6)

                Button(viewModel.selectedAids.count == viewModel.filteredItems.count ? "取消全选" : "全选") {
                    viewModel.toggleSelectAll()
                }
                .biliGlassButton()
                .controlSize(.small)

                Button(role: .destructive) {
                    Task { await viewModel.batchRemoveSelected() }
                } label: {
                    Label("批量移出（\(viewModel.selectedAids.count)）", systemImage: "trash")
                }
                .biliGlassButton(prominent: true)
                .tint(.red)
                .controlSize(.small)
                .disabled(viewModel.selectedAids.isEmpty || viewModel.isClearing)

                Button("完成") {
                    viewModel.isSelectionMode = false
                    viewModel.selectedAids.removeAll()
                }
                .biliGlassButton()
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .biliGlass(.regular, in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        }
    }

    private func selectableVideoCard(item: VideoCardItem, isSelected: Bool) -> some View {
        ZStack(alignment: .topTrailing) {
            VideoCardView(item: item)
                .allowsHitTesting(false)
                .overlay(
                    RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous)
                        .strokeBorder(
                            isSelected ? BiliPalette.biliPink : Color.clear,
                            lineWidth: 2.2
                        )
                )

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isSelected ? BiliPalette.biliPink : .white)
                .padding(5)
                .biliGlass(.clear, in: Circle(), dimming: 0.25)
                .padding(8)
        }
    }
}

// MARK: - 收藏夹

enum FavFolderScope: String, CaseIterable, Identifiable, Sendable {
    case created = "我创建的"
    case collected = "我订阅的"

    var id: String { rawValue }
}

@MainActor
@Observable
final class FavoritesViewModel {
    let libraryService: LibraryService
    let toastCenter = BiliToastCenter()

    var scope: FavFolderScope = .created
    var createdFolders: [FavFolder] = []
    var collectedFolders: [FavFolder] = []
    var selectedFolder: FavFolder?
    var searchKeyword = ""
    var items: [VideoCardItem] = []
    var isSelectionMode = false
    var selectedAids: Set<Int64> = []
    var currentPage = 1
    var hasMore = false
    var isLoadingFolders = false
    var isLoadingItems = false
    var isLoadingMore = false
    var isMutatingFolder = false
    var errorMessage: String?

    init(libraryService: LibraryService) {
        self.libraryService = libraryService
    }

    var activeFolders: [FavFolder] {
        scope == .created ? createdFolders : collectedFolders
    }

    func loadIfNeeded(mid: Int64) async {
        guard mid > 0, createdFolders.isEmpty, !isLoadingFolders else { return }
        await refreshFolders(mid: mid)
    }

    func switchScope(_ newScope: FavFolderScope, mid: Int64) async {
        scope = newScope
        isSelectionMode = false
        selectedAids.removeAll()
        if activeFolders.isEmpty {
            await refreshFolders(mid: mid)
        } else if let first = activeFolders.first {
            selectedFolder = first
            searchKeyword = ""
            await loadResources(for: first)
        } else {
            selectedFolder = nil
            items = []
            hasMore = false
        }
    }

    func refreshFolders(mid: Int64) async {
        guard mid > 0, !isLoadingFolders else { return }
        isLoadingFolders = true
        errorMessage = nil
        defer { isLoadingFolders = false }

        do {
            let fetched: [FavFolder]
            switch scope {
            case .created:
                fetched = try await libraryService.fetchFavFolders(mid: mid, page: 1, pageSize: 20)
                createdFolders = fetched
            case .collected:
                fetched = try await libraryService.fetchCollectedFavFolders(mid: mid, page: 1, pageSize: 20)
                collectedFolders = fetched
            }

            if let current = selectedFolder, fetched.contains(where: { $0.id == current.id }) {
                await loadResources(for: current)
            } else if let first = fetched.first {
                selectedFolder = first
                await loadResources(for: first)
            } else {
                selectedFolder = nil
                items = []
                hasMore = false
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectFolder(_ folder: FavFolder) async {
        selectedFolder = folder
        searchKeyword = ""
        selectedAids.removeAll()
        await loadResources(for: folder)
    }

    func loadResources(for folder: FavFolder) async {
        isLoadingItems = true
        errorMessage = nil
        defer { isLoadingItems = false }

        do {
            currentPage = 1
            let page = try await libraryService.fetchFavResources(
                mediaId: folder.id,
                page: 1,
                pageSize: 20,
                keyword: searchKeyword
            )
            items = page.items
            hasMore = page.hasMore
            selectedAids = selectedAids.intersection(Set(items.map(\.aid)))
        } catch {
            items = []
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard let folder = selectedFolder, hasMore, !isLoadingItems, !isLoadingMore else { return }
        isLoadingMore = true
        errorMessage = nil
        defer { isLoadingMore = false }

        do {
            let nextPage = currentPage + 1
            let page = try await libraryService.fetchFavResources(
                mediaId: folder.id,
                page: nextPage,
                pageSize: 20,
                keyword: searchKeyword
            )
            var existingIDs = Set(items.map(\.id))
            for item in page.items where existingIDs.insert(item.id).inserted {
                items.append(item)
            }
            currentPage = nextPage
            hasMore = page.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleSelection(aid: Int64) {
        guard aid > 0 else { return }
        if selectedAids.contains(aid) {
            selectedAids.remove(aid)
        } else {
            selectedAids.insert(aid)
        }
    }

    func toggleSelectAll() {
        let allAids = Set(items.map(\.aid).filter { $0 > 0 })
        if selectedAids.isSuperset(of: allAids) && !allAids.isEmpty {
            selectedAids.removeAll()
        } else {
            selectedAids = allAids
        }
    }

    func batchDeleteSelected(mid: Int64) async {
        guard let folder = selectedFolder, !selectedAids.isEmpty, !isMutatingFolder else { return }
        let aids = Array(selectedAids)
        isMutatingFolder = true
        defer { isMutatingFolder = false }

        do {
            try await FavM27Service(client: libraryService.client).batchDeleteResources(
                mediaId: folder.id,
                aids: aids
            )
            let removed = Set(aids)
            items.removeAll { removed.contains($0.aid) }
            selectedAids.removeAll()
            isSelectionMode = false
            toastCenter.show("已批量取消收藏 \(aids.count) 个视频", systemImage: "trash.fill")
            await refreshFolders(mid: mid)
        } catch {
            toastCenter.show("批量删除失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func batchCopyOrMoveSelected(targetFolder: FavFolder, isCopy: Bool, mid: Int64) async -> Bool {
        guard let srcFolder = selectedFolder, !selectedAids.isEmpty, !isMutatingFolder else { return false }
        let aids = Array(selectedAids)
        isMutatingFolder = true
        defer { isMutatingFolder = false }

        do {
            try await FavM27Service(client: libraryService.client).batchMoveOrCopyResources(
                srcMediaId: srcFolder.id,
                tarMediaId: targetFolder.id,
                aids: aids,
                isCopy: isCopy
            )
            if !isCopy {
                let moved = Set(aids)
                items.removeAll { moved.contains($0.aid) }
            }
            selectedAids.removeAll()
            isSelectionMode = false
            toastCenter.show(
                isCopy ? "已复制 \(aids.count) 个视频到「\(targetFolder.title)」" : "已移动 \(aids.count) 个视频到「\(targetFolder.title)」",
                systemImage: isCopy ? "doc.on.doc.fill" : "folder.fill"
            )
            await refreshFolders(mid: mid)
            return true
        } catch {
            toastCenter.show(
                "\(isCopy ? "复制" : "移动")失败：\(error.localizedDescription)",
                systemImage: "exclamationmark.triangle.fill"
            )
            return false
        }
    }

    func sortCurrentFolderResources(reorderedItems: [VideoCardItem]) async -> Bool {
        guard let folder = selectedFolder, !reorderedItems.isEmpty, !isMutatingFolder else { return false }
        isMutatingFolder = true
        defer { isMutatingFolder = false }

        var pairs: [String] = []
        for (idx, item) in reorderedItems.enumerated() where item.aid > 0 {
            if idx == 0 {
                pairs.append("0:0:\(item.aid):2")
            } else {
                let prevAid = reorderedItems[idx - 1].aid
                if prevAid > 0 {
                    pairs.append("\(prevAid):2:\(item.aid):2")
                }
            }
        }
        guard !pairs.isEmpty else { return false }

        do {
            try await libraryService.sortFavoriteResources(
                mediaId: folder.id,
                sortSpec: pairs.joined(separator: ",")
            )
            items = reorderedItems
            toastCenter.show("收藏夹视频排序已保存", systemImage: "arrow.up.arrow.down")
            return true
        } catch {
            toastCenter.show("保存排序失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
            return false
        }
    }

    func createFolder(title: String, intro: String, isPublic: Bool, mid: Int64) async -> Bool {
        guard !isMutatingFolder else { return false }
        isMutatingFolder = true
        defer { isMutatingFolder = false }

        do {
            let created = try await libraryService.createFavFolder(title: title, intro: intro, isPublic: isPublic)
            scope = .created
            createdFolders.append(created)
            selectedFolder = created
            items = []
            hasMore = false
            toastCenter.show("已创建收藏夹「\(created.title)」", systemImage: "folder.badge.plus")
            await refreshFolders(mid: mid)
            return true
        } catch {
            toastCenter.show("创建失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
            return false
        }
    }

    func deleteFolder(_ folder: FavFolder) async {
        guard !isMutatingFolder else { return }
        isMutatingFolder = true
        defer { isMutatingFolder = false }

        do {
            try await libraryService.deleteFavFolder(mediaId: folder.id)
            createdFolders.removeAll { $0.id == folder.id }
            if selectedFolder?.id == folder.id {
                selectedFolder = createdFolders.first
                if let next = selectedFolder {
                    await loadResources(for: next)
                } else {
                    items = []
                    hasMore = false
                }
            }
            toastCenter.show("已删除收藏夹「\(folder.title)」", systemImage: "trash")
        } catch {
            toastCenter.show("删除失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

struct FavoritesScreen: View {
    @Bindable var viewModel: FavoritesViewModel
    let userMid: Int64?
    let onRequestLogin: () -> Void
    var onOpenVideo: ((VideoCardItem) -> Void)? = nil
    var isActiveTab: Bool = true

    @State private var isPresentingCreateSheet = false
    @State private var isPresentingSubAndExtraFavs = false
    @State private var isPresentingOrganizer = false
    @State private var isPresentingBatchCopyMoveSheet = false
    @State private var batchActionIsCopy = true
    @State private var isPresentingResourceSortSheet = false
    @AppStorage("bilimac.pref.defaultQuickFavFolderId") private var defaultQuickFavFolderId: Int = 0
    @State private var newFolderTitle = ""
    @State private var newFolderIntro = ""
    @State private var newFolderIsPublic = true

    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 320), spacing: BiliSpacing.md),
    ]

    var body: some View {
        Group {
            if let mid = userMid, mid > 0 {
                ZStack(alignment: .bottom) {
                    Group {
                        if (viewModel.isLoadingFolders || viewModel.isLoadingItems) && viewModel.items.isEmpty {
                            VStack(spacing: 0) {
                                favoritesHeaderBar
                                VStack(spacing: BiliSpacing.sm) {
                                    ProgressView()
                                    Text("正在加载收藏夹…")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
                            VStack(spacing: 0) {
                                favoritesHeaderBar
                                VStack(spacing: BiliSpacing.md) {
                                    Text(error)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    Button("重试") {
                                        Task { await viewModel.refreshFolders(mid: mid) }
                                    }
                                    .biliGlassButton(prominent: true)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if viewModel.items.isEmpty {
                            VStack(spacing: 0) {
                                favoritesHeaderBar
                                ContentUnavailableView(
                                    viewModel.searchKeyword.isEmpty ? "当前收藏夹暂无视频" : "未找到匹配的收藏视频",
                                    systemImage: "star"
                                )
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollView {
                                favoritesHeaderBar
                                if viewModel.isSelectionMode {
                                    LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                                        ForEach(viewModel.items) { item in
                                            let isSelected = viewModel.selectedAids.contains(item.aid)
                                            Button {
                                                viewModel.toggleSelection(aid: item.aid)
                                            } label: {
                                                ZStack(alignment: .topTrailing) {
                                                    VideoCardView(item: item)
                                                        .allowsHitTesting(false)
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous)
                                                                .strokeBorder(
                                                                    isSelected ? BiliPalette.biliPink : Color.clear,
                                                                    lineWidth: 2.2
                                                                )
                                                        )
                                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                        .font(.system(size: 20, weight: .semibold))
                                                        .foregroundStyle(isSelected ? BiliPalette.biliPink : .white)
                                                        .padding(5)
                                                        .biliGlass(.clear, in: Circle(), dimming: 0.25)
                                                        .padding(8)
                                                }
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(BiliSpacing.md)
                                    .padding(.bottom, 76)
                                } else {
                                    VideoCardGridView(items: viewModel.items)
                                }

                                if viewModel.hasMore {
                                    HStack {
                                        Spacer()
                                        if viewModel.isLoadingMore {
                                            ProgressView()
                                                .controlSize(.small)
                                        } else {
                                            Button("加载更多收藏") {
                                                Task { await viewModel.loadMore() }
                                            }
                                            .biliGlassButton()
                                        }
                                        Spacer()
                                    }
                                    .padding(.bottom, viewModel.isSelectionMode ? 84 : BiliSpacing.lg)
                                }
                            }
                            .biliScrollEdgeEffect(.soft, for: .top)
                        }
                    }

                    if viewModel.isSelectionMode && viewModel.scope == .created {
                        favoritesBatchActionBar(mid: mid)
                            .padding(.bottom, 18)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.22), value: viewModel.isSelectionMode)
                .sheet(isPresented: $isPresentingCreateSheet) {
                    VStack(alignment: .leading, spacing: BiliSpacing.md) {
                        BiliSheetHeader(title: "新建收藏夹", onClose: { isPresentingCreateSheet = false })
                        TextField("收藏夹名称（必填）", text: $newFolderTitle)
                            .textFieldStyle(.roundedBorder)
                        TextField("简介（可选）", text: $newFolderIntro)
                            .textFieldStyle(.roundedBorder)
                        Toggle("公开收藏夹", isOn: $newFolderIsPublic)
                        HStack {
                            Spacer()
                            Button("取消") {
                                isPresentingCreateSheet = false
                            }
                            .biliGlassButton()
                            Button("创建") {
                                Task {
                                    let ok = await viewModel.createFolder(
                                        title: newFolderTitle,
                                        intro: newFolderIntro,
                                        isPublic: newFolderIsPublic,
                                        mid: mid
                                    )
                                    if ok {
                                        newFolderTitle = ""
                                        newFolderIntro = ""
                                        newFolderIsPublic = true
                                        isPresentingCreateSheet = false
                                    }
                                }
                            }
                            .biliGlassButton(prominent: true)
                            .disabled(newFolderTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isMutatingFolder)
                        }
                    }
                    .padding(BiliSpacing.lg)
                    .frame(width: 360)
                    .scrollContentBackground(.hidden)
                }
                .sheet(isPresented: $isPresentingBatchCopyMoveSheet) {
                    FavBatchCopyMoveSheetView(
                        isCopy: batchActionIsCopy,
                        selectedCount: viewModel.selectedAids.count,
                        sourceFolderId: viewModel.selectedFolder?.id ?? 0,
                        folders: viewModel.createdFolders
                    ) { targetFolder in
                        await viewModel.batchCopyOrMoveSelected(
                            targetFolder: targetFolder,
                            isCopy: batchActionIsCopy,
                            mid: mid
                        )
                    }
                }
                .sheet(isPresented: $isPresentingResourceSortSheet) {
                    FavResourceSortSheetView(
                        folderTitle: viewModel.selectedFolder?.title ?? "当前收藏夹",
                        items: viewModel.items
                    ) { reordered in
                        await viewModel.sortCurrentFolderResources(reorderedItems: reordered)
                    }
                }
                .task(id: mid) {
                    await viewModel.loadIfNeeded(mid: mid)
                }
            } else {
                LoginRequiredPlaceholderView(
                    title: "登录查看收藏夹",
                    subtitle: "登录后可浏览你创建的全部 B 站收藏夹与收藏视频。",
                    onLogin: onRequestLogin
                )
            }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .sheet(isPresented: $isPresentingSubAndExtraFavs) {
            if let mid = userMid, mid > 0 {
                SubscriptionAndExtraFavsSheetView(
                    mid: mid,
                    service: viewModel.libraryService,
                    onSelectVideo: { video in
                        onOpenVideo?(video)
                    }
                )
            }
        }
        .sheet(isPresented: $isPresentingOrganizer) {
            if let mid = userMid, mid > 0 {
                FavFolderOrganizerSheetView(
                    client: viewModel.libraryService.client,
                    folders: viewModel.createdFolders,
                    defaultQuickFavFolderId: Binding(
                        get: { Int64(defaultQuickFavFolderId) },
                        set: { defaultQuickFavFolderId = Int($0) }
                    ),
                    toastCenter: viewModel.toastCenter
                ) {
                    Task { await viewModel.refreshFolders(mid: mid) }
                }
            }
        }
        .toolbar {
            if isActiveTab, let mid = userMid, mid > 0 {
                ToolbarItem(id: "favorites-scope", placement: .principal) {
                    Picker("收藏夹分类", selection: Binding(
                        get: { viewModel.scope },
                        set: { newScope in
                            Task { await viewModel.switchScope(newScope, mid: mid) }
                        }
                    )) {
                        ForEach(FavFolderScope.allCases) { scope in
                            Text(scope.rawValue).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if viewModel.scope == .created {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                viewModel.isSelectionMode.toggle()
                                if !viewModel.isSelectionMode {
                                    viewModel.selectedAids.removeAll()
                                }
                            }
                        } label: {
                            Label(
                                viewModel.isSelectionMode ? "完成多选" : "批量管理",
                                systemImage: viewModel.isSelectionMode ? "checkmark.circle.fill" : "checklist"
                            )
                        }
                        .disabled(viewModel.items.isEmpty)
                    }

                    Button {
                        isPresentingOrganizer = true
                    } label: {
                        Label("整理排序", systemImage: "arrow.up.arrow.down")
                    }
                    .help("拖拽排序、编辑收藏夹与设置默认快收夹")

                    Button {
                        isPresentingSubAndExtraFavs = true
                    } label: {
                        Label("订阅与多元收藏", systemImage: "books.vertical")
                    }

                    Button {
                        isPresentingCreateSheet = true
                    } label: {
                        Label("新建收藏夹", systemImage: "folder.badge.plus")
                    }

                    Button {
                        Task { await viewModel.refreshFolders(mid: mid) }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoadingFolders || viewModel.isLoadingItems)
                }
            }
        }
    }

    private func favoritesBatchActionBar(mid: Int64) -> some View {
        BiliGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                Text("已选 \(viewModel.selectedAids.count) 项")
                    .biliFont(.controlLabel)
                    .fontWeight(.semibold)
                    .padding(.leading, 6)

                Button(viewModel.selectedAids.count == viewModel.items.count ? "取消全选" : "全选") {
                    viewModel.toggleSelectAll()
                }
                .biliGlassButton()
                .controlSize(.small)

                Button {
                    batchActionIsCopy = true
                    isPresentingBatchCopyMoveSheet = true
                } label: {
                    Label("复制到…", systemImage: "doc.on.doc")
                }
                .biliGlassButton()
                .controlSize(.small)
                .disabled(viewModel.selectedAids.isEmpty || viewModel.createdFolders.count < 2)

                Button {
                    batchActionIsCopy = false
                    isPresentingBatchCopyMoveSheet = true
                } label: {
                    Label("移动到…", systemImage: "folder")
                }
                .biliGlassButton()
                .controlSize(.small)
                .disabled(viewModel.selectedAids.isEmpty || viewModel.createdFolders.count < 2)

                Button(role: .destructive) {
                    Task { await viewModel.batchDeleteSelected(mid: mid) }
                } label: {
                    Label("批量删除", systemImage: "trash")
                }
                .biliGlassButton(prominent: true)
                .tint(.red)
                .controlSize(.small)
                .disabled(viewModel.selectedAids.isEmpty || viewModel.isMutatingFolder)

                Button("完成") {
                    viewModel.isSelectionMode = false
                    viewModel.selectedAids.removeAll()
                }
                .biliGlassButton()
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .biliGlass(.regular, in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        }
    }

    private var favoritesHeaderBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: BiliSpacing.sm) {
                BiliCapsuleSearchField(
                    "在当前收藏夹内搜索…",
                    text: $viewModel.searchKeyword,
                    onSubmit: {
                        if let folder = viewModel.selectedFolder {
                            Task { await viewModel.loadResources(for: folder) }
                        }
                    }
                )
                .frame(maxWidth: 260)

                Spacer()

                if let folder = viewModel.selectedFolder, !viewModel.items.isEmpty && !viewModel.isSelectionMode {
                    if viewModel.scope == .created && viewModel.items.count > 1 {
                        Button {
                            isPresentingResourceSortSheet = true
                        } label: {
                            Label("视频排序", systemImage: "list.number")
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }

                    Button {
                        let added = PlaybackQueueManager.shared.appendBatch(
                            viewModel.items,
                            title: folder.title
                        )
                        if added > 0 {
                            viewModel.toastCenter.show("已将 \(added) 个视频加入播放队列", systemImage: "list.bullet.rectangle")
                        } else {
                            viewModel.toastCenter.show("当前收藏夹视频均已在播放队列中", systemImage: "checkmark.circle")
                        }
                    } label: {
                        Label("全部加入队列", systemImage: "text.badge.plus")
                    }
                    .biliGlassButton()
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)

                    NavigationLink(
                        value: PlaylistQueueRoute(
                            title: "\(folder.title)（倒序）",
                            items: Array(viewModel.items.reversed()),
                            startIndex: 0
                        )
                    ) {
                        Label("倒序播放", systemImage: "arrow.up.arrow.down")
                    }
                    .biliGlassButton()
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)

                    NavigationLink(
                        value: PlaylistQueueRoute(
                            title: folder.title,
                            items: viewModel.items,
                            startIndex: 0
                        )
                    ) {
                        Label("全部播放（\(viewModel.items.count)）", systemImage: "play.fill")
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, BiliSpacing.md)
            .padding(.vertical, BiliSpacing.sm)

            if !viewModel.activeFolders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BiliSpacing.sm) {
                        ForEach(viewModel.activeFolders) { folder in
                            let isSelected = viewModel.selectedFolder?.id == folder.id
                            Button {
                                Task { await viewModel.selectFolder(folder) }
                            } label: {
                                Text("\(folder.title)（\(folder.mediaCount)）")
                                    .font(.callout.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Color.biliThemeAccent : Color.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? Color.biliThemeAccent.opacity(0.16) : Color.primary.opacity(0.05),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                isSelected ? Color.biliThemeAccent.opacity(0.32) : Color.primary.opacity(0.08),
                                                lineWidth: 0.5
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if viewModel.scope == .created {
                                    Button(role: .destructive) {
                                        Task { await viewModel.deleteFolder(folder) }
                                    } label: {
                                        Label("删除收藏夹", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, BiliSpacing.md)
                    .padding(.bottom, BiliSpacing.xs)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 收藏夹批量复制 / 移动目标选择弹窗（Liquid Glass）

private struct FavBatchCopyMoveSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let isCopy: Bool
    let selectedCount: Int
    let sourceFolderId: Int64
    let folders: [FavFolder]
    let onConfirm: @MainActor (FavFolder) async -> Bool

    @State private var selectedTargetId: Int64?
    @State private var isSubmitting = false

    private var candidateFolders: [FavFolder] {
        folders.filter { $0.id != sourceFolderId }
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(
                title: isCopy ? "复制到其他收藏夹" : "移动到其他收藏夹",
                subtitle: "已选择 \(selectedCount) 个视频"
            ) {
                dismiss()
            }
            Divider().opacity(0.35)

            if candidateFolders.isEmpty {
                ContentUnavailableView("暂无其他目标收藏夹", systemImage: "folder")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(candidateFolders) { folder in
                    Button {
                        selectedTargetId = folder.id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selectedTargetId == folder.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedTargetId == folder.id ? BiliPalette.biliPink : .secondary)
                            Text(folder.title)
                                .biliFont(.rowTitle)
                            Spacer()
                            Text("\(folder.mediaCount) 个内容")
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().opacity(0.35)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .biliGlassButton()
                Button {
                    guard let target = candidateFolders.first(where: { $0.id == selectedTargetId }) else { return }
                    Task {
                        isSubmitting = true
                        let ok = await onConfirm(target)
                        isSubmitting = false
                        if ok { dismiss() }
                    }
                } label: {
                    if isSubmitting {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(isCopy ? "确认复制" : "确认移动")
                    }
                }
                .biliGlassButton(prominent: true)
                .disabled(selectedTargetId == nil || isSubmitting)
            }
            .padding(14)
        }
        .frame(width: 420, height: 380)
        .onAppear {
            selectedTargetId = candidateFolders.first?.id
        }
    }
}

// MARK: - 收藏夹内视频拖拽排序弹窗（Liquid Glass）

private struct FavResourceSortSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let folderTitle: String
    @State var items: [VideoCardItem]
    let onSave: @MainActor ([VideoCardItem]) async -> Bool

    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(
                title: "调整收藏视频顺序",
                subtitle: "拖动行调整「\(folderTitle)」中的排列顺序"
            ) {
                dismiss()
            }
            Divider().opacity(0.35)

            List {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.tertiary)
                        BiliCachedImage(urlString: item.pic, contentMode: .fill, variant: .thumbnail) {
                            Color.secondary.opacity(0.15)
                        }
                        .frame(width: 64, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .biliFont(.rowTitle)
                                .lineLimit(1)
                            Text(item.owner.name)
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
                .onMove { from, to in
                    items.move(fromOffsets: from, toOffset: to)
                }
            }

            Divider().opacity(0.35)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .biliGlassButton()
                Button {
                    Task {
                        isSaving = true
                        let ok = await onSave(items)
                        isSaving = false
                        if ok { dismiss() }
                    }
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("保存排序")
                    }
                }
                .biliGlassButton(prominent: true)
                .disabled(isSaving)
            }
            .padding(14)
        }
        .frame(width: 520, height: 480)
    }
}
