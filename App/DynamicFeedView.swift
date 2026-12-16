import AppKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

@MainActor
@Observable
final class DynamicFeedViewModel {
    let dynamicService: DynamicService
    let settings: AppSettings?
    let toastCenter = BiliToastCenter()

    var feedType: DynamicFeedType = .all
    var upList: [DynamicUpItem] = []
    var liveFollowedUps: [LiveFollowedUpItem] = []
    var selectedUpMid: Int64? = nil
    var isLoadingUpList = false
    var temporarilyBlockedMids: Set<Int64> = []
    var likeOverrides: [String: (liked: Bool, count: Int64)] = [:]

    var items: [DynamicFeedItem] = []
    var nextOffset = ""
    var hasMore = false
    var isLoading = false
    var isLoadingMore = false
    var isPresentingComposer = false
    var errorMessage: String?

    private struct FeedCacheKey: Hashable {
        let type: DynamicFeedType
        let hostMid: Int64?
    }

    private struct CachedDynamicPage {
        var items: [DynamicFeedItem]
        var nextOffset: String
        var hasMore: Bool
    }

    private var cachedPages: [FeedCacheKey: CachedDynamicPage] = [:]
    private var requestGeneration = 0

    private static let commercialDynamicMarkers: [String] = [
        "广告", "推广", "带货", "领券", "券后", "好物推荐", "下单", "tb.cn", "jd.com", "pinduoduo", "淘宝", "拼多多", "京东",
    ]

    var selectedUp: DynamicUpItem? {
        guard let selectedUpMid else { return nil }
        return upList.first { $0.mid == selectedUpMid }
    }

