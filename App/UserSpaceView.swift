import Observation
import SwiftUI
import BiliAPI
import BiliDesign

enum UserSpaceTab: String, CaseIterable, Identifiable, Sendable {
    case videos = "投稿视频"
    case seasons = "合集列表"
    case coinVideos = "最近投币"
    case dynamics = "动态"

    var id: String { rawValue }
}

@MainActor
@Observable
final class UserSpaceViewModel {
    let spaceService: SpaceService
    let route: UserSpaceRoute
    let toastCenter = BiliToastCenter()

    var profile: UserSpaceProfile?
    var isLoadingProfile = false
    var profileError: String?
    var isUpdatingFollow = false
    var isBlocked = false

    var followTags: [FollowTagItem] = []
    var selectedTagIDs: Set<Int64> = []
    var isLoadingFollowTags = false
    var isSavingFollowTags = false
    var isShowingFollowTagsSheet = false

    var selectedTab: UserSpaceTab = .videos

    var videoSortOrder: SpaceVideoSortOrder = .pubdate
    var videoKeyword = ""
    var videos: [VideoCardItem] = []
    var videoPage = 1
    var totalVideos = 0
    var hasMoreVideos = false
    var isLoadingVideos = false
    var isLoadingMoreVideos = false
    var videosError: String?

    var seasons: [SpaceSeasonSeriesItem] = []
    var isLoadingSeasons = false
    var seasonsError: String?

    var coinVideos: [VideoCardItem] = []
    var isLoadingCoinVideos = false
    var coinVideosError: String?

    var dynamics: [DynamicFeedItem] = []
    var dynamicOffset = ""
    var hasMoreDynamics = false
    var isLoadingDynamics = false
    var isLoadingMoreDynamics = false
    var dynamicsError: String?

    init(route: UserSpaceRoute, client: BiliClient) {
        self.route = route
        self.spaceService = SpaceService(client: client)
    }

    var displayName: String {
        if let name = profile?.name, !name.isEmpty {
            return name
        }
        return route.name.isEmpty ? "UID \(route.mid)" : route.name
    }

    var displayFace: String {
        if let face = profile?.face, !face.isEmpty {
            return face
        }
        return route.face
    }

    func loadInitial() async {
        async let profileTask: Void = loadProfile()
        async let videosTask: Void = refreshVideos()
        _ = await (profileTask, videosTask)
    }

    func loadProfile() async {
        guard !isLoadingProfile else { return }
        isLoadingProfile = true
        profileError = nil
        defer { isLoadingProfile = false }

        do {
            profile = try await spaceService.fetchProfile(mid: route.mid)
        } catch {
            profileError = error.localizedDescription
        }
    }

    func refreshVideos() async {
        guard !isLoadingVideos else { return }
        isLoadingVideos = true
        videosError = nil
        defer { isLoadingVideos = false }

        do {
            let page = try await spaceService.fetchVideos(
                mid: route.mid,
                page: 1,
                pageSize: 30,
                order: videoSortOrder,
                keyword: videoKeyword
            )
            videos = page.items
            videoPage = page.page
            totalVideos = page.totalCount
            hasMoreVideos = page.hasMore
        } catch {
            videosError = error.localizedDescription
        }
    }

    func loadMoreVideos() async {
        guard hasMoreVideos, !isLoadingVideos, !isLoadingMoreVideos else { return }
        isLoadingMoreVideos = true
        videosError = nil
        defer { isLoadingMoreVideos = false }

        do {
            let nextPage = videoPage + 1
            let page = try await spaceService.fetchVideos(
                mid: route.mid,
                page: nextPage,
                pageSize: 30,
                order: videoSortOrder,
                keyword: videoKeyword
            )
            var existingIDs = Set(videos.map(\.id))
            for item in page.items where existingIDs.insert(item.id).inserted {
                videos.append(item)
            }
            videoPage = page.page
            totalVideos = page.totalCount
            hasMoreVideos = page.hasMore && !page.items.isEmpty
        } catch {
            videosError = error.localizedDescription
        }
    }

