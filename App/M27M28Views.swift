import AppKit
import AVFoundation
import BiliAPI
import BiliDesign
import SwiftUI

// MARK: - M27 独立音频区（au 曲目播放器）

struct AudioPlayerSheetView: View {
    let client: BiliClient
    let auid: Int64
    let initialTrack: AudioTrackItem?

    @Environment(\.dismiss) private var dismiss
    @State private var track: AudioTrackItem?
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: track?.title ?? "音频 au\(auid)", subtitle: track?.author ?? "哔哩哔哩音频区") {
                player?.pause()
                player = nil
                dismiss()
            }
            Divider()
            VStack(spacing: 18) {
                BiliCachedImage(urlString: track?.cover ?? "", contentMode: .fill, variant: .preview) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(BiliPalette.subtleFill)
                        .overlay {
                            Image(systemName: "music.note")
                                .font(.system(size: 40))
                                .foregroundStyle(.secondary)
                        }
                }
                .frame(width: 200, height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)

                VStack(spacing: 4) {
                    Text(track?.title ?? "正在加载曲目…")
                        .biliFont(.sectionTitle)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Text(track?.author ?? "")
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .biliFont(.meta)
                        .foregroundStyle(.red)
                }

                BiliGlassGroup(spacing: 12) {
                    HStack(spacing: 14) {
                        Button {
                            togglePlay()
                        } label: {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 48, height: 48)
                        }
                        .buttonStyle(.plain)
                        .biliGlass(.regular, in: Circle(), interactive: true)
                        .disabled(player == nil || isLoading)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 400, height: 440)
        .task { await loadAudio() }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private func loadAudio() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let service = AudioZoneService(client: client)
        do {
            let detail: AudioTrackItem
            if let initialTrack {
                detail = initialTrack
            } else {
                detail = try await service.fetchAudioDetail(auid: auid)
            }
            track = detail
            let streamURL = try await service.fetchAudioStreamURL(auid: auid)
            let asset = AVURLAsset(url: streamURL, options: [
                "AVURLAssetHTTPHeaderFieldsKey": [
                    "Referer": "https://www.bilibili.com/",
                    "User-Agent": BiliAppCreds.webUserAgent,
                ],
            ])
            let avPlayer = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            player = avPlayer
            avPlayer.play()
            isPlaying = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func togglePlay() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }
}

// MARK: - M27 UP 主空间音频 / 漫画 / 小店三栏弹窗

