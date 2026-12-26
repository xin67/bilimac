import AppKit
import AVFoundation
import BiliAPI
import BiliDesign
import BiliMedia
import SwiftUI
import UniformTypeIdentifiers

// MARK: - M21 视频截取导出 GIF 弹窗（接入 AnimatedGifExporter.exportGIF）

struct GifExportSheetView: View {
    let asset: AVAsset?
    let currentTime: Double
    let duration: Double
    let videoTitle: String
    let toastCenter: BiliToastCenter

    @Environment(\.dismiss) private var dismiss
    @State private var startSeconds: Double
    @State private var clipDuration: Double = 3.0
    @State private var fps: Int = 10
    @State private var maxWidth: Double = 480
    @State private var isExporting = false
    @State private var errorMessage: String?

    init(
        asset: AVAsset?,
        currentTime: Double,
        duration: Double,
        videoTitle: String,
        toastCenter: BiliToastCenter
    ) {
        self.asset = asset
        self.currentTime = currentTime
        self.duration = max(1, duration)
        self.videoTitle = videoTitle
        self.toastCenter = toastCenter
        _startSeconds = State(initialValue: max(0, min(currentTime, max(0, duration - 1))))
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "截取视频导出 GIF", subtitle: videoTitle) {
                dismiss()
            }
            Divider()
            Form {
                Section("截取范围") {
                    BiliSliderRow(
                        title: "起始时间",
                        value: $startSeconds,
                        range: 0...max(1, duration - 0.5),
                        step: 0.5
                    ) { val in
                        String(format: "%.1fs", val)
                    }
                    BiliSliderRow(
                        title: "截取时长",
                        value: $clipDuration,
                        range: 1...12,
                        step: 0.5
                    ) { val in
                        String(format: "%.1f 秒", val)
                    }
                }
                Section("导出参数") {
                    Picker("帧率 (FPS)", selection: $fps) {
                        Text("8 FPS").tag(8)
                        Text("10 FPS").tag(10)
                        Text("12 FPS").tag(12)
                        Text("15 FPS").tag(15)
                    }
                    .pickerStyle(.segmented)
                    BiliSliderRow(
                        title: "最大宽度",
                        value: $maxWidth,
                        range: 240...720,
                        step: 40
                    ) { val in
                        "\(Int(val)) px"
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .biliFont(.meta)
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Text(asset == nil ? "当前播放内核暂不支持直接抽帧（建议切换 AVPlayer）" : "保存位置：桌面")
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }
                    .biliGlassButton()
                Button {
                    Task { await exportToDesktop() }
                } label: {
                    if isExporting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("导出 GIF", systemImage: "photo.on.rectangle.angled")
                    }
                }
                .biliGlassButton(prominent: true)
                .disabled(asset == nil || isExporting)
            }
            .padding(14)
        }
        .frame(width: 440, height: 420)
    }

    private func exportToDesktop() async {
        guard let asset else { return }
        isExporting = true
        errorMessage = nil
        defer { isExporting = false }

        let safeName = videoTitle
            .replacingOccurrences(of: "/", with: "_")
            .prefix(24)
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let outURL = desktop.appendingPathComponent("BiliMac_\(safeName)_\(Int(startSeconds))s.gif")

        nonisolated(unsafe) let exportAsset = asset
        do {
            try await AnimatedGifExporter.exportGIF(
                asset: exportAsset,
                startSeconds: startSeconds,
                durationSeconds: clipDuration,
                fps: fps,
                maxWidth: CGFloat(maxWidth),
                outputURL: outURL
            )
            toastCenter.show("GIF 已导出到桌面：\(outURL.lastPathComponent)", systemImage: "sparkles")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - M22 实时在看人数胶囊 & 视频争议警告横幅

struct OnlineWatchingBadgeView: View {
    let info: OnlineWatchingInfo

    var body: some View {
        if !info.total.isEmpty {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6, height: 6)
                Text("\(info.total) 人正在看")
                    .biliFont(.badge)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(BiliPalette.subtleFill, in: Capsule())
        }
    }
}

struct VideoArgueBannerView: View {
    let argue: VideoArgueInfo

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 13))
            Text(argue.message)
                .biliFont(.meta)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: BiliRadius.cardInner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: BiliRadius.cardInner, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.7)
        }
    }
}

// MARK: - M22 互动视频分支选项浮层（Clear Glass）

