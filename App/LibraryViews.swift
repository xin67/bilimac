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
            .buttonStyle(.borderedProminent)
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

    var filteredItems: [HistoryVideoItem] {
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

    func refresh() async {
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
            hasMore = false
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
                    if viewModel.isLoading && viewModel.items.isEmpty {
                        VStack(spacing: 0) {
                            historyHeaderBar
                            VStack(spacing: BiliSpacing.sm) {
                                ProgressView()
                                Text("正在加载观看历史…")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
                        VStack(spacing: 0) {
                            historyHeaderBar
                            VStack(spacing: BiliSpacing.md) {
                                Text(error)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                Button("重试") {
                                    Task { await viewModel.refresh() }
                                }
                                .buttonStyle(.borderedProminent)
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

                            if viewModel.hasMore && viewModel.searchKeyword.isEmpty {
                                HStack {
                                    Spacer()
                                    if viewModel.isLoadingMore {
                                        ProgressView()
                                            .controlSize(.small)
                                    } else {
                                        Button("加载更多历史") {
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
            }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .confirmationDialog("确定要清空全部观看历史吗？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("清空历史", role: .destructive) {
                Task { await viewModel.clearAllHistory() }
            }
            Button("取消", role: .cancel) {}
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

    private var historyHeaderBar: some View {
        HStack(spacing: BiliSpacing.sm) {
            BiliCapsuleSearchField(
                "搜索观看历史（标题 / UP 主 / BV 号）…",
                text: $viewModel.searchKeyword
            )
            .frame(maxWidth: 320)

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

@MainActor
@Observable
final class WatchLaterViewModel {
    private let libraryService: LibraryService
    let toastCenter = BiliToastCenter()

    var totalCount = 0
    var items: [VideoCardItem] = []
    var searchKeyword = ""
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

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let page = try await libraryService.fetchWatchLater(page: 1, pageSize: 40)
            totalCount = page.count
            items = page.items
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeItem(_ item: VideoCardItem) async {
        guard item.aid > 0 else { return }
        do {
            try await libraryService.deleteFromWatchLater(aid: item.aid)
            items.removeAll { $0.id == item.id }
            totalCount = max(0, totalCount - 1)
            toastCenter.show("已移出稍后再看", systemImage: "trash")
        } catch {
            toastCenter.show("移除失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func clearAll() async {
        guard !isClearing else { return }
        isClearing = true
        defer { isClearing = false }

        do {
            try await libraryService.clearWatchLater()
            items = []
            totalCount = 0
            toastCenter.show("已清空稍后再看列表", systemImage: "trash.fill")
        } catch {
            toastCenter.show("清空失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

struct WatchLaterScreen: View {
    @Bindable var viewModel: WatchLaterViewModel
    let isLoggedIn: Bool
    let onRequestLogin: () -> Void
    var isActiveTab: Bool = true
    @State private var isConfirmingClear = false

    var body: some View {
        Group {
            if !isLoggedIn {
                LoginRequiredPlaceholderView(
                    title: "登录查看稍后再看",
                    subtitle: "登录后可访问你的稍后再看视频清单。",
                    onLogin: onRequestLogin
                )
            } else {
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
                                .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if viewModel.filteredItems.isEmpty {
                        VStack(spacing: 0) {
                            watchLaterHeaderBar
                            ContentUnavailableView(
                                viewModel.searchKeyword.isEmpty ? "稍后再看列表为空" : "未找到匹配的视频",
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
                            .padding(BiliSpacing.md)
                        }
                        .biliScrollEdgeEffect(.soft, for: .top)
                    }
                }
            }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .confirmationDialog("确定要清空稍后再看列表吗？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("清空列表", role: .destructive) {
                Task { await viewModel.clearAll() }
            }
            Button("取消", role: .cancel) {}
        }
        .toolbar {
            if isActiveTab && isLoggedIn {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(role: .destructive) {
                        isConfirmingClear = true
                    } label: {
                        Label("清空", systemImage: "trash")
                    }
                    .disabled(viewModel.items.isEmpty || viewModel.isClearing)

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
        HStack(spacing: BiliSpacing.sm) {
            BiliCapsuleSearchField(
                "搜索稍后再看…",
                text: $viewModel.searchKeyword
            )
            .frame(maxWidth: 280)

            Spacer()

            if !viewModel.filteredItems.isEmpty {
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
        .padding(.horizontal, BiliSpacing.md)
        .padding(.top, BiliSpacing.sm)
        .padding(.bottom, BiliSpacing.xs)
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
    var isActiveTab: Bool = true

    @State private var isPresentingCreateSheet = false
    @State private var isPresentingSubAndExtraFavs = false
    @State private var isPresentingOrganizer = false
    @AppStorage("bilimac.pref.defaultQuickFavFolderId") private var defaultQuickFavFolderId: Int = 0
    @State private var newFolderTitle = ""
    @State private var newFolderIntro = ""
    @State private var newFolderIsPublic = true

    var body: some View {
        Group {
            if let mid = userMid, mid > 0 {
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
                                .buttonStyle(.borderedProminent)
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
                            VideoCardGridView(items: viewModel.items)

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
                            .buttonStyle(.bordered)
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
                            .buttonStyle(.borderedProminent)
                            .disabled(newFolderTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isMutatingFolder)
                        }
                    }
                    .padding(BiliSpacing.lg)
                    .frame(width: 360)
                    .scrollContentBackground(.hidden)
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
                    onSelectVideo: { _ in }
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

                if let folder = viewModel.selectedFolder, !viewModel.items.isEmpty {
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
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                isSelected ? Color.accentColor.opacity(0.32) : Color.primary.opacity(0.08),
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