    var visibleItems: [DynamicFeedItem] {
        let blockCommercial = settings?.blockCommercialDynamics == true
        let blockedKeywords = (settings?.blockedDynamicKeywords ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return items.filter { item in
            if temporarilyBlockedMids.contains(item.author.mid) {
                return false
            }
            if blockCommercial || !blockedKeywords.isEmpty {
                let combined = (item.text + " " + item.author.pubAction + " " + item.author.name).lowercased()
                if blockCommercial && Self.commercialDynamicMarkers.contains(where: { combined.contains($0) }) {
                    return false
                }
                if blockedKeywords.contains(where: { combined.contains($0) }) {
                    return false
                }
            }
            return true
        }
    }

    init(dynamicService: DynamicService, settings: AppSettings? = nil) {
        self.dynamicService = dynamicService
        self.settings = settings
    }

    func likeState(for item: DynamicFeedItem) -> (liked: Bool, count: Int64) {
        likeOverrides[item.idStr] ?? (item.isLiked, item.likeCount)
    }

    func toggleLike(for item: DynamicFeedItem) async {
        let current = likeState(for: item)
        let nextLiked = !current.liked
        let nextCount = max(0, current.count + (nextLiked ? 1 : -1))
        likeOverrides[item.idStr] = (nextLiked, nextCount)
        do {
            try await dynamicService.likeDynamic(dynIdStr: item.idStr, isLike: nextLiked)
            toastCenter.show(nextLiked ? "已点赞动态" : "已取消点赞", systemImage: nextLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
        } catch BiliAPIError.unauthenticated {
            likeOverrides[item.idStr] = current
            toastCenter.show("请先登录后再点赞", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            likeOverrides[item.idStr] = current
            toastCenter.show("点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func addToWatchLater(_ video: VideoCardItem) async {
        do {
            try await LibraryService(client: dynamicService.client).addToWatchLater(bvid: video.bvid)
            toastCenter.show("已添加到稍后再看", systemImage: "clock.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再操作", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("添加失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func blockTemporarily(mid: Int64, name: String) {
        guard mid > 0 else { return }
        temporarilyBlockedMids.insert(mid)
        toastCenter.show("已临时屏蔽「\(name)」", systemImage: "eye.slash")
    }

    func loadIfNeeded() async {
        async let upTask: Void = loadUpList(force: false)
        if items.isEmpty && !isLoading {
            await refresh(includeUpList: false)
        }
        await upTask
    }

    func loadUpList(force: Bool = false) async {
        if !force && (!upList.isEmpty || isLoadingUpList) {
            return
        }
        isLoadingUpList = true
        defer { isLoadingUpList = false }
        if let fetched = try? await dynamicService.fetchUpPortalList() {
            upList = fetched
        }
        if let liveUps = try? await DynamicM25Service(client: dynamicService.client).fetchLiveFollowedUps() {
            liveFollowedUps = liveUps
        }
    }

    func selectUp(_ mid: Int64?) async {
        let targetMid: Int64? = (mid == selectedUpMid) ? nil : mid
        selectedUpMid = targetMid
        if let targetMid, let idx = upList.firstIndex(where: { $0.mid == targetMid }), upList[idx].hasUpdate {
            let current = upList[idx]
            upList[idx] = DynamicUpItem(
                mid: current.mid,
                uname: current.uname,
                face: current.face,
                hasUpdate: false,
                isLive: current.isLive
            )
        }
        let key = FeedCacheKey(type: feedType, hostMid: targetMid)
        if let cached = cachedPages[key] {
            items = cached.items
            nextOffset = cached.nextOffset
            hasMore = cached.hasMore
            errorMessage = nil
            return
        }
        items = []
        nextOffset = ""
        hasMore = false
        await refresh(includeUpList: false)
    }

    func switchFeedType(_ newType: DynamicFeedType) async {
        feedType = newType
        let key = FeedCacheKey(type: newType, hostMid: selectedUpMid)
        if let cached = cachedPages[key] {
            items = cached.items
            nextOffset = cached.nextOffset
            hasMore = cached.hasMore
            errorMessage = nil
            return
        }
        items = []
        nextOffset = ""
        hasMore = false
        await refresh(includeUpList: false)
    }

    func refresh(includeUpList: Bool = true) async {
        requestGeneration += 1
        let gen = requestGeneration
        let targetType = feedType
        let targetMid = selectedUpMid
        isLoading = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoading = false
            }
        }

        if includeUpList {
            Task { await loadUpList(force: true) }
        }

        do {
            let page = try await dynamicService.fetchFeed(
                type: targetType,
                offset: nil,
                hostMid: targetMid
            )
            guard gen == requestGeneration else { return }
            items = page.items
            nextOffset = page.offset
            hasMore = page.hasMore
            cachedPages[FeedCacheKey(type: targetType, hostMid: targetMid)] = CachedDynamicPage(
                items: items,
                nextOffset: nextOffset,
                hasMore: hasMore
            )
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard hasMore, !nextOffset.isEmpty, !isLoading, !isLoadingMore else { return }
        let targetType = feedType
        let targetMid = selectedUpMid
        let gen = requestGeneration
        isLoadingMore = true
        errorMessage = nil
        defer { isLoadingMore = false }

        do {
            let page = try await dynamicService.fetchFeed(
                type: targetType,
                offset: nextOffset,
                hostMid: targetMid
            )
            guard gen == requestGeneration else { return }
            var existingIDs = Set(items.map(\.id))
            for item in page.items where existingIDs.insert(item.id).inserted {
                items.append(item)
            }
            nextOffset = page.offset
            hasMore = page.hasMore
            cachedPages[FeedCacheKey(type: targetType, hostMid: targetMid)] = CachedDynamicPage(
                items: items,
                nextOffset: nextOffset,
                hasMore: hasMore
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func publishTextDynamic(_ text: String) async -> Bool {
        do {
            let newDynId = try await dynamicService.createTextDynamic(text: text)
            toastCenter.show("动态发布成功", systemImage: "paperplane.fill")
            scheduleAntiFraudCheck(dynamicId: newDynId)
            await refresh()
            return true
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再发布动态", systemImage: "person.crop.circle.badge.exclamationmark")
            return false
        } catch {
            toastCenter.show("发布动态失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
            return false
        }
    }

    func scheduleAntiFraudCheck(dynamicId: String?) {
        guard settings?.dynamicAntiFraudEnabled == true,
              let dynId = dynamicId,
              !dynId.isEmpty else { return }
        let m25Service = DynamicM25Service(client: dynamicService.client)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self else { return }
            let result = await m25Service.checkDynamicVisibility(dynamicId: dynId)
            switch result {
            case .visible:
                self.toastCenter.show("动态防风控自检：\(result.displayLabel)", systemImage: "checkmark.shield.fill")
            case .shadowBanned, .deleted:
                self.toastCenter.show("动态防风控警告：\(result.displayLabel)", systemImage: "exclamationmark.shield.fill")
            case .failed:
                break
            }
        }
    }
}

struct DynamicFeedScreen: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var viewModel: DynamicFeedViewModel
    let isLoggedIn: Bool
    var currentUserMid: Int64 = 0
    var currentUserFace: String = ""
    let onRequestLogin: () -> Void
    var isActiveTab: Bool = true

    @State private var isPresentingRichComposer = false
    @State private var isPresentingTopicPlaza = false
    @State private var isLiveSectionExpanded = false
    @State private var repostTargetItem: DynamicFeedItem? = nil
    @State private var repostDraft = ""
    @State private var isReposting = false
    @State private var measuredCardHeights: [String: CGFloat] = [:]
    @State private var feedContentWidth: CGFloat = 960

    var body: some View {
        Group {
            if !isLoggedIn {
                LoginRequiredPlaceholderView(
                    title: "登录查看关注动态",
                    subtitle: "登录后可浏览关注的 UP 主视频投稿与图文动态，并发布或评论动态。",
                    onLogin: onRequestLogin
                )
            } else {
                feedContentArea
                    .overlay(alignment: .leading) {
                        HStack(spacing: 0) {
                            upFilterRail
                            Divider().opacity(0.35)
                        }
                    }
            }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .sheet(isPresented: $viewModel.isPresentingComposer) {
            DynamicComposerSheetView { text in
                await viewModel.publishTextDynamic(text)
            }
        }
        .sheet(isPresented: $isPresentingRichComposer) {
            RichDynamicComposerSheetView(
                service: DynamicAdvancedService(client: viewModel.dynamicService.client),
                onPublished: { dynId in
                    viewModel.scheduleAntiFraudCheck(dynamicId: dynId)
                    Task { await viewModel.refresh() }
                }
            )
        }
        .sheet(isPresented: $isPresentingTopicPlaza) {
            TopicPlazaSheetView(
                service: DynamicAdvancedService(client: viewModel.dynamicService.client)
            )
        }
        .sheet(item: $repostTargetItem) { target in
            DynamicRepostSheetView(
                repostText: $repostDraft,
                isSubmitting: isReposting,
                onCancel: {
                    repostTargetItem = nil
                },
                onSubmit: {
                    Task { await submitRepost(for: target) }
                }
            )
        }
        .toolbar {
            if isActiveTab && isLoggedIn {
                ToolbarItem(placement: .principal) {
                    Picker("动态筛选", selection: $viewModel.feedType) {
                        ForEach(DynamicFeedType.allCases) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: viewModel.feedType) { _, newType in
                        Task { await viewModel.switchFeedType(newType) }
                    }
                }

                ToolbarItem(placement: .automatic) {
                    Button {
                        isPresentingTopicPlaza = true
                    } label: {
                        Label("话题广场", systemImage: "number")
                    }
                }

                ToolbarItem(placement: .automatic) {
                    Button {
                        isPresentingRichComposer = true
                    } label: {
                        Label("发布动态", systemImage: "plus")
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
        .task(id: isLoggedIn) {
            if isLoggedIn {
                await viewModel.loadIfNeeded()
            }
        }
    }

    private func submitRepost(for target: DynamicFeedItem) async {
        isReposting = true
        defer { isReposting = false }
        do {
            let newDynId = try await viewModel.dynamicService.repostDynamic(
                origDynIdStr: target.idStr,
                content: repostDraft
            )
            repostDraft = ""
            repostTargetItem = nil
            viewModel.toastCenter.show("已转发动态", systemImage: "arrow.2.squarepath")
            viewModel.scheduleAntiFraudCheck(dynamicId: newDynId)
        } catch BiliAPIError.unauthenticated {
            viewModel.toastCenter.show("请先登录后再转发动态", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            viewModel.toastCenter.show("转发失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    // MARK: - Left Liquid Glass UP Rail (PiliPlus Live(N) + 全部动态 + 我 + UP List)

    private var upFilterRail: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 12) {
                if viewModel.settings?.dynamicShowLiveUps != false && !viewModel.liveFollowedUps.isEmpty {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            isLiveSectionExpanded.toggle()
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Text("Live(\(viewModel.liveFollowedUps.count))")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.accentColor)
                            Image(systemName: isLiveSectionExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 66)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .help("展开或收起正在直播的关注 UP")

                    if isLiveSectionExpanded {
                        ForEach(viewModel.liveFollowedUps) { liveUp in
                            NavigationLink(
                                value: LiveRoomCard(
                                    roomId: liveUp.roomId,
                                    uid: liveUp.mid,
                                    title: liveUp.title,
                                    uname: liveUp.name,
                                    face: liveUp.face
                                )
                            ) {
                                VStack(spacing: 4) {
                                    ZStack(alignment: .bottom) {
                                        BiliAvatarView(urlString: liveUp.face, size: 38)
                                            .overlay {
                                                Circle().strokeBorder(BiliPalette.biliPink, lineWidth: 2)
                                            }
                                        Text("直播")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(BiliPalette.biliPink, in: Capsule())
                                            .offset(y: 4)
                                    }
                                    Text(liveUp.name)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .padding(.top, 2)
                                }
                                .frame(width: 66)
                            }
                            .buttonStyle(.plain)
                            .help("\(liveUp.name)：\(liveUp.title)")
                        }

                        Divider()
                            .padding(.horizontal, 14)
                            .opacity(0.35)
                    }
                }

                // 全部动态
                Button {
                    Task { await viewModel.selectUp(nil) }
                } label: {
                    let isAllSelected = viewModel.selectedUpMid == nil
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(
                                    isAllSelected
                                        ? AnyShapeStyle(Color.accentColor.gradient)
                                        : AnyShapeStyle(BiliPalette.subtleFill)
                                )
                                .frame(width: 40, height: 40)
                            Image(systemName: isAllSelected ? "rectangle.stack.fill" : "rectangle.stack")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isAllSelected ? Color.white : Color.secondary)
                        }
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    isAllSelected ? Color.accentColor.opacity(0.45) : BiliPalette.hairline,
                                    lineWidth: isAllSelected ? 2 : 0.75
                                )
                        }

                        Text("全部动态")
                            .font(.caption2.weight(isAllSelected ? .semibold : .regular))
                            .foregroundStyle(isAllSelected ? Color.accentColor : Color.secondary)
                            .lineLimit(1)
                    }
                    .frame(width: 66)
                }
                .buttonStyle(.plain)
                .help("查看全部关注 UP 主动态")

                // 我
                if currentUserMid > 0 {
                    let isSelfSelected = viewModel.selectedUpMid == currentUserMid
                    Button {
                        Task { await viewModel.selectUp(currentUserMid) }
                    } label: {
                        VStack(spacing: 4) {
                            BiliAvatarView(urlString: currentUserFace, size: 40)
                                .overlay {
                                    Circle()
                                        .strokeBorder(
                                            isSelfSelected ? Color.accentColor : Color.clear,
                                            lineWidth: 2.2
                                        )
                                }
                            Text("我")
                                .font(.caption2.weight(isSelfSelected ? .semibold : .regular))
                                .foregroundStyle(isSelfSelected ? Color.accentColor : Color.secondary)
                                .lineLimit(1)
                        }
                        .frame(width: 66)
                    }
                    .buttonStyle(.plain)
                    .help("查看我的动态")
                }

                if !viewModel.upList.isEmpty {
                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.35)

                    ForEach(viewModel.upList) { up in
                        let isSelected = viewModel.selectedUpMid == up.mid
                        Button {
                            Task { await viewModel.selectUp(up.mid) }
                        } label: {
                            VStack(spacing: 4) {
                                ZStack(alignment: .topTrailing) {
                                    BiliAvatarView(urlString: up.face, size: 40)
                                        .overlay {
                                            Circle()
                                                .strokeBorder(
                                                    isSelected ? Color.accentColor : (up.isLive ? BiliPalette.biliPink.opacity(0.85) : Color.clear),
                                                    lineWidth: isSelected ? 2.5 : 1.75
                                                )
                                        }

                                    if up.isLive {
                                        Circle()
                                            .fill(BiliPalette.biliPink)
                                            .frame(width: 9, height: 9)
                                            .overlay {
                                                Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                                            }
                                            .offset(x: 1, y: -1)
                                    } else if up.hasUpdate {
                                        Circle()
                                            .fill(Color.accentColor)
                                            .frame(width: 8, height: 8)
                                            .overlay {
                                                Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                                            }
                                            .offset(x: 1, y: -1)
                                    }
                                }

                                Text(up.uname)
                                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(width: 66)
                        }
                        .buttonStyle(.plain)
                        .help(up.isLive ? "\(up.uname)（直播中）" : up.uname)
                    }
                } else if viewModel.isLoadingUpList {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.top, 8)
                }
            }
            .padding(.vertical, BiliSpacing.md)
            .padding(.horizontal, 6)
            .biliHideEnclosingScrollbars()
        }
        .scrollIndicators(.hidden)
        .biliScrollEdgeEffect(.soft, for: .top)
        .frame(width: 82)
        .background {
            if reduceTransparency {
                Color(nsColor: .controlBackgroundColor)
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
    }

    // MARK: - Main Multi-Column Waterfall Content Area

    private var feedContentArea: some View {
        Group {
            if viewModel.isLoading && viewModel.items.isEmpty {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        selectedUpBanner
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 320, maximum: 520), spacing: BiliSpacing.md)],
                            spacing: BiliSpacing.md
                        ) {
                            ForEach(0..<6, id: \.self) { _ in
                                DynamicCardSkeletonView()
                            }
                        }
                        .padding(BiliSpacing.md)
                    }
                    .padding(.leading, 82)
                    .biliHideEnclosingScrollbars()
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(true)
                .biliScrollEdgeEffect(.soft, for: .top)
            } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
                VStack(spacing: 0) {
                    selectedUpBanner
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
                            Task { await viewModel.refresh() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.leading, 82)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.visibleItems.isEmpty {
                VStack(spacing: 0) {
                    selectedUpBanner
                    VStack(spacing: BiliSpacing.sm) {
                        Image(systemName: "tray")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary)
                        Text(viewModel.selectedUp == nil ? "暂无动态内容" : "该 UP 主在此分类下暂无动态")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.leading, 82)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let layoutMode = viewModel.settings?.dynamicLayoutMode ?? .adaptive
                let columnCount: Int = {
                    switch layoutMode {
                    case .adaptive:
                        return feedContentWidth >= 1120 ? 3 : (feedContentWidth >= 760 ? 2 : 1)
                    case .twoColumn:
                        return feedContentWidth >= 680 ? 2 : 1
                    case .singleColumn:
                        return 1
                    }
                }()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        selectedUpBanner
                        if columnCount > 1 {
                            let columns = Self.balancedWaterfallColumns(
                                items: viewModel.visibleItems,
                                columnCount: columnCount,
                                heights: measuredCardHeights
                            )
                            HStack(alignment: .top, spacing: BiliSpacing.md) {
                                ForEach(0..<columnCount, id: \.self) { colIdx in
                                    LazyVStack(alignment: .leading, spacing: BiliSpacing.md) {
                                        ForEach(columns[colIdx]) { item in
                                            dynamicCard(for: item, isWideColumn: true)
                                                .background(heightReader(for: item.id))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .top)
                                }
                            }
                            .padding(BiliSpacing.md)
                            .frame(maxWidth: 1680)
                            .frame(maxWidth: .infinity)
                            .onPreferenceChange(DynamicCardHeightsKey.self) { updated in
                                var merged = measuredCardHeights
                                var changed = false
                                for (id, height) in updated where height > 0 {
                                    if abs((merged[id] ?? 0) - height) > 6 {
                                        merged[id] = height
                                        changed = true
                                    }
                                }
                                if changed {
                                    measuredCardHeights = merged
                                }
                            }
                        } else {
                            LazyVStack(alignment: .leading, spacing: BiliSpacing.md) {
                                ForEach(viewModel.visibleItems) { item in
                                    dynamicCard(for: item, isWideColumn: false)
                                }
                            }
                            .padding(BiliSpacing.md)
                            .frame(maxWidth: 760)
                            .frame(maxWidth: .infinity)
                        }

                        if viewModel.hasMore {
                            HStack {
                                Spacer()
                                if viewModel.isLoadingMore {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Button("加载更多动态") {
                                        Task { await viewModel.loadMore() }
                                    }
                                    .biliGlassButton()
                                    .buttonBorderShape(.capsule)
                                }
                                Spacer()
                            }
                            .padding(.bottom, BiliSpacing.lg)
                        }
                    }
                    .padding(.leading, 82)
                    .biliHideEnclosingScrollbars()
                }
                .scrollIndicators(.hidden)
                .biliScrollEdgeEffect(.soft, for: .top)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    max(320, proxy.size.width - 82)
                } action: { newWidth in
                    if abs(feedContentWidth - newWidth) > 2 {
                        feedContentWidth = newWidth
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var selectedUpBanner: some View {
        if let up = viewModel.selectedUp {
            HStack(spacing: BiliSpacing.sm) {
                BiliAvatarView(urlString: up.face, size: 22)
                Text("正在筛选「\(up.uname)」的动态")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                NavigationLink(
                    value: UserSpaceRoute(mid: up.mid, name: up.uname, face: up.face)
                ) {
                    Label("进入空间", systemImage: "person.crop.circle")
                        .font(.caption)
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)
                .controlSize(.mini)

                Button {
                    Task { await viewModel.selectUp(nil) }
                } label: {
                    Label("显示全部", systemImage: "xmark")
                        .font(.caption)
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)
                .controlSize(.mini)
            }
            .padding(.horizontal, BiliSpacing.md)
            .padding(.top, BiliSpacing.sm)
            .padding(.bottom, BiliSpacing.xs)
        }
    }

    private func dynamicCard(for item: DynamicFeedItem, isWideColumn: Bool) -> some View {
        let like = viewModel.likeState(for: item)
        return DynamicItemCardView(
            item: item,
            isWideColumn: isWideColumn,
            isLiked: like.liked,
            likeCount: like.count,
            onToggleLike: {
                Task { await viewModel.toggleLike(for: item) }
            },
            onRepost: {
                repostDraft = ""
                repostTargetItem = item
            },
            onAddWatchLater: { video in
                Task { await viewModel.addToWatchLater(video) }
            },
            onCopyLink: {
                let url = "\(BiliHost.web)/opus/\(item.idStr)"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url, forType: .string)
                viewModel.toastCenter.show("已复制动态链接", systemImage: "doc.on.doc")
            },
            onBlockUp: {
                viewModel.blockTemporarily(mid: item.author.mid, name: item.author.name)
            }
        )
    }

    private func heightReader(for id: String) -> some View {
        GeometryReader { geo in
            Color.clear.preference(key: DynamicCardHeightsKey.self, value: [id: geo.size.height])
        }
    }

    private static func balancedWaterfallColumns(
        items: [DynamicFeedItem],
        columnCount: Int,
        heights: [String: CGFloat]
    ) -> [[DynamicFeedItem]] {
        let count = max(1, columnCount)
        var columns = Array(repeating: [DynamicFeedItem](), count: count)
        var totals = Array(repeating: CGFloat(0), count: count)

        for item in items {
            var minIndex = 0
            for idx in 1..<count where totals[idx] < totals[minIndex] {
                minIndex = idx
            }
            let estimated = heights[item.id] ?? estimateCardHeight(for: item)
            columns[minIndex].append(item)
            totals[minIndex] += estimated + BiliSpacing.md
        }
        return columns
    }

    private static func estimateCardHeight(for item: DynamicFeedItem) -> CGFloat {
        var height: CGFloat = 104
        if !item.topicName.isEmpty {
            height += 24
        }
        if !item.text.isEmpty {
            height += min(130, CGFloat(max(1, item.text.count / 24)) * 18)
        }
        if item.video != nil || item.liveRoom != nil {
            height += 240
        }
        if !item.images.isEmpty {
            height += 132
        }
        if item.orig != nil {
            height += 160
        }
        return height
    }
}

private struct DynamicCardHeightsKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

// MARK: - PiliPlus + Liquid Glass Dynamic Card (Reusing VideoCardView)

struct DynamicItemCardView: View {
    @State private var isHovered = false
    @State private var isTextExpanded = false
    @State private var previewMedia: DynamicMediaPreviewItem? = nil

    let item: DynamicFeedItem
    var isWideColumn: Bool = false
    var isLiked: Bool = false
    var likeCount: Int64 = 0
    var onToggleLike: (() -> Void)? = nil
    var onRepost: (() -> Void)? = nil
    var onAddWatchLater: ((VideoCardItem) -> Void)? = nil
    var onCopyLink: (() -> Void)? = nil
    var onBlockUp: (() -> Void)? = nil

    private var needsExpandToggle: Bool {
        item.text.count > 120 || item.text.components(separatedBy: .newlines).count > 4
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            // Author Header + ... Menu (PiliPlus style)
            HStack(spacing: BiliSpacing.sm) {
                if item.author.mid > 0 {
                    NavigationLink(
                        value: UserSpaceRoute(
                            mid: item.author.mid,
                            name: item.author.name,
                            face: item.author.face
                        )
                    ) {
                        authorHeaderContent
                    }
                    .buttonStyle(.plain)
                } else {
                    authorHeaderContent
                }
                Spacer()

                Menu {
                    if let video = item.video, let onAddWatchLater {
                        Button {
                            onAddWatchLater(video)
                        } label: {
                            Label("稍后再看", systemImage: "clock")
                        }
                    }

                    if let onCopyLink {
                        Button {
                            onCopyLink()
                        } label: {
                            Label("分享 / 复制动态链接", systemImage: "square.and.arrow.up")
                        }
                    }

                    if item.author.mid > 0, let onBlockUp {
                        Divider()
                        Button(role: .destructive) {
                            onBlockUp()
                        } label: {
                            Label("临时屏蔽：\(item.author.name.isEmpty ? "该 UP 主" : item.author.name)", systemImage: "eye.slash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 24)
                        .background(
                            Color.primary.opacity(isHovered ? 0.08 : 0.001),
                            in: Circle()
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("更多操作")
            }

            // # Topic Pill (PiliPlus style)
            if !item.topicName.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "number")
                        .font(.system(size: 10, weight: .bold))
                    Text(item.topicName)
                        .biliFont(.badge)
                        .lineLimit(1)
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            if item.isArticleOpus {
                articleOpusBodySection
            } else {
                if !item.text.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        BiliRichEmoteTextView(
                            message: item.text,
                            emotes: item.emotes,
                            font: .system(size: 13.5)
                        )
                        .lineLimit(isTextExpanded ? nil : 4)

                        if needsExpandToggle {
                            Button(isTextExpanded ? "收起" : "查看更多") {
                                withAnimation(.snappy(duration: 0.2)) {
                                    isTextExpanded.toggle()
                                }
                            }
                            .buttonStyle(.plain)
                            .biliFont(.meta)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                }

                // Reused VideoCardView for Video / PGC posts
                if let video = item.video {
                    NavigationLink(value: video) {
                        VideoCardView(item: video)
                            .frame(maxWidth: isWideColumn ? .infinity : 360)
                    }
                    .buttonStyle(.plain)
                } else if let live = item.liveRoom {
                    NavigationLink(value: live) {
                        DynamicLiveCardView(room: live)
                    }
                    .buttonStyle(.plain)
                }

                if !item.images.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: BiliSpacing.sm) {
                            ForEach(item.images.prefix(6), id: \.self) { imageURL in
                                let liveURL = item.livePhotoURLs[imageURL]
                                DynamicImageThumbnailButton(
                                    imageURL: imageURL,
                                    liveVideoURL: liveURL,
                                    width: 120,
                                    height: 120,
                                    cornerRadius: 8
                                ) {
                                    previewMedia = DynamicMediaPreviewItem(imageURL: imageURL, liveVideoURL: liveURL)
                                }
                            }
                        }
                    }
                }
            }

            if let orig = item.orig {
                DynamicOrigCardView(orig: orig, maxVideoWidth: isWideColumn ? .infinity : 360)
            }

            // Bottom 3-Action Bar (转发 / 评论 / 点赞 — matching PiliPlus ActionPanel)
            Divider().opacity(0.25)
            HStack(spacing: 0) {
                Button {
                    onRepost?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.2.squarepath")
                            .font(.system(size: 12))
                        Text(item.forwardCount > 0 ? BiliNumberFormatter.formatCount(item.forwardCount) : "转发")
                            .biliFont(.metric)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                NavigationLink(value: item) {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.right")
                            .font(.system(size: 12))
                        Text(item.commentCount > 0 ? BiliNumberFormatter.formatCount(item.commentCount) : "评论")
                            .biliFont(.metric)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    onToggleLike?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 12))
                        Text(likeCount > 0 ? BiliNumberFormatter.formatCount(likeCount) : "点赞")
                            .biliFont(.metric)
                    }
                    .foregroundStyle(isLiked ? BiliPalette.biliPink : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(BiliSpacing.md)
        .biliCardSurface(cornerRadius: BiliRadius.card, isHovered: isHovered)
        .onHover { isHovered = $0 }
        .sheet(item: $previewMedia) { media in
            DynamicMediaPreviewSheetView(media: media)
        }
    }

    private var articleOpusBodySection: some View {
        NavigationLink(value: item.toArticleCardItem()) {
            VStack(alignment: .leading, spacing: 8) {
                if !item.opusTitle.isEmpty {
                    Text(item.opusTitle)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                if !item.text.isEmpty {
                    BiliRichEmoteTextView(
                        message: item.text,
                        emotes: item.emotes,
                        font: .system(size: 13),
                        textColor: .secondary
                    )
                    .lineSpacing(3.5)
                    .lineLimit(4)
                }

                if !item.images.isEmpty {
                    if item.images.count == 1, let cover = item.images.first {
                        Color.clear
                            .frame(height: 164)
                            .frame(maxWidth: .infinity)
                            .overlay {
                                BiliCachedImage(urlString: cover, contentMode: .fill, variant: .card)
                            }
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                    } else {
                        HStack(spacing: BiliSpacing.sm) {
                            ForEach(item.images.prefix(3), id: \.self) { imgURL in
                                Color.clear
                                    .frame(height: 108)
                                    .frame(maxWidth: .infinity)
                                    .overlay {
                                        BiliCachedImage(urlString: imgURL, contentMode: .fill, variant: .card)
                                    }
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private var authorHeaderContent: some View {
        HStack(spacing: BiliSpacing.sm) {
            BiliAvatarView(urlString: item.author.face, size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.author.name.isEmpty ? "UP 主" : item.author.name)
                    .biliFont(.rowTitle)
                    .foregroundStyle(BiliPalette.biliPink)
                HStack(spacing: 5) {
                    if !item.author.pubTime.isEmpty {
                        Text(item.author.pubTime)
                    }
                    if !item.author.pubAction.isEmpty {
                        Text(item.author.pubAction)
                    }
                }
                .biliFont(.meta)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DynamicLiveCardView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    let room: LiveRoomCard

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.secondary.opacity(0.12)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        BiliCachedImage(
                            urlString: room.cover,
                            contentMode: .fill,
                            placeholderSymbol: "dot.radiowaves.left.and.right"
                        )
                        .scaleEffect(isHovered && !reduceMotion ? 1.03 : 1.0)
                        .animation(.easeOut(duration: 0.18), value: isHovered)
                    }
                    .clipped()

                VStack {
                    HStack {
                        Spacer()
                        HStack(spacing: 5) {
                            if room.online > 0 {
                                Text("\(BiliNumberFormatter.formatCount(room.online))人看过")
                                    .biliFont(.badge)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.55), in: Capsule())
                            }
                            Label("直播中", systemImage: "dot.radiowaves.left.and.right")
                                .biliFont(.badge)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(BiliPalette.biliPink, in: Capsule())
                        }
                    }
                    Spacer()
                    HStack {
                        if !room.areaName.isEmpty {
                            Text(room.areaName)
                                .biliFont(.badge)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                        Spacer()
                    }
                }
                .padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))

            Text(room.title)
                .biliFont(.cardTitle)
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .onHover { isHovered = $0 }
    }
}

// MARK: - Dynamic Detail View (PiliPlus Split-Pane + Apple Liquid Glass)

struct DynamicDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    let item: DynamicFeedItem
    let client: BiliClient
    let currentUserMid: Int64

    @AppStorage("bilimac.dynamicInspectorWidth.v1") private var storedInspectorWidth: Double = 390
    @AppStorage("bilimac.pref.dynamicAntiFraudEnabled") private var dynamicAntiFraudEnabled: Bool = true
    @State private var isInspectorPresented = true
    @State private var inspectorDragStartWidth: Double? = nil

    @State private var commentsViewModel: CommentsViewModel
    @State private var isPresentingRepostSheet = false
    @State private var repostText = ""
    @State private var isReposting = false
    @State private var isLikedDynamic: Bool
    @State private var likeCount: Int64
    @State private var antiFraudResult: AntiFraudCheckResult? = nil
    @State private var previewMedia: DynamicMediaPreviewItem? = nil
    @State private var toastCenter = BiliToastCenter()

    private static let defaultInspectorWidth: Double = 390
    private static let minInspectorWidth: Double = 300
    private static let maxInspectorWidth: Double = 560

    init(item: DynamicFeedItem, client: BiliClient, currentUserMid: Int64 = 0) {
        self.item = item
        self.client = client
        self.currentUserMid = currentUserMid
        _isLikedDynamic = State(initialValue: item.isLiked)
        _likeCount = State(initialValue: item.likeCount)
        _commentsViewModel = State(
            initialValue: CommentsViewModel(
                replyService: ReplyService(client: client),
                replyType: item.commentType
            )
        )
    }

    var body: some View {
        VideoDetailResponsiveSplitLayout(
            inspectorPresented: isInspectorPresented,
            desiredInspectorWidth: CGFloat(storedInspectorWidth),
            minInspectorWidth: CGFloat(Self.minInspectorWidth),
            maxInspectorWidth: CGFloat(Self.maxInspectorWidth),
            minPrimaryWidth: 420,
            handleWidth: 8
        ) {
            // Left: Dynamic Content + Bottom Action Bar
            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: BiliSpacing.md) {
                        HStack(spacing: BiliSpacing.sm) {
                            NavigationLink(
                                value: UserSpaceRoute(
                                    mid: item.author.mid,
                                    name: item.author.name,
                                    face: item.author.face
                                )
                            ) {
                                HStack(spacing: BiliSpacing.sm) {
                                    BiliAvatarView(urlString: item.author.face, size: 40)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.author.name.isEmpty ? "UP 主" : item.author.name)
                                            .font(.headline)
                                            .foregroundStyle(BiliPalette.biliPink)
                                        Text([item.author.pubTime, item.author.pubAction].filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            Spacer()
                        }

                        if !item.topicName.isEmpty {
                            Label(item.topicName, systemImage: "number")
                                .biliFont(.badge)
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }

                        if item.isArticleOpus {
                            NavigationLink(value: item.toArticleCardItem()) {
                                HStack(spacing: 10) {
                                    Image(systemName: "doc.richtext.fill")
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.opusTitle.isEmpty ? "专栏全文阅读" : item.opusTitle)
                                            .biliFont(.rowTitle)
                                            .lineLimit(1)
                                        Text("打开液态玻璃专栏阅读器查看完整正文与高清配图")
                                            .biliFont(.meta)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("阅读全文")
                                        .biliFont(.controlLabel)
                                        .foregroundStyle(Color.accentColor)
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .biliGlass(.regular, in: RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous), interactive: true)
                            }
                            .buttonStyle(.plain)
                        }

                        if !item.text.isEmpty {
                            BiliRichEmoteTextView(
                                message: item.text,
                                emotes: item.emotes,
                                font: .body
                            )
                            .textSelection(.enabled)
                        }

                        if let video = item.video {
                            NavigationLink(value: video) {
                                VideoCardView(item: video)
                                    .frame(maxWidth: 440)
                            }
                            .buttonStyle(.plain)
                        } else if let live = item.liveRoom {
                            NavigationLink(value: live) {
                                DynamicLiveCardView(room: live)
                                    .frame(maxWidth: 440)
                            }
                            .buttonStyle(.plain)
                        }

                        if !item.images.isEmpty {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 180, maximum: 280), spacing: BiliSpacing.sm)],
                                spacing: BiliSpacing.sm
                            ) {
                                ForEach(item.images, id: \.self) { imageURL in
                                    let liveURL = item.livePhotoURLs[imageURL]
                                    DynamicImageThumbnailButton(
                                        imageURL: imageURL,
                                        liveVideoURL: liveURL,
                                        width: nil,
                                        height: 180,
                                        cornerRadius: BiliRadius.thumb
                                    ) {
                                        previewMedia = DynamicMediaPreviewItem(imageURL: imageURL, liveVideoURL: liveURL)
                                    }
                                }
                            }
                        }

                        if let orig = item.orig {
                            DynamicOrigCardView(orig: orig, maxVideoWidth: 420)
                        }

                        if let antiFraudResult {
                            AntiFraudStatusBadge(result: antiFraudResult)
                        }
                    }
                    .padding(BiliSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .biliScrollEdgeEffect(.soft, for: .top)

                DynamicDetailBottomBar(
                    likeCount: Int(likeCount),
                    isLiked: isLikedDynamic,
                    onLike: {
                        Task { await toggleDetailLike() }
                    },
                    onRepost: {
                        isPresentingRepostSheet = true
                    },
                    onAntiFraudCheck: {
                        Task {
                            let res = await DynamicM25Service(client: client).checkDynamicVisibility(dynamicId: item.idStr)
                            antiFraudResult = res
                            toastCenter.show("动态反诈检测：\(res.displayLabel)", systemImage: "checkmark.shield")
                        }
                    }
                )
                .padding(.horizontal, BiliSpacing.md)
                .padding(.bottom, BiliSpacing.sm)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isInspectorPresented {
                InspectorResizeHandle(
                    onDragChanged: { translationX in
                        if inspectorDragStartWidth == nil {
                            inspectorDragStartWidth = storedInspectorWidth
                        }
                        let base = inspectorDragStartWidth ?? storedInspectorWidth
                        storedInspectorWidth = min(
                            Self.maxInspectorWidth,
                            max(Self.minInspectorWidth, base - Double(translationX))
                        )
                    },
                    onDragEnded: {
                        inspectorDragStartWidth = nil
                    },
                    onReset: {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                            storedInspectorWidth = Self.defaultInspectorWidth
                        }
                    }
                )
                .zIndex(20)

                Group {
                    if item.commentOid > 0 {
                        CommentsPanelView(
                            oid: item.commentOid,
                            viewModel: commentsViewModel,
                            currentUserMid: currentUserMid,
                            toastCenter: toastCenter
                        )
                    } else {
                        ContentUnavailableView("暂无评论区", systemImage: "bubble.right")
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if reduceTransparency {
                        Color(nsColor: .controlBackgroundColor)
                    } else {
                        Rectangle().fill(.ultraThinMaterial)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                            lineWidth: 0.65
                        )
                        .allowsHitTesting(false)
                }
                .padding(.top, 4)
                .padding(.trailing, 8)
                .padding(.bottom, 8)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        isInspectorPresented.toggle()
                    }
                } label: {
                    Label(isInspectorPresented ? "隐藏评论栏" : "显示评论栏", systemImage: "sidebar.trailing")
                }
            }
        }
        .navigationTitle("动态详情")
        .biliToastHost(center: toastCenter)
        .sheet(item: $previewMedia) { media in
            DynamicMediaPreviewSheetView(media: media)
        }
        .sheet(isPresented: $isPresentingRepostSheet) {
            DynamicRepostSheetView(
                repostText: $repostText,
                isSubmitting: isReposting,
                onCancel: { isPresentingRepostSheet = false },
                onSubmit: { Task { await performRepost() } }
            )
        }
    }

    private func toggleDetailLike() async {
        let prevLiked = isLikedDynamic
        let prevCount = likeCount
        isLikedDynamic.toggle()
        likeCount = max(0, likeCount + (isLikedDynamic ? 1 : -1))
        do {
            try await DynamicService(client: client).likeDynamic(dynIdStr: item.idStr, isLike: isLikedDynamic)
            toastCenter.show(isLikedDynamic ? "已点赞动态" : "已取消点赞", systemImage: "hand.thumbsup.fill")
        } catch {
            isLikedDynamic = prevLiked
            likeCount = prevCount
            toastCenter.show("点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    private func performRepost() async {
        isReposting = true
        defer { isReposting = false }

        do {
            let newDynId = try await DynamicService(client: client).repostDynamic(
                origDynIdStr: item.idStr,
                content: repostText
            )
            repostText = ""
            isPresentingRepostSheet = false
            toastCenter.show("已转发动态", systemImage: "arrow.2.squarepath")
            if dynamicAntiFraudEnabled && !newDynId.isEmpty {
                let m25Service = DynamicM25Service(client: client)
                let toast = toastCenter
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(5))
                    let result = await m25Service.checkDynamicVisibility(dynamicId: newDynId)
                    switch result {
                    case .visible:
                        toast.show("动态防风控自检：\(result.displayLabel)", systemImage: "checkmark.shield.fill")
                    case .shadowBanned, .deleted:
                        toast.show("动态防风控警告：\(result.displayLabel)", systemImage: "exclamationmark.shield.fill")
                    case .failed:
                        break
                    }
                }
            }
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再转发动态", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("转发失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

private struct DynamicRepostSheetView: View {
    @Binding var repostText: String
    let isSubmitting: Bool
    let onCancel: () -> Void
    let onSubmit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliSheetHeader(
                title: "转发动态",
                onClose: onCancel
            )
            TextEditor(text: $repostText)
                .scrollContentBackground(.hidden)
                .frame(height: 110)
                .padding(6)
                .background(
                    Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                )
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .buttonStyle(.bordered)
                Button(action: onSubmit) {
                    if isSubmitting {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("转发")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSubmitting)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 440)
    }
}

private struct DynamicOrigCardView: View {
    let orig: DynamicOrigItem
    let maxVideoWidth: CGFloat
    @State private var previewMedia: DynamicMediaPreviewItem? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            HStack(spacing: 6) {
                if orig.author.mid > 0 {
                    NavigationLink(
                        value: UserSpaceRoute(
                            mid: orig.author.mid,
                            name: orig.author.name,
                            face: orig.author.face
                        )
                    ) {
                        origAuthorHeader
                    }
                    .buttonStyle(.plain)
                } else {
                    origAuthorHeader
                }
                Spacer()
                Text("原动态")
                    .biliFont(.badge)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }

            if !orig.text.isEmpty {
                BiliRichEmoteTextView(
                    message: orig.text,
                    emotes: orig.emotes,
                    font: .body,
                    textColor: .secondary
                )
            }

            if let video = orig.video {
                NavigationLink(value: video) {
                    VideoCardView(item: video)
                        .frame(maxWidth: maxVideoWidth)
                }
                .buttonStyle(.plain)
            }

            if !orig.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BiliSpacing.sm) {
                        ForEach(orig.images.prefix(6), id: \.self) { imageURL in
                            let liveURL = orig.livePhotoURLs[imageURL]
                            DynamicImageThumbnailButton(
                                imageURL: imageURL,
                                liveVideoURL: liveURL,
                                width: 108,
                                height: 108,
                                cornerRadius: 8
                            ) {
                                previewMedia = DynamicMediaPreviewItem(imageURL: imageURL, liveVideoURL: liveURL)
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $previewMedia) { media in
            DynamicMediaPreviewSheetView(media: media)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        }
    }

    private var origAuthorHeader: some View {
        HStack(spacing: 6) {
            BiliAvatarView(urlString: orig.author.face, size: 22)
            Text(orig.author.name.isEmpty ? "原 UP 主" : "@\(orig.author.name)")
                .biliFont(.controlLabel)
                .fontWeight(.medium)
                .foregroundStyle(Color.accentColor)
            if !orig.author.pubAction.isEmpty {
                Text(orig.author.pubAction)
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DynamicComposerSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSubmitting = false
    let onSubmit: (String) async -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliSheetHeader(
                title: "发布文字动态",
                onClose: { dismiss() }
            )

            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 140)
                .padding(8)
                .background(
                    Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                )

            HStack {
                Text("\(text.count) 字")
                    .biliFont(.metric)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                Button {
                    Task {
                        isSubmitting = true
                        let ok = await onSubmit(text)
                        isSubmitting = false
                        if ok {
                            dismiss()
                        }
                    }
                } label: {
                    if isSubmitting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("发布", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 480)
    }
}

private struct DynamicMediaPreviewItem: Identifiable, Hashable {
    let imageURL: String
    let liveVideoURL: String?

    var id: String {
        "\(imageURL)|\(liveVideoURL ?? "")"
    }
}

private struct DynamicImageThumbnailButton: View {
    @AppStorage("bilimac.pref.previewLivePhoto") private var previewLivePhoto: Bool = true
    let imageURL: String
    let liveVideoURL: String?
    let width: CGFloat?
    let height: CGFloat
    let cornerRadius: CGFloat
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(width: width, height: height)
                    .frame(maxWidth: width == nil ? .infinity : nil)
                    .overlay {
                        BiliCachedImage(urlString: imageURL, contentMode: .fill)
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

                if previewLivePhoto && liveVideoURL != nil {
                    Label("LIVE", systemImage: "livephoto")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .background(Color.black.opacity(0.35), in: Capsule())
                        .padding(6)
                }
            }
        }
        .buttonStyle(.plain)
        .help(previewLivePhoto && liveVideoURL != nil ? "点击预览实况照片" : "点击查看大图")
    }
}

private struct DynamicMediaPreviewSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("bilimac.pref.previewLivePhoto") private var previewLivePhoto: Bool = true
    let media: DynamicMediaPreviewItem

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliSheetHeader(
                title: (previewLivePhoto && media.liveVideoURL != nil) ? "实况照片预览" : "图片预览",
                onClose: { dismiss() }
            )

            if previewLivePhoto, let liveURL = media.liveVideoURL {
                LivePhotoPreviewView(staticImageURL: media.imageURL, liveVideoURL: liveURL)
                    .frame(minWidth: 460, minHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
            } else {
                BiliCachedImage(urlString: media.imageURL)
                    .aspectRatio(contentMode: .fit)
                    .frame(minWidth: 460, maxWidth: 760, minHeight: 360, maxHeight: 620)
                    .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
            }
        }
        .padding(BiliSpacing.lg)
    }
}
