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
        guard blockCommercial || !blockedKeywords.isEmpty else { return items }
        return items.filter { item in
            let combined = (item.text + " " + item.author.pubAction + " " + item.author.name).lowercased()
            if blockCommercial && Self.commercialDynamicMarkers.contains(where: { combined.contains($0) }) {
                return false
            }
            if blockedKeywords.contains(where: { combined.contains($0) }) {
                return false
            }
            return true
        }
    }

    init(dynamicService: DynamicService, settings: AppSettings? = nil) {
        self.dynamicService = dynamicService
        self.settings = settings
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
            _ = try await dynamicService.createTextDynamic(text: text)
            toastCenter.show("动态发布成功", systemImage: "paperplane.fill")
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
}

struct DynamicFeedScreen: View {
    @Bindable var viewModel: DynamicFeedViewModel
    let isLoggedIn: Bool
    let onRequestLogin: () -> Void
    var isActiveTab: Bool = true
    @State private var isPresentingRichComposer = false
    @State private var isPresentingTopicPlaza = false
    @State private var measuredCardHeights: [String: CGFloat] = [:]

    var body: some View {
        Group {
            if !isLoggedIn {
                LoginRequiredPlaceholderView(
                    title: "登录查看关注动态",
                    subtitle: "登录后可浏览关注的 UP 主视频投稿与图文动态，并发布或评论动态。",
                    onLogin: onRequestLogin
                )
            } else {
                HStack(spacing: 0) {
                    upFilterRail
                    Divider().opacity(0.45)
                    feedContentArea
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
                onPublished: { Task { await viewModel.refresh() } }
            )
        }
        .sheet(isPresented: $isPresentingTopicPlaza) {
            TopicPlazaSheetView(
                service: DynamicAdvancedService(client: viewModel.dynamicService.client)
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
                        Label("发动态", systemImage: "square.and.pencil")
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

    private var upFilterRail: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 12) {
                Button {
                    Task { await viewModel.selectUp(nil) }
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(viewModel.selectedUpMid == nil ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                                .frame(width: 40, height: 40)
                            Image(systemName: "square.grid.2x2.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(viewModel.selectedUpMid == nil ? Color.accentColor : Color.secondary)
                        }
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    viewModel.selectedUpMid == nil ? Color.accentColor : Color.clear,
                                    lineWidth: 2
                                )
                        }

                        Text("全部")
                            .font(.caption2.weight(viewModel.selectedUpMid == nil ? .semibold : .regular))
                            .foregroundStyle(viewModel.selectedUpMid == nil ? Color.accentColor : Color.secondary)
                            .lineLimit(1)
                    }
                    .frame(width: 66)
                }
                .buttonStyle(.plain)
                .help("查看全部关注 UP 主动态")

                if !viewModel.upList.isEmpty {
                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.45)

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
                                                    isSelected ? Color.accentColor : (up.isLive ? Color.pink.opacity(0.85) : Color.clear),
                                                    lineWidth: isSelected ? 2.5 : 1.75
                                                )
                                        }

