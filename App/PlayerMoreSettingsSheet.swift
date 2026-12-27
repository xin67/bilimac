import AppKit
import SwiftUI
import BiliAPI
import BiliDesign
import BiliMedia

struct PlayerMoreSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: VideoDetailViewModel
    @State private var isPresentingReportVideo = false

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "更多设置") {
                dismiss()
            }

            Divider().opacity(0.4)

            ScrollView {
                VStack(spacing: 14) {
                    quickActionsGroup
                    videoTransformAndNetworkGroup
                    playbackParametersGroup
                    danmakuSubtitleAndInfoGroup
                }
                .padding(16)
            }
            .biliScrollEdgeEffect(.soft)
        }
        .frame(width: 448, height: 640)
    }

    // MARK: - Group 1: 快捷操作

    private var quickActionsGroup: some View {
        BiliPanelGroup("快捷操作 · 点击图钉固定到播放器") {
            pinnableActionRow(actionType: .watchLater, icon: "clock", iconColor: .orange, title: "添加至「稍后再看」") {
                dismiss()
                Task { await viewModel.addToWatchLater() }
            }
            BiliPanelDivider()
            pinnableActionRow(actionType: .notes, icon: "note.text", iconColor: .blue, title: "记笔记 / 查看笔记") {
                dismiss()
                viewModel.isPresentingNotesSheet = true
            }
            BiliPanelDivider()
            pinnableActionRow(actionType: .offlineDownload, icon: "arrow.down.to.line.compact", iconColor: .green, title: "离线缓存") {
                dismiss()
                viewModel.enqueueOfflineDownload()
            }
            BiliPanelDivider()
            pinnableActionRow(actionType: .saveCover, icon: "photo", iconColor: .pink, title: "查看 / 保存封面") {
                dismiss()
                viewModel.isPresentingCoverPreview = true
            }
            BiliPanelDivider()
            BiliSheetActionRow(
                icon: "photo.on.rectangle.angled",
                iconColor: .pink,
                title: "截取导出 GIF",
                subtitle: "从当前时间点截取动图并保存到桌面"
            ) {
                dismiss()
                viewModel.isPresentingGifExport = true
            }
            BiliPanelDivider()
            HStack(spacing: 4) {
                BiliSheetMenuRow(
                    icon: "hourglass",
                    iconColor: .purple,
                    title: "定时关闭",
                    currentValue: viewModel.sleepTimerRemainingText ?? "已关闭"
                ) {
                    Button("关闭定时") { viewModel.setSleepTimer(minutes: nil) }
                    Divider()
                    Button("15 分钟后暂停") { viewModel.setSleepTimer(minutes: 15) }
                    Button("30 分钟后暂停") { viewModel.setSleepTimer(minutes: 30) }
                    Button("45 分钟后暂停") { viewModel.setSleepTimer(minutes: 45) }
                    Button("60 分钟后暂停") { viewModel.setSleepTimer(minutes: 60) }
                }
                pinToggleButton(for: .sleepTimer)
                    .padding(.trailing, 8)
            }
            BiliPanelDivider()
            pinnableActionRow(actionType: .playURL, icon: "link", iconColor: .teal, title: "播放地址") {
                dismiss()
                viewModel.isPresentingPlayURLSheet = true
            }
            BiliPanelDivider()
            pinnableActionRow(actionType: .reload, icon: "arrow.clockwise", iconColor: .indigo, title: "重载视频") {
                dismiss()
                viewModel.reloadCurrentStream()
            }
        }
    }

    private func pinnableActionRow(
        actionType: PlayerQuickAction,
        icon: String,
        iconColor: Color,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            BiliSheetActionRow(
                icon: icon,
                iconColor: iconColor,
                title: title,
                showChevron: false,
                action: action
            )
            pinToggleButton(for: actionType)
                .padding(.trailing, 10)
        }
    }

    private func pinToggleButton(for actionType: PlayerQuickAction) -> some View {
        let isPinned = viewModel.settings.isPlayerQuickActionPinned(actionType)
        return Button {
            viewModel.settings.togglePlayerQuickAction(actionType)
            let nowPinned = viewModel.settings.isPlayerQuickActionPinned(actionType)
            viewModel.toastCenter.show(
                nowPinned ? "已固定「\(actionType.title)」到播放器" : "已从播放器移除「\(actionType.title)」",
                systemImage: nowPinned ? "pin.fill" : "pin.slash"
            )
        } label: {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isPinned ? Color.biliThemeAccent : Color.secondary.opacity(0.65))
                .frame(width: 24, height: 24)
                .background(
                    isPinned ? Color.biliThemeAccent.opacity(0.14) : Color.clear,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isPinned ? "从播放器顶栏取消固定" : "固定到播放器顶栏")
        .accessibilityLabel(isPinned ? "取消固定\(actionType.title)" : "固定\(actionType.title)到播放器")
    }

    // MARK: - Group 2: 画面与线路

    private var videoTransformAndNetworkGroup: some View {
        VStack(spacing: 10) {
            BiliPanelGroup("画面与线路") {
                BiliSheetMenuRow(
                    icon: "sparkles.tv",
                    iconColor: .purple,
                    title: "超分辨率",
                    currentValue: viewModel.superResolutionMode.displayName
                ) {
                    ForEach(SuperResolutionMode.allCases) { mode in
                        Button {
                            viewModel.selectSuperResolution(mode)
                        } label: {
                            if viewModel.superResolutionMode == mode {
                                Label(mode.displayName, systemImage: "checkmark")
                            } else {
                                Text(mode.displayName)
                            }
                        }
                    }
                }
                BiliPanelDivider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.orange)
                            .frame(width: 20)
                        Text("画面亮度")
                            .biliFont(.controlLabel)
                        Spacer()
                        let pct = Int((viewModel.videoBrightness * 100).rounded())
                        Text(pct == 0 ? "默认" : "\(pct > 0 ? "+" : "")\(pct)%")
                            .biliFont(.metric)
                            .foregroundStyle(pct == 0 ? .secondary : .primary)
                        if pct != 0 {
                            Button("重置") {
                                viewModel.resetVideoBrightness()
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .foregroundStyle(Color.biliThemeAccent)
                        }
                    }
                    Slider(
                        value: Binding(
                            get: { viewModel.videoBrightness },
                            set: { viewModel.setVideoBrightness($0, showToast: false) }
                        ),
                        in: -0.5...0.5,
                        step: 0.05
                    )
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                BiliPanelDivider()
                BiliSheetMenuRow(
                    icon: "icloud.and.arrow.down",
                    iconColor: .cyan,
                    title: "CDN 设置",
                    subtitle: "无法播放或卡顿时切换线路",
                    currentValue: viewModel.cdnPreference.displayName
                ) {
                    ForEach(VideoCDNPreference.allCases) { cdn in
                        Button {
                            viewModel.selectCDNPreference(cdn)
                        } label: {
                            if viewModel.cdnPreference == cdn {
                                Label(cdn.displayName, systemImage: "checkmark")
                            } else {
                                Text(cdn.displayName)
                            }
                        }
                    }
                }
            }

            // Evenly distributed 5-tile quick transform bar with inline pin toggle
            HStack(spacing: 8) {
                transformTileButton(
                    actionType: .rotateLeft,
                    icon: "rotate.left",
                    title: "左旋",
                    isActive: false
                ) {
                    viewModel.rotateVideo(by: -90)
                }

                transformTileButton(
                    actionType: .rotateRight,
                    icon: "rotate.right",
                    title: "右旋",
                    isActive: false
                ) {
                    viewModel.rotateVideo(by: 90)
                }

                transformTileButton(
                    actionType: .flipHorizontal,
                    icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                    title: "左右翻转",
                    isActive: viewModel.flipHorizontal
                ) {
                    viewModel.flipHorizontal.toggle()
                }

                transformTileButton(
                    actionType: .flipVertical,
                    icon: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                    title: "上下翻转",
                    isActive: viewModel.flipVertical
                ) {
                    viewModel.flipVertical.toggle()
                }

                transformTileButton(
                    actionType: .audioOnly,
                    icon: "headphones",
                    title: "听视频",
                    isActive: viewModel.isAudioOnlyMode
                ) {
                    viewModel.toggleAudioOnlyMode()
                }
            }
        }
    }

    private func transformTileButton(
        actionType: PlayerQuickAction,
        icon: String,
        title: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isPinned = viewModel.settings.isPlayerQuickActionPinned(actionType)
        return ZStack(alignment: .topTrailing) {
            Button(action: action) {
                VStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                        .symbolEffect(.bounce, value: isActive)
                    Text(title)
                        .biliFont(.meta)
                        .fontWeight(isActive ? .semibold : .regular)
                        .lineLimit(1)
                }
                .foregroundStyle(isActive ? Color.biliThemeAccent : Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    isActive ? Color.biliThemeAccent.opacity(0.16) : Color(nsColor: .controlBackgroundColor).opacity(0.62),
                    in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                        .strokeBorder(
                            isActive ? Color.biliThemeAccent.opacity(0.45) : BiliPalette.hairline,
                            lineWidth: 0.75
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                viewModel.settings.togglePlayerQuickAction(actionType)
                let nowPinned = viewModel.settings.isPlayerQuickActionPinned(actionType)
                viewModel.toastCenter.show(
                    nowPinned ? "已固定「\(actionType.title)」到播放器" : "已从播放器移除「\(actionType.title)」",
                    systemImage: nowPinned ? "pin.fill" : "pin.slash"
                )
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isPinned ? Color.biliThemeAccent : Color.secondary.opacity(0.55))
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(2)
            .help(isPinned ? "从播放器顶栏取消固定" : "固定到播放器顶栏")
        }
    }

    // MARK: - Group 3: 播放参数

    private var playbackParametersGroup: some View {
        let currentQualityLabel = viewModel.qualityOptions
            .first(where: { $0.qn == viewModel.selectedQuality })?.label ?? "自动"

        return BiliPanelGroup("播放参数") {
            BiliSheetMenuRow(
                icon: "play.circle",
                iconColor: .blue,
                title: "选择画质",
                currentValue: viewModel.preferredQuality == AppSettings.autoQualityQN
                    ? "自动（\(currentQualityLabel)）"
                    : currentQualityLabel
            ) {
                Button {
                    viewModel.selectQuality(AppSettings.autoQualityQN)
                } label: {
                    if viewModel.preferredQuality == AppSettings.autoQualityQN {
                        Label("自动（杜比 > HDR > 最高）", systemImage: "checkmark")
                    } else {
                        Text("自动（杜比 > HDR > 最高）")
                    }
                }

                Divider()

                ForEach(viewModel.qualityOptions) { option in
                    Button {
                        viewModel.selectQuality(option.qn)
                    } label: {
                        if viewModel.preferredQuality != AppSettings.autoQualityQN && option.qn == viewModel.selectedQuality {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
                    }
                }
            }
            BiliPanelDivider()
            BiliSheetMenuRow(
                icon: "opticaldisc",
                iconColor: .pink,
                title: "选择音质",
                currentValue: viewModel.selectedAudioQuality.displayName
            ) {
                ForEach(AudioQualityPreference.allCases) { audio in
                    Button {
                        viewModel.selectAudioQuality(audio)
                    } label: {
                        if audio == viewModel.selectedAudioQuality {
                            Label(audio.displayName, systemImage: "checkmark")
                        } else {
                            Text(audio.displayName)
                        }
                    }
                }
            }
            BiliPanelDivider()
            BiliSheetMenuRow(
                icon: "cpu",
                iconColor: .teal,
                title: "解码格式",
                currentValue: viewModel.selectedCodec.displayName
            ) {
                ForEach(VideoCodecPreference.allCases) { codec in
                    Button {
                        viewModel.selectCodec(codec)
                    } label: {
                        if codec == viewModel.selectedCodec {
                            Label(codec.displayName, systemImage: "checkmark")
                        } else {
                            Text(codec.displayName)
                        }
                    }
                }
            }
            BiliPanelDivider()
            BiliSheetMenuRow(
                icon: "repeat",
                iconColor: .green,
                title: "播放顺序",
                currentValue: viewModel.playRepeatMode.displayName
            ) {
                ForEach(PlayRepeatMode.allCases) { mode in
                    Button {
                        viewModel.selectPlayRepeatMode(mode)
                    } label: {
                        if viewModel.playRepeatMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Group 4: 弹幕、字幕与信息

    private var danmakuSubtitleAndInfoGroup: some View {
        BiliPanelGroup("弹幕、字幕与信息") {
            BiliSheetActionRow(
                icon: "captions.bubble",
                iconColor: .blue,
                title: "弹幕列表",
                valueText: viewModel.loadedDanmakuSnapshot.isEmpty ? nil : "\(viewModel.loadedDanmakuSnapshot.count) 条"
            ) {
                dismiss()
                viewModel.isPresentingDanmakuList = true
            }
            BiliPanelDivider()
            BiliSheetActionRow(icon: "slider.horizontal.3", iconColor: .indigo, title: "弹幕设置") {
                dismiss()
                viewModel.isPresentingDanmakuSettings = true
            }
            BiliPanelDivider()
            BiliSheetActionRow(
                icon: "captions.bubble.fill",
                iconColor: .orange,
                title: "字幕设置",
                valueText: viewModel.selectedSubtitleTrack?.lanDoc ?? "未开启"
            ) {
                dismiss()
                viewModel.isPresentingSubtitleSettings = true
            }
            BiliPanelDivider()
            BiliSheetActionRow(
                icon: "doc.badge.plus",
                iconColor: .mint,
                title: "加载字幕",
                subtitle: "支持本地 .srt / .vtt / .json 文件"
            ) {
                dismiss()
                viewModel.loadLocalSubtitleFile()
            }
            BiliPanelDivider()
            BiliSheetActionRow(icon: "info.circle", iconColor: .secondary, title: "播放信息") {
                dismiss()
                viewModel.isPresentingPlaybackInfo = true
            }
            BiliPanelDivider()
            BiliSheetActionRow(icon: "exclamationmark.circle", title: "举报视频", isDestructive: true) {
                isPresentingReportVideo = true
            }
        }
        .sheet(isPresented: $isPresentingReportVideo) {
            BiliContentReportSheetView(
                client: viewModel.client,
                target: .video(
                    aid: viewModel.detail?.aid ?? viewModel.seedItem.aid,
                    title: viewModel.detail?.title ?? viewModel.seedItem.title
                ),
                onOpenWebFallback: {
                    dismiss()
                    viewModel.openReportInBrowser()
                },
                onSubmitted: { msg in
                    viewModel.toastCenter.show(msg, systemImage: "flag.fill")
                    dismiss()
                }
            )
        }
    }
}

// MARK: - Sub-sheets for More Settings

struct PlayerDanmakuSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: VideoDetailViewModel

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "弹幕设置") { dismiss() }
            Divider().opacity(0.4)

            Form {
                Section("显示控制") {
                    Toggle("开启弹幕", isOn: Binding(
                        get: { viewModel.isDanmakuEnabled },
                        set: { _ in viewModel.toggleDanmaku() }
                    ))
                    BiliSliderRow(title: "不透明度", value: $viewModel.settings.danmakuOpacity, range: 0.2...1.0, step: 0.05) {
                        "\(Int($0 * 100))%"
                    }
                    BiliSliderRow(title: "字体缩放", value: $viewModel.settings.danmakuFontScale, range: 0.7...1.5, step: 0.05) {
                        "\(Int($0 * 100))%"
                    }
                    BiliSliderRow(title: "全屏字体缩放", value: $viewModel.settings.danmakuFullscreenFontScale, range: 0.7...2.0, step: 0.05) {
                        "\(Int($0 * 100))%"
                    }
                    BiliSliderRow(title: "弹幕速度", value: $viewModel.settings.danmakuSpeed, range: 0.6...1.6, step: 0.1) {
                        String(format: "%.1fx", $0)
                    }
                    BiliSliderRow(title: "显示区域", value: $viewModel.settings.danmakuAreaRatio, range: 0.25...1.0, step: 0.05) {
                        "\(Int($0 * 100))%"
                    }
                }

                Section("交互、类型屏蔽与蒙版") {
                    Toggle("允许点击画面弹幕（点赞 / 复制 / 屏蔽 / 举报）", isOn: $viewModel.settings.danmakuClickable)
                    Toggle("智能防挡弹幕蒙版（人像避让）", isOn: $viewModel.settings.danmakuMaskEnabled)
                    Text("当前状态：\(viewModel.danmakuMaskController.statusDescription)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("屏蔽滚动弹幕", isOn: $viewModel.settings.danmakuBlockScroll)
                    Toggle("屏蔽顶部弹幕", isOn: $viewModel.settings.danmakuBlockTop)
                    Toggle("屏蔽底部弹幕", isOn: $viewModel.settings.danmakuBlockBottom)
                    Toggle("屏蔽彩色弹幕", isOn: $viewModel.settings.danmakuBlockColorful)
                    Toggle("合并重复弹幕", isOn: $viewModel.settings.danmakuMergeDuplicate)
                }

                Section("屏蔽词") {
                    Button {
                        dismiss()
                        viewModel.isPresentingDanmakuBlocklist = true
                    } label: {
                        HStack {
                            Label("管理弹幕屏蔽词", systemImage: "line.3.horizontal.decrease.circle")
                            Spacer()
                            Text("\(viewModel.settings.danmakuBlockedKeywords.count) 条")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(width: 440, height: 500)
    }
}

struct PlayerSubtitleSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: VideoDetailViewModel

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "字幕设置") { dismiss() }
            Divider().opacity(0.4)

            Form {
                Section("字幕轨道") {
                    Picker("当前字幕", selection: Binding(
                        get: { viewModel.selectedSubtitleTrack?.id ?? "" },
                        set: { newID in
                            let match = viewModel.subtitleTracks.first(where: { $0.id == newID })
                            viewModel.selectSubtitleTrack(match)
                        }
                    )) {
                        Text("关闭字幕").tag("")
                        ForEach(viewModel.subtitleTracks) { track in
                            Text(track.lanDoc).tag(track.id)
                        }
                    }

                    Toggle("双语字幕显示", isOn: Binding(
                        get: { viewModel.settings.subtitleBilingualEnabled },
                        set: { viewModel.setSubtitleBilingualEnabled($0) }
                    ))

                    if viewModel.settings.subtitleBilingualEnabled && viewModel.subtitleTracks.count > 1 {
                        Picker("第二语言副字幕", selection: Binding(
                            get: { viewModel.secondarySubtitleTrack?.id ?? "" },
                            set: { newID in
                                let match = viewModel.subtitleTracks.first(where: { $0.id == newID })
                                viewModel.selectSecondarySubtitleTrack(match)
                            }
                        )) {
                            Text("自动 / 无").tag("")
                            ForEach(viewModel.subtitleTracks) { track in
                                Text(track.lanDoc).tag(track.id)
                            }
                        }
                    }

                    Button {
                        dismiss()
                        viewModel.loadLocalSubtitleFile()
                    } label: {
                        Label("加载本地字幕 (.srt / .vtt / .json)", systemImage: "doc.badge.plus")
                    }
                }

                Section("样式调节") {
                    BiliSliderRow(title: "字体大小", value: $viewModel.settings.subtitleFontScale, range: 0.6...2.0, step: 0.05) {
                        "\(Int($0 * 100))%"
                    }
                    BiliSliderRow(title: "背景不透明度", value: $viewModel.settings.subtitleBgOpacity, range: 0.0...1.0, step: 0.05) {
                        "\(Int($0 * 100))%"
                    }
                    BiliSliderRow(title: "底部边距", value: $viewModel.settings.subtitleBottomPadding, range: 8...120, step: 4) {
                        "\(Int($0)) pt"
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(width: 440, height: 400)
    }
}

struct PlayerDanmakuListSheet: View {
    @Environment(\.dismiss) private var dismiss
    let viewModel: VideoDetailViewModel
    @State private var searchText = ""
    @State private var selectedEntry: DanmakuEntry? = nil

    private var filteredEntries: [DanmakuEntry] {
        let all = viewModel.loadedDanmakuSnapshot
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return all }
        return all.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "弹幕列表", subtitle: "已加载 \(filteredEntries.count) 条") { dismiss() }
            Divider().opacity(0.4)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索已加载的弹幕…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(BiliPalette.subtleFill, in: Capsule())
            .padding(12)

            Divider().opacity(0.4)

            if filteredEntries.isEmpty {
                ContentUnavailableView("暂无匹配的弹幕", systemImage: "captions.bubble")
            } else {
                List(filteredEntries.prefix(300)) { entry in
                    HStack(spacing: 10) {
                        Text(BiliDurationParser.format(Int(entry.time.rounded())))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 46, alignment: .leading)
                        Text(entry.text)
                            .font(.callout)
                            .lineLimit(2)
                        Spacer()
                        Button {
                            selectedEntry = entry
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("点赞 / 复制 / 屏蔽 / 举报该弹幕")
                        .popover(isPresented: Binding(
                            get: { selectedEntry?.id == entry.id },
                            set: { if !$0 { selectedEntry = nil } }
                        )) {
                            ClickableDanmakuPopoverView(
                                cid: viewModel.selectedPage?.cid ?? viewModel.detail?.cid ?? viewModel.seedItem.cid,
                                dmid: entry.id,
                                text: entry.text,
                                client: viewModel.client,
                                onBlockKeyword: { kw in
                                    if !viewModel.settings.danmakuBlockedKeywords.contains(kw) {
                                        viewModel.settings.danmakuBlockedKeywords.append(kw)
                                    }
                                },
                                toastCenter: viewModel.toastCenter
                            )
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .frame(width: 460, height: 520)
    }
}

struct PlayerInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let viewModel: VideoDetailViewModel

    private var rows: [(String, String)] {
        [
            ("视频 BVID / CID", "\(viewModel.detail?.bvid ?? viewModel.seedItem.bvid) / \(viewModel.selectedPage?.cid ?? viewModel.detail?.cid ?? 0)"),
            ("分辨率与编码", viewModel.activeCodecSummary.isEmpty ? "未知" : viewModel.activeCodecSummary),
            ("当前流信息", viewModel.activeStreamBadge.isEmpty ? "未知" : viewModel.activeStreamBadge),
            ("播放内核", viewModel.selectedEngineKind == .mpv ? "libmpv" : "AVPlayer (硬件加速)"),
            ("CDN 策略", viewModel.cdnPreference.displayName),
            ("音质偏好", viewModel.selectedAudioQuality.displayName),
            ("播放倍速", String(format: "%.2fx", viewModel.playbackRate)),
            ("音量", "\(Int((viewModel.currentVolume * 100).rounded()))%"),
            ("旋转 / 翻转", "\(Int(viewModel.videoRotationDegrees))° · 水平:\(viewModel.flipHorizontal ? "开" : "关") · 垂直:\(viewModel.flipVertical ? "开" : "关")"),
            ("空降助手片段", "\(viewModel.sponsorSegments.count) 个"),
            ("弹幕防挡蒙版", viewModel.danmakuMaskController.statusDescription),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "播放信息") { dismiss() }
            Divider().opacity(0.4)

            Form {
                Section("实时流媒体参数") {
                    ForEach(rows, id: \.0) { label, value in
                        HStack {
                            Text(label)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(value)
                                .biliFont(.metric)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(width: 460, height: 420)
    }
}

struct PlayURLInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let viewModel: VideoDetailViewModel

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "播放地址") { dismiss() }
            Divider().opacity(0.4)

            Form {
                Section("视频流地址 (Video URL)") {
                    Text(viewModel.activeVideoURLString.isEmpty ? "尚未解析" : viewModel.activeVideoURLString)
                        .biliFont(.technicalCode)
                        .textSelection(.enabled)
                    Button("复制视频流地址") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(viewModel.activeVideoURLString, forType: .string)
                        viewModel.toastCenter.show("已复制视频流地址", systemImage: "doc.on.doc")
                    }
                    .disabled(viewModel.activeVideoURLString.isEmpty)
                }

                Section("音频流地址 (Audio URL)") {
                    Text(viewModel.activeAudioURLString.isEmpty ? "无独立音频流" : viewModel.activeAudioURLString)
                        .biliFont(.technicalCode)
                        .textSelection(.enabled)
                    Button("复制音频流地址") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(viewModel.activeAudioURLString, forType: .string)
                        viewModel.toastCenter.show("已复制音频流地址", systemImage: "doc.on.doc")
                    }
                    .disabled(viewModel.activeAudioURLString.isEmpty)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(width: 520, height: 360)
    }
}