    func loadSeasonsIfNeeded() async {
        guard seasons.isEmpty, !isLoadingSeasons else { return }
        await refreshSeasons()
    }

    func refreshSeasons() async {
        guard !isLoadingSeasons else { return }
        isLoadingSeasons = true
        seasonsError = nil
        defer { isLoadingSeasons = false }

        do {
            seasons = try await spaceService.fetchSeasonsAndSeries(mid: route.mid, page: 1, pageSize: 20)
        } catch {
            seasonsError = error.localizedDescription
        }
    }

    func loadCoinVideosIfNeeded() async {
        guard coinVideos.isEmpty, !isLoadingCoinVideos else { return }
        await refreshCoinVideos()
    }

    func refreshCoinVideos() async {
        guard !isLoadingCoinVideos else { return }
        isLoadingCoinVideos = true
        coinVideosError = nil
        defer { isLoadingCoinVideos = false }

        do {
            coinVideos = try await spaceService.fetchCoinVideos(mid: route.mid)
        } catch {
            coinVideosError = error.localizedDescription
        }
    }

    func loadDynamicsIfNeeded() async {
        guard dynamics.isEmpty, !isLoadingDynamics else { return }
        await refreshDynamics()
    }

    func refreshDynamics() async {
        guard !isLoadingDynamics else { return }
        isLoadingDynamics = true
        dynamicsError = nil
        defer { isLoadingDynamics = false }

        do {
            let page = try await spaceService.fetchDynamics(mid: route.mid, offset: nil)
            dynamics = page.items
            dynamicOffset = page.offset
            hasMoreDynamics = page.hasMore
        } catch {
            dynamicsError = error.localizedDescription
        }
    }

    func loadMoreDynamics() async {
        guard hasMoreDynamics, !dynamicOffset.isEmpty, !isLoadingDynamics, !isLoadingMoreDynamics else { return }
        isLoadingMoreDynamics = true
        dynamicsError = nil
        defer { isLoadingMoreDynamics = false }

        do {
            let page = try await spaceService.fetchDynamics(mid: route.mid, offset: dynamicOffset)
            var existingIDs = Set(dynamics.map(\.id))
            for item in page.items where existingIDs.insert(item.id).inserted {
                dynamics.append(item)
            }
            dynamicOffset = page.offset
            hasMoreDynamics = page.hasMore
        } catch {
            dynamicsError = error.localizedDescription
        }
    }