struct InteractiveChoicesOverlayView: View {
    let edgeInfo: InteractiveEdgeInfo
    let onSelect: (InteractiveEdgeOption) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .foregroundStyle(BiliPalette.biliPink)
                Text(edgeInfo.title)
                    .biliFont(.sectionTitle)
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
            }

            BiliGlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(edgeInfo.choices) { choice in
                        Button {
                            onSelect(choice)
                        } label: {
                            Text(choice.title)
                                .biliFont(.controlLabel)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.plain)
                        .biliGlass(.clear, in: Capsule(), interactive: true, dimming: 0.25)
                    }
                }
            }
        }
        .padding(16)
        .biliGlass(.clear, in: RoundedRectangle(cornerRadius: BiliRadius.panel, style: .continuous), dimming: 0.35)
        .biliGlassTransition(.materialize)
        .frame(maxWidth: 520)
    }
}

// MARK: - M22 自定义倍速预设编辑器

struct CustomSpeedPresetsSheetView: View {
    @Binding var presets: [Double]
    @Environment(\.dismiss) private var dismiss
    @State private var newSpeedText = ""

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "自定义播放倍速列表", subtitle: "范围 0.25x – 5.0x") {
                dismiss()
            }
            Divider()
            Form {
                Section("添加倍速") {
                    HStack {
                        TextField("例如 1.35 或 2.5", text: $newSpeedText)
                            .textFieldStyle(.roundedBorder)
                        Button("添加") {
                            if let val = Double(newSpeedText.trimmingCharacters(in: .whitespaces)),
                               val >= 0.25, val <= 5.0 {
                                let rounded = (val * 100).rounded() / 100
                                if !presets.contains(rounded) {
                                    presets.append(rounded)
                                    presets.sort()
                                }
                                newSpeedText = ""
                            }
                        }
                        .biliGlassButton(prominent: true)
                    }
                }
                Section("当前预设（\(presets.count) 项）") {
                    ForEach(presets, id: \.self) { speed in
                        HStack {
                            Text(String(format: "%.2gx", speed))
                                .biliFont(.metric)
                            Spacer()
                            Button(role: .destructive) {
                                presets.removeAll { $0 == speed }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .disabled(presets.count <= 1)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("恢复默认") {
                    presets = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
                }
                .biliGlassButton()
                Spacer()
                Button("完成") { dismiss() }
                    .biliGlassButton(prominent: true)
            }
            .padding(14)
        }
        .frame(width: 380, height: 420)
    }
}

// MARK: - M23 点击弹幕交互菜单（点赞 / 复制 / 举报 / 屏蔽）

struct ClickableDanmakuPopoverView: View {
    private static let reportReasons: [(id: Int, label: String)] = [
        (1, "违法违禁"),
        (2, "色情低俗"),
        (3, "赌博诈骗"),
        (4, "人身攻击"),
        (5, "侵犯隐私"),
        (6, "垃圾广告"),
        (7, "引战"),
        (8, "剧透"),
        (9, "刷屏"),
        (10, "抢戏"),
        (11, "视频无关"),
        (12, "青少年不良信息"),
    ]

    let cid: Int64
    let dmid: Int64
    let text: String
    let client: BiliClient
    let onBlockKeyword: (String) -> Void
    let toastCenter: BiliToastCenter
    var isInitiallyLiked: Bool = false
    var onLikeChanged: ((Bool) -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var isBusy = false
    @State private var isLiked: Bool

    init(
        cid: Int64,
        dmid: Int64,
        text: String,
        client: BiliClient,
        onBlockKeyword: @escaping (String) -> Void,
        toastCenter: BiliToastCenter,
        isInitiallyLiked: Bool = false,
        onLikeChanged: ((Bool) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.cid = cid
        self.dmid = dmid
        self.text = text
        self.client = client
        self.onBlockKeyword = onBlockKeyword
        self.toastCenter = toastCenter
        self.isInitiallyLiked = isInitiallyLiked
        self.onLikeChanged = onLikeChanged
        self.onDismiss = onDismiss
        _isLiked = State(initialValue: isInitiallyLiked)
    }

    private func closeCard() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(text)
                    .biliFont(.rowTitle)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if onDismiss != nil {
                    Button {
                        closeCard()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("关闭")
                }
            }

            HStack(spacing: 6) {
                danmakuActionButton(
                    title: isLiked ? "已赞" : "点赞",
                    icon: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                    tint: isLiked ? Color.biliThemeAccent : .primary
                ) {
                    Task { await likeDanmaku() }
                }

                danmakuActionButton(title: "复制", icon: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    toastCenter.show("已复制弹幕内容", systemImage: "doc.on.doc")
                    closeCard()
                }

                danmakuActionButton(title: "屏蔽", icon: "nosign") {
                    onBlockKeyword(text)
                    toastCenter.show("已加入弹幕屏蔽词", systemImage: "hand.raised")
                    closeCard()
                }

                Menu {
                    ForEach(Self.reportReasons, id: \.id) { reason in
                        Button(reason.label) {
                            Task { await reportDanmaku(reason: reason.id, label: reason.label) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "flag")
                            .font(.system(size: 11, weight: .semibold))
                        Text("举报")
                            .biliFont(.controlLabel)
                            .lineLimit(1)
                    }
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(maxWidth: .infinity)
            }
            .disabled(isBusy)
        }
        .padding(12)
        .frame(width: 308)
    }

    private func danmakuActionButton(
        title: String,
        icon: String,
        tint: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .biliFont(.controlLabel)
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func likeDanmaku() async {
        isBusy = true
        defer { isBusy = false }
        let targetLike = !isLiked
        do {
            try await DanmakuCloudService(client: client).likeDanmaku(cid: cid, dmid: dmid, isLike: targetLike)
            isLiked = targetLike
            onLikeChanged?(targetLike)
            toastCenter.show(targetLike ? "已点赞该弹幕" : "已取消弹幕点赞", systemImage: targetLike ? "hand.thumbsup.fill" : "hand.thumbsup")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先扫码登录账号后再点赞弹幕", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("弹幕点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
        }
    }

    private func reportDanmaku(reason: Int, label: String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await DanmakuCloudService(client: client).reportDanmaku(cid: cid, dmid: dmid, reason: reason)
            toastCenter.show("已提交弹幕举报（\(label)）", systemImage: "flag.fill")
            closeCard()
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先扫码登录账号后再举报弹幕", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("弹幕举报失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
        }
    }
}

// MARK: - M23 双语/外挂字幕与拖拽边距叠加层

struct DraggableBilingualSubtitleView: View {
    let primaryText: String?
    let secondaryText: String?
    let fontScale: Double
    let bgOpacity: Double
    @Binding var bottomPadding: Double

    @State private var dragOffsetY: CGFloat = 0
    @State private var isDragging = false

    var body: some View {
        if let primaryText, !primaryText.isEmpty {
            VStack(spacing: 4) {
                if isDragging {
                    Text("底部边距 \(Int(max(12, min(220, bottomPadding - Double(dragOffsetY))))) pt")
                        .biliFont(.badge)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .biliGlass(.clear, in: Capsule(), dimming: 0.4)
                }
                VStack(spacing: 3) {
                    Text(primaryText)
                        .font(.system(size: CGFloat(18 * fontScale), weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if let secondaryText, !secondaryText.isEmpty {
                        Text(secondaryText)
                            .font(.system(size: CGFloat(14 * fontScale), weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    Color.black.opacity(bgOpacity),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            isDragging = true
                            dragOffsetY = value.translation.height
                        }
                        .onEnded { value in
                            let updated = max(12, min(220, bottomPadding - Double(value.translation.height)))
                            bottomPadding = updated
                            dragOffsetY = 0
                            isDragging = false
                        }
                )
            }
            .padding(.bottom, max(12, min(220, bottomPadding - Double(dragOffsetY))))
        }
    }
}

struct ExternalSubtitleImporterButton: View {
    let onImported: ([ExternalSubtitleCue], String) -> Void
    @State private var showImporter = false

    var body: some View {
        Button {
            showImporter = true
        } label: {
            Label("导入外挂字幕 (SRT/VTT/ASS)", systemImage: "doc.badge.plus")
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [
                UTType(filenameExtension: "srt") ?? .plainText,
                UTType(filenameExtension: "vtt") ?? .plainText,
                UTType(filenameExtension: "ass") ?? .plainText,
                .plainText,
            ],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let fileURL = urls.first {
                let accessed = fileURL.startAccessingSecurityScopedResource()
                defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }
                if let cues = try? ExternalSubtitleParser.parse(fileURL: fileURL), !cues.isEmpty {
                    onImported(cues, fileURL.lastPathComponent)
                }
            }
        }
    }
}
