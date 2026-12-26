import AppKit
import AVFoundation
import AVKit
import CoreImage
import Observation
import SwiftUI
import BiliAPI
import BiliDesign
import BiliMedia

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
    var favAreas: [LiveAreaItem] = []
    var selectedParentGroupId: Int?
    var selectedArea: LiveAreaItem?
    var sortTags: [LiveSortTag] = []
    var selectedSortType: String?
    var searchKeyword = ""
    var currentPage = 1
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?
    private var requestGeneration = 0

    private struct CachedLivePage {
        var rooms: [LiveRoomCard]
        var sortTags: [LiveSortTag]
        var page: Int
    }
    private var cachedPages: [String: CachedLivePage] = [:]

    var activeParentGroup: LiveAreaGroup? {
        if let selectedParentGroupId,
           let match = areaGroups.first(where: { $0.id == selectedParentGroupId }) {
            return match
        }
        if let selectedArea,
           let match = areaGroups.first(where: { $0.id == selectedArea.parentId }) {
            return match
        }
        return areaGroups.first
    }

    private func cacheKey(mode: LiveFeedMode, area: LiveAreaItem?, sortType: String?) -> String {
        switch mode {
        case .recommend: return "recommend"
        case .following: return "following"
        case .areas: return "area_\(area?.parentId ?? 0)_\(area?.id ?? 0)_\(sortType ?? "")"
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
        let key = cacheKey(mode: mode, area: selectedArea, sortType: selectedSortType)
        if let cached = cachedPages[key] {
            requestGeneration += 1
            isLoading = false
            isLoadingMore = false
            rooms = cached.rooms
            sortTags = cached.sortTags
            currentPage = cached.page
            errorMessage = nil
            return
        }
        if mode == .search && searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            requestGeneration += 1
            isLoading = false
            isLoadingMore = false
            rooms = []
            errorMessage = nil
            return
        }
        rooms = []
        errorMessage = nil
        await refresh()
    }

    func selectParentGroup(_ group: LiveAreaGroup) async {
        selectedParentGroupId = group.id
        selectedArea = group.areas.first
        selectedSortType = nil
        await switchSelection()
    }

    func selectArea(_ area: LiveAreaItem) async {
        selectedParentGroupId = area.parentId
        selectedArea = area
        selectedSortType = nil
        await switchSelection()
    }

    func selectSortTag(_ tag: LiveSortTag) async {
        selectedSortType = tag.sortType.isEmpty ? nil : tag.sortType
        await switchSelection()
    }

    func loadAreasIfNeeded() async {
        if areaGroups.isEmpty, let fetched = try? await liveService.fetchAreas() {
            areaGroups = fetched
            if selectedParentGroupId == nil {
                selectedParentGroupId = fetched.first?.id
            }
            if selectedArea == nil {
                selectedArea = fetched.first?.areas.first
            }
        }
        if favAreas.isEmpty, let favs = try? await liveService.fetchFavAreaTags() {
            favAreas = favs
        }
    }

    func toggleFavArea(_ area: LiveAreaItem) async {
        let previous = favAreas
        if let idx = favAreas.firstIndex(where: { $0.id == area.id }) {
            favAreas.remove(at: idx)
        } else {
            favAreas.append(area)
        }
        do {
            try await liveService.setFavAreaTags(ids: favAreas.map(\.id))
        } catch {
            favAreas = previous
        }
    }

    func refresh() async {
        requestGeneration += 1
        let gen = requestGeneration
        let targetMode = mode
        var targetArea = selectedArea
        let targetSort = selectedSortType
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
            var fetchedTags: [LiveSortTag] = sortTags
            switch targetMode {
            case .recommend:
                fetched = try await liveService.fetchRecommendRooms(page: 1, pageSize: 24)
            case .following:
                fetched = try await liveService.fetchFollowedLiveRooms(page: 1, pageSize: 24)
            case .areas:
                await loadAreasIfNeeded()
                guard gen == requestGeneration else { return }
                targetArea = selectedArea
                if let area = targetArea {
                    let pageResult = try await liveService.fetchAreaRooms(
                        parentAreaId: area.parentId,
                        areaId: area.id,
                        sortType: targetSort,
                        page: 1,
                        pageSize: 24
                    )
                    fetched = pageResult.rooms
                    if !pageResult.sortTags.isEmpty {
                        fetchedTags = pageResult.sortTags
                    }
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
            sortTags = fetchedTags
            let key = cacheKey(mode: targetMode, area: targetArea, sortType: targetSort)
            cachedPages[key] = CachedLivePage(rooms: fetched, sortTags: fetchedTags, page: 1)
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard !isLoading, !isLoadingMore else { return }
        let gen = requestGeneration
        let targetMode = mode
        let targetArea = selectedArea
        let targetSort = selectedSortType
        isLoadingMore = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoadingMore = false
            }
        }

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
                    let pageResult = try await liveService.fetchAreaRooms(
                        parentAreaId: area.parentId,
                        areaId: area.id,
                        sortType: targetSort,
                        page: nextPage,
                        pageSize: 24
                    )
                    fetched = pageResult.rooms
                } else {
                    fetched = try await liveService.fetchRecommendRooms(page: nextPage, pageSize: 24)
                }
            case .search:
                let trimmed = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                fetched = try await liveService.searchLiveRooms(keyword: trimmed, page: nextPage)
            }

            guard gen == requestGeneration else { return }
            var existingIDs = Set(rooms.map(\.id))
            for room in fetched where existingIDs.insert(room.id).inserted {
                rooms.append(room)
            }
            currentPage = nextPage
            let key = cacheKey(mode: targetMode, area: targetArea, sortType: targetSort)
            cachedPages[key] = CachedLivePage(rooms: rooms, sortTags: sortTags, page: currentPage)
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }
}

struct LiveFeedScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNS

    @Bindable var viewModel: LiveFeedViewModel
    var isActiveTab: Bool = true
    @State private var isShowingAllAreasSheet = false
    @State private var hoveredParentGroupId: Int?
    @State private var hoveredSubAreaId: Int?

    private let columns = [
        GridItem(.adaptive(minimum: 240, maximum: 320), spacing: BiliSpacing.md),
    ]

    private var hasFloatingTopFilterBar: Bool {
        (viewModel.mode == .areas && !viewModel.areaGroups.isEmpty) || viewModel.mode == .search
    }

    var body: some View {
        Group {
            if viewModel.isLoading && viewModel.rooms.isEmpty {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                        ForEach(0..<12, id: \.self) { _ in
                            LiveRoomCardSkeletonView()
                        }
                    }
                    .padding(BiliSpacing.md)
                    .biliHideEnclosingScrollbars()
                }
                .scrollIndicators(.never)
                .scrollDisabled(true)
                .biliScrollEdgeEffect(.soft, for: .top)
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
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                        ForEach(viewModel.rooms) { room in
                            NavigationLink(value: room) {
                                LiveRoomCardView(room: room)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, BiliSpacing.md)
                    .padding(.top, hasFloatingTopFilterBar ? 6 : BiliSpacing.md)
                    .padding(.bottom, BiliSpacing.md)

                    HStack {
                        Spacer()
                        if viewModel.isLoadingMore {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Button("加载更多直播间") {
                                Task { await viewModel.loadMore() }
                            }
                            .biliGlassButton()
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                        }
                        Spacer()
                    }
                    .padding(.bottom, BiliSpacing.lg)
                    .biliHideEnclosingScrollbars()
                }
                .scrollIndicators(.never)
                .biliScrollEdgeEffect(.soft, for: .top)
            }
        }
        .biliSafeAreaBar(edge: .top, spacing: 0) {
            liveTopFilterBar
        }
        .sheet(isPresented: $isShowingAllAreasSheet) {
            LiveAllAreasSheetView(
                groups: viewModel.areaGroups,
                favAreas: viewModel.favAreas,
                selectedAreaId: viewModel.selectedArea?.id,
                onSelect: { area in
                    isShowingAllAreasSheet = false
                    Task { await viewModel.selectArea(area) }
                },
                onToggleFav: { area in
                    Task { await viewModel.toggleFavArea(area) }
                }
            )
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

    @ViewBuilder
    private var liveTopFilterBar: some View {
        if viewModel.mode == .areas && !viewModel.areaGroups.isEmpty {
            liveAreasFilterHeader
        } else if viewModel.mode == .search {
            BiliGlassGroup(spacing: 8) {
                HStack(spacing: BiliSpacing.sm) {
                    BiliCapsuleSearchField(
                        "搜索直播间或主播…",
                        text: $viewModel.searchKeyword,
                        onSubmit: {
                            Task { await viewModel.refresh() }
                        }
                    )
                    Button("搜索") {
                        Task { await viewModel.refresh() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(viewModel.searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.horizontal, BiliSpacing.md)
            .padding(.vertical, 8)
        }
    }

    private var horizontalScrollEdgeMask: some View {
        HStack(spacing: 0) {
            Color.black
            LinearGradient(
                colors: [.black, .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 22)
        }
    }

    private var liveAreasFilterHeader: some View {
        VStack(spacing: 8) {
            // Tier 1: Primary Parent Categories (Unified Liquid Glass Capsule) + Matched All-Areas Button
            BiliGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 2) {
                                ForEach(viewModel.areaGroups) { group in
                                    let isActive = viewModel.activeParentGroup?.id == group.id
                                    let isHovered = hoveredParentGroupId == group.id
                                    Button {
                                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                            viewModel.selectedParentGroupId = group.id
                                        }
                                        Task { await viewModel.selectParentGroup(group) }
                                    } label: {
                                        Text(group.name)
                                            .biliFont(.controlLabel)
                                            .fontWeight(isActive ? .semibold : .regular)
                                            .foregroundStyle(isActive ? Color.primary : (isHovered ? Color.primary.opacity(0.88) : Color.secondary))
                                            .padding(.horizontal, 12)
                                            .frame(height: 26)
                                            .background {
                                                if isActive {
                                                    Capsule()
                                                        .fill(
                                                            colorScheme == .dark
                                                                ? Color.white.opacity(0.18)
                                                                : Color.white.opacity(0.92)
                                                        )
                                                        .shadow(
                                                            color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08),
                                                            radius: 2,
                                                            y: 1
                                                        )
                                                        .matchedGeometryEffect(id: "liveParentGroup", in: filterNS)
                                                } else if isHovered {
                                                    Capsule()
                                                        .fill(Color.primary.opacity(0.06))
                                                }
                                            }
                                            .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .id(group.id)
                                    .onHover { hovering in
                                        hoveredParentGroupId = hovering ? group.id : (hoveredParentGroupId == group.id ? nil : hoveredParentGroupId)
                                    }
                                }
                            }
                            .padding(.leading, 3)
                            .padding(.trailing, 18)
                            .padding(.vertical, 3)
                            .biliHideEnclosingScrollbars()
                        }
                        .scrollIndicators(.never)
                        .mask(horizontalScrollEdgeMask)
                        .onChange(of: viewModel.activeParentGroup?.id) { _, newId in
                            if let newId {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                    proxy.scrollTo(newId, anchor: .center)
                                }
                            }
                        }
                    }
                    .frame(height: 32)
                    .biliGlass(.regular, in: Capsule(), interactive: true)
                    .biliGlassID("liveParentTrack", in: filterNS)

                    Button {
                        isShowingAllAreasSheet = true
                    } label: {
                        Label("全部分区", systemImage: "square.grid.2x2")
                            .biliFont(.controlLabel)
                            .fontWeight(.medium)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .biliGlass(.regular, in: Capsule(), interactive: true)
                    .biliGlassID("liveAllAreasBtn", in: filterNS)
                    .help("浏览全部直播分区")
                }
            }

            // Tier 2: Secondary Sub-Areas (Single Accent Highlight) + Aligned Liquid Glass Sort Capsule
            if let group = viewModel.activeParentGroup, !group.areas.isEmpty {
                HStack(spacing: 8) {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(group.areas) { area in
                                    let isSelected = viewModel.selectedArea?.id == area.id
                                    let isHovered = hoveredSubAreaId == area.id
                                    Button {
                                        Task { await viewModel.selectArea(area) }
                                    } label: {
                                        HStack(spacing: 5) {
                                            if !area.pic.isEmpty {
                                                BiliCachedImage(urlString: area.pic, contentMode: .fit, variant: .thumbnail) {
                                                    Color.clear
                                                }
                                                .frame(width: 14, height: 14)
                                                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                                            }
                                            Text(area.name)
                                                .biliFont(.meta)
                                                .fontWeight(isSelected ? .semibold : .regular)
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(isSelected ? Color.accentColor : (isHovered ? Color.primary : Color.secondary))
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .background(
                                            isSelected
                                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.14)
                                                : (isHovered ? BiliPalette.subtleFillHover : BiliPalette.subtleFill),
                                            in: Capsule()
                                        )
                                        .overlay {
                                            Capsule()
                                                .strokeBorder(
                                                    isSelected ? Color.accentColor.opacity(0.42) : BiliPalette.hairline,
                                                    lineWidth: isSelected ? 0.85 : 0.5
                                                )
                                                .allowsHitTesting(false)
                                        }
                                        .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .id(area.id)
                                    .onHover { hovering in
                                        hoveredSubAreaId = hovering ? area.id : (hoveredSubAreaId == area.id ? nil : hoveredSubAreaId)
                                    }
                                }
                            }
                            .padding(.trailing, 18)
                            .biliHideEnclosingScrollbars()
                        }
                        .scrollIndicators(.never)
                        .mask(horizontalScrollEdgeMask)
                        .onChange(of: viewModel.selectedArea?.id) { _, newId in
                            if let newId {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                    proxy.scrollTo(newId, anchor: .center)
                                }
                            }
                        }
                    }
                    .frame(height: 28)

                    if !viewModel.sortTags.isEmpty {
                        let sortTagsRow = HStack(spacing: 2) {
                            ForEach(viewModel.sortTags) { tag in
                                let current = viewModel.selectedSortType ?? ""
                                let isSelected = (tag.sortType == current)
                                    || (current.isEmpty && tag == viewModel.sortTags.first)
                                Button {
                                    Task { await viewModel.selectSortTag(tag) }
                                } label: {
                                    Text(tag.name)
                                        .biliFont(.meta)
                                        .fontWeight(isSelected ? .semibold : .regular)
                                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                        .padding(.horizontal, 9)
                                        .frame(height: 24)
                                        .background {
                                            if isSelected {
                                                Capsule()
                                                    .fill(
                                                        colorScheme == .dark
                                                            ? Color.white.opacity(0.16)
                                                            : Color.white.opacity(0.90)
                                                    )
                                                    .shadow(
                                                        color: Color.black.opacity(colorScheme == .dark ? 0.20 : 0.07),
                                                        radius: 2,
                                                        y: 0.5
                                                    )
                                                    .matchedGeometryEffect(id: "liveSortTag", in: filterNS)
                                            }
                                        }
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)

                        Group {
                            if viewModel.sortTags.count <= 4 {
                                sortTagsRow
                            } else {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    sortTagsRow
                                        .biliHideEnclosingScrollbars()
                                }
                                .scrollIndicators(.never)
                                .frame(maxWidth: 280)
                            }
                        }
                        .frame(height: 28)
                        .biliGlass(.regular, in: Capsule(), interactive: true)
                    }
                }
            }
        }
        .padding(.horizontal, BiliSpacing.md)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
}