    func toggleFollow() async {
        guard !isUpdatingFollow else { return }
        let current = profile?.isFollowed ?? false
        let target = !current
        isUpdatingFollow = true
        defer { isUpdatingFollow = false }

        do {
            try await spaceService.modifyRelation(mid: route.mid, action: target ? .follow : .unfollow)
            if target {
                isBlocked = false
            }
            if let existing = profile {
                let delta: Int64 = target ? 1 : -1
                profile = UserSpaceProfile(
                    mid: existing.mid,
                    name: existing.name,
                    face: existing.face,
                    sign: existing.sign,
                    level: existing.level,
                    sex: existing.sex,
                    topPhoto: existing.topPhoto,
                    officialTitle: existing.officialTitle,
                    isFollowed: target,
                    followerCount: max(0, existing.followerCount + delta),
                    followingCount: existing.followingCount,
                    likesCount: existing.likesCount
                )
            }
            toastCenter.show(
                target ? "已关注 \(displayName)" : "已取消关注 \(displayName)",
                systemImage: target ? "person.badge.plus" : "person.badge.minus"
            )
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先在侧边栏扫码登录账号后再关注 UP 主", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleBlock() async {
        guard !isUpdatingFollow else { return }
        let targetBlock = !isBlocked
        isUpdatingFollow = true
        defer { isUpdatingFollow = false }

        do {
            try await spaceService.modifyRelation(mid: route.mid, action: targetBlock ? .block : .unblock)
            isBlocked = targetBlock
            if targetBlock, let existing = profile {
                profile = UserSpaceProfile(
                    mid: existing.mid,
                    name: existing.name,
                    face: existing.face,
                    sign: existing.sign,
                    level: existing.level,
                    sex: existing.sex,
                    topPhoto: existing.topPhoto,
                    officialTitle: existing.officialTitle,
                    isFollowed: false,
                    followerCount: existing.followerCount,
                    followingCount: existing.followingCount,
                    likesCount: existing.likesCount
                )
            }
            toastCenter.show(
                targetBlock ? "已拉黑 \(displayName)" : "已取消拉黑 \(displayName)",
                systemImage: targetBlock ? "hand.raised.slash.fill" : "checkmark.circle"
            )
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再操作黑名单", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func openFollowTagsSheet() async {
        isShowingFollowTagsSheet = true
        isLoadingFollowTags = true
        defer { isLoadingFollowTags = false }

        do {
            followTags = try await spaceService.fetchFollowTags()
        } catch {
            toastCenter.show("加载关注分组失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func saveFollowTags() async {
        guard !isSavingFollowTags else { return }
        isSavingFollowTags = true
        defer { isSavingFollowTags = false }

        do {
            let ids = selectedTagIDs.isEmpty ? [0] : Array(selectedTagIDs)
            try await spaceService.assignFollowTags(mid: route.mid, tagIDs: ids)
            isShowingFollowTagsSheet = false
            toastCenter.show("已更新关注分组", systemImage: "tag.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再设置关注分组", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("设置分组失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

struct UserSpaceView: View {
    @State private var viewModel: UserSpaceViewModel
    private let currentUserMid: Int64
    private let onOpenVideo: ((VideoCardItem) -> Void)?
    private let onOpenPgc: ((PgcCardItem) -> Void)?
    private let onOpenDynamic: ((DynamicFeedItem) -> Void)?
    @State private var isPresentingExtendedTabs = false
    @State private var isPresentingEditProfile = false
    @State private var isPresentingM27Extras = false
    @State private var isPresentingReportUser = false

    private var isSelfSpace: Bool {
        currentUserMid > 0 && currentUserMid == viewModel.route.mid
    }

    init(
        route: UserSpaceRoute,
        client: BiliClient,
        currentUserMid: Int64 = 0,
        onOpenVideo: ((VideoCardItem) -> Void)? = nil,
        onOpenPgc: ((PgcCardItem) -> Void)? = nil,
        onOpenDynamic: ((DynamicFeedItem) -> Void)? = nil
    ) {
        _viewModel = State(initialValue: UserSpaceViewModel(route: route, client: client))
        self.currentUserMid = currentUserMid
        self.onOpenVideo = onOpenVideo
        self.onOpenPgc = onOpenPgc
        self.onOpenDynamic = onOpenDynamic
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                profileHeaderBanner

                VStack(alignment: .leading, spacing: BiliSpacing.md) {
                    BiliUnderlineTabBar(
                        options: UserSpaceTab.allCases.map { tab in
                            BiliTabOption(
                                id: tab,
                                title: tab.rawValue,
                                badge: (tab == .videos && viewModel.totalVideos > 0) ? "\(viewModel.totalVideos)" : nil
                            )
                        },
                        selection: $viewModel.selectedTab,
                        showBottomHairline: true,
                        horizontalPadding: 0
                    )
                    .onChange(of: viewModel.selectedTab) { _, newTab in
                        Task {
                            switch newTab {
                            case .videos:
                                break
                            case .seasons:
                                await viewModel.loadSeasonsIfNeeded()
                            case .coinVideos:
                                await viewModel.loadCoinVideosIfNeeded()
                            case .dynamics:
                                await viewModel.loadDynamicsIfNeeded()
                            }
                        }
                    }

                    if viewModel.selectedTab == .videos {
                        videoFilterControls
                    }

                    switch viewModel.selectedTab {
                    case .videos:
                        videosContent
                    case .seasons:
                        seasonsContent
                    case .coinVideos:
                        coinVideosContent
                    case .dynamics:
                        dynamicsContent
                    }
                }
                .padding(BiliSpacing.lg)
                .frame(maxWidth: 1120, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .biliScrollEdgeEffect(.soft, for: .top)
        .biliToastHost(center: viewModel.toastCenter)
        .navigationTitle(viewModel.displayName)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isPresentingM27Extras = true
                } label: {
                    Label("音频/漫画/小店", systemImage: "music.note.list")
                }
                .help("查看该 UP 主的音频投稿、漫画与小店")

                Button {
                    isPresentingExtendedTabs = true
                } label: {
                    Label("更多空间内容", systemImage: "square.grid.2x2")
                }

                if isSelfSpace {
                    Button {
                        isPresentingEditProfile = true
                    } label: {
                        Label("编辑资料", systemImage: "pencil.circle")
                    }
                }

                Button {
                    Task {
                        await viewModel.loadProfile()
                        switch viewModel.selectedTab {
                        case .videos:
                            await viewModel.refreshVideos()
                        case .seasons:
                            await viewModel.refreshSeasons()
                        case .coinVideos:
                            await viewModel.refreshCoinVideos()
                        case .dynamics:
                            await viewModel.refreshDynamics()
                        }
                    }
                } label: {
                    Label("刷新空间", systemImage: "arrow.clockwise")
                }
                .disabled(
                    viewModel.isLoadingProfile
                        || viewModel.isLoadingVideos
                        || viewModel.isLoadingSeasons
                        || viewModel.isLoadingCoinVideos
                        || viewModel.isLoadingDynamics
                )
            }
        }
        .sheet(isPresented: $viewModel.isShowingFollowTagsSheet) {
            followTagsSheet
        }
        .sheet(isPresented: $isPresentingExtendedTabs) {
            SpaceExtendedTabsSheetView(
                mid: viewModel.route.mid,
                uname: viewModel.displayName,
                service: viewModel.spaceService,
                onSelectVideo: { video in
                    onOpenVideo?(video)
                },
                onSelectPgc: { pgc in
                    onOpenPgc?(pgc)
                },
                onSelectDynamic: { dyn in
                    onOpenDynamic?(dyn)
                }
            )
        }
        .sheet(isPresented: $isPresentingEditProfile) {
            EditProfileSheetView(
                service: viewModel.spaceService,
                uname: viewModel.displayName,
                sign: viewModel.profile?.sign ?? "",
                sex: viewModel.profile?.sex ?? "保密",
                currentFaceURL: viewModel.displayFace,
                onSaved: {
                    Task { await viewModel.loadProfile() }
                }
            )
        }
        .sheet(isPresented: $isPresentingReportUser) {
            BiliContentReportSheetView(
                client: viewModel.spaceService.client,
                target: .user(mid: viewModel.route.mid, name: viewModel.displayName),
                onSubmitted: { msg in
                    viewModel.toastCenter.show(msg, systemImage: "flag.fill")
                }
            )
        }
        .sheet(isPresented: $isPresentingM27Extras) {
            SpaceExtraTabsM27SheetView(
                client: viewModel.spaceService.client,
                mid: viewModel.route.mid,
                upName: viewModel.displayName
            )
        }
        .task(id: viewModel.route.mid) {
            await viewModel.loadInitial()
        }
    }

    private var profileHeaderBanner: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let topPhoto = viewModel.profile?.topPhoto, !topPhoto.isEmpty {
                    BiliCachedImage(urlString: topPhoto) {
                        bannerPlaceholderGradient
                    }
                } else {
                    bannerPlaceholderGradient
                }
            }
            .frame(height: 204)
            .frame(maxWidth: .infinity)
            .clipped()
            .biliBackgroundExtension()

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.28), Color.black.opacity(0.76)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 204)
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: BiliSpacing.md) {
                BiliAvatarView(urlString: viewModel.displayFace, size: 70)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.55), lineWidth: 2)
                    }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: BiliSpacing.sm) {
                        Text(viewModel.displayName)
                            .biliFont(.pageTitle)
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)

