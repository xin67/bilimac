import Foundation
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

// MARK: - 全局播放队列与合集连播管理器（M20）

@MainActor
@Observable
final class PlaybackQueueManager {
    static let shared = PlaybackQueueManager()

    var queueTitle: String = "播放队列"
    var items: [VideoCardItem] = []
    var currentIndex: Int = 0
    var isReversed: Bool = false

    private init() {}

    func setQueue(title: String, items newItems: [VideoCardItem], startIndex: Int = 0) {
        queueTitle = title.isEmpty ? "播放队列" : title
        items = newItems
        if newItems.isEmpty {
            currentIndex = 0
        } else {
            currentIndex = min(max(0, startIndex), newItems.count - 1)
        }
    }

    func loadSeason(
        _ season: VideoUgcSeason,
        fallbackOwner: VideoOwner,
        currentBvid: String,
        currentAid: Int64
    ) {
        let cards = season.allEpisodes.map { $0.toVideoCardItem(fallbackOwner: fallbackOwner) }
        guard !cards.isEmpty else { return }
        let idx = season.indexOf(bvid: currentBvid, aid: currentAid) ?? 0
        setQueue(title: "合集 · \(season.title)", items: cards, startIndex: idx)
    }

    @discardableResult
    func append(_ item: VideoCardItem) -> Bool {
        if let existing = indexOf(bvid: item.bvid, aid: item.aid) {
            if existing == items.count - 1 {
                return false
            }
            let moved = items.remove(at: existing)
            items.append(moved)
            if existing < currentIndex {
                currentIndex = max(0, currentIndex - 1)
            }
            return true
        }
        items.append(item)
        return true
    }

    @discardableResult
    func appendBatch(_ newItems: [VideoCardItem], title: String? = nil) -> Int {
        if let title, !title.isEmpty, items.isEmpty {
            queueTitle = title
        }
        var added = 0
        for item in newItems {
            if indexOf(bvid: item.bvid, aid: item.aid) == nil {
                items.append(item)
                added += 1
            }
        }
        return added
    }

    func playNext(_ item: VideoCardItem, currentBvid: String, currentAid: Int64) {
        if items.isEmpty {
            items = [item]
            currentIndex = 0
            return
        }
        syncCurrent(bvid: currentBvid, aid: currentAid)
        if let existing = indexOf(bvid: item.bvid, aid: item.aid) {
            items.remove(at: existing)
            if existing < currentIndex {
                currentIndex = max(0, currentIndex - 1)
            }
        }
        let insertIndex = min(items.count, currentIndex + 1)
        items.insert(item, at: insertIndex)
    }

    func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        if items.isEmpty {
            currentIndex = 0
        } else if index < currentIndex {
            currentIndex = max(0, currentIndex - 1)
        } else if currentIndex >= items.count {
            currentIndex = items.count - 1
        }
    }

    func moveUp(index: Int) {
        guard index > 0, items.indices.contains(index) else { return }
        items.swapAt(index, index - 1)
        if currentIndex == index {
            currentIndex = index - 1
        } else if currentIndex == index - 1 {
            currentIndex = index
        }
    }

    func moveDown(index: Int) {
        guard index + 1 < items.count, items.indices.contains(index) else { return }
        items.swapAt(index, index + 1)
        if currentIndex == index {
            currentIndex = index + 1
        } else if currentIndex == index + 1 {
            currentIndex = index
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        let currentID = items.indices.contains(currentIndex) ? items[currentIndex].id : nil
        items.move(fromOffsets: source, toOffset: destination)
        if let currentID, let newIdx = items.firstIndex(where: { $0.id == currentID }) {
            currentIndex = newIdx
        }
    }

    func toggleReverseOrder() {
        let currentID = items.indices.contains(currentIndex) ? items[currentIndex].id : nil
        items.reverse()
        isReversed.toggle()
        if let currentID, let newIdx = items.firstIndex(where: { $0.id == currentID }) {
            currentIndex = newIdx
        } else {
            currentIndex = 0
        }
    }

    func clear() {
        items.removeAll()
        currentIndex = 0
        queueTitle = "播放队列"
    }

    func syncCurrent(bvid: String, aid: Int64) {
        if let idx = indexOf(bvid: bvid, aid: aid) {
            currentIndex = idx
        }
    }

    func indexOf(bvid: String, aid: Int64) -> Int? {
        items.firstIndex { item in
            (!bvid.isEmpty && item.bvid == bvid) || (aid > 0 && item.aid == aid)
        }
    }

    func nextItem(after bvid: String, aid: Int64) -> VideoCardItem? {
        guard !items.isEmpty else { return nil }
        if let idx = indexOf(bvid: bvid, aid: aid) {
            guard idx + 1 < items.count else { return nil }
            currentIndex = idx + 1
            return items[idx + 1]
        }
        return nil
    }

    func previousItem(before bvid: String, aid: Int64) -> VideoCardItem? {
        guard !items.isEmpty else { return nil }
        if let idx = indexOf(bvid: bvid, aid: aid), idx > 0 {
            currentIndex = idx - 1
            return items[idx - 1]
        }
        return nil
    }
}