private struct LiveAllAreasSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let groups: [LiveAreaGroup]
    let favAreas: [LiveAreaItem]
    let selectedAreaId: Int?
    let onSelect: (LiveAreaItem) -> Void
    let onToggleFav: (LiveAreaItem) -> Void
    @State private var query = ""

    private var favIds: Set<Int> { Set(favAreas.map(\.id)) }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "全部直播分区", onClose: { dismiss() })
                .padding(BiliSpacing.md)

            TextField("搜索分区名称…", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, BiliSpacing.md)
                .padding(.bottom, BiliSpacing.sm)

            Divider().opacity(0.45)

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: BiliSpacing.lg) {
                    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if trimmed.isEmpty && !favAreas.isEmpty {
                        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                            Label("常用分区", systemImage: "star.fill")
                                .biliFont(.sectionTitle)
                                .foregroundStyle(.primary)

                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 10)],
                                spacing: 10
                            ) {
                                ForEach(favAreas) { area in
                                    areaCard(area)
                                }
                            }
                        }
                    }

                    ForEach(groups) { group in
                        let filtered = trimmed.isEmpty
                            ? group.areas
                            : group.areas.filter { $0.name.lowercased().contains(trimmed) || group.name.lowercased().contains(trimmed) }
                        if !filtered.isEmpty {
                            VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                                Text(group.name)
                                    .biliFont(.sectionTitle)
                                    .foregroundStyle(.primary)

                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 10)],
                                    spacing: 10
                                ) {
                                    ForEach(filtered) { area in
                                        areaCard(area)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(BiliSpacing.md)
            }
        }
        .frame(width: 680, height: 540)
    }

    private func areaCard(_ area: LiveAreaItem) -> some View {
        let isSelected = area.id == selectedAreaId
        let isFav = favIds.contains(area.id)
        return ZStack(alignment: .topTrailing) {
            Button {
                onSelect(area)
            } label: {
                VStack(spacing: 6) {
                    if !area.pic.isEmpty {
                        BiliCachedImage(urlString: area.pic, contentMode: .fit, variant: .thumbnail) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .frame(width: 34, height: 34)
                            .foregroundStyle(.secondary)
                    }
                    Text(area.name)
                        .biliFont(.meta)
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
                .biliCardSurface(cornerRadius: 10, isHovered: isSelected)
            }
            .buttonStyle(.plain)

            Button {
                onToggleFav(area)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isFav ? BiliPalette.biliPink : .secondary.opacity(0.65))
                    .padding(6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isFav ? "移出常用分区" : "加入常用分区")
        }
    }
}

private struct LiveRoomCardView: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    let room: LiveRoomCard

    nonisolated static func == (lhs: LiveRoomCardView, rhs: LiveRoomCardView) -> Bool {
        lhs.room == rhs.room
    }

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

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.68)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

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
            .overlay {
                RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(isHovered ? 0.24 : 0.0),
                        lineWidth: 0.8
                    )
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: isHovered)
                    .allowsHitTesting(false)
            }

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
        .biliCardSurface(cornerRadius: BiliRadius.card, isHovered: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Live Video Fit Mode & AVPlayer Representable

enum LiveVideoFitMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "适应"
    case fill = "铺满"
    case stretch = "拉伸"

    var id: String { rawValue }

    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .auto: return .resizeAspect
        case .fill: return .resizeAspectFill
        case .stretch: return .resize
        }
    }
}

final class LivePlayerLayerHostView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = playerLayer
        playerLayer.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { false }

    /// Pass all pointer events through to SwiftUI gesture & HUD layers above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }
}

struct LiveAVPlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    var pipController: NativePiPController? = nil

    func makeNSView(context: Context) -> LivePlayerLayerHostView {
        let view = LivePlayerLayerHostView()
        view.playerLayer.videoGravity = videoGravity
        view.playerLayer.player = player
        pipController?.attach(playerLayer: view.playerLayer)
        return view
    }

    func updateNSView(_ nsView: LivePlayerLayerHostView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
            pipController?.attach(playerLayer: nsView.playerLayer)
        }
        if nsView.playerLayer.videoGravity != videoGravity {
            nsView.playerLayer.videoGravity = videoGravity
        }
    }

    static func dismantleNSView(_ nsView: LivePlayerLayerHostView, coordinator: ()) {
        nsView.playerLayer.player = nil
    }
}

// MARK: - Live On-Screen Danmaku Engine & Overlay

struct LiveFloatingDanmaku: Identifiable {
    let id: UUID
    let text: String
    let color: Color
    let fontSize: CGFloat
    let track: Int
    let startTime: Date
    let duration: TimeInterval
}

@MainActor
@Observable
final class LiveScreenDanmakuController {
    var hasActiveItems: Bool = false
    @ObservationIgnored var activeItems: [LiveFloatingDanmaku] = []
    @ObservationIgnored private var trackCooldowns: [Int: Date] = [:]
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    private let maxTracks = 10

    func enqueue(_ message: LiveDanmakuChatMessage, speedMultiplier: Double = 1.0) {
        let now = Date()
        activeItems.removeAll { now.timeIntervalSince($0.startTime) > $0.duration }

        var chosenTrack = Int.random(in: 0..<maxTracks)
        for track in 0..<maxTracks {
            if let readyAt = trackCooldowns[track], readyAt > now {
                continue
            }
            chosenTrack = track
            break
        }
        let duration = max(3.5, 7.2 / max(0.5, speedMultiplier))
        trackCooldowns[chosenTrack] = now.addingTimeInterval(min(2.2, 0.9 + Double(message.text.count) * 0.08))

        let r = Double((message.colorRGB >> 16) & 0xFF) / 255.0
        let g = Double((message.colorRGB >> 8) & 0xFF) / 255.0
        let b = Double(message.colorRGB & 0xFF) / 255.0
        let color = (message.colorRGB == 0 || message.colorRGB == 0xFFFFFF)
            ? Color.white
            : Color(red: r, green: g, blue: b)

        activeItems.append(
            LiveFloatingDanmaku(
                id: message.id,
                text: message.text,
                color: color,
                fontSize: CGFloat(max(14, min(26, message.fontSize))),
                track: chosenTrack,
                startTime: now,
                duration: duration
            )
        )
        if activeItems.count > 60 {
            activeItems.removeFirst(activeItems.count - 60)
        }
        if !hasActiveItems {
            hasActiveItems = true
        }
        scheduleDrain()
    }

    private func scheduleDrain() {
        drainTask?.cancel()
        guard let maxExpiry = activeItems.map({ $0.startTime.addingTimeInterval($0.duration) }).max() else {
            if hasActiveItems { hasActiveItems = false }
            return
        }
        let waitSeconds = max(0.2, maxExpiry.timeIntervalSinceNow + 0.15)
        drainTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(waitSeconds))
            guard !Task.isCancelled, let self else { return }
            let now = Date()
            self.activeItems.removeAll { now.timeIntervalSince($0.startTime) > $0.duration }
            if self.activeItems.isEmpty {
                self.hasActiveItems = false
            } else {
                self.scheduleDrain()
            }
        }
    }

    func clear() {
        drainTask?.cancel()
        drainTask = nil
        activeItems.removeAll()
        trackCooldowns.removeAll()
        if hasActiveItems { hasActiveItems = false }
    }
}

struct LiveOnScreenDanmakuOverlay: View {
    let controller: LiveScreenDanmakuController
    let isEnabled: Bool
    let opacity: Double
    let fontScale: Double
    let areaRatio: Double
    var topInset: CGFloat = 12