struct SpaceExtraTabsM27SheetView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case audio = "音频投稿"
        case comic = "漫画"
        case shop = "UP 小店"
        var id: String { rawValue }
    }

    let client: BiliClient
    let mid: Int64
    let upName: String

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: Tab = .audio
    @State private var audios: [AudioTrackItem] = []
    @State private var comics: [SpaceComicItem] = []
    @State private var goods: [SpaceShopGoodsItem] = []
    @State private var activeAudio: AudioTrackItem?
    @State private var isLoading = false

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "\(upName) · 音频 / 漫画 / 小店") {
                dismiss()
            }
            Picker("", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            Divider()

            Group {
                if isLoading {
                    ProgressView("加载中…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    switch selectedTab {
                    case .audio:
                        if audios.isEmpty {
                            ContentUnavailableView("暂无音频投稿", systemImage: "music.note")
                        } else {
                            List(audios) { item in
                                Button {
                                    activeAudio = item
                                } label: {
                                    HStack(spacing: 10) {
                                        BiliCachedImage(urlString: item.cover, contentMode: .fill, variant: .thumbnail) {
                                            Color.secondary.opacity(0.15)
                                        }
                                        .frame(width: 44, height: 44)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title).biliFont(.rowTitle).lineLimit(1)
                                            Text("au\(item.auid)").biliFont(.meta).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "play.circle.fill")
                                            .foregroundStyle(BiliPalette.biliPink)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    case .comic:
                        if comics.isEmpty {
                            ContentUnavailableView("暂无漫画作品", systemImage: "book.closed")
                        } else {
                            List(comics) { comic in
                                HStack(spacing: 10) {
                                    BiliCachedImage(urlString: comic.cover, contentMode: .fill, variant: .thumbnail) {
                                        Color.secondary.opacity(0.15)
                                    }
                                    .frame(width: 40, height: 54)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    Text(comic.title).biliFont(.rowTitle)
                                    Spacer()
                                }
                            }
                        }
                    case .shop:
                        if goods.isEmpty {
                            ContentUnavailableView("暂无小店商品", systemImage: "bag")
                        } else {
                            List(goods) { item in
                                HStack(spacing: 10) {
                                    BiliCachedImage(urlString: item.cover, contentMode: .fill, variant: .thumbnail) {
                                        Color.secondary.opacity(0.15)
                                    }
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title).biliFont(.rowTitle).lineLimit(1)
                                        if !item.priceDesc.isEmpty {
                                            Text(item.priceDesc).biliFont(.metric).foregroundStyle(BiliPalette.biliPink)
                                        }
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: 500)
        .task(id: selectedTab) { await loadCurrent() }
        .sheet(item: $activeAudio) { track in
            AudioPlayerSheetView(client: client, auid: track.auid, initialTrack: track)
        }
    }

    private func loadCurrent() async {
        isLoading = true
        defer { isLoading = false }
        switch selectedTab {
        case .audio:
            audios = (try? await AudioZoneService(client: client).fetchSpaceAudios(mid: mid)) ?? []
        case .comic:
            comics = (try? await SpaceM27Service(client: client).fetchSpaceComics(mid: mid)) ?? []
        case .shop:
            goods = (try? await SpaceM27Service(client: client).fetchSpaceShopGoods(mid: mid)) ?? []
        }
    }
}

// MARK: - M27 收藏夹拖拽排序与编辑整理弹窗

struct FavFolderOrganizerSheetView: View {
    let client: BiliClient
    @State var folders: [FavFolder]
    @Binding var defaultQuickFavFolderId: Int64
    let toastCenter: BiliToastCenter
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editingFolder: FavFolder?
    @State private var editTitle = ""
    @State private var editIntro = ""
    @State private var editPublic = true
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "整理收藏夹", subtitle: "拖动排序 · 编辑名称 · 设为默认快速收藏夹") {
                dismiss()
            }
            Divider()
            List {
                ForEach(folders) { folder in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(folder.title).biliFont(.rowTitle)
                                if defaultQuickFavFolderId == folder.id {
                                    Text("默认快收")
                                        .biliFont(.badge)
                                        .foregroundStyle(BiliPalette.biliPink)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(BiliPalette.biliPinkSoft, in: Capsule())
                                }
                            }
                            Text("\(folder.mediaCount) 个视频")
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("设为快收") {
                            defaultQuickFavFolderId = folder.id
                            toastCenter.show("已设为默认快速收藏夹：\(folder.title)", systemImage: "star.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("编辑") {
                            editingFolder = folder
                            editTitle = folder.title
                            editIntro = ""
                            editPublic = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 3)
                }
                .onMove { from, to in
                    folders.move(fromOffsets: from, toOffset: to)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .biliGlassButton()
                Button {
                    Task { await saveOrder() }
                } label: {
                    if isSaving { ProgressView().controlSize(.small) } else { Text("保存排序") }
                }
                .biliGlassButton(prominent: true)
                .disabled(isSaving)
            }
            .padding(14)
        }
        .frame(width: 520, height: 480)
        .sheet(item: $editingFolder) { folder in
            VStack(spacing: 0) {
                BiliSheetHeader(title: "编辑收藏夹") { editingFolder = nil }
                Divider()
                Form {
                    TextField("收藏夹名称", text: $editTitle)
                    TextField("简介", text: $editIntro)
                    Toggle("公开收藏夹", isOn: $editPublic)
                }
                .formStyle(.grouped)
                Divider()
                HStack {
                    Spacer()
                    Button("保存") {
                        Task {
                            do {
                                try await FavM27Service(client: client).editFavFolder(
                                    mediaId: folder.id,
                                    title: editTitle,
                                    intro: editIntro,
                                    isPublic: editPublic
                                )
                                toastCenter.show("收藏夹已更新", systemImage: "checkmark.circle.fill")
                                editingFolder = nil
                                onSaved()
                            } catch {
                                toastCenter.show("更新失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
                            }
                        }
                    }
                    .biliGlassButton(prominent: true)
                }
                .padding(14)
            }
            .frame(width: 380, height: 280)
        }
    }

    private func saveOrder() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await FavM27Service(client: client).sortFavFolders(sortedIds: folders.map(\.id))
            toastCenter.show("收藏夹顺序已同步", systemImage: "arrow.up.arrow.down")
            onSaved()
            dismiss()
        } catch {
            toastCenter.show("保存排序失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
        }
    }
}

// MARK: - M27 直播间全屏 SuperChat 悬浮层

extension Color {
    init(liveHex hex: String, fallback: Color = Color(red: 0.16, green: 0.38, blue: 0.70)) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            self = fallback
            return
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self = Color(red: r, green: g, blue: b)
    }
}

struct LiveFullscreenSuperChatOverlay: View {
    let superChats: [LiveSuperChatItem]
    let scale: Double
    let opacity: Double

    var body: some View {
        let activeItems = superChats.filter { !$0.isExpired() }
        if !activeItems.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(activeItems.prefix(4)) { sc in
                    let accent = Color(liveHex: sc.backgroundColorHex)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if !sc.face.isEmpty {
                                BiliAvatarView(urlString: sc.face, size: 18)
                            }
                            Text(sc.uname)
                                .biliFont(.controlLabel)
                                .fontWeight(.semibold)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let remaining = sc.remainingSeconds(), remaining > 0 {
                                Text("\(remaining)s")
                                    .biliFont(.badge)
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            Text("¥\(sc.price)")
                                .biliFont(.badge)
                                .fontWeight(.bold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.85), in: Capsule())
                        }
                        Text(sc.message)
                            .biliFont(.meta)
                            .foregroundStyle(.white.opacity(0.95))
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(accent.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(accent.opacity(0.6), lineWidth: 0.8)
                    )
                    .biliGlass(.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous), dimming: 0.24)
                }
            }
            .frame(width: 272)
            .scaleEffect(scale, anchor: .bottomLeading)
            .opacity(opacity)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - M28 CDN 节点测速原生 Table 弹窗

struct CDNSpeedTestSheetView: View {
    @Binding var selectedCDNHost: String
    @Environment(\.dismiss) private var dismiss

    @State private var results: [CDNSpeedTestResult] = CDNSpeedTestService.defaultNodes.map {
        CDNSpeedTestResult(name: $0.name, host: $0.host)
    }
    @State private var isTesting = false

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "CDN 节点测速", subtitle: "并发探测 B 站常用节点响应延迟") {
                dismiss()
            }
            Divider()
            Table(results) {
                TableColumn("节点名称", value: \.name)
                TableColumn("主机地址", value: \.host)
                TableColumn("延迟") { row in
                    Text(row.latencyMs.map { "\($0) ms" } ?? "—")
                        .biliFont(.metric)
                }
                .width(72)
                TableColumn("状态", value: \.status)
                    .width(120)
                TableColumn("操作") { row in
                    Button("选用") {
                        selectedCDNHost = row.host
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .width(64)
            }
            .frame(minHeight: 240)
            Divider()
            HStack {
                if !selectedCDNHost.isEmpty {
                    Text("当前直播/自定义节点：\(selectedCDNHost)")
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    Task { await runTests() }
                } label: {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("开始测速", systemImage: "speedometer")
                    }
                }
                .biliGlassButton(prominent: true)
                .disabled(isTesting)
            }
            .padding(14)
        }
        .frame(width: 680, height: 420)
    }

    private func runTests() async {
        isTesting = true
        defer { isTesting = false }
        let service = CDNSpeedTestService()
        var updated: [CDNSpeedTestResult] = []
        for node in CDNSpeedTestService.defaultNodes {
            let res = await service.testNode(name: node.name, host: node.host)
            updated.append(res)
            results = updated + CDNSpeedTestService.defaultNodes.dropFirst(updated.count).map {
                CDNSpeedTestResult(name: $0.name, host: $0.host, status: "排队中…")
            }
        }
    }
}