                        if let level = viewModel.profile?.level, level > 0 {
                            Text("Lv.\(level)")
                                .biliFont(.badge)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.biliThemeAccent.opacity(0.9), in: Capsule())
                        }

                        if viewModel.isBlocked {
                            Text("已拉黑")
                                .biliFont(.badge)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.red.opacity(0.85), in: Capsule())
                        }

                        Text("UID \(String(viewModel.route.mid))")
                            .biliFont(.technicalCode)
                            .foregroundStyle(.white.opacity(0.82))
                    }

                    if let official = viewModel.profile?.officialTitle, !official.isEmpty {
                        Label(official, systemImage: "checkmark.seal.fill")
                            .biliFont(.meta)
                            .foregroundStyle(.yellow)
                            .lineLimit(1)
                    }

                    if let sign = viewModel.profile?.sign, !sign.isEmpty {
                        Text(sign)
                            .biliFont(.body)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(2)
                    }

                    if let profile = viewModel.profile {
                        HStack(spacing: 20) {
                            spaceHeroStat(value: BiliNumberFormatter.formatCount(profile.followerCount), label: "粉丝")
                            spaceHeroStat(value: BiliNumberFormatter.formatCount(profile.followingCount), label: "关注")
                            if profile.likesCount > 0 {
                                spaceHeroStat(value: BiliNumberFormatter.formatCount(profile.likesCount), label: "获赞")
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer()

                BiliGlassGroup(spacing: 8) {
                    HStack(spacing: BiliSpacing.sm) {
                        if isSelfSpace {
                            Button {
                                isPresentingEditProfile = true
                            } label: {
                                Label("编辑资料", systemImage: "pencil")
                            }
                            .biliGlassButton(prominent: false)
                            .buttonBorderShape(.capsule)
                        } else {
                            let isFollowed = viewModel.profile?.isFollowed == true
                            Button {
                                Task { await viewModel.toggleFollow() }
                            } label: {
                                Label(
                                    isFollowed ? "已关注" : "关注",
                                    systemImage: isFollowed ? "checkmark" : "plus"
                                )
                            }
                            .biliGlassButton(prominent: !isFollowed)
                            .tint(isFollowed ? nil : BiliPalette.biliPink)
                            .buttonBorderShape(.capsule)
                            .disabled(viewModel.isUpdatingFollow)

                            Menu {
                                Button {
                                    Task { await viewModel.openFollowTagsSheet() }
                                } label: {
                                    Label("设置关注分组", systemImage: "tag")
                                }

                                Divider()

                                Button(role: viewModel.isBlocked ? nil : .destructive) {
                                    Task { await viewModel.toggleBlock() }
                                } label: {
                                    Label(
                                        viewModel.isBlocked ? "取消拉黑" : "拉黑该 UP 主",
                                        systemImage: viewModel.isBlocked ? "hand.raised" : "hand.raised.slash"
                                    )
                                }

                                Button(role: .destructive) {
                                    isPresentingReportUser = true
                                } label: {
                                    Label("举报该用户", systemImage: "flag")
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .foregroundStyle(.white)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .accessibilityLabel("更多空间操作")
                        }
                    }
                }
                .environment(\.colorScheme, .dark)
            }
            .padding(.horizontal, BiliSpacing.lg)
            .padding(.bottom, BiliSpacing.md)
            .frame(maxWidth: 1120, alignment: .leading)
        }
    }

    private var followTagsSheet: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliSheetHeader(
                title: "设置「\(viewModel.displayName)」的关注分组",
                onClose: { viewModel.isShowingFollowTagsSheet = false }
            )

            if viewModel.isLoadingFollowTags {
                HStack(spacing: BiliSpacing.sm) {
                    ProgressView().controlSize(.small)
                    Text("正在加载关注分组…")
                        .biliFont(.body)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else if viewModel.followTags.isEmpty {
                Text("暂无自定义分组，保存将归入默认分组。")
                    .biliFont(.body)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(viewModel.followTags) { tag in
                            Toggle(isOn: Binding(
                                get: { viewModel.selectedTagIDs.contains(tag.tagId) },
                                set: { checked in
                                    if checked {
                                        viewModel.selectedTagIDs.insert(tag.tagId)
                                    } else {
                                        viewModel.selectedTagIDs.remove(tag.tagId)
                                    }
                                }
                            )) {
                                HStack {
                                    Text(tag.name)
                                        .biliFont(.rowTitle)
                                    Spacer()
                                    Text("\(tag.count) 人")
                                        .biliFont(.metric)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .frame(height: 220)
            }

            HStack {
                Spacer()
                Button("取消") {
                    viewModel.isShowingFollowTagsSheet = false
                }
                .buttonStyle(.bordered)
                Button("保存") {
                    Task { await viewModel.saveFollowTags() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isSavingFollowTags)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 360)
    }

    private var bannerPlaceholderGradient: some View {
        LinearGradient(
            colors: [
                Color.biliThemeAccent.opacity(0.55),
                Color.indigo.opacity(0.45),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func spaceHeroStat(value: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private var videoFilterControls: some View {
        HStack(spacing: BiliSpacing.sm) {
            BiliFilterChipBar(
                options: SpaceVideoSortOrder.allCases.map { BiliTabOption(id: $0, title: $0.displayName) },
                selection: $viewModel.videoSortOrder
            )
            .onChange(of: viewModel.videoSortOrder) { _, _ in
                Task { await viewModel.refreshVideos() }
            }

            Spacer(minLength: 8)

            TextField("搜索 TA 的投稿…", text: $viewModel.videoKeyword)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .onSubmit {
                    Task { await viewModel.refreshVideos() }
                }

            if !viewModel.videos.isEmpty {
                Button {
                    let added = PlaybackQueueManager.shared.appendBatch(
                        viewModel.videos,
                        title: "\(viewModel.displayName) 的投稿"
                    )
                    if added > 0 {
                        viewModel.toastCenter.show("已将 \(added) 个投稿加入播放队列", systemImage: "list.bullet.rectangle")
                    } else {
                        viewModel.toastCenter.show("当前已加载投稿均已在播放队列中", systemImage: "checkmark.circle")
                    }
                } label: {
                    Label("全部加入队列", systemImage: "text.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var videosContent: some View {
        if viewModel.isLoadingVideos && viewModel.videos.isEmpty {
            HStack(spacing: BiliSpacing.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("正在加载投稿视频…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if let error = viewModel.videosError, viewModel.videos.isEmpty {
            VStack(spacing: BiliSpacing.sm) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2)
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("重试") {
                    Task { await viewModel.refreshVideos() }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if viewModel.videos.isEmpty {
            ContentUnavailableView(
                "暂无投稿视频",
                systemImage: "film.stack",
                description: Text(viewModel.videoKeyword.isEmpty ? "该 UP 主还没有公开视频投稿。" : "未找到与「\(viewModel.videoKeyword)」匹配的投稿。")
            )
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .center)
            .padding(.vertical, BiliSpacing.lg)
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: BiliSpacing.md)],
                spacing: BiliSpacing.md
            ) {
                ForEach(viewModel.videos) { video in
                    NavigationLink(value: video) {
                        VideoCardView(item: video)
                    }
                    .buttonStyle(.plain)
                }
            }

            if viewModel.hasMoreVideos {
                HStack {
                    Spacer()
                    if viewModel.isLoadingMoreVideos {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("加载更多投稿") {
                            Task { await viewModel.loadMoreVideos() }
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                }
                .padding(.top, BiliSpacing.sm)
            }
        }
    }

    @ViewBuilder
    private var seasonsContent: some View {
        if viewModel.isLoadingSeasons && viewModel.seasons.isEmpty {
            HStack(spacing: BiliSpacing.sm) {
                ProgressView().controlSize(.small)
                Text("正在加载合集与视频列表…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if let error = viewModel.seasonsError, viewModel.seasons.isEmpty {
            VStack(spacing: BiliSpacing.sm) {
                Text(error).font(.callout).foregroundStyle(.secondary)
                Button("重试") { Task { await viewModel.refreshSeasons() } }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if viewModel.seasons.isEmpty {
            ContentUnavailableView("暂无合集与视频列表", systemImage: "rectangle.stack")
                .frame(maxWidth: .infinity, minHeight: 260, alignment: .center)
                .padding(.vertical, BiliSpacing.lg)
        } else {
            LazyVStack(alignment: .leading, spacing: BiliSpacing.lg) {
                ForEach(viewModel.seasons) { season in
                    VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                        HStack {
                            Label(season.title, systemImage: season.isSeason ? "rectangle.stack.fill" : "list.bullet.rectangle")
                                .font(.headline)
                            Text("\(season.total) 个视频")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !season.previewVideos.isEmpty {
                                Button {
                                    let added = PlaybackQueueManager.shared.appendBatch(
                                        season.previewVideos,
                                        title: season.title
                                    )
                                    if added > 0 {
                                        viewModel.toastCenter.show("已将合集「\(season.title)」中的 \(added) 个视频加入播放队列", systemImage: "list.bullet.rectangle")
                                    } else {
                                        viewModel.toastCenter.show("该合集视频均已在播放队列中", systemImage: "checkmark.circle")
                                    }
                                } label: {
                                    Label("加入队列", systemImage: "text.badge.plus")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                NavigationLink(
                                    value: PlaylistQueueRoute(
                                        title: season.title,
                                        items: season.previewVideos,
                                        startIndex: 0
                                    )
                                ) {
                                    Label("全部播放", systemImage: "play.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }

                        if !season.description.isEmpty {
                            Text(season.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        if !season.previewVideos.isEmpty {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: BiliSpacing.md)],
                                spacing: BiliSpacing.md
                            ) {
                                ForEach(season.previewVideos) { video in
                                    NavigationLink(value: video) {
                                        VideoCardView(item: video)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(BiliSpacing.md)
                    .biliCardSurface(cornerRadius: BiliRadius.card)
                }
            }
        }
    }

    @ViewBuilder
    private var coinVideosContent: some View {
        if viewModel.isLoadingCoinVideos && viewModel.coinVideos.isEmpty {
            HStack(spacing: BiliSpacing.sm) {
                ProgressView().controlSize(.small)
                Text("正在加载最近投币视频…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if let error = viewModel.coinVideosError, viewModel.coinVideos.isEmpty {
            VStack(spacing: BiliSpacing.sm) {
                Text(error).font(.callout).foregroundStyle(.secondary)
                Button("重试") { Task { await viewModel.refreshCoinVideos() } }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if viewModel.coinVideos.isEmpty {
            ContentUnavailableView(
                "暂无最近投币视频",
                systemImage: "dollarsign.circle",
                description: Text("该 UP 主可能未公开投币记录或近期未投币。")
            )
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .center)
            .padding(.vertical, BiliSpacing.lg)
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: BiliSpacing.md)],
                spacing: BiliSpacing.md
            ) {
                ForEach(viewModel.coinVideos) { video in
                    NavigationLink(value: video) {
                        VideoCardView(item: video)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var dynamicsContent: some View {
        if viewModel.isLoadingDynamics && viewModel.dynamics.isEmpty {
            HStack(spacing: BiliSpacing.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("正在加载空间动态…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if let error = viewModel.dynamicsError, viewModel.dynamics.isEmpty {
            VStack(spacing: BiliSpacing.sm) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2)
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("重试") {
                    Task { await viewModel.refreshDynamics() }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if viewModel.dynamics.isEmpty {
            ContentUnavailableView(
                "暂无动态",
                systemImage: "text.bubble",
                description: Text("该 UP 主暂时没有公开动态。")
            )
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .center)
            .padding(.vertical, BiliSpacing.lg)
        } else {
            LazyVStack(alignment: .leading, spacing: BiliSpacing.md) {
                ForEach(viewModel.dynamics) { item in
                    DynamicItemCardView(item: item)
                }
            }
            .frame(maxWidth: 840)

            if viewModel.hasMoreDynamics {
                HStack {
                    Spacer()
                    if viewModel.isLoadingMoreDynamics {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("加载更多动态") {
                            Task { await viewModel.loadMoreDynamics() }
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                }
                .padding(.top, BiliSpacing.sm)
            }
        }
    }
}