    var body: some View {
        if isEnabled && controller.hasActiveItems {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                Canvas { graphics, size in
                    guard size.width > 0, size.height > 0 else { return }
                    let now = context.date
                    let usableHeight = max(80, size.height - topInset)
                    let maxY = topInset + usableHeight * max(0.25, min(1.0, areaRatio))
                    let rowHeight = max(24.0, (maxY - topInset) / 10.0)
                    let shadowColor = Color.black.opacity(0.85)

                    for item in controller.activeItems {
                        let elapsed = now.timeIntervalSince(item.startTime)
                        guard elapsed >= 0 && elapsed <= item.duration else { continue }
                        let yPos = topInset + CGFloat(item.track) * rowHeight
                        guard yPos < maxY else { continue }

                        let progress = elapsed / item.duration
                        let scaledSize = item.fontSize * CGFloat(fontScale) * 0.72
                        let estimatedWidth = CGFloat(item.text.count) * scaledSize * 1.15 + 24
                        let startX = size.width + 20
                        let endX = -estimatedWidth - 20
                        let xPos = startX + (endX - startX) * progress
                        let font = Font.system(size: scaledSize, weight: .semibold)

                        let shadowText = Text(item.text).font(font).foregroundColor(shadowColor)
                        graphics.draw(graphics.resolve(shadowText), at: CGPoint(x: xPos, y: yPos + 1), anchor: .topLeading)
                        let mainText = Text(item.text).font(font).foregroundColor(item.color)
                        graphics.draw(graphics.resolve(mainText), at: CGPoint(x: xPos, y: yPos), anchor: .topLeading)
                    }
                }
            }
            .opacity(opacity)
            .allowsHitTesting(false)
            .clipped()
        }
    }
}

// MARK: - Live Room ViewModel & Inspector Tabs

enum LiveInspectorTab: String, CaseIterable, Identifiable, Sendable {
    case chat = "弹幕"
    case superChat = "SC"
    case rank = "高能榜"

    var id: String { rawValue }
}

@MainActor
@Observable
final class LiveRoomDetailViewModel {
    let client: BiliClient
    let settings: AppSettings
    let liveService: LiveService
    let traceService: LiveTraceService
    let extrasService: LiveRoomExtrasService
    let spaceService: SpaceService
    private let danmakuClient = LiveDanmakuClient()
    let screenDanmakuController = LiveScreenDanmakuController()
    let pipController = NativePiPController()

    let seedRoom: LiveRoomCard
    let player = AVPlayer()
    let toastCenter = BiliToastCenter()

    var detail: LiveRoomDetail?
    var streamInfo: LiveStreamInfo?
    var selectedQn: Int = 10000
    var selectedRouteId: String?
    var isLoading = false
    var errorMessage: String?

    var isPlaying = true
    var isMuted = false
    var volume: Float = 1.0
    var isAudioOnlyMode = false
    var isFloatingWindow = false
    var videoFitMode: LiveVideoFitMode = .auto
    var danmakuSpeedMultiplier: Double = 1.0
    var isFollowedAnchor = false
    var isUpdatingFollow = false
    var sleepTimerEndDate: Date?
    var sleepTimerRemainingText: String?

    var liveMessages: [LiveDanmakuChatMessage] = []
    var superChats: [LiveSuperChatItem] = []
    var rankMembers: [LiveContributionRankMember] = []
    var rankKind: LiveContributionRankKind = .onlineRank
    var isLoadingRank = false
    var emoticonPackages: [LiveEmoticonPackage] = []
    var isDanmakuConnected = false
    var livePopularity: Int = 0
    var liveWatchedText: String = ""
    var liveStatusOverride: Int?
    var liveTitleOverride: String?
    var draftDanmaku = ""
    var isSendingDanmaku = false
    var isAutoScrollPaused = false
    var shieldKeywords: [String] = []
    var shieldUids: Set<Int64> = []
    var replyTargetMid: Int64?
    var replyTargetDmid: String?
    var replyTargetName: String?

    private var isDisappeared = false
    private var activeReloadTask: Task<Void, Never>?
    private var danmakuListenTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var videoOutput: AVPlayerItemVideoOutput?
    @ObservationIgnored private var itemStatusObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemFailedEndObserver: NSObjectProtocol?
    private var failedRouteIDs: Set<String> = []
    private let ciContext = CIContext()
    var elapsedLiveDurationText: String = ""

    init(seedRoom: LiveRoomCard, client: BiliClient, settings: AppSettings) {
        self.client = client
        self.settings = settings
        self.seedRoom = seedRoom
        self.liveService = LiveService(client: client)
        self.traceService = LiveTraceService(client: client)
        self.extrasService = LiveRoomExtrasService(client: client)
        self.spaceService = SpaceService(client: client)
    }