// MARK: - M28 侧边栏 Tab 自定义排序与显隐弹窗

struct SidebarOrderEditorSheetView: View {
    @Binding var orderedRawValues: [String]
    @Binding var hiddenRawValues: Set<String>
    let allItems: [(id: String, title: String, icon: String)]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "自定义侧边栏排序与显隐", subtitle: "拖动调整顺序，关闭开关即可隐藏") {
                dismiss()
            }
            Divider()
            List {
                ForEach(orderedRawValues, id: \.self) { raw in
                    if let meta = allItems.first(where: { $0.id == raw }) {
                        HStack(spacing: 10) {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.tertiary)
                            Image(systemName: meta.icon)
                                .frame(width: 18)
                                .foregroundStyle(BiliPalette.biliPink)
                            Text(meta.title).biliFont(.rowTitle)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { !hiddenRawValues.contains(raw) },
                                set: { visible in
                                    if visible { hiddenRawValues.remove(raw) }
                                    else if orderedRawValues.count - hiddenRawValues.count > 1 {
                                        hiddenRawValues.insert(raw)
                                    }
                                }
                            ))
                            .labelsHidden()
                        }
                    }
                }
                .onMove { from, to in
                    orderedRawValues.move(fromOffsets: from, toOffset: to)
                }
            }
            Divider()
            HStack {
                Button("恢复默认") {
                    orderedRawValues = allItems.map(\.id)
                    hiddenRawValues = []
                }
                .biliGlassButton()
                Spacer()
                Button("完成") { dismiss() }
                    .biliGlassButton(prominent: true)
            }
            .padding(14)
        }
        .frame(width: 420, height: 480)
    }
}