                                    if up.isLive {
                                        Circle()
                                            .fill(Color.pink)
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
        }
        .frame(width: 82)
        .background(Color.primary.opacity(0.02))
    }

    private var feedContentArea: some View {
        VStack(spacing: 0) {
            if viewModel.settings?.dynamicShowLiveUps != false && !viewModel.liveFollowedUps.isEmpty {
                DynamicLiveUpsStripView(liveUps: viewModel.liveFollowedUps) { liveUp in
                    viewModel.toastCenter.show("正在直播：\(liveUp.name)（房间 \(liveUp.roomId)）", systemImage: "video.fill")
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.top, 8)
                .padding(.bottom, 4)
            }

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
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        Task { await viewModel.selectUp(nil) }
                    } label: {
                        Label("显示全部", systemImage: "xmark")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.03))
                Divider().opacity(0.4)
            }

            if viewModel.isLoading && viewModel.items.isEmpty {
                VStack(spacing: BiliSpacing.sm) {
                    ProgressView()
                    Text("正在加载关注动态…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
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
            } else if viewModel.visibleItems.isEmpty {
                VStack(spacing: BiliSpacing.sm) {
                    Image(systemName: "tray")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text(viewModel.selectedUp == nil ? "暂无动态内容" : "该 UP 主在此分类下暂无动态")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    let isTwoColumn = (viewModel.settings?.dynamicWaterfallLayout ?? true) && proxy.size.width >= 900
                    ScrollView {
                        if isTwoColumn {
                            let columns = Self.balancedWaterfallColumns(
                                items: viewModel.visibleItems,
                                heights: measuredCardHeights
                            )
                            HStack(alignment: .top, spacing: BiliSpacing.md) {
                                LazyVStack(alignment: .leading, spacing: BiliSpacing.md) {
                                    ForEach(columns.left) { item in
                                        DynamicItemCardView(item: item, isWideColumn: true)
                                            .background(heightReader(for: item.id))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .top)

                                LazyVStack(alignment: .leading, spacing: BiliSpacing.md) {
                                    ForEach(columns.right) { item in
                                        DynamicItemCardView(item: item, isWideColumn: true)
                                            .background(heightReader(for: item.id))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .top)
                            }
                            .padding(BiliSpacing.md)
                            .frame(maxWidth: 1560)
                            .frame(maxWidth: .infinity)
                            .onPreferenceChange(DynamicCardHeightsKey.self) { updated in
                                var merged = measuredCardHeights
                                var changed = false
                                for (id, height) in updated where height > 0 {
                                    if abs((merged[id] ?? 0) - height) > 4 {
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
                                    DynamicItemCardView(item: item)
                                }
                            }
                            .padding(BiliSpacing.md)
                            .frame(maxWidth: 780)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func heightReader(for id: String) -> some View {
        GeometryReader { geo in
            Color.clear.preference(key: DynamicCardHeightsKey.self, value: [id: geo.size.height])
        }
    }

    private static func balancedWaterfallColumns(
        items: [DynamicFeedItem],
        heights: [String: CGFloat]
    ) -> (left: [DynamicFeedItem], right: [DynamicFeedItem]) {
        var left: [DynamicFeedItem] = []
        var right: [DynamicFeedItem] = []
        var leftTotal: CGFloat = 0
        var rightTotal: CGFloat = 0

        for item in items {
            let estimated = heights[item.id] ?? estimateCardHeight(for: item)
            if leftTotal <= rightTotal {
                left.append(item)
                leftTotal += estimated + BiliSpacing.md
            } else {
                right.append(item)
                rightTotal += estimated + BiliSpacing.md
            }
        }
        return (left, right)
    }

    private static func estimateCardHeight(for item: DynamicFeedItem) -> CGFloat {
        var height: CGFloat = 88
        if !item.text.isEmpty {
            height += min(180, CGFloat(max(1, item.text.count / 28)) * 20)
        }
        if item.video != nil {
            height += 260
        }
        if !item.images.isEmpty {
            height += 132
        }
        if item.orig != nil {
            height += 180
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

struct DynamicItemCardView: View {
    let item: DynamicFeedItem
    var isWideColumn: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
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

                NavigationLink(value: item) {
                    Label("详情与评论", systemImage: "bubble.right")
                        .biliFont(.meta)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !item.text.isEmpty {
                BiliRichEmoteTextView(
                    message: item.text,
                    emotes: item.emotes,
                    font: .body
                )
            }

            if let video = item.video {
                NavigationLink(value: video) {
                    VideoCardView(item: video)
                        .frame(maxWidth: isWideColumn ? .infinity : 360)
                }
                .buttonStyle(.plain)
            }

            if !item.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BiliSpacing.sm) {
                        ForEach(item.images.prefix(6), id: \.self) { imageURL in
                            BiliCachedImage(urlString: imageURL)
                                .frame(width: 120, height: 120)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }

            if let orig = item.orig {
                DynamicOrigCardView(orig: orig, maxVideoWidth: isWideColumn ? .infinity : 360)
            }
        }
        .padding(BiliSpacing.md)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    private var authorHeaderContent: some View {
        HStack(spacing: BiliSpacing.sm) {
            BiliAvatarView(urlString: item.author.face, size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.author.name.isEmpty ? "UP 主" : item.author.name)
                    .biliFont(.rowTitle)
                HStack(spacing: 6) {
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

struct DynamicDetailView: View {
    let item: DynamicFeedItem
    let client: BiliClient
    let currentUserMid: Int64

    @State private var commentsViewModel: CommentsViewModel
    @State private var isPresentingRepostSheet = false
    @State private var repostText = ""
    @State private var isReposting = false
    @State private var isLikedDynamic = false
    @State private var antiFraudResult: AntiFraudCheckResult? = nil
    @State private var toastCenter = BiliToastCenter()

    init(item: DynamicFeedItem, client: BiliClient, currentUserMid: Int64 = 0) {
        self.item = item
        self.client = client
        self.currentUserMid = currentUserMid
        _commentsViewModel = State(
            initialValue: CommentsViewModel(
                replyService: ReplyService(client: client),
                replyType: item.commentType
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BiliSpacing.lg) {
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
                                BiliAvatarView(urlString: item.author.face, size: 38)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.author.name.isEmpty ? "UP 主" : item.author.name)
                                        .font(.headline)
                                    Text([item.author.pubTime, item.author.pubAction].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            isPresentingRepostSheet = true
                        } label: {
                            Label("转发动态", systemImage: "arrow.2.squarepath")
                        }
                        .buttonStyle(.bordered)
                    }

                    if !item.text.isEmpty {
                        BiliRichEmoteTextView(
                            message: item.text,
                            emotes: item.emotes,
                            font: .body
                        )
                    }

                    if let video = item.video {
                        NavigationLink(value: video) {
                            VideoCardView(item: video)
                                .frame(maxWidth: 420)
                        }
                        .buttonStyle(.plain)
                    }

                    if !item.images.isEmpty {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: BiliSpacing.sm)],
                            spacing: BiliSpacing.sm
                        ) {
                            ForEach(item.images, id: \.self) { imageURL in
                                BiliCachedImage(urlString: imageURL)
                                    .frame(height: 180)
                                    .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                            }
                        }
                    }

                    if let orig = item.orig {
                        DynamicOrigCardView(orig: orig, maxVideoWidth: 400)
                    }
                }
                .padding(BiliSpacing.md)
                .biliCardSurface(cornerRadius: BiliRadius.card)

                if let antiFraudResult {
                    AntiFraudStatusBadge(result: antiFraudResult)
                }

                DynamicDetailBottomBar(
                    likeCount: 0,
                    isLiked: isLikedDynamic,
                    onLike: {
                        isLikedDynamic.toggle()
                        toastCenter.show(isLikedDynamic ? "已点赞动态" : "已取消点赞", systemImage: "hand.thumbsup.fill")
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

                if item.commentOid > 0 {
                    CommentsPanelView(
                        oid: item.commentOid,
                        viewModel: commentsViewModel,
                        currentUserMid: currentUserMid,
                        toastCenter: toastCenter
                    )
                }
            }
            .padding(BiliSpacing.lg)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .biliScrollEdgeEffect(.soft, for: .top)
        .navigationTitle("动态详情")
        .biliToastHost(center: toastCenter)
        .sheet(isPresented: $isPresentingRepostSheet) {
            VStack(alignment: .leading, spacing: BiliSpacing.md) {
                BiliSheetHeader(
                    title: "转发动态",
                    onClose: { isPresentingRepostSheet = false }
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
                    Button("取消") { isPresentingRepostSheet = false }
                        .buttonStyle(.bordered)
                    Button {
                        Task { await performRepost() }
                    } label: {
                        if isReposting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("转发")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isReposting)
                }
            }
            .padding(BiliSpacing.lg)
            .frame(width: 440)
        }
    }

    private func performRepost() async {
        isReposting = true
        defer { isReposting = false }

        do {
            _ = try await DynamicService(client: client).repostDynamic(
                origDynIdStr: item.idStr,
                content: repostText
            )
            repostText = ""
            isPresentingRepostSheet = false
            toastCenter.show("已转发动态", systemImage: "arrow.2.squarepath")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再转发动态", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("转发失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

private struct DynamicOrigCardView: View {
    let orig: DynamicOrigItem
    let maxVideoWidth: CGFloat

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
                            BiliCachedImage(urlString: imageURL)
                                .frame(width: 108, height: 108)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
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
