import Observation
import SwiftUI
import BiliAPI
import BiliDesign

enum BiliPartition: Int, CaseIterable, Identifiable, Sendable {
    case douga = 1
    case anime = 13
    case guochuang = 167
    case music = 3
    case dance = 129
    case game = 4
    case knowledge = 36
    case tech = 188
    case sports = 234
    case car = 223
    case life = 160
    case food = 211
    case animal = 217
    case kichiku = 119
    case fashion = 155
    case information = 202
    case ent = 5
    case cinephile = 181

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .douga: return "动画"
        case .anime: return "番剧"
        case .guochuang: return "国创"
        case .music: return "音乐"
        case .dance: return "舞蹈"
        case .game: return "游戏"
        case .knowledge: return "知识"
        case .tech: return "科技"
        case .sports: return "运动"
        case .car: return "汽车"
        case .life: return "生活"
        case .food: return "美食"
        case .animal: return "动物"
        case .kichiku: return "鬼畜"
        case .fashion: return "时尚"
        case .information: return "资讯"
        case .ent: return "娱乐"
        case .cinephile: return "影视"
        }
    }

    var systemImage: String {
        switch self {
        case .douga: return "play.rectangle"
        case .anime: return "tv"
        case .guochuang: return "sparkles.tv"
        case .music: return "music.note"
        case .dance: return "figure.dance"
        case .game: return "gamecontroller"
        case .knowledge: return "book"
        case .tech: return "cpu"
        case .sports: return "figure.run"
        case .car: return "car"
        case .life: return "cup.and.saucer"
        case .food: return "fork.knife"
        case .animal: return "pawprint"
        case .kichiku: return "bolt.horizontal"
        case .fashion: return "tshirt"
        case .information: return "newspaper"
        case .ent: return "star"
        case .cinephile: return "film"
        }
    }
}

@MainActor
@Observable
final class PartitionsViewModel {
    private let feedService: FeedService
    private let libraryService: LibraryService
    let toastCenter = BiliToastCenter()

    var selectedPartition: BiliPartition = .douga
    var items: [VideoCardItem] = []
    var isLoading = false
    var errorMessage: String?

    private var cache: [BiliPartition: [VideoCardItem]] = [:]
    private var requestGeneration = 0

    init(feedService: FeedService, libraryService: LibraryService) {
        self.feedService = feedService
        self.libraryService = libraryService
    }

    func loadIfNeeded() async {
        if items.isEmpty && !isLoading {
            await loadPartition(selectedPartition, force: false)
        }
    }

    func selectPartition(_ partition: BiliPartition) async {
        selectedPartition = partition
        if let cached = cache[partition], !cached.isEmpty {
            items = cached
            errorMessage = nil
            return
        }
        await loadPartition(partition, force: true)
    }

    func refresh() async {
        await loadPartition(selectedPartition, force: true)
    }

    private func loadPartition(_ partition: BiliPartition, force: Bool) async {
        if !force, let cached = cache[partition], !cached.isEmpty {
            items = cached
            return
        }

        requestGeneration += 1
        let gen = requestGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoading = false
            }
        }

        do {
            let fetched = try await feedService.fetchRegionDynamic(rid: partition.rawValue, ps: 24)
            guard gen == requestGeneration else { return }
            items = fetched
            cache[partition] = fetched
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func addToWatchLater(_ item: VideoCardItem) async {
        do {
            try await libraryService.addToWatchLater(bvid: item.bvid)
            toastCenter.show("已加入稍后再看", systemImage: "clock.badge.checkmark")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再加入稍后再看", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

struct PartitionsScreen: View {
    @Bindable var viewModel: PartitionsViewModel
    let onOpenUserSpace: (UserSpaceRoute) -> Void
    var isActiveTab: Bool = true

    var body: some View {
        partitionContentArea
            .overlay(alignment: .leading) {
                HStack(spacing: 0) {
                    partitionListSidebar
                        .frame(width: 152)
                    Divider().opacity(0.5)
                }
            }
            .biliToastHost(center: viewModel.toastCenter)
            .toolbar {
                if isActiveTab {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            Task { await viewModel.refresh() }
                        } label: {
                            Label("刷新分区", systemImage: "arrow.clockwise")
                        }
                        .disabled(viewModel.isLoading)
                    }
                }
            }
            .task {
                await viewModel.loadIfNeeded()
            }
    }

    private var partitionListSidebar: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                Text("全部分区")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 4)

                ForEach(BiliPartition.allCases) { partition in
                    let isSelected = viewModel.selectedPartition == partition
                    Button {
                        Task { await viewModel.selectPartition(partition) }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: partition.systemImage)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                .frame(width: 18)
                            Text(partition.title)
                                .biliFont(.rowTitle)
                                .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.85))
                                .fontWeight(isSelected ? .semibold : .regular)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? Color.primary.opacity(0.09) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
        .biliScrollEdgeEffect(.soft, for: .top)
        .background(Color.primary.opacity(0.02))
    }

    @ViewBuilder
    private var partitionContentArea: some View {
        if viewModel.isLoading && viewModel.items.isEmpty {
            VStack(spacing: BiliSpacing.sm) {
                ProgressView()
                Text("正在加载「\(viewModel.selectedPartition.title)」分区…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 152)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
            VStack(spacing: BiliSpacing.md) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                Button("重试") {
                    Task { await viewModel.refresh() }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.leading, 152)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VideoCardGridView(
                    items: viewModel.items,
                    actionHandlers: VideoCardActionHandlers(
                        onOpenOwnerSpace: onOpenUserSpace,
                        onAddToWatchLater: { item in
                            Task { await viewModel.addToWatchLater(item) }
                        }
                    )
                )
                .padding(.leading, 152)
            }
            .biliScrollEdgeEffect(.soft, for: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