// MARK: - 播放队列管理弹窗

struct PlaybackQueueSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var manager: PlaybackQueueManager = .shared
    let currentBvid: String
    let currentAid: Int64
    let relatedVideos: [VideoCardItem]
    let onSelectItem: (VideoCardItem) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: BiliSpacing.sm) {
                BiliSheetHeader(
                    title: "\(manager.queueTitle)（\(manager.items.count)）",
                    onClose: { dismiss() }
                )
            }

            Divider()

            HStack(spacing: BiliSpacing.sm) {
                if !relatedVideos.isEmpty {
                    Button {
                        manager.appendBatch(Array(relatedVideos.prefix(10)))
                    } label: {
                        Label("追加相关视频", systemImage: "text.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                if manager.items.count > 1 {
                    Button {
                        manager.toggleReverseOrder()
                    } label: {
                        Label(manager.isReversed ? "恢复正序" : "倒序播放", systemImage: "arrow.up.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if !manager.items.isEmpty {
                    Button(role: .destructive) {
                        manager.clear()
                    } label: {
                        Label("清空队列", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, BiliSpacing.md)
            .padding(.vertical, 8)

            Divider()

            if manager.items.isEmpty {
                ContentUnavailableView(
                    "播放队列为空",
                    systemImage: "list.bullet.rectangle",
                    description: Text("可在视频详情页的合集卡片或右侧相关视频右键菜单中将视频加入队列，支持自动顺序连播。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(manager.items.enumerated()), id: \.element.id) { idx, item in
                        let isPlayingNow = (!currentBvid.isEmpty && item.bvid == currentBvid)
                            || (currentAid > 0 && item.aid == currentAid)
                        HStack(spacing: 10) {
                            Text("\(idx + 1)")
                                .biliFont(.metric)
                                .foregroundStyle(isPlayingNow ? Color.biliThemeAccent : Color.secondary)
                                .frame(width: 24, alignment: .trailing)

                            Button {
                                manager.currentIndex = idx
                                onSelectItem(item)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    BiliCachedImage(urlString: item.pic) {
                                        Rectangle().fill(BiliPalette.subtleFill)
                                    }
                                    .frame(width: 72, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: BiliRadius.cardInner, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 4) {
                                            if isPlayingNow {
                                                Image(systemName: "play.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(Color.biliThemeAccent)
                                            }
                                            Text(item.title)
                                                .biliFont(.rowTitle)
                                                .fontWeight(isPlayingNow ? .semibold : .regular)
                                                .foregroundStyle(isPlayingNow ? Color.biliThemeAccent : Color.primary)
                                                .lineLimit(1)
                                        }
                                        HStack(spacing: 8) {
                                            if !item.owner.name.isEmpty {
                                                Text(item.owner.name)
                                            }
                                            if item.duration > 0 {
                                                Text(BiliDurationParser.format(item.duration))
                                            }
                                        }
                                        .biliFont(.metric)
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                }
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 4) {
                                Button {
                                    manager.moveUp(index: idx)
                                } label: {
                                    Image(systemName: "chevron.up")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(idx == 0)
                                .help("上移")

                                Button {
                                    manager.moveDown(index: idx)
                                } label: {
                                    Image(systemName: "chevron.down")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(idx + 1 >= manager.items.count)
                                .help("下移")

                                Button(role: .destructive) {
                                    manager.remove(at: idx)
                                } label: {
                                    Image(systemName: "xmark")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("移出队列")
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .onMove { source, destination in
                        manager.move(from: source, to: destination)
                    }
                }
            }
        }
        .frame(width: 580, height: 500)
    }
}