// MARK: - M28 Live Photo 动态预览组件

struct LivePhotoPreviewView: View {
    let staticImageURL: String
    let liveVideoURL: String

    @State private var playMotion = true
    @State private var player: AVPlayer?
    @State private var endObserver: NSObjectProtocol?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if playMotion, let player {
                LivePhotoAVPlayerLayerView(player: player)
            } else {
                BiliCachedImage(urlString: staticImageURL, contentMode: .fit, variant: .preview) {
                    ProgressView()
                }
            }

            Button {
                playMotion.toggle()
                if playMotion { player?.play() } else { player?.pause() }
            } label: {
                Label(playMotion ? "LIVE" : "静态", systemImage: "livephoto")
                    .biliFont(.badge)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .biliGlass(.clear, in: Capsule(), interactive: true, dimming: 0.3)
            .padding(10)
        }
        .onAppear {
            guard let url = URL(string: liveVideoURL) else { return }
            let avPlayer = AVPlayer(url: url)
            avPlayer.isMuted = true
            avPlayer.actionAtItemEnd = .none
            if let existing = endObserver {
                NotificationCenter.default.removeObserver(existing)
            }
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: avPlayer.currentItem,
                queue: .main
            ) { _ in
                avPlayer.seek(to: .zero)
                avPlayer.play()
            }
            player = avPlayer
            if playMotion { avPlayer.play() }
        }
        .onDisappear {
            if let observer = endObserver {
                NotificationCenter.default.removeObserver(observer)
                endObserver = nil
            }
            player?.pause()
            player = nil
        }
    }
}

private struct LivePhotoAVPlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.wantsLayer = true
        view.layer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView.layer as? AVPlayerLayer)?.player = player
    }
}

// MARK: - M28 菜单栏托盘菜单（MenuBarExtra）

struct BiliMenuBarExtraContent: View {
    let onShowMainWindow: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        Button("显示 BiliMac 主窗口") {
            NSApp.activate(ignoringOtherApps: true)
            onShowMainWindow()
        }
        Button("偏好设置…") {
            NSApp.activate(ignoringOtherApps: true)
            onOpenSettings()
        }
        Divider()
        Button("退出 BiliMac") {
            NSApp.terminate(nil)
        }
    }
}