    var displayTitle: String {
        if let override = liveTitleOverride, !override.isEmpty {
            return override
        }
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

    var displayCover: String {
        if let cover = detail?.cover, !cover.isEmpty {
            return cover
        }
        return seedRoom.cover
    }

    var displayUID: Int64 {
        let uid = detail?.uid ?? 0
        return uid > 0 ? uid : seedRoom.uid
    }

    var roomURLString: String {
        let liveWebBase = BiliHost.live.replacingOccurrences(of: "api.", with: "")
        return "\(liveWebBase)/\(detail?.roomId ?? seedRoom.roomId)"
    }

    var isLive: Bool {
        if let liveStatusOverride {
            return liveStatusOverride == 1
        }
        if let streamInfo {
            return streamInfo.isLive
        }
        if let detail {
            return detail.isLive
        }
        return true
    }

    var avPlayerRoutes: [LiveStreamRoute] {
        (streamInfo?.routes ?? []).filter(\.isAVPlayerCompatible)
    }

    var activeRoute: LiveStreamRoute? {
        if let selectedRouteId,
           let match = avPlayerRoutes.first(where: { $0.id == selectedRouteId }) {
            return match
        }
        return avPlayerRoutes.first
    }

    var activeQualityLabel: String {
        streamInfo?.qualityOptions.first(where: { $0.qn == selectedQn })?.label ?? "画质"
    }

    func loadInitial() async {
        isDisappeared = false
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        failedRouteIDs.removeAll()
        defer { isLoading = false }

        startClockLoop()

        do {
            async let detailTask = liveService.fetchRoomDetail(roomId: seedRoom.roomId)
            async let streamTask = liveService.fetchRoomPlayInfo(
                roomId: seedRoom.roomId,
                qn: selectedQn,
                preferredCDNHost: settings.liveCDNPreference,
                onlyAudio: isAudioOnlyMode
            )
            let fetchedDetail = try? await detailTask
            let info = try await streamTask
            guard !isDisappeared, !Task.isCancelled else { return }
            detail = fetchedDetail
            if let watched = fetchedDetail?.watchedText, !watched.isEmpty {
                liveWatchedText = watched
            }
            applyStream(info)
            let targetRoomId = fetchedDetail?.roomId ?? seedRoom.roomId
            startLiveDanmakuStream(roomId: targetRoomId)
            if info.isLive {
                startLiveHeartbeatLoop(
                    roomId: targetRoomId,
                    parentAreaId: fetchedDetail?.parentAreaId ?? 0,
                    areaId: fetchedDetail?.areaId ?? 0
                )
            }
            Task { [weak self] in
                guard let self else { return }
                try? await self.liveService.reportRoomEntry(roomId: targetRoomId)
                await self.loadShieldRulesAndPrefetch(roomId: targetRoomId)
                await self.loadEmoticonsIfNeeded(roomId: targetRoomId)
                await self.loadContributionRank()
                await self.loadAnchorFollowState()
                await self.autoWearAnchorMedalIfNeeded()
            }
        } catch is CancellationError {
            return
        } catch {
            guard !isDisappeared, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadAnchorFollowState() async {
        let uid = displayUID
        guard uid > 0 else { return }
        if let profile = try? await spaceService.fetchProfile(mid: uid) {
            isFollowedAnchor = profile.isFollowed
        }
    }

    private func autoWearAnchorMedalIfNeeded() async {
        guard settings.liveAutoWearMedal else { return }
        let anchorUid = displayUID
        guard anchorUid > 0 else { return }
        guard let medals = try? await extrasService.fetchFansMedalPanel(page: 1, pageSize: 50) else { return }
        guard let target = medals.first(where: { $0.targetId == anchorUid }), !target.isWearing else { return }
        if (try? await extrasService.wearMedal(medalId: target.medalId)) != nil {
            toastCenter.show("已自动佩戴「\(target.medalName)」粉丝勋章", systemImage: "heart.circle.fill")
        }
    }

    func toggleFollowAnchor() async {
        let uid = displayUID
        guard uid > 0, !isUpdatingFollow else { return }
        isUpdatingFollow = true
        defer { isUpdatingFollow = false }
        let next = !isFollowedAnchor
        do {
            try await spaceService.modifyRelation(mid: uid, follow: next)
            isFollowedAnchor = next
            toastCenter.show(next ? "已关注主播" : "已取消关注", systemImage: next ? "person.badge.plus" : "person.badge.minus")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再关注主播", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func copyRoomLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(roomURLString, forType: .string)
        toastCenter.show("已复制直播间链接", systemImage: "doc.on.doc")
    }

    func openInBrowser() {
        guard let url = URL(string: roomURLString) else { return }
        NSWorkspace.shared.open(url)
    }

    var liveResolutionText: String? {
        guard let size = player.currentItem?.presentationSize, size.width > 0, size.height > 0 else {
            return nil
        }
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    var liveBitrateText: String? {
        guard let bps = player.currentItem?.accessLog()?.events.last?.observedBitrate, bps > 0 else {
            return nil
        }
        if bps >= 1_000_000 {
            return String(format: "%.2f Mbps", bps / 1_000_000)
        }
        return String(format: "%.0f kbps", bps / 1_000)
    }

    func captureSnapshot() {
        let roomId = detail?.roomId ?? seedRoom.roomId
        let desktopURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let fileURL = desktopURL.appendingPathComponent("live_\(roomId)_\(Int(Date().timeIntervalSince1970)).png")

        if !isAudioOnlyMode,
           let output = videoOutput,
           let item = player.currentItem {
            let itemTime = item.currentTime()
            if itemTime.isValid,
               let pixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                if let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) {
                    let bitmap = NSBitmapImageRep(cgImage: cgImage)
                    if let png = bitmap.representation(using: .png, properties: [:]) {
                        do {
                            try png.write(to: fileURL)
                            toastCenter.show("画面截图已保存至桌面：\(fileURL.lastPathComponent)", systemImage: "camera.fill")
                            return
                        } catch {
                            toastCenter.show("保存截图失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
                            return
                        }
                    }
                }
            }
        }

        if let window = NSApp.keyWindow, let contentView = window.contentView,
           let bitmap = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
            contentView.cacheDisplay(in: contentView.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
                do {
                    try png.write(to: fileURL)
                    toastCenter.show("截图已保存至桌面：\(fileURL.lastPathComponent)", systemImage: "camera.fill")
                    return
                } catch {
                    toastCenter.show("保存截图失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
                    return
                }
            }
        }
        toastCenter.show("当前画面暂无法截图", systemImage: "camera.badge.ellipsis")
    }

    func selectQuality(_ qn: Int) {
        guard selectedQn != qn else { return }
        selectedQn = qn
        selectedRouteId = nil
        failedRouteIDs.removeAll()
        triggerReloadStream()
    }

    func selectRoute(_ route: LiveStreamRoute) {
        guard route.id != selectedRouteId else { return }
        selectedRouteId = route.id
        playStreamURL(route.url)
        toastCenter.show("已切换至 \(route.displayName)", systemImage: "point.3.connected.trianglepath.dotted")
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
        failedRouteIDs.removeAll()
        defer { isLoading = false }

        do {
            let info = try await liveService.fetchRoomPlayInfo(
                roomId: seedRoom.roomId,
                qn: selectedQn,
                preferredCDNHost: settings.liveCDNPreference,
                onlyAudio: isAudioOnlyMode
            )
            guard !isDisappeared, !Task.isCancelled else { return }
            applyStream(info)
        } catch is CancellationError {
            return
        } catch {
            guard !isDisappeared, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    func togglePlayPause() {
        if player.timeControlStatus == .playing {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func setVolume(_ value: Float) {
        let clamped = max(0, min(1, value))
        volume = clamped
        player.volume = clamped
        if clamped > 0 && isMuted {
            isMuted = false
            player.isMuted = false
        }
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
        toastCenter.show(isMuted ? "已静音" : "已取消静音", systemImage: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
    }

    func toggleAudioOnlyMode() {
        isAudioOnlyMode.toggle()
        applyAudioOnlyTrackState()
        toastCenter.show(isAudioOnlyMode ? "已切换为仅听音频" : "已恢复直播画面", systemImage: isAudioOnlyMode ? "headphones" : "tv")
    }

    private func applyAudioOnlyTrackState() {
        guard let item = player.currentItem else { return }
        for track in item.tracks where track.assetTrack?.mediaType == .video {
            track.isEnabled = !isAudioOnlyMode
        }
    }

    func toggleFloatingWindow() {
        isFloatingWindow.toggle()
        toastCenter.show(isFloatingWindow ? "已开启窗口置顶" : "已取消窗口置顶", systemImage: isFloatingWindow ? "pin.fill" : "pin")
    }

    func toggleNativePiP() {
        if pipController.togglePiP() {
            toastCenter.show(pipController.isActive ? "已退出系统画中画" : "已进入系统画中画", systemImage: "pip.enter")
        } else {
            toggleFloatingWindow()
        }
    }

    func setVideoFitMode(_ mode: LiveVideoFitMode) {
        guard videoFitMode != mode else { return }
        videoFitMode = mode
        toastCenter.show("画面比例：\(mode.rawValue)", systemImage: "aspectratio")
    }

    func setSleepTimer(minutes: Int?) {
        guard let minutes, minutes > 0 else {
            sleepTimerEndDate = nil
            sleepTimerRemainingText = nil
            toastCenter.show("已关闭定时关闭", systemImage: "hourglass")
            return
        }
        sleepTimerEndDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepTimerRemainingText = "\(minutes)m"
        toastCenter.show("已设定 \(minutes) 分钟后暂停直播", systemImage: "hourglass")
    }

    func loadContributionRank(kind: LiveContributionRankKind? = nil) async {
        if let kind { rankKind = kind }
        guard !isLoadingRank else { return }
        isLoadingRank = true
        defer { isLoadingRank = false }
        let roomId = detail?.roomId ?? seedRoom.roomId
        let anchorUid = displayUID
        guard anchorUid > 0 else { return }
        if let page = try? await extrasService.fetchContributionRank(ruid: anchorUid, roomId: roomId, type: rankKind) {
            rankMembers = page.items
        }
    }

    func loadEmoticonsIfNeeded(roomId: Int64) async {
        guard emoticonPackages.isEmpty else { return }
        if let pkgs = try? await liveService.fetchLiveEmoticons(roomId: roomId) {
            emoticonPackages = pkgs
        }
    }

    func sendEmoticon(_ emote: LiveEmoticonItem) async {
        let targetRoomId = detail?.roomId ?? seedRoom.roomId
        do {
            try await liveService.sendStyledLiveDanmaku(
                roomId: targetRoomId,
                message: emote.uniqueId,
                dmType: 1
            )
            appendLiveMessage(LiveDanmakuChatMessage(uname: "我", text: emote.emoji, emoteURL: emote.url))
            toastCenter.show("已发送表情 \(emote.emoji)", systemImage: "face.smiling")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再发送表情", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("发送失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func updateShieldRules(keywords: [String], uids: Set<Int64>) {
        shieldKeywords = keywords.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        shieldUids = uids
        liveMessages.removeAll { isBlockedDanmaku(text: $0.text, uid: $0.uid) }
    }

    private func isBlockedDanmaku(text: String, uid: Int64) -> Bool {
        if uid > 0 && shieldUids.contains(uid) {
            return true
        }
        guard !shieldKeywords.isEmpty else { return false }
        let lower = text.lowercased()
        return shieldKeywords.contains { kw in
            let k = kw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !k.isEmpty && lower.contains(k)
        }
    }

    private func loadShieldRulesAndPrefetch(roomId: Int64) async {
        if let config = try? await liveService.fetchLiveUserRoomConfig(roomId: roomId) {
            updateShieldRules(
                keywords: config.shieldKeywords,
                uids: Set(config.shieldUsers.map(\.uid))
            )
        }
        async let historyTask = liveService.fetchHistoryDanmaku(roomId: roomId)
        async let scTask = liveService.fetchSuperChatMessages(roomId: roomId)
        let history = (try? await historyTask) ?? []
        let activeSCs = (try? await scTask) ?? []
        guard !isDisappeared, !Task.isCancelled else { return }
        if liveMessages.isEmpty && !history.isEmpty {
            for msg in history where !isBlockedDanmaku(text: msg.text, uid: msg.uid) {
                appendLiveMessage(msg)
            }
        }
        if !activeSCs.isEmpty {
            for sc in activeSCs where !sc.isExpired() {
                if !superChats.contains(where: { $0.id == sc.id }) {
                    superChats.append(sc)
                }
            }
        }
    }

    func setReplyTarget(from msg: LiveDanmakuChatMessage) {
        replyTargetMid = msg.uid > 0 ? msg.uid : nil
        replyTargetDmid = msg.dmid.isEmpty ? nil : msg.dmid
        replyTargetName = msg.uname
    }

    func clearReplyTarget() {
        replyTargetMid = nil
        replyTargetDmid = nil
        replyTargetName = nil
    }

    func reportSuperChat(_ sc: LiveSuperChatItem, reason: String = "违规内容", reasonId: Int = 1) async {
        let targetRoomId = detail?.roomId ?? seedRoom.roomId
        do {
            try await liveService.reportSuperChat(
                id: sc.id,
                roomId: targetRoomId,
                uid: sc.uid,
                message: sc.message,
                reason: reason,
                reasonId: reasonId,
                token: sc.token,
                ts: sc.startTime > 0 ? sc.startTime : Int64(Date().timeIntervalSince1970)
            )
            toastCenter.show("已提交醒目留言举报", systemImage: "flag.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再举报", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("举报失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func shieldUser(uid: Int64, uname: String) async {
        guard uid > 0 else { return }
        let targetRoomId = detail?.roomId ?? seedRoom.roomId
        do {
            try await liveService.setLiveShieldUser(uid: uid, roomId: targetRoomId, shield: true)
            shieldUids.insert(uid)
            liveMessages.removeAll { $0.uid == uid }
            toastCenter.show("已屏蔽用户「\(uname)」", systemImage: "hand.raised.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再屏蔽用户", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("屏蔽失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func sendDanmaku() async {
        let trimmed = draftDanmaku.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSendingDanmaku else { return }
        isSendingDanmaku = true
        defer { isSendingDanmaku = false }

        let targetRoomId = detail?.roomId ?? seedRoom.roomId
        let rMid = replyTargetMid
        let rDmid = replyTargetDmid
        let rName = replyTargetName
        do {
            try await liveService.sendLiveDanmaku(
                roomId: targetRoomId,
                message: trimmed,
                replyMid: rMid,
                replayDmid: rDmid,
                replyUname: rName
            )
            draftDanmaku = ""
            clearReplyTarget()
            let msg = LiveDanmakuChatMessage(uname: "我", text: trimmed, replyName: rName ?? "")
            appendLiveMessage(msg)
            screenDanmakuController.enqueue(msg, speedMultiplier: danmakuSpeedMultiplier)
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
        heartbeatTask?.cancel()
        heartbeatTask = nil
        timerTask?.cancel()
        timerTask = nil
        let wsClient = danmakuClient
        Task { await wsClient.disconnect() }
        isDanmakuConnected = false
        screenDanmakuController.clear()
        clearPlayerItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func startLiveHeartbeatLoop(roomId: Int64, parentAreaId: Int, areaId: Int) {
        heartbeatTask?.cancel()
        let anchorRuid = displayUID
        heartbeatTask = Task { [weak self] in
            guard let self else { return }
            let buvid = (try? await self.client.router.resolvedBuvid(for: .heartbeat)) ?? ""
            let deviceUUID = UUID().uuidString.lowercased()
            var seqId = 0
            var previous: LiveTraceHeartbeatResult? = nil

            while !Task.isCancelled {
                guard !self.isDisappeared else { return }
                if !self.isLive {
                    try? await Task.sleep(for: .seconds(60))
                    continue
                }
                var sleepSeconds = 60
                if let result = try? await self.traceService.sendHeartbeat(
                    roomId: roomId,
                    ruid: anchorRuid,
                    parentAreaId: parentAreaId,
                    areaId: areaId,
                    seqId: seqId,
                    buvid: buvid,
                    deviceUUID: deviceUUID,
                    previous: previous
                ) {
                    previous = result
                    seqId += 1
                    sleepSeconds = max(15, result.heartbeatInterval)
                }
                try? await Task.sleep(for: .seconds(sleepSeconds))
            }
        }
    }

    private func startClockLoop() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.isDisappeared else { return }
                self.updateTimers()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func updateTimers() {
        if let start = detail?.liveTime, start > 0, isLive {
            let elapsed = max(0, Int(Date().timeIntervalSince1970) - Int(start))
            let h = elapsed / 3600
            let m = (elapsed % 3600) / 60
            if h > 0 {
                elapsedLiveDurationText = "开播\(h)小时\(m)分钟"
            } else {
                elapsedLiveDurationText = "开播\(max(1, m))分钟"
            }
        } else {
            elapsedLiveDurationText = ""
        }

        if !superChats.isEmpty {
            let now = Date()
            if superChats.contains(where: { $0.isExpired(at: now) }) {
                superChats.removeAll { $0.isExpired(at: now) }
            }
        }

        if let endDate = sleepTimerEndDate {
            let rem = endDate.timeIntervalSinceNow
            if rem <= 0 {
                sleepTimerEndDate = nil
                sleepTimerRemainingText = nil
                player.pause()
                isPlaying = false
                toastCenter.show("定时关闭已到点，已暂停直播", systemImage: "hourglass")
            } else {
                sleepTimerRemainingText = "\(Int(ceil(rem / 60.0)))m"
            }
        }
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
                    case let .watchedCount(num, text):
                        if !text.isEmpty {
                            liveWatchedText = text
                        } else if num > 0 {
                            liveWatchedText = "\(BiliNumberFormatter.formatCount(num))人看过"
                        }
                    case let .liveStatusChanged(status):
                        liveStatusOverride = status
                    case let .roomTitleChanged(newTitle):
                        liveTitleOverride = newTitle
                    case let .danmaku(msg):
                        guard !isBlockedDanmaku(text: msg.text, uid: msg.uid) else { continue }
                        appendLiveMessage(msg)
                        screenDanmakuController.enqueue(msg, speedMultiplier: danmakuSpeedMultiplier)
                    case let .superChat(sc):
                        superChats.removeAll { $0.id == sc.id }
                        superChats.insert(sc, at: 0)
                        if superChats.count > 20 {
                            superChats = Array(superChats.prefix(20))
                        }
                    case let .superChatDeleted(ids):
                        let idSet = Set(ids)
                        superChats.removeAll { idSet.contains($0.id) }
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
        if liveMessages.count > 160 {
            liveMessages.removeFirst(liveMessages.count - 160)
        }
    }

    private func applyStream(_ info: LiveStreamInfo) {
        streamInfo = info
        selectedQn = info.currentQn

        guard info.isLive else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            isPlaying = false
            errorMessage = "主播当前未开播"
            return
        }

        let candidateRoute = avPlayerRoutes.first(where: { $0.id == selectedRouteId }) ?? avPlayerRoutes.first
        if let route = candidateRoute {
            selectedRouteId = route.id
            playStreamURL(route.url)
        } else if let targetURL = info.streamURLs.first {
            playStreamURL(targetURL)
        } else {
            errorMessage = "未获取到可用的直播播放地址"
        }
    }

    private func clearPlayerItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let obs = itemFailedEndObserver {
            NotificationCenter.default.removeObserver(obs)
            itemFailedEndObserver = nil
        }
    }

    private func handlePlayerItemFailure(itemID: ObjectIdentifier, errorDescription: String?) {
        guard !isDisappeared, player.currentItem.map(ObjectIdentifier.init) == itemID else { return }
        if let currentId = selectedRouteId {
            failedRouteIDs.insert(currentId)
        }
        if let nextRoute = avPlayerRoutes.first(where: { !failedRouteIDs.contains($0.id) }) {
            selectedRouteId = nextRoute.id
            playStreamURL(nextRoute.url)
            toastCenter.show("当前路线异常，已自动切换至 \(nextRoute.displayName)", systemImage: "arrow.triangle.2.circlepath")
            return
        }
        isPlaying = false
        errorMessage = "直播流播放失败：\(errorDescription ?? "连接中断")"
    }

    private func playStreamURL(_ targetURL: URL) {
        clearPlayerItemObservers()
        let headers: [String: String] = [
            "Referer": "\(BiliHost.web)/",
            "User-Agent": BiliAppCreds.webUserAgent,
        ]
        let asset = AVURLAsset(
            url: targetURL,
            options: ["AVURLAssetHTTPHeaderFieldsKey": headers]
        )
        let item = AVPlayerItem(asset: asset)
        let itemID = ObjectIdentifier(item)
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            guard observedItem.status == .failed else { return }
            let errDesc = observedItem.error?.localizedDescription
            Task { @MainActor [weak self] in
                self?.handlePlayerItemFailure(itemID: itemID, errorDescription: errDesc)
            }
        }
        itemFailedEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            let errDesc = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                self?.handlePlayerItemFailure(itemID: itemID, errorDescription: errDesc)
            }
        }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        item.add(output)
        videoOutput = output
        player.replaceCurrentItem(with: item)
        player.volume = volume
        player.isMuted = isMuted
        player.play()
        isPlaying = true
        if isAudioOnlyMode {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                self?.applyAudioOnlyTrackState()
            }
        }
    }
}

// MARK: - Live Room Detail View (PiliPlus High-Utilization Theater Split + Apple Liquid Glass)

struct LiveRoomDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(PlayerFullscreenState.self) private var fullscreenState
    @Namespace private var glassNS

    @AppStorage("bilimac.liveInspectorWidth.v1") private var storedInspectorWidth: Double = 326
    @AppStorage("bilimac.pref.liveFullscreenSCScale") private var scScale: Double = 1.0
    @AppStorage("bilimac.pref.liveFullscreenSCOpacity") private var scOpacity: Double = 0.9
    @AppStorage("bilimac.pref.liveDanmakuEnabled") private var isLiveDanmakuEnabled: Bool = true
    @AppStorage("bilimac.pref.liveDanmakuOpacity") private var liveDanmakuOpacity: Double = 0.9
    @AppStorage("bilimac.pref.liveDanmakuFontScale") private var liveDanmakuFontScale: Double = 1.0
    @AppStorage("bilimac.pref.liveDanmakuArea") private var liveDanmakuArea: Double = 0.75
    @AppStorage("bilimac.pref.liveDanmakuSpeed") private var liveDanmakuSpeed: Double = 1.0

    @FocusState private var isDanmakuInputFocused: Bool
    @State private var viewModel: LiveRoomDetailViewModel
    @State private var isInspectorPresented = true
    @State private var liveInspectorWidth: Double? = nil
    @State private var inspectorDragStartWidth: Double? = nil
    @State private var activeInspectorTab: LiveInspectorTab = .chat
    @State private var isPresentingLiveTools = false
    @State private var liveToolsInitialTab: LiveAdvancedToolsSheetView.Tab = .emoticons
    @State private var isPresentingLiveExtras = false
    @State private var isPresentingShareToWhisper = false
    @State private var liveExtrasInitialTab: LiveExtrasSheetView.Tab = .rank
    @State private var isShowingDanmakuSettings = false
    @State private var isShowingPlaybackInfo = false
    @State private var isShowingEmotePopover = false
    @State private var selectedEmotePkgId: Int?
    @State private var isPointerActive = true
    @State private var hideControlsTask: Task<Void, Never>?
    @State private var likeComboCount = 0
    @State private var pendingLikeClicks = 0
    @State private var likeDebounceTask: Task<Void, Never>?

    private static let defaultInspectorWidth: Double = 326
    private static let minInspectorWidth: Double = 260
    private static let maxInspectorWidth: Double = 520

    init(room: LiveRoomCard, client: BiliClient, settings: AppSettings) {
        _viewModel = State(initialValue: LiveRoomDetailViewModel(seedRoom: room, client: client, settings: settings))
    }

    private var isPlayerFullscreen: Bool {
        fullscreenState.isActive(for: viewModel.player)
    }

    private var shouldShowPlayerControls: Bool {
        isPointerActive || !viewModel.isPlaying || isShowingDanmakuSettings || isShowingPlaybackInfo
    }

    var body: some View {
        VideoDetailResponsiveSplitLayout(
            inspectorPresented: isInspectorPresented,
            desiredInspectorWidth: CGFloat(liveInspectorWidth ?? storedInspectorWidth),
            minInspectorWidth: CGFloat(Self.minInspectorWidth),
            maxInspectorWidth: CGFloat(Self.maxInspectorWidth),
            minPrimaryWidth: 440,
            handleWidth: 8
        ) {
            // Left Theater Column (PiliPlus-style: compact anchor header + full-height edge-to-edge player canvas)
            VStack(spacing: 6) {
                piliAnchorHeaderBar
                fullHeightPlayerCanvas
                    .overlay {
                        if !isPlayerFullscreen {
                            Color.clear
                                .allowsHitTesting(false)
                                .biliToastHost(center: viewModel.toastCenter)
                        }
                    }
            }
            .padding(.leading, 8)
            .padding(.trailing, isInspectorPresented ? 2 : 8)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isInspectorPresented {
                InspectorResizeHandle(
                    onDragChanged: { translationX in
                        if inspectorDragStartWidth == nil {
                            inspectorDragStartWidth = liveInspectorWidth ?? storedInspectorWidth
                        }
                        let base = inspectorDragStartWidth ?? storedInspectorWidth
                        liveInspectorWidth = min(
                            Self.maxInspectorWidth,
                            max(Self.minInspectorWidth, base - Double(translationX))
                        )
                    },
                    onDragEnded: {
                        if let finalWidth = liveInspectorWidth {
                            storedInspectorWidth = finalWidth
                            liveInspectorWidth = nil
                        }
                        inspectorDragStartWidth = nil
                    },
                    onReset: {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                            liveInspectorWidth = nil
                            storedInspectorWidth = Self.defaultInspectorWidth
                        }
                    }
                )
                .zIndex(20)

                liveChatInspector
                    .background {
                        if reduceTransparency {
                            Color(nsColor: .controlBackgroundColor)
                        } else {
                            Rectangle().fill(.ultraThinMaterial)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.65),
                                        colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.06),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $isPresentingLiveTools) {
            LiveAdvancedToolsSheetView(
                roomId: viewModel.detail?.roomId ?? viewModel.seedRoom.roomId,
                service: viewModel.liveService,
                initialTab: liveToolsInitialTab,
                onShieldRulesChanged: { keywords, uids in
                    viewModel.updateShieldRules(keywords: keywords, uids: uids)
                }
            )
        }
        .sheet(isPresented: $isPresentingLiveExtras) {
            LiveExtrasSheetView(
                roomId: viewModel.detail?.roomId ?? viewModel.seedRoom.roomId,
                anchorUid: viewModel.displayUID,
                client: viewModel.client,
                initialTab: liveExtrasInitialTab
            )
        }
        .sheet(isPresented: $isPresentingShareToWhisper) {
            ShareToWhisperSheetView(
                client: viewModel.client,
                payload: ShareToWhisperPayload(
                    shareType: .live,
                    title: viewModel.displayTitle,
                    cover: viewModel.displayCover,
                    author: viewModel.displayUname,
                    shareURL: viewModel.roomURLString
                ),
                onSent: { msg in
                    viewModel.toastCenter.show(msg, systemImage: "paperplane.fill")
                }
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    viewModel.triggerReloadStream()
                } label: {
                    Label("刷新直播流", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isLoading)
                .help("重新连接直播流")

                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        isInspectorPresented.toggle()
                    }
                } label: {
                    Label(isInspectorPresented ? "隐藏弹幕栏" : "显示弹幕栏", systemImage: "sidebar.trailing")
                }
                .help(isInspectorPresented ? "隐藏右侧弹幕栏（影院宽幅模式）" : "显示右侧弹幕栏")
            }
        }
        .background(WindowLevelSetterView(isFloating: viewModel.isFloatingWindow))
        .focusedSceneValue(\.playbackCommandTarget, makeLiveCommandTarget())
        .navigationTitle(viewModel.displayTitle)
        .onAppear {
            viewModel.danmakuSpeedMultiplier = liveDanmakuSpeed
        }
        .onChange(of: liveDanmakuSpeed) { _, newValue in
            viewModel.danmakuSpeedMultiplier = newValue
        }
        .task(id: viewModel.seedRoom.roomId) {
            await viewModel.loadInitial()
        }
        .onDisappear {
            hideControlsTask?.cancel()
            likeDebounceTask?.cancel()
            if fullscreenState.isActive(for: viewModel.player) {
                fullscreenState.exitFullscreen()
            }
            viewModel.shutdown()
        }
    }

    // MARK: - PiliPlus-Style Compact Liquid Glass Anchor Header

    private var piliAnchorHeaderBar: some View {
        HStack(spacing: 10) {
            if viewModel.displayUID > 0 {
                NavigationLink(
                    value: UserSpaceRoute(
                        mid: viewModel.displayUID,
                        name: viewModel.displayUname,
                        face: viewModel.displayFace
                    )
                ) {
                    BiliAvatarView(urlString: viewModel.displayFace, size: 34)
                }
                .buttonStyle(.plain)
            } else {
                BiliAvatarView(urlString: viewModel.displayFace, size: 34)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(viewModel.displayUname.isEmpty ? "直播主播" : viewModel.displayUname)
                        .biliFont(.rowTitle)
                        .fontWeight(.semibold)
                        .lineLimit(1)

                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                            if !isInspectorPresented { isInspectorPresented = true }
                            activeInspectorTab = .rank
                        }
                        if viewModel.rankMembers.isEmpty {
                            Task { await viewModel.loadContributionRank() }
                        }
                    } label: {
                        let count = viewModel.rankMembers.count
                        Label(count > 0 ? "\(count)" : "高能榜", systemImage: "flame.fill")
                            .biliFont(.badge)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(BiliPalette.subtleFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("查看高能观众榜")

                    if let area = viewModel.detail?.areaName, !area.isEmpty {
                        Text(area)
                            .biliFont(.badge)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(BiliPalette.subtleFill, in: Capsule())
                    }
                }

                HStack(spacing: 10) {
                    let online = viewModel.detail?.online ?? (viewModel.seedRoom.online > 0 ? viewModel.seedRoom.online : Int64(viewModel.livePopularity))
                    if !viewModel.liveWatchedText.isEmpty {
                        Text(viewModel.liveWatchedText)
                    } else if online > 0 {
                        Text("\(BiliNumberFormatter.formatCount(online))人气")
                    }
                    if !viewModel.elapsedLiveDurationText.isEmpty {
                        Text(viewModel.elapsedLiveDurationText)
                    }
                    Text("房间号 \(viewModel.detail?.roomId ?? viewModel.seedRoom.roomId)")
                        .foregroundStyle(.tertiary)
                }
                .biliFont(.metric)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if viewModel.displayUID > 0 {
                if viewModel.isFollowedAnchor {
                    Button {
                        Task { await viewModel.toggleFollowAnchor() }
                    } label: {
                        Label("已关注", systemImage: "checkmark")
                            .biliFont(.controlLabel)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(viewModel.isUpdatingFollow)
                } else {
                    Button {
                        Task { await viewModel.toggleFollowAnchor() }
                    } label: {
                        Label("关注", systemImage: "plus")
                            .biliFont(.controlLabel)
                            .foregroundStyle(.white)
                    }
                    .biliGlassButton(prominent: true)
                    .tint(BiliPalette.biliPink)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(viewModel.isUpdatingFollow)
                }
            }

            Menu {
                Button {
                    liveExtrasInitialTab = .medals
                    isPresentingLiveExtras = true
                } label: {
                    Label("粉丝团与勋章", systemImage: "heart")
                }

                Button {
                    viewModel.copyRoomLink()
                } label: {
                    Label("复制链接", systemImage: "doc.on.doc")
                }

                Button {
                    isPresentingShareToWhisper = true
                } label: {
                    Label("私信分享给好友", systemImage: "paperplane")
                }

                Button {
                    viewModel.openInBrowser()
                } label: {
                    Label("浏览器打开", systemImage: "safari")
                }

                Divider()

                Button {
                    liveToolsInitialTab = .emoticons
                    isPresentingLiveTools = true
                } label: {
                    Label("表情与屏蔽词管理", systemImage: "face.smiling")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(BiliPalette.subtleFill, in: Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .biliCardSurface(cornerRadius: 12)
    }

    // MARK: - Full-Height Edge-to-Edge Live Player Canvas (Reusing Video Player Liquid Glass HUD Style)

    private var fullHeightPlayerCanvas: some View {
        ZStack {
            Color.black

            if isPlayerFullscreen {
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
                    .controlSize(.small)
                }
            } else {
                LiveAVPlayerRepresentable(
                    player: viewModel.player,
                    videoGravity: viewModel.videoFitMode.videoGravity,
                    pipController: viewModel.pipController
                )
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Single-click play/pause & double-click fullscreen layer (same as LiquidGlassPlayerOverlay)
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        fullscreenState.toggleLiveFullscreen(for: viewModel, inAppOnly: false)
                    }
                    .onTapGesture(count: 1) {
                        viewModel.togglePlayPause()
                        registerPointerActivity()
                    }

                // Reused flicker-free AppKit mouse tracker from LiquidGlassPlayerOverlay.swift
                PlayerMouseTrackingView(
                    onActivity: { registerPointerActivity() },
                    onExit: { scheduleControlsAutoHide(delay: 0.5) }
                )

                if viewModel.isAudioOnlyMode {
                    ZStack {
                        Color.black.opacity(0.92)
                        VStack(spacing: BiliSpacing.sm) {
                            Image(systemName: "headphones")
                                .font(.system(size: 40))
                                .foregroundStyle(.white)
                            Text("仅听音频后台播放中")
                                .biliFont(.sectionTitle)
                                .foregroundStyle(.white)
                            Button("恢复直播画面") {
                                viewModel.toggleAudioOnlyMode()
                            }
                            .biliGlassButton()
                        }
                    }
                }

                LiveOnScreenDanmakuOverlay(
                    controller: viewModel.screenDanmakuController,
                    isEnabled: isLiveDanmakuEnabled && !viewModel.isAudioOnlyMode,
                    opacity: liveDanmakuOpacity,
                    fontScale: liveDanmakuFontScale,
                    areaRatio: liveDanmakuArea,
                    topInset: shouldShowPlayerControls ? 50 : 12
                )

                if !viewModel.superChats.isEmpty {
                    LiveFullscreenSuperChatOverlay(
                        superChats: viewModel.superChats,
                        scale: scScale,
                        opacity: scOpacity
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.leading, 14)
                    .padding(.bottom, shouldShowPlayerControls ? 68 : 16)
                }
            }
        }
        .overlay {
            if !isPlayerFullscreen {
                ZStack {
                    VStack(spacing: 0) {
                        if shouldShowPlayerControls {
                            liveTopOverlayBar
                                .transition(.opacity)
                        }

                        Spacer(minLength: 0)

                        if shouldShowPlayerControls {
                            liveBottomControlCapsule
                                .padding(.horizontal, 12)
                                .padding(.bottom, 10)
                                .padding(.top, 18)
                                .background(
                                    LinearGradient(
                                        colors: [Color.clear, Color.black.opacity(0.48)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    .allowsHitTesting(false)
                                )
                                .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: shouldShowPlayerControls)

                    if viewModel.isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                            .padding(12)
                            .biliGlass(.clear, in: Circle())
                            .environment(\.colorScheme, .dark)
                    } else if let error = viewModel.errorMessage {
                        VStack(spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(error)
                                    .biliFont(.controlLabel)
                                    .foregroundStyle(.white)
                            }
                            Button("重新连接") {
                                viewModel.triggerReloadStream()
                            }
                            .biliGlassButton(prominent: true)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .biliGlass(.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .environment(\.colorScheme, .dark)
                    }
                }
                .zIndex(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Top Liquid Glass Bar (Matching LiquidGlassPlayerOverlay.topOverlayBar)

    private var liveTopOverlayBar: some View {
        BiliGlassGroup(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(viewModel.isLive ? Color.green : Color.secondary)
                        .frame(width: 7, height: 7)
                    Text(viewModel.displayTitle)
                        .biliFont(.controlLabel)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .biliGlass(.clear, in: Capsule())
                .biliGlassID("liveTitle", in: glassNS)

                if let remaining = viewModel.sleepTimerRemainingText {
                    Label(remaining, systemImage: "hourglass")
                        .biliFont(.hudTimeSecondary)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .biliGlass(.clear, in: Capsule())
                        .biliGlassID("liveSleepTimer", in: glassNS)
                }

                Spacer(minLength: 8)

                // Top-right Cluster A: Window & Output (matching Video Player outputCluster)
                HStack(spacing: 2) {
                    liveOverlayIconButton(
                        icon: viewModel.isFloatingWindow ? "pin.fill" : "pin",
                        isActive: viewModel.isFloatingWindow,
                        help: viewModel.isFloatingWindow ? "取消置顶" : "窗口置顶"
                    ) {
                        viewModel.toggleFloatingWindow()
                    }

                    liveOverlayIconButton(
                        icon: "pip.enter",
                        help: "系统画中画"
                    ) {
                        viewModel.toggleNativePiP()
                    }

                    liveOverlayIconButton(
                        icon: "headphones",
                        isActive: viewModel.isAudioOnlyMode,
                        help: viewModel.isAudioOnlyMode ? "恢复直播画面" : "仅听音频"
                    ) {
                        viewModel.toggleAudioOnlyMode()
                    }

                    liveOverlayIconButton(
                        icon: "camera.viewfinder",
                        help: "截图保存到桌面"
                    ) {
                        viewModel.captureSnapshot()
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .biliGlass(.clear, in: Capsule(), interactive: true)
                .biliGlassID("liveOutputCluster", in: glassNS)

                // Top-right Cluster B: Timer, Route, Stream Info (matching Video Player assistCluster)
                HStack(spacing: 2) {
                    Menu {
                        ForEach([15, 30, 45, 60], id: \.self) { mins in
                            Button("\(mins) 分钟后暂停") {
                                viewModel.setSleepTimer(minutes: mins)
                            }
                        }
                        if viewModel.sleepTimerEndDate != nil {
                            Divider()
                            Button("关闭定时", role: .destructive) {
                                viewModel.setSleepTimer(minutes: nil)
                            }
                        }
                    } label: {
                        Image(systemName: "hourglass")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(viewModel.sleepTimerEndDate != nil ? Color.accentColor : .white.opacity(0.95))
                            .frame(width: 30, height: 28)
                            .contentShape(Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .tint(.white)
                    .fixedSize()
                    .help("定时关闭")

                    if !viewModel.avPlayerRoutes.isEmpty {
                        Menu {
                            ForEach(viewModel.avPlayerRoutes) { route in
                                Button {
                                    viewModel.selectRoute(route)
                                } label: {
                                    if route.id == viewModel.activeRoute?.id {
                                        Label(route.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(route.displayName)
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "point.3.connected.trianglepath.dotted")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.95))
                                .frame(width: 30, height: 28)
                                .contentShape(Circle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .tint(.white)
                        .fixedSize()
                        .help("切换直播路线 / CDN")
                    }

                    liveOverlayIconButton(
                        icon: "info.circle",
                        help: "直播流信息"
                    ) {
                        isShowingPlaybackInfo.toggle()
                    }
                    .popover(isPresented: $isShowingPlaybackInfo) {
                        liveStreamInfoPopover
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .biliGlass(.clear, in: Capsule(), interactive: true)
                .biliGlassID("liveAssistCluster", in: glassNS)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.42), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        )
        .environment(\.colorScheme, .dark)
    }

    private func liveOverlayIconButton(
        icon: String,
        isActive: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            registerPointerActivity()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : .white.opacity(0.95))
                .frame(width: 30, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .help(help)
    }

    // MARK: - Bottom Liquid Glass Control Capsule (Matching LiquidGlassPlayerOverlay.bottomControlCapsule)

    private var liveBottomControlCapsule: some View {
        HStack(spacing: 10) {
            // Left: Play/Pause + Reload + Compact Volume (same metrics as video player)
            Button {
                registerPointerActivity()
                viewModel.togglePlayPause()
            } label: {
                Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 28)
                    .contentShape(Rectangle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .help(viewModel.isPlaying ? "暂停 (Space)" : "播放 (Space)")

            Button {
                registerPointerActivity()
                viewModel.triggerReloadStream()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("刷新直播流")

            HStack(spacing: 4) {
                Button {
                    registerPointerActivity()
                    viewModel.toggleMute()
                } label: {
                    Image(systemName: liveVolumeIconName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .help(viewModel.isMuted ? "取消静音 (M)" : "静音 (M)")

                Slider(
                    value: Binding(
                        get: { Double(viewModel.isMuted ? 0 : viewModel.volume) },
                        set: {
                            registerPointerActivity()
                            viewModel.setVolume(Float($0))
                        }
                    ),
                    in: 0...1
                )
                .controlSize(.mini)
                .frame(width: 60)
                .tint(.white)
            }

            Spacer(minLength: 8)

            // Right: Quick Danmaku, Shield, Danmaku Toggle, Danmaku Settings, Fit Mode, Quality, Fullscreen (PiliPlus order)
            Button {
                registerPointerActivity()
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                    if !isInspectorPresented { isInspectorPresented = true }
                    activeInspectorTab = .chat
                }
                DispatchQueue.main.async {
                    isDanmakuInputFocused = true
                }
            } label: {
                Image(systemName: "text.bubble")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("快速发送弹幕")

            Button {
                registerPointerActivity()
                liveToolsInitialTab = .shield
                isPresentingLiveTools = true
            } label: {
                Image(systemName: "hand.raised")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("弹幕屏蔽管理")

            Button {
                registerPointerActivity()
                isLiveDanmakuEnabled.toggle()
            } label: {
                Image(systemName: isLiveDanmakuEnabled ? "captions.bubble.fill" : "captions.bubble")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isLiveDanmakuEnabled ? Color.accentColor : .white.opacity(0.72))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isLiveDanmakuEnabled ? "关闭屏幕弹幕 (D)" : "开启屏幕弹幕 (D)")

            Button {
                registerPointerActivity()
                isShowingDanmakuSettings.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("直播弹幕显示设置")
            .popover(isPresented: $isShowingDanmakuSettings) {
                liveDanmakuSettingsPopover
            }

            Menu {
                ForEach(LiveVideoFitMode.allCases) { mode in
                    Button {
                        viewModel.setVideoFitMode(mode)
                    } label: {
                        if mode == viewModel.videoFitMode {
                            Label(mode.rawValue, systemImage: "checkmark")
                        } else {
                            Text(mode.rawValue)
                        }
                    }
                }
            } label: {
                Text(viewModel.videoFitMode.rawValue)
                    .biliFont(.controlLabel)
                    .foregroundStyle(viewModel.videoFitMode == .auto ? .white.opacity(0.94) : Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .contentShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .tint(.white)
            .fixedSize()
            .help("切换画面比例（适应 / 铺满 / 拉伸）")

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
                    Text(viewModel.activeQualityLabel)
                        .biliFont(.controlLabel)
                        .foregroundStyle(.white.opacity(0.96))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .contentShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .tint(.white)
                .fixedSize()
                .help("选择清晰度")
            }

            Button {
                registerPointerActivity()
                fullscreenState.toggleLiveFullscreen(for: viewModel, inAppOnly: false)
            } label: {
                Image(systemName: isPlayerFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("全屏播放 (F) · 右键无边框全屏")
            .contextMenu {
                Button {
                    fullscreenState.toggleLiveFullscreen(for: viewModel, inAppOnly: false)
                } label: {
                    Label("原生全屏播放 (F)", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                Button {
                    fullscreenState.toggleLiveFullscreen(for: viewModel, inAppOnly: true)
                } label: {
                    Label("窗口内全屏 (Shift+F)", systemImage: "macwindow")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .biliGlass(.clear, in: RoundedRectangle(cornerRadius: BiliRadius.panel, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var liveVolumeIconName: String {
        if viewModel.isMuted || viewModel.volume <= 0.01 {
            return "speaker.slash.fill"
        }
        if viewModel.volume < 0.5 {
            return "speaker.wave.1.fill"
        }
        return "speaker.wave.2.fill"
    }

    private func registerPointerActivity() {
        if !isPointerActive {
            isPointerActive = true
        }
        scheduleControlsAutoHide(delay: 2.8)
    }

    private func scheduleControlsAutoHide(delay: TimeInterval) {
        hideControlsTask?.cancel()
        guard viewModel.isPlaying, !isShowingDanmakuSettings, !isShowingPlaybackInfo else { return }
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if !isShowingDanmakuSettings && !isShowingPlaybackInfo {
                isPointerActive = false
            }
        }
    }

    private func triggerLike() {
        likeComboCount += 1
        pendingLikeClicks += 1
        likeDebounceTask?.cancel()
        likeDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            let batch = pendingLikeClicks
            guard batch > 0 else { return }
            pendingLikeClicks = 0
            do {
                try await viewModel.extrasService.reportLike(
                    roomId: viewModel.detail?.roomId ?? viewModel.seedRoom.roomId,
                    anchorId: viewModel.displayUID,
                    clickTime: batch
                )
                viewModel.toastCenter.show("已为直播间点赞 ×\(likeComboCount)", systemImage: "hand.thumbsup.fill")
            } catch BiliAPIError.unauthenticated {
                viewModel.toastCenter.show("请先登录后再点赞", systemImage: "person.crop.circle.badge.exclamationmark")
            } catch {
                viewModel.toastCenter.show("点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
            }
        }
    }

    private func makeLiveCommandTarget() -> PlaybackCommandTarget {
        PlaybackCommandTarget(
            togglePlayPause: {
                viewModel.togglePlayPause()
            },
            seekRelative: { _ in },
            adjustVolume: { delta in
                viewModel.setVolume(viewModel.volume + delta)
            },
            toggleMute: {
                viewModel.toggleMute()
            },
            setRate: { _ in },
            stepRate: { _ in },
            toggleDanmaku: {
                isLiveDanmakuEnabled.toggle()
            },
            skipCurrentSponsorSegment: {},
            canSkipSponsorSegment: { false },
            toggleFullscreen: {
                fullscreenState.toggleLiveFullscreen(for: viewModel, inAppOnly: false)
            },
            toggleInAppFullscreen: {
                fullscreenState.toggleLiveFullscreen(for: viewModel, inAppOnly: true)
            }
        )
    }

    private var liveDanmakuSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("直播弹幕设置")
                .biliFont(.sectionTitle)

            Toggle("屏幕滚动弹幕", isOn: $isLiveDanmakuEnabled)

            VStack(alignment: .leading, spacing: 4) {
                Text("不透明度：\(Int(liveDanmakuOpacity * 100))%")
                    .biliFont(.meta)
                Slider(value: $liveDanmakuOpacity, in: 0.2...1.0)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("字体缩放：\(String(format: "%.1fx", liveDanmakuFontScale))")
                    .biliFont(.meta)
                Slider(value: $liveDanmakuFontScale, in: 0.7...1.5, step: 0.1)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("弹幕速度：\(String(format: "%.1fx", liveDanmakuSpeed))")
                    .biliFont(.meta)
                Slider(value: $liveDanmakuSpeed, in: 0.5...2.0, step: 0.1)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("显示区域：\(Int(liveDanmakuArea * 100))%")
                    .biliFont(.meta)
                Slider(value: $liveDanmakuArea, in: 0.25...1.0, step: 0.25)
            }

            Divider()

            Button("管理屏蔽词与屏蔽用户…") {
                isShowingDanmakuSettings = false
                liveToolsInitialTab = .shield
                isPresentingLiveTools = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 248)
    }

    private var liveStreamInfoPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("直播流信息")
                .biliFont(.sectionTitle)
            Divider()
            infoRow("房间号", "\(viewModel.detail?.roomId ?? viewModel.seedRoom.roomId)")
            if let area = viewModel.detail?.areaName, !area.isEmpty {
                infoRow("分区", area)
            }
            infoRow("画质", viewModel.activeQualityLabel)
            if let res = viewModel.liveResolutionText {
                infoRow("分辨率", res)
            }
            if let bitrate = viewModel.liveBitrateText {
                infoRow("实时码率", bitrate)
            }
            if let route = viewModel.activeRoute {
                infoRow("协议 / 封装", "\(route.protocolName) / \(route.formatName)")
                infoRow("视频编码", route.codecName.uppercased())
                infoRow("当前路线", route.hostLabel)
            }
            infoRow("弹幕通道", viewModel.isDanmakuConnected ? "WebSocket 已连接" : "未连接")
        }
        .padding(14)
        .frame(width: 270)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .biliFont(.meta)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .biliFont(.metric)
                .foregroundStyle(.primary)
        }
    }

    // MARK: - Right Liquid Glass Live Chat & Rank Inspector (PiliPlus Compact Pill Bubbles)

    private var liveChatInspector: some View {
        ZStack {
            chatTabContent
                .opacity(activeInspectorTab == .chat ? 1 : 0)
                .allowsHitTesting(activeInspectorTab == .chat)
                .accessibilityHidden(activeInspectorTab != .chat)

            superChatTabContent
                .opacity(activeInspectorTab == .superChat ? 1 : 0)
                .allowsHitTesting(activeInspectorTab == .superChat)
                .accessibilityHidden(activeInspectorTab != .superChat)

            rankTabContent
                .opacity(activeInspectorTab == .rank ? 1 : 0)
                .allowsHitTesting(activeInspectorTab == .rank)
                .accessibilityHidden(activeInspectorTab != .rank)
        }
        .transaction { $0.animation = nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .biliSafeAreaBar(edge: .top, spacing: 0) {
            HStack(spacing: 8) {
                BiliFilterChipBar(
                    options: [
                        BiliTabOption(id: LiveInspectorTab.chat, title: "弹幕"),
                        BiliTabOption(
                            id: LiveInspectorTab.superChat,
                            title: "SC",
                            badge: viewModel.superChats.isEmpty ? nil : "\(viewModel.superChats.count)"
                        ),
                        BiliTabOption(id: LiveInspectorTab.rank, title: "高能榜"),
                    ],
                    selection: $activeInspectorTab,
                    fullWidth: true,
                    useGlass: true
                )

                Circle()
                    .fill(viewModel.isDanmakuConnected ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                    .help(viewModel.isDanmakuConnected ? "实时弹幕已连接" : "实时弹幕未连接")
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .onChange(of: activeInspectorTab) { _, newTab in
                if newTab == .rank && viewModel.rankMembers.isEmpty {
                    Task { await viewModel.loadContributionRank() }
                }
            }
        }
        .biliSafeAreaBar(edge: .bottom, spacing: 0) {
            liveComposerBar
        }
    }

    private var chatTabContent: some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if viewModel.liveMessages.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.title2)
                                    .foregroundStyle(.tertiary)
                                Text(viewModel.isDanmakuConnected ? "等待实时弹幕…" : "正在连接弹幕服务器…")
                                    .biliFont(.meta)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                        } else {
                            ForEach(viewModel.liveMessages) { msg in
                                liveChatPillBubble(msg)
                                    .id(msg.id)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .biliScrollEdgeEffect(.soft, for: .all)
                .onScrollGeometryChange(for: LiveChatScrollGeometry.self) { geo in
                    let maxOffset = max(0, geo.contentSize.height - geo.containerSize.height)
                    return LiveChatScrollGeometry(
                        offsetY: geo.contentOffset.y,
                        maxOffset: maxOffset,
                        contentHeight: geo.contentSize.height
                    )
                } action: { oldGeo, newGeo in
                    guard activeInspectorTab == .chat else { return }
                    let isNearBottom = newGeo.maxOffset <= 24 || newGeo.offsetY >= newGeo.maxOffset - 36
                    if isNearBottom {
                        if viewModel.isAutoScrollPaused {
                            viewModel.isAutoScrollPaused = false
                        }
                    } else {
                        // 仅当用户主动上滚或内容未增长时暂停自动滚底，避免长消息/批量追加触发竞态误锁
                        let userScrolledUp = newGeo.offsetY < oldGeo.offsetY - 1.0
                        let contentGrew = newGeo.contentHeight > oldGeo.contentHeight + 1.0
                        if (userScrolledUp || !contentGrew) && !viewModel.isAutoScrollPaused {
                            viewModel.isAutoScrollPaused = true
                        }
                    }
                }
                .onChange(of: viewModel.liveMessages.last?.id) { _, lastID in
                    if let lastID, !viewModel.isAutoScrollPaused {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
                .overlay(alignment: .bottom) {
                    if viewModel.isAutoScrollPaused, let lastID = viewModel.liveMessages.last?.id {
                        Button {
                            viewModel.isAutoScrollPaused = false
                            withAnimation(.snappy(duration: 0.2)) {
                                proxy.scrollTo(lastID, anchor: .bottom)
                            }
                        } label: {
                            Label("回到底部", systemImage: "arrow.down.circle.fill")
                                .biliFont(.badge)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        .biliGlassButton(prominent: true)
                        .buttonBorderShape(.capsule)
                        .padding(.bottom, 10)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// PiliPlus-style compact floating rounded pill per danmaku message.
    private func liveChatPillBubble(_ msg: LiveDanmakuChatMessage) -> some View {
        HStack(alignment: .center, spacing: 5) {
            if !msg.medalName.isEmpty && msg.medalLevel > 0 {
                Text("\(msg.medalName) \(msg.medalLevel)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(medalColor(for: Int(msg.medalColorRGB)), in: Capsule())
                    .fixedSize()
            }

            if msg.isAdmin {
                Text("房管")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .fixedSize()
            }

            if !msg.emoteURL.isEmpty {
                Text("\(msg.uname):")
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                BiliCachedImage(urlString: msg.emoteURL, contentMode: .fit, variant: .thumbnail) {
                    Text(msg.text).biliFont(.meta)
                }
                .frame(height: 26)
            } else {
                let prefix = Text("\(msg.uname): ")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.secondary)
                let reply = msg.replyName.isEmpty
                    ? Text("")
                    : Text("@\(msg.replyName) ")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(BiliPalette.biliPink)
                let content = Text(msg.text)
                    .font(.system(size: 12.5))
                    .foregroundColor(.primary)

                (prefix + reply + content)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            colorScheme == .dark
                ? Color.white.opacity(0.08)
                : Color.black.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
        .contextMenu {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(msg.text, forType: .string)
                viewModel.toastCenter.show("已复制弹幕内容", systemImage: "doc.on.doc")
            } label: {
                Label("复制内容", systemImage: "doc.on.doc")
            }

            Button {
                viewModel.setReplyTarget(from: msg)
                isDanmakuInputFocused = true
            } label: {
                Label("回复 @\(msg.uname)", systemImage: "arrowshape.turn.up.left")
            }

            if msg.uid > 0 {
                Divider()
                Button(role: .destructive) {
                    Task { await viewModel.shieldUser(uid: msg.uid, uname: msg.uname) }
                } label: {
                    Label("屏蔽发送者", systemImage: "hand.raised")
                }
            }
        }
    }

    private func medalColor(for rgb: Int) -> Color {
        guard rgb > 0 else { return Color(red: 0.24, green: 0.54, blue: 0.72) }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b).opacity(0.9)
    }

    private var superChatTabContent: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 8) {
                if viewModel.superChats.isEmpty {
                    ContentUnavailableView("暂无醒目留言", systemImage: "sparkles.rectangle.stack")
                        .padding(.vertical, 40)
                } else {
                    ForEach(viewModel.superChats) { sc in
                        let accent = Color(liveHex: sc.backgroundColorHex)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if !sc.face.isEmpty {
                                    BiliAvatarView(urlString: sc.face, size: 22)
                                }
                                Text(sc.uname)
                                    .biliFont(.controlLabel)
                                    .fontWeight(.semibold)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if let remaining = sc.remainingSeconds(), remaining > 0 {
                                    Text("\(remaining)s")
                                        .biliFont(.badge)
                                        .monospacedDigit()
                                        .foregroundStyle(.white.opacity(0.82))
                                }
                                Text("¥\(sc.price)")
                                    .biliFont(.metric)
                                    .fontWeight(.bold)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.22), in: Capsule())
                            }
                            Text(sc.message)
                                .biliFont(.meta)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(.white)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(accent.opacity(0.86), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.65)
                                .allowsHitTesting(false)
                        }
                        .contextMenu {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(sc.message, forType: .string)
                                viewModel.toastCenter.show("已复制醒目留言", systemImage: "doc.on.doc")
                            } label: {
                                Label("复制留言", systemImage: "doc.on.doc")
                            }
                            Divider()
                            Button(role: .destructive) {
                                Task { await viewModel.reportSuperChat(sc) }
                            } label: {
                                Label("举报醒目留言", systemImage: "flag")
                            }
                        }
                    }
                }
            }
            .padding(10)
        }
        .scrollIndicators(.hidden)
        .biliScrollEdgeEffect(.soft, for: .all)
        .frame(maxHeight: .infinity)
    }

    private var rankTabContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(LiveContributionRankKind.allCases) { kind in
                    let isSelected = viewModel.rankKind == kind
                    Button {
                        Task { await viewModel.loadContributionRank(kind: kind) }
                    } label: {
                        Text(kind.displayName)
                            .biliFont(.badge)
                            .fontWeight(isSelected ? .semibold : .regular)
                            .foregroundStyle(isSelected ? .white : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? AnyShapeStyle(BiliPalette.biliPink) : AnyShapeStyle(BiliPalette.subtleFill),
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button {
                    Task { await viewModel.loadContributionRank() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isLoadingRank)
                .help("刷新榜单")
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if viewModel.isLoadingRank {
                ProgressView("加载\(viewModel.rankKind.displayName)…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.rankMembers.isEmpty {
                VStack(spacing: 10) {
                    ContentUnavailableView("暂无\(viewModel.rankKind.displayName)数据", systemImage: "trophy")
                    Button("刷新榜单") {
                        Task { await viewModel.loadContributionRank() }
                    }
                    .biliGlassButton()
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(viewModel.rankMembers) { member in
                            HStack(spacing: 8) {
                                Text("#\(member.rank)")
                                    .biliFont(.metric)
                                    .foregroundStyle(member.rank <= 3 ? BiliPalette.biliPink : .secondary)
                                    .frame(width: 26, alignment: .leading)

                                BiliAvatarView(urlString: member.face, size: 26)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(member.name)
                                        .biliFont(.meta)
                                        .fontWeight(.medium)
                                        .lineLimit(1)
                                    if !member.medalName.isEmpty {
                                        Text("\(member.medalName) Lv.\(member.medalLevel)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                if member.score > 0 {
                                    Text("\(member.score)")
                                        .biliFont(.metric)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                        }
                    }
                    .padding(10)
                }
                .scrollIndicators(.hidden)
                .biliScrollEdgeEffect(.soft, for: .all)
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// PiliPlus-style floating bottom Liquid Glass composer bar:
    /// [Danmaku toggle] [Medal badge] [发送弹幕…] [Like] [Emote]
    private var liveComposerBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let replyName = viewModel.replyTargetName {
                HStack(spacing: 6) {
                    Label("回复 @\(replyName)", systemImage: "arrowshape.turn.up.left.fill")
                        .biliFont(.badge)
                        .foregroundStyle(BiliPalette.biliPink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        viewModel.clearReplyTarget()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("取消回复")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(BiliPalette.biliPink.opacity(0.12), in: Capsule())
                .padding(.horizontal, 8)
            }

            HStack(spacing: 7) {
                Button {
                    isLiveDanmakuEnabled.toggle()
                } label: {
                    Image(systemName: isLiveDanmakuEnabled ? "captions.bubble.fill" : "captions.bubble")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isLiveDanmakuEnabled ? Color.accentColor : .secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isLiveDanmakuEnabled ? "关闭屏幕弹幕" : "开启屏幕弹幕")

                Button {
                    liveExtrasInitialTab = .medals
                    isPresentingLiveExtras = true
                } label: {
                    Image(systemName: "rosette")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看或切换佩戴粉丝勋章")

                TextField(viewModel.replyTargetName.map { "回复 @\($0)…" } ?? "发送弹幕", text: $viewModel.draftDanmaku)
                    .textFieldStyle(.plain)
                    .biliFont(.meta)
                    .focused($isDanmakuInputFocused)
                    .onSubmit {
                        Task { await viewModel.sendDanmaku() }
                    }

                if !viewModel.draftDanmaku.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        Task { await viewModel.sendDanmaku() }
                    } label: {
                        if viewModel.isSendingDanmaku {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                    .controlSize(.mini)
                    .disabled(viewModel.isSendingDanmaku)
                }

                Button {
                    triggerLike()
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: likeComboCount > 0 ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(likeComboCount > 0 ? BiliPalette.biliPink : .secondary)
                        if likeComboCount > 0 {
                            Text("×\(likeComboCount)")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(BiliPalette.biliPink)
                        }
                    }
                    .padding(.horizontal, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("连续点击可批量点赞")

                Button {
                    isShowingEmotePopover.toggle()
                } label: {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("发送直播表情")
                .popover(isPresented: $isShowingEmotePopover) {
                    inlineEmotePopover
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(BiliPalette.hairline, lineWidth: 0.65)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .padding(.top, viewModel.replyTargetName == nil ? 8 : 4)
    }

    private var inlineEmotePopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.emoticonPackages.isEmpty {
                ProgressView("加载直播表情…")
                    .frame(width: 260, height: 180)
                    .task {
                        await viewModel.loadEmoticonsIfNeeded(roomId: viewModel.detail?.roomId ?? viewModel.seedRoom.roomId)
                    }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(viewModel.emoticonPackages) { pkg in
                            let isSelected = (selectedEmotePkgId ?? viewModel.emoticonPackages.first?.id) == pkg.id
                            Button(pkg.pkgName) {
                                selectedEmotePkgId = pkg.id
                            }
                            .buttonStyle(.plain)
                            .biliFont(.badge)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? BiliPalette.biliPink.opacity(0.2) : BiliPalette.subtleFill,
                                in: Capsule()
                            )
                        }
                    }
                }

                let activeEmotes = viewModel.emoticonPackages.first(where: {
                    $0.id == (selectedEmotePkgId ?? viewModel.emoticonPackages.first?.id)
                })?.emoticons ?? []

                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 6)], spacing: 6) {
                        ForEach(activeEmotes) { emote in
                            let unlocked = emote.isOfficial
                            Button {
                                isShowingEmotePopover = false
                                Task { await viewModel.sendEmoticon(emote) }
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    VStack(spacing: 2) {
                                        if !emote.url.isEmpty {
                                            BiliCachedImage(urlString: emote.url, contentMode: .fit, variant: .thumbnail) {
                                                Color.secondary.opacity(0.15)
                                            }
                                            .frame(width: 34, height: 34)
                                        }
                                        Text(emote.emoji)
                                            .font(.system(size: 10))
                                            .lineLimit(1)
                                    }
                                    .padding(4)
                                    .opacity(unlocked ? 1.0 : 0.42)

                                    if !unlocked {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 8, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(3)
                                    }
                                }
                                .background(BiliPalette.subtleFill, in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                            .disabled(!unlocked)
                            .help(unlocked ? emote.emoji : "\(emote.emoji)（粉丝/舰长专属未解锁）")
                        }
                    }
                }
                .frame(height: 210)
            }
        }
        .padding(12)
        .frame(width: 300)
    }
}

private struct LiveChatScrollGeometry: Equatable {
    let offsetY: CGFloat
    let maxOffset: CGFloat
    let contentHeight: CGFloat
}
