import AppKit
import Security
import SwiftUI
import UniformTypeIdentifiers
import BiliAPI
import BiliDesign
import BiliMedia

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case appearance = "外观与角标"
    case privacy = "隐私设置"
    case recommend = "推荐流设置"
    case audioVideo = "音视频设置"
    case player = "播放器设置"
    case danmaku = "弹幕设置"
    case commentDynamic = "评论与动态"
    case sponsorBlock = "空降助手"
    case cacheAndOther = "其他与缓存"
    case webdav = "WebDAV 同步"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .appearance: return "paintbrush.fill"
        case .privacy: return "hand.raised.fill"
        case .recommend: return "sparkles"
        case .audioVideo: return "film.stack"
        case .player: return "play.rectangle.fill"
        case .danmaku: return "captions.bubble.fill"
        case .commentDynamic: return "text.bubble.fill"
        case .sponsorBlock: return "forward.end.alt.fill"
        case .cacheAndOther: return "internaldrive.fill"
        case .webdav: return "icloud.and.arrow.up.fill"
        }
    }

    var tileColor: Color {
        switch self {
        case .appearance: return BiliPalette.biliPink
        case .privacy: return .blue
        case .recommend: return .orange
        case .audioVideo: return .purple
        case .player: return .indigo
        case .danmaku: return .teal
        case .commentDynamic: return .green
        case .sponsorBlock: return .red
        case .cacheAndOther: return .gray
        case .webdav: return .cyan
        }
    }

    var subtitle: String {
        switch self {
        case .appearance: return "主题深浅色与侧边栏未读角标"
        case .privacy: return "UP 主黑名单管理、播放心跳与本地记录隐私"
        case .recommend: return "首页推荐过滤规则与标题关键词屏蔽"
        case .audioVideo: return "播放内核、硬件解码、画质音质与 CDN 线路"
        case .player: return "倍速、高能进度条、续播行为与字幕外观"
        case .danmaku: return "弹幕透明度、字体、轨道区域与屏蔽规则"
        case .commentDynamic: return "评论排序偏好、广告过滤与动态流净化"
        case .sponsorBlock: return "空降助手社区服务与广告片段自动跳过"
        case .cacheAndOther: return "分类磁盘缓存统计清理、AI 总结与搜索联想"
        case .webdav: return "通过 WebDAV 备份或恢复全部本地偏好设置"
        }
    }
}

struct SettingsView: View {
    @Bindable var settings: AppSettings
    var client: BiliClient? = nil

    @State private var selectedCategory: SettingsCategory = .appearance
    @State private var searchText = ""

    @State private var newFeedKeyword = ""
    @State private var newBlockedPartition = ""
    @State private var networkApplyStatus: String? = nil
    @State private var newCommentKeyword = ""
    @State private var newDanmakuKeyword = ""

    @State private var cacheStats: [CacheCategoryStats] = []
    @State private var isLoadingCache = false
    @State private var cacheStatusMessage: String?
    @State private var cachedGLSLShaderCount: Int? = nil
    @State private var glslScanNonce: Int = 0

    @State private var shutdownTimerService = ShutdownTimerService()
    @State private var isPresentingShutdownTimer = false
    @State private var isPresentingLogViewer = false
    @State private var isPresentingAbout = false
    @State private var isPresentingCDNSpeedTest = false
    @State private var isPresentingSidebarOrder = false
    @State private var isPresentingCustomSpeeds = false
    @State private var newDynamicKeyword = ""

    @AppStorage("bilimac.webdav.server") private var webdavServer = ""
    @AppStorage("bilimac.webdav.username") private var webdavUsername = ""
    @State private var webdavPassword = WebDAVPasswordKeychain.loadAndMigrateLegacy()
    @AppStorage("bilimac.webdav.filename") private var webdavFileName = "bilimac_settings.json"
    @State private var isSyncing = false
    @State private var syncStatusText: String?

    private let webdavService = WebDAVSyncService()

    private struct SearchEntry: Identifiable {
        let id: String
        let title: String
        let keywords: String
        let category: SettingsCategory
    }

    private let searchableEntries: [SearchEntry] = [
        SearchEntry(id: "appearance", title: "外观主题与深浅模式", keywords: "外观 深色 浅色 图标 主题 暗黑 dark light", category: .appearance),
        SearchEntry(id: "badges", title: "动态与消息未读角标样式与统计类型", keywords: "角标 红点 未读 动态 消息 私信 回复", category: .appearance),
        SearchEntry(id: "privacy", title: "黑名单管理（已拉黑 UP 主）", keywords: "黑名单 拉黑 屏蔽 up主 隐私", category: .privacy),
        SearchEntry(id: "recommend", title: "推荐流过滤（点赞率、最短时长、标题关键词）", keywords: "推荐 过滤 点赞 时长 标题 关键词 首页", category: .recommend),
        SearchEntry(id: "engine", title: "播放内核（AVPlayer / libmpv）、硬解与免登录 1080P", keywords: "内核 mpv avplayer 硬解 1080p", category: .audioVideo),
        SearchEntry(id: "cdn", title: "CDN 设置、画质、音质、高帧率与解码格式（AVC / HEVC / AV1）", keywords: "cdn 画质 4k 编码 音质 avc hevc av1 高帧率 60fps 帧率", category: .audioVideo),
        SearchEntry(id: "player", title: "视频环境光晕、高能进度条、倍速、自动全屏、触觉反馈与字幕样式", keywords: "光晕 环境光 氛围 高能 进度条 倍速 超分 字幕 续播 心跳 播放 自动全屏 全屏 触觉 震动 haptic", category: .player),
        SearchEntry(id: "danmaku", title: "弹幕透明度、字号、速度、区域与屏蔽词", keywords: "弹幕 透明 字体 速度 区域 屏蔽 彩色 合并", category: .danmaku),
        SearchEntry(id: "comment", title: "评论默认排序、屏蔽带货评论与动态", keywords: "评论 动态 带货 排序 过滤", category: .commentDynamic),
        SearchEntry(id: "sponsor", title: "空降助手（SponsorBlock）服务与跳过分类", keywords: "空降 广告 跳过 sponsorblock", category: .sponsorBlock),
        SearchEntry(id: "cache", title: "分类缓存管理与清理、AI 总结、搜索历史", keywords: "缓存 清理 存储 空间 ai 搜索 历史", category: .cacheAndOther),
        SearchEntry(id: "webdav", title: "WebDAV 配置备份与恢复同步", keywords: "webdav 同步 备份 恢复 云端", category: .webdav),
        SearchEntry(id: "cdn_speed", title: "CDN 节点测速、网络代理与 HTTP/2", keywords: "cdn 测速 代理 proxy http2 重试", category: .audioVideo),
        SearchEntry(id: "mpv_adv", title: "libmpv 响度均衡、最大音量、缓冲与硬解模式", keywords: "mpv 响度 loudnorm 音量 缓冲 硬解", category: .audioVideo),
        SearchEntry(id: "sidebar_order", title: "自定义侧边栏排序、纯黑主题、菜单栏常驻", keywords: "侧边栏 排序 纯黑 菜单栏 缩放 图标", category: .appearance),
        SearchEntry(id: "antifraud", title: "评论/动态防吞检测、楼中楼折叠与屏蔽规则", keywords: "防吞 评论 折叠 @ 动态 瀑布流 直播", category: .commentDynamic),
    ]

    private var activeCategory: SettingsCategory {
        selectedCategory
    }

    private var matchingEntries: [SearchEntry] {
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        return searchableEntries.filter {
            $0.title.localizedCaseInsensitiveContains(kw) || $0.keywords.localizedCaseInsensitiveContains(kw)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
                .frame(width: 216)

            Divider()

            VStack(spacing: 0) {
                detailHeaderBar
                Divider().opacity(0.6)
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .biliScrollEdgeEffect(.soft)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 840, height: 610)
        .sheet(isPresented: $isPresentingShutdownTimer) {
            ShutdownTimerSheetView(timerService: shutdownTimerService)
        }
        .sheet(isPresented: $isPresentingLogViewer) {
            LogViewerSheetView(logStore: BiliLogStore.shared)
        }
        .sheet(isPresented: $isPresentingAbout) {
            AboutAndUpdateSheetView()
        }
        .sheet(isPresented: $isPresentingCDNSpeedTest) {
            CDNSpeedTestSheetView(selectedCDNHost: $settings.liveCDNPreference)
        }
        .sheet(isPresented: $isPresentingSidebarOrder) {
            SidebarOrderEditorSheetView(
                orderedRawValues: Binding(
                    get: {
                        let allRaw = SidebarSection.allCases.map(\.rawValue)
                        let base = settings.sidebarOrder.isEmpty ? allRaw : settings.sidebarOrder
                        let missing = allRaw.filter { !base.contains($0) }
                        return base + missing
                    },
                    set: { settings.sidebarOrder = $0 }
                ),
                hiddenRawValues: Binding(
                    get: { Set(settings.hiddenSidebarItems) },
                    set: { settings.hiddenSidebarItems = Array($0) }
                ),
                allItems: SidebarSection.allCases.map { ($0.rawValue, $0.rawValue, $0.symbolName) }
            )
        }
        .sheet(isPresented: $isPresentingCustomSpeeds) {
            CustomSpeedPresetsSheetView(
                presets: Binding(
                    get: { settings.customSpeedPresets.map(Double.init) },
                    set: { settings.customSpeedPresets = $0.map(Float.init) }
                )
            )
        }
        .task {
            await refreshCacheStats()
        }
    }

    private var settingsSidebar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索设置…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Color.primary.opacity(0.07),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if matchingEntries.isEmpty {
                            Text("未找到匹配设置项")
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                        } else {
                            Text("搜索结果")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 4)
                                .padding(.bottom, 2)

                            ForEach(matchingEntries) { entry in
                                Button {
                                    selectedCategory = entry.category
                                    searchText = ""
                                } label: {
                                    HStack(spacing: 10) {
                                        BiliIconTile(
                                            systemImage: entry.category.systemImage,
                                            color: entry.category.tileColor,
                                            size: 22
                                        )
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(entry.title)
                                                .biliFont(.controlLabel)
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                            Text(entry.category.rawValue)
                                                .biliFont(.meta)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        ForEach(SettingsCategory.allCases) { category in
                            let isSelected = selectedCategory == category
                            Button {
                                selectedCategory = category
                            } label: {
                                HStack(spacing: 10) {
                                    BiliIconTile(
                                        systemImage: category.systemImage,
                                        color: category.tileColor,
                                        size: 22
                                    )
                                    Text(category.rawValue)
                                        .biliFont(.rowTitle)
                                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? Color.accentColor : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)
        }
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.025))
    }

    private var detailHeaderBar: some View {
        HStack(spacing: 12) {
            BiliIconTile(
                systemImage: activeCategory.systemImage,
                color: activeCategory.tileColor,
                size: 28
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(activeCategory.rawValue)
                    .biliFont(.sectionTitle)
                    .foregroundStyle(.primary)
                Text(activeCategory.subtitle)
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch activeCategory {
        case .appearance:
            appearanceSection
        case .privacy:
            privacySection
        case .recommend:
            recommendSection
        case .audioVideo:
            audioVideoSection
        case .player:
            playerSection
        case .danmaku:
            danmakuSection
        case .commentDynamic:
            commentDynamicSection
        case .sponsorBlock:
            sponsorBlockSection
        case .cacheAndOther:
            cacheAndOtherSection
        case .webdav:
            webdavSection
        }
    }

    // MARK: - 1. 外观与角标

    private var appearanceSection: some View {
        Form {
            Section("外观与主题模式") {
                Picker("主题模式", selection: $settings.appearanceMode) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text("支持跟随 macOS 系统深浅色自动切换，或手动固定为浅色 / 深色外观模式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("默认启动页面", selection: $settings.defaultLaunchSectionRaw) {
                    ForEach(["推荐", "热门", "分区", "番剧影视", "直播", "动态"], id: \.self) { name in
                        Text(name).tag(name)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("主题强调色")
                        Spacer()
                        if !settings.customAccentHex.isEmpty {
                            Text(settings.customAccentHex.uppercased())
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("跟随系统")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 10) {
                        ForEach(BiliAccentColorPreset.allPresets) { preset in
                            let isSelected = settings.customAccentHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == preset.hex.lowercased()
                            Button {
                                settings.customAccentHex = preset.hex
                            } label: {
                                ZStack {
                                    if preset.hex.isEmpty {
                                        Circle()
                                            .fill(
                                                AngularGradient(
                                                    colors: [.blue, .purple, .pink, .orange, .green, .blue],
                                                    center: .center
                                                )
                                            )
                                            .frame(width: 20, height: 20)
                                    } else {
                                        Circle()
                                            .fill(preset.previewColor)
                                            .frame(width: 20, height: 20)
                                    }
                                    if isSelected {
                                        Circle()
                                            .strokeBorder(Color.primary.opacity(0.85), lineWidth: 2)
                                            .frame(width: 26, height: 26)
                                    }
                                }
                                .frame(width: 26, height: 26)
                            }
                            .buttonStyle(.plain)
                            .help(preset.name)
                        }

                        Spacer(minLength: 4)

                        ColorPicker(
                            "自定义颜色",
                            selection: Binding(
                                get: { Color.biliAccent(fromHex: settings.customAccentHex) ?? BiliPalette.biliPink },
                                set: { newColor in
                                    if let hex = newColor.biliHexString {
                                        settings.customAccentHex = hex
                                    }
                                }
                            ),
                            supportsOpacity: false
                        )
                        .labelsHidden()
                        .help("自定义任意强调色")
                    }
                }
                .padding(.vertical, 2)
            }

            Section("侧边栏未读角标") {
                Picker("「动态」未读角标", selection: $settings.dynamicBadgeMode) {
                    ForEach(UnreadBadgeMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Picker("「消息」未读角标", selection: $settings.messageBadgeMode) {
                    ForEach(UnreadBadgeMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }

            Section("消息未读统计范围") {
                Toggle("包含「回复我的」", isOn: $settings.messageUnreadIncludeReply)
                Toggle("包含「@ 我的」", isOn: $settings.messageUnreadIncludeAt)
                Toggle("包含「收到的赞」", isOn: $settings.messageUnreadIncludeLike)
                Toggle("包含「私信消息」", isOn: $settings.messageUnreadIncludeWhisper)
                Toggle("隐藏消息页「收到的赞」标签", isOn: $settings.hideLikedMessages)
            }

            Section("桌面与主题增强") {
                Toggle("纯黑 OLED 深色背景", isOn: $settings.pureBlackTheme)
                Toggle("隐藏侧边栏文字标签（紧凑图标栏）", isOn: $settings.hideSidebarLabels)
                Toggle("显示 macOS 菜单栏常驻图标", isOn: $settings.showMenuBarExtra)
                Toggle("关闭窗口时最小化到菜单栏", isOn: $settings.minimizeToTray)
                Toggle("动态图片支持 Live Photo 动图预览", isOn: $settings.previewLivePhoto)
                Stepper(value: $settings.uiScalePercent, in: 80...130, step: 5) {
                    HStack {
                        Text("界面字号缩放比例")
                        Spacer()
                        Text("\(settings.uiScalePercent)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Stepper(value: $settings.imageQualityPercent, in: 30...100, step: 10) {
                    HStack {
                        Text("图片加载质量")
                        Spacer()
                        Text("\(settings.imageQualityPercent)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text("自定义侧边栏 Tab 排序与显隐")
                    Spacer()
                    Button("配置…") { isPresentingSidebarOrder = true }
                        .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 2. 隐私设置

    private var privacySection: some View {
        Form {
            Section("黑名单管理（已拉黑 UP 主：\(settings.blockedUpMids.count)）") {
                if settings.blockedUpMids.isEmpty {
                    Text("暂无拉黑的 UP 主。你可以在首页视频卡片右键菜单或「…」菜单中选择「拉黑 UP 主」。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.blockedUpMids, id: \.self) { mid in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(settings.blockedUpNames[String(mid)] ?? "UP 主")
                                    .font(.callout.weight(.medium))
                                Text("UID \(String(mid))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("移除拉黑") {
                                settings.unblockUp(mid: mid)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("历史与数据隐私") {
                Toggle("登录状态下上报播放进度与心跳", isOn: $settings.reportPlaybackHistory)
                Toggle("记录本地搜索历史", isOn: $settings.recordSearchHistory)
                Text("未登录状态下始终严格禁止上报任何播放心跳或观看历史。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 3. 推荐流设置

    private var recommendSection: some View {
        Form {
            Section("推荐视频过滤规则") {
                BiliSliderRow(
                    title: "最低点赞/播放比过滤",
                    value: $settings.minLikeRatioPercent,
                    range: 0...15,
                    step: 0.5
                ) {
                    $0 == 0 ? "关闭" : String(format: "%.1f%%", $0)
                }

                Stepper(
                    value: $settings.minVideoDurationSeconds,
                    in: 0...600,
                    step: 15
                ) {
                    HStack {
                        Text("过滤短于此时长的视频")
                        Spacer()
                        Text(settings.minVideoDurationSeconds == 0 ? "不限制" : "\(settings.minVideoDurationSeconds) 秒")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("刷新推荐时保留已有推荐列表结构", isOn: $settings.keepRecommendRefresh)
                Toggle("使用 App 端推荐流算法（关闭则用 Web 端）", isOn: $settings.recommendSourceApp)
                Toggle("已关注 UP 主豁免推荐过滤规则", isOn: $settings.recommendExemptFollowed)
                Toggle("同时将过滤规则应用于视频详情页相关推荐", isOn: $settings.recommendApplyToRelated)
                Stepper(value: $settings.minFeedViewCount, in: 0...100000, step: 1000) {
                    HStack {
                        Text("最低播放量门槛")
                        Spacer()
                        Text(settings.minFeedViewCount == 0 ? "不限制" : "\(settings.minFeedViewCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("标题关键词屏蔽（\(settings.blockedFeedTitleKeywords.count)）") {
                HStack {
                    TextField("输入要屏蔽的标题关键词…", text: $newFeedKeyword)
                        .onSubmit { addFeedKeyword() }
                    Button("添加") { addFeedKeyword() }
                        .disabled(newFeedKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                ForEach(settings.blockedFeedTitleKeywords, id: \.self) { kw in
                    HStack {
                        Text(kw)
                        Spacer()
                        Button(role: .destructive) {
                            settings.blockedFeedTitleKeywords.removeAll { $0 == kw }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Section("推荐分区屏蔽（\(settings.blockedFeedPartitions.count)）") {
                HStack {
                    TextField("输入要屏蔽的分区或标签名…", text: $newBlockedPartition)
                        .onSubmit {
                            let trimmed = newBlockedPartition.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty && !settings.blockedFeedPartitions.contains(trimmed) {
                                settings.blockedFeedPartitions.append(trimmed)
                            }
                            newBlockedPartition = ""
                        }
                    Button("添加") {
                        let trimmed = newBlockedPartition.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty && !settings.blockedFeedPartitions.contains(trimmed) {
                            settings.blockedFeedPartitions.append(trimmed)
                        }
                        newBlockedPartition = ""
                    }
                    .disabled(newBlockedPartition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                ForEach(settings.blockedFeedPartitions, id: \.self) { part in
                    HStack {
                        Text(part)
                        Spacer()
                        Button(role: .destructive) {
                            settings.blockedFeedPartitions.removeAll { $0 == part }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 4. 音视频设置

    private var audioVideoSection: some View {
        Form {
            Section("播放内核与硬件解码") {
                Picker("默认播放内核", selection: $settings.defaultEngine) {
                    Text("AVPlayer（原生低功耗）").tag(PlaybackEngineKind.avplayer)
                    Text(MPVLibraryLoader.isAvailable ? "libmpv（已检测到动态库）" : "libmpv（未安装，将自动回退）")
                        .tag(PlaybackEngineKind.mpv)
                }
                Toggle("开启硬件加速解码（VideoToolbox）", isOn: $settings.enableHardwareDecode)
                Toggle("未登录时尝试获取 1080P 高清画质", isOn: $settings.tryLook1080P)
            }

            Section("清晰度、音质与编码") {
                Picker("默认首选画质", selection: $settings.defaultQuality) {
                    ForEach(AppSettings.qualityPresets, id: \.qn) { preset in
                        Text(preset.label).tag(preset.qn)
                    }
                }

                Picker("首选视频编码", selection: $settings.preferredCodec) {
                    ForEach(VideoCodecPreference.allCases) { codec in
                        Text(codec.displayName).tag(codec)
                    }
                }

                Picker("首选音质策略", selection: $settings.preferredAudioQuality) {
                    ForEach(AudioQualityPreference.allCases) { audio in
                        Text(audio.displayName).tag(audio)
                    }
                }

                Toggle("同画质优先选择高帧率视频流（60fps）", isOn: $settings.preferHighFrameRate)
            }

            Section("CDN 线路与网络进阶") {
                Picker("默认 CDN 策略", selection: $settings.cdnPreference) {
                    ForEach(VideoCDNPreference.allCases) { cdn in
                        Text(cdn.displayName).tag(cdn)
                    }
                }
                Toggle("音频流不跟随 CDN 切换", isOn: $settings.audioIgnoreCDN)
                HStack {
                    Label("CDN 节点延迟测速", systemImage: "speedometer")
                    Spacer()
                    Button("开始测速…") { isPresentingCDNSpeedTest = true }
                        .controlSize(.small)
                }
                TextField("HTTP/SOCKS 代理地址（留空跟随系统）", text: $settings.networkProxyURL)
                Toggle("启用 HTTP/2 多路复用", isOn: $settings.networkEnableHTTP2)
                Stepper(value: $settings.networkRetryCount, in: 0...5) {
                    HStack {
                        Text("网络异常自动重试次数")
                        Spacer()
                        Text("\(settings.networkRetryCount) 次")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if let client {
                    HStack {
                        Button("立即应用代理与网络配置") {
                            Task {
                                await client.applyNetworkConfig(settings.networkAdvancedConfig)
                                networkApplyStatus = settings.networkProxyURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? "已恢复系统默认网络并更新重试次数"
                                    : "已应用代理与网络配置"
                            }
                        }
                        .controlSize(.small)
                        if let networkApplyStatus {
                            Text(networkApplyStatus)
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }
                }
            }

            Section("libmpv 进阶（响度、缓冲、硬解与着色器）") {
                Picker("响度均衡 (Loudnorm)", selection: $settings.mpvLoudnormMode) {
                    ForEach(MpvLoudnormMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Picker("硬件解码策略 (hwdec)", selection: $settings.mpvHwdecMode) {
                    ForEach(MpvHwdecMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Stepper(value: $settings.mpvMaxVolumePercent, in: 100...200, step: 10) {
                    HStack {
                        Text("最大音量增益上限")
                        Spacer()
                        Text("\(settings.mpvMaxVolumePercent)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Stepper(value: $settings.mpvBufferSizeMB, in: 16...256, step: 16) {
                    HStack {
                        Text("解复用缓冲大小")
                        Spacer()
                        Text("\(settings.mpvBufferSizeMB) MB")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("音画同步模式 (video-sync)", selection: $settings.mpvVideoSync) {
                    Text("audio（默认）").tag("audio")
                    Text("display-resample（高刷防抖）").tag("display-resample")
                    Text("display-vdrop").tag("display-vdrop")
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("外部 GLSL / Anime4K 着色器目录")
                        if settings.glslShaderDirectoryPath.isEmpty {
                            Text("未配置（使用内置轻量锐化）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            let suffix = cachedGLSLShaderCount.map { "已发现 \($0) 个 .glsl 文件" } ?? "正在扫描 .glsl 文件…"
                            Text("\(settings.glslShaderDirectoryPath)（\(suffix)）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button("选择目录…") {
                        chooseGLSLShaderDirectory()
                    }
                    .controlSize(.small)
                    if !settings.glslShaderDirectoryPath.isEmpty {
                        Button("刷新") {
                            cachedGLSLShaderCount = nil
                            glslScanNonce &+= 1
                        }
                        .controlSize(.small)
                        Button("清除") {
                            settings.glslShaderDirectoryPath = ""
                        }
                        .controlSize(.small)
                    }
                }
                TextField("libmpv 音频输出设备（默认 auto）", text: $settings.mpvAudioDevice)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if !settings.glslShaderDirectoryPath.isEmpty {
                glslScanNonce &+= 1
            }
        }
        .task(id: "\(settings.glslShaderDirectoryPath)#\(glslScanNonce)") {
            let path = settings.glslShaderDirectoryPath
            guard !path.isEmpty else {
                cachedGLSLShaderCount = nil
                return
            }
            let count = await Task.detached(priority: .utility) {
                MPVPlaybackEngine.discoverGLSLShaders(in: URL(fileURLWithPath: path)).count
            }.value
            if !Task.isCancelled {
                cachedGLSLShaderCount = count
            }
        }
    }

    // MARK: - 5. 播放器设置

    private var playerSection: some View {
        Form {
            Section("播放行为") {
                HStack {
                    Picker("默认播放倍速", selection: $settings.defaultPlaybackRate) {
                        ForEach(settings.customSpeedPresets, id: \.self) { rate in
                            Text(formatRate(rate)).tag(rate)
                        }
                    }
                    Button("自定义倍速…") { isPresentingCustomSpeeds = true }
                        .controlSize(.small)
                }

                Picker("默认播放顺序", selection: $settings.playRepeatMode) {
                    ForEach(PlayRepeatMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Picker("超分辨率预设", selection: $settings.superResolutionMode) {
                    ForEach(SuperResolutionMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Toggle("番剧智能跳过片头片尾（基于 B 站官方 OP/ED 标记）", isOn: $settings.pgcAutoSkipOpEd)

                Stepper(value: $settings.skipIntroSeconds, in: 0...300, step: 5) {
                    HStack {
                        Text("自动跳过片头")
                        Spacer()
                        Text(settings.skipIntroSeconds == 0 ? "关闭" : "\(settings.skipIntroSeconds) 秒")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(settings.skipIntroSeconds == 0 ? .secondary : .primary)
                    }
                }

                Stepper(value: $settings.skipOutroSeconds, in: 0...300, step: 5) {
                    HStack {
                        Text("自动跳过片尾")
                        Spacer()
                        Text(settings.skipOutroSeconds == 0 ? "关闭" : "末尾 \(settings.skipOutroSeconds) 秒")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(settings.skipOutroSeconds == 0 ? .secondary : .primary)
                    }
                }

                Toggle("仅对番剧/影视自动跳过片头/片尾", isOn: $settings.skipIntroOutroOnlyForBangumi)

                Toggle("打开视频详情页自动开始播放", isOn: $settings.autoPlayOnOpen)
                Toggle("打开视频开始播放时自动进入全屏", isOn: $settings.autoEnterFullscreen)
                Toggle("自动从上次观看进度续播", isOn: $settings.autoResumePlayback)
                Toggle("窗口最小化时自动暂停播放", isOn: $settings.pauseOnMinimize)
                Toggle("视频播放结束且无后续连播时自动退出全屏", isOn: $settings.autoExitFullscreen)
                Toggle("启用键盘快捷键控制（空格/方向键/F全屏/Shift+F窗口全屏）", isOn: $settings.enableKeyboardControl)
            }

            Section("进度条与界面增强") {
                Toggle("启用触控板触觉反馈（点赞 / 投币 / 三连 / 下拉刷新）", isOn: $settings.enableHapticFeedback)
                Toggle("开启视频周围环境光晕（随画面实时变色）", isOn: $settings.enableVideoAmbientGlow)
                Toggle("显示高能进度条（PBP 曲线）", isOn: $settings.showHighEnergyCurve)
                Toggle("进度条悬停显示缩略图预览", isOn: $settings.showSeekPreviewThumbnail)
                Toggle("控制条隐藏时显示底部细进度条", isOn: $settings.showAmbientProgressBar)
                Toggle("显示视频分段章节条", isOn: $settings.showViewPointsBar)
                Toggle("默认展开视频完整简介", isOn: $settings.defaultExpandDescription)
            }

            Section("字幕设置") {
                Toggle("有可用字幕时自动开启", isOn: $settings.autoEnableSubtitle)
                Toggle("启用双语叠加字幕显示", isOn: $settings.subtitleBilingualEnabled)
                Picker("首选字幕语言", selection: $settings.subtitleLanguagePreference) {
                    Text("简体中文 (zh-CN)").tag("zh-CN")
                    Text("繁体中文 (zh-HK)").tag("zh-HK")
                    Text("AI 自动中文 (ai-zh)").tag("ai-zh")
                    Text("English (en-US)").tag("en-US")
                    Text("日本語 (ja)").tag("ja")
                }
                BiliSliderRow(title: "字幕字体缩放", value: $settings.subtitleFontScale, range: 0.6...2.0, step: 0.05) {
                    "\(Int($0 * 100))%"
                }
                BiliSliderRow(title: "字幕背景不透明度", value: $settings.subtitleBgOpacity, range: 0...1.0, step: 0.05) {
                    "\(Int($0 * 100))%"
                }
                BiliSliderRow(title: "字幕底部边距", value: $settings.subtitleBottomPadding, range: 8...120, step: 4) {
                    "\(Int($0)) pt"
                }
            }

            Section("直播间增强") {
                Toggle("进入直播间自动佩戴对应主播粉丝勋章", isOn: $settings.liveAutoWearMedal)
                BiliSliderRow(title: "全屏醒目留言缩放", value: $settings.liveFullscreenSCScale, range: 0.7...1.4, step: 0.05) {
                    "\(Int($0 * 100))%"
                }
                BiliSliderRow(title: "全屏醒目留言透明度", value: $settings.liveFullscreenSCOpacity, range: 0.3...1.0, step: 0.05) {
                    "\(Int($0 * 100))%"
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 6. 弹幕设置

    private var danmakuSection: some View {
        Form {
            Section("显示与外观") {
                Toggle("默认启用弹幕叠加层", isOn: $settings.danmakuEnabled)

                BiliSliderRow(title: "不透明度", value: $settings.danmakuOpacity, range: 0.2...1.0, step: 0.05) {
                    "\(Int($0 * 100))%"
                }
                BiliSliderRow(title: "字体缩放", value: $settings.danmakuFontScale, range: 0.7...1.5, step: 0.05) {
                    "\(Int($0 * 100))%"
                }
                BiliSliderRow(title: "全屏字体缩放", value: $settings.danmakuFullscreenFontScale, range: 0.7...2.0, step: 0.05) {
                    "\(Int($0 * 100))%"
                }
                BiliSliderRow(title: "滚动速度", value: $settings.danmakuSpeed, range: 0.6...1.6, step: 0.1) {
                    String(format: "%.1fx", $0)
                }
                BiliSliderRow(title: "显示区域", value: $settings.danmakuAreaRatio, range: 0.25...1.0, step: 0.05) {
                    "\(Int($0 * 100))%"
                }
            }

            Section("类型与高级过滤") {
                Toggle("允许点击弹幕点赞 / 复制 / 举报 / 屏蔽", isOn: $settings.danmakuClickable)
                Toggle("启用智能防挡弹幕蒙版（人像避让）", isOn: $settings.danmakuMaskEnabled)
                BiliSliderRow(title: "弹幕轨道行高", value: $settings.danmakuLineHeight, range: 1.0...1.8, step: 0.05) {
                    String(format: "%.2fx", $0)
                }
                Toggle("屏蔽滚动弹幕", isOn: $settings.danmakuBlockScroll)
                Toggle("屏蔽顶部固定弹幕", isOn: $settings.danmakuBlockTop)
                Toggle("屏蔽底部固定弹幕", isOn: $settings.danmakuBlockBottom)
                Toggle("屏蔽彩色弹幕", isOn: $settings.danmakuBlockColorful)
                Toggle("合并重复弹幕", isOn: $settings.danmakuMergeDuplicate)
            }

            Section("弹幕屏蔽词（\(settings.danmakuBlockedKeywords.count)）") {
                HStack {
                    TextField("输入要屏蔽的弹幕关键词…", text: $newDanmakuKeyword)
                        .onSubmit { addDanmakuKeyword() }
                    Button("添加") { addDanmakuKeyword() }
                        .disabled(newDanmakuKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                ForEach(settings.danmakuBlockedKeywords, id: \.self) { kw in
                    HStack {
                        Text(kw)
                        Spacer()
                        Button(role: .destructive) {
                            settings.danmakuBlockedKeywords.removeAll { $0 == kw }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 7. 评论与动态

    private var commentDynamicSection: some View {
        Form {
            Section("评论区偏好与防吞检测") {
                Toggle("播放页右侧默认显示评论区", isOn: $settings.defaultShowCommentsTab)
                Picker("默认评论排序", selection: $settings.defaultCommentSort) {
                    Text("按热度").tag(ReplySortMode.hot)
                    Text("按时间").tag(ReplySortMode.latest)
                }
                Toggle("发表评论后自动执行防吞（影子屏蔽）检测", isOn: $settings.commentAntiFraudEnabled)
                Toggle("本地记录我发出的评论历史", isOn: $settings.recordMyReplies)
                Toggle("屏蔽带货 / 广告推广评论", isOn: $settings.blockCommercialComments)
                Toggle("屏蔽纯 @ 他人的无意义评论", isOn: $settings.commentBlockAtOnly)
                Toggle("屏蔽复制视频简介的灌水评论", isOn: $settings.commentBlockCopyIntro)
                Stepper(value: $settings.commentMaxAtCount, in: 0...10) {
                    HStack {
                        Text("单条评论最大允许 @ 人数")
                        Spacer()
                        Text(settings.commentMaxAtCount == 0 ? "不限制" : "\(settings.commentMaxAtCount) 人")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Stepper(value: $settings.commentFoldLines, in: 0...20) {
                    HStack {
                        Text("长评论折叠行数")
                        Spacer()
                        Text(settings.commentFoldLines == 0 ? "不折叠" : "\(settings.commentFoldLines) 行")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Stepper(value: $settings.commentTreeFoldDepth, in: 1...6) {
                    HStack {
                        Text("楼中楼嵌套树默认展开层级")
                        Spacer()
                        Text("\(settings.commentTreeFoldDepth) 级")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("评论关键词屏蔽（\(settings.blockedCommentKeywords.count)）") {
                HStack {
                    TextField("输入要屏蔽的评论关键词…", text: $newCommentKeyword)
                        .onSubmit { addCommentKeyword() }
                    Button("添加") { addCommentKeyword() }
                        .disabled(newCommentKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                ForEach(settings.blockedCommentKeywords, id: \.self) { kw in
                    HStack {
                        Text(kw)
                        Spacer()
                        Button(role: .destructive) {
                            settings.blockedCommentKeywords.removeAll { $0 == kw }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Section("动态流设置") {
                Toggle("屏蔽带货与推广动态", isOn: $settings.blockCommercialDynamics)
                Toggle("动态页顶部显示正在直播的关注 UP 主", isOn: $settings.dynamicShowLiveUps)
                Picker("动态流排版方式", selection: $settings.dynamicLayoutMode) {
                    ForEach(DynamicLayoutMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text("多列自适应瀑布流会根据窗口宽度在 1–3 列之间自动排版并复用视频/图文卡片；也可固定为双列或单列模式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("发布动态后自动执行防吞可见性检测", isOn: $settings.dynamicAntiFraudEnabled)
                HStack {
                    TextField("输入要屏蔽的动态关键词…", text: $newDynamicKeyword)
                        .onSubmit {
                            let kw = newDynamicKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !kw.isEmpty && !settings.blockedDynamicKeywords.contains(kw) {
                                settings.blockedDynamicKeywords.append(kw)
                            }
                            newDynamicKeyword = ""
                        }
                    Button("添加") {
                        let kw = newDynamicKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !kw.isEmpty && !settings.blockedDynamicKeywords.contains(kw) {
                            settings.blockedDynamicKeywords.append(kw)
                        }
                        newDynamicKeyword = ""
                    }
                    .disabled(newDynamicKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ForEach(settings.blockedDynamicKeywords, id: \.self) { kw in
                    HStack {
                        Text(kw)
                        Spacer()
                        Button(role: .destructive) {
                            settings.blockedDynamicKeywords.removeAll { $0 == kw }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 8. 空降助手

    private var sponsorBlockSection: some View {
        Form {
            Section("空降助手服务") {
                Toggle("启用空降助手（SponsorBlock）", isOn: $settings.sponsorBlockEnabled)
                Toggle("自动跳过时显示撤销提示", isOn: $settings.sponsorBlockShowToast)

                HStack(spacing: BiliSpacing.sm) {
                    TextField("社区服务地址", text: $settings.sponsorBlockServer)
                        .textFieldStyle(.roundedBorder)
                    Button("恢复默认") {
                        settings.resetSponsorBlockServer()
                    }
                }
            }

            Section("自动跳过分类") {
                ForEach(SponsorSegmentCategory.configurableCases) { category in
                    Toggle(
                        category.displayName,
                        isOn: Binding(
                            get: { settings.sponsorBlockAutoSkipCategories.contains(category) },
                            set: { settings.toggleSponsorCategory(category, enabled: $0) }
                        )
                    )
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 9. 其他与分类缓存管理

    private var cacheAndOtherSection: some View {
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("分类缓存占用统计")
                            .font(.subheadline.weight(.semibold))
                        Text("总计：\(totalCacheSizeText)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isLoadingCache {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("刷新统计") {
                            Task { await refreshCacheStats() }
                        }
                        .controlSize(.small)
                    }

                    Button(role: .destructive) {
                        Task {
                            await BiliCacheManager.clearAll(includeOfflineDownloads: false)
                            await refreshCacheStats()
                            cacheStatusMessage = "已一键清理全部常规缓存（已保留离线下载视频）"
                        }
                    } label: {
                        Text("一键清理常规缓存")
                    }
                    .controlSize(.small)
                }

                ForEach(cacheStats) { stat in
                    HStack(spacing: 12) {
                        BiliIconTile(
                            systemImage: stat.category.systemImage,
                            color: cacheCategoryColor(stat.category),
                            size: 26
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(stat.category.rawValue)
                                .font(.callout.weight(.medium))
                            Text(stat.category.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text(stat.formattedSize)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)

                        Button("清理") {
                            Task {
                                await BiliCacheManager.clear(category: stat.category)
                                await refreshCacheStats()
                                cacheStatusMessage = "已清理「\(stat.category.rawValue)」"
                            }
                        }
                        .controlSize(.small)
                        .disabled(stat.bytes == 0 && stat.itemCount == 0)
                    }
                    .padding(.vertical, 3)
                }

                if let msg = cacheStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            } header: {
                Text("缓存管理")
            }

            Section("离线下载目录") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(DownloadManager.shared.baseDirectory.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: 4)
                    }

                    HStack(spacing: 8) {
                        Button("选择目录…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            panel.canCreateDirectories = true
                            panel.allowsMultipleSelection = false
                            panel.directoryURL = DownloadManager.shared.baseDirectory
                            panel.prompt = "选择下载目录"
                            if panel.runModal() == .OK, let url = panel.url {
                                settings.customDownloadDir = url.path
                                DownloadManager.shared.updateBaseDirectory(customPath: url.path)
                            }
                        }
                        .controlSize(.small)

                        Button("打开目录") {
                            NSWorkspace.shared.open(DownloadManager.shared.baseDirectory)
                        }
                        .controlSize(.small)

                        Button("复制路径") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(DownloadManager.shared.baseDirectory.path, forType: .string)
                        }
                        .controlSize(.small)

                        if !settings.customDownloadDir.isEmpty {
                            Button("重置默认") {
                                settings.customDownloadDir = ""
                                DownloadManager.shared.updateBaseDirectory(customPath: "")
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Section("缓存上限与其他功能") {
                Stepper(value: $settings.maxCacheSizeMB, in: 64...2048, step: 64) {
                    HStack {
                        Text("磁盘图片与网络缓存上限")
                        Spacer()
                        Text("\(settings.maxCacheSizeMB) MB")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Toggle("在播放器中启用 AI 视频总结入口", isOn: $settings.enableAIConclusion)
                Toggle("搜索框输入时显示联想建议", isOn: $settings.enableSearchSuggest)
            }

            Section("定时关闭、诊断日志与关于") {
                HStack {
                    Label("定时关闭播放器", systemImage: "timer")
                    Spacer()
                    if shutdownTimerService.isActive {
                        Text(shutdownTimerService.formattedRemaining)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(BiliPalette.biliPink)
                    }
                    Button("设置") { isPresentingShutdownTimer = true }
                        .controlSize(.small)
                }
                HStack {
                    Label("运行与诊断日志（已自动脱敏）", systemImage: "doc.text.magnifyingglass")
                    Spacer()
                    Button("查看日志") { isPresentingLogViewer = true }
                        .controlSize(.small)
                }
                HStack {
                    Label("关于 BiliMac 与检查更新", systemImage: "info.circle")
                    Spacer()
                    Button("查看") { isPresentingAbout = true }
                        .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func cacheCategoryColor(_ category: CacheCategory) -> Color {
        switch category {
        case .imageAndNetwork: return BiliPalette.biliPink
        case .avatarMemory: return .orange
        case .offlineDownloads: return .green
        case .searchHistory: return .blue
        case .tempFiles: return .purple
        }
    }

    // MARK: - 10. WebDAV 云同步

    private var webdavSection: some View {
        Form {
            Section("WebDAV 服务器配置") {
                TextField("服务器目录地址（需 https://）", text: $webdavServer)
                TextField("用户名", text: $webdavUsername)
                SecureField("应用密码 / 授权码（安全存储于钥匙串）", text: $webdavPassword)
                    .onChange(of: webdavPassword) { _, newValue in
                        WebDAVPasswordKeychain.save(newValue)
                    }
                TextField("备份文件名", text: $webdavFileName)
            }

            Section("配置备份与恢复") {
                HStack(spacing: BiliSpacing.sm) {
                    Button {
                        Task { await uploadBackup() }
                    } label: {
                        Label("上传配置备份", systemImage: "icloud.and.arrow.up")
                    }
                    .disabled(isSyncing || webdavServer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        Task { await downloadBackup() }
                    } label: {
                        Label("从云端恢复", systemImage: "icloud.and.arrow.down")
                    }
                    .disabled(isSyncing || webdavServer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if isSyncing {
                        ProgressView().controlSize(.small)
                    }
                }

                if let syncStatusText {
                    Text(syncStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("本地 JSON 配置文件导入 / 导出") {
                HStack(spacing: BiliSpacing.sm) {
                    Button {
                        exportLocalConfigJSON()
                    } label: {
                        Label("导出配置为 JSON…", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        importLocalConfigJSON()
                    } label: {
                        Label("从 JSON 恢复配置…", systemImage: "square.and.arrow.down")
                    }
                }
                Text("支持离线备份播放、弹幕与空降助手等偏好设置，不包含任何账号凭证。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Helpers

    private var totalCacheSizeText: String {
        let total = cacheStats.reduce(Int64(0)) { $0 + $1.bytes }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    private func refreshCacheStats() async {
        isLoadingCache = true
        defer { isLoadingCache = false }
        cacheStats = await BiliCacheManager.computeAllStats()
    }

    private func addFeedKeyword() {
        let trimmed = newFeedKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !settings.blockedFeedTitleKeywords.contains(trimmed) else { return }
        settings.blockedFeedTitleKeywords.append(trimmed)
        newFeedKeyword = ""
    }

    private func addCommentKeyword() {
        let trimmed = newCommentKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !settings.blockedCommentKeywords.contains(trimmed) else { return }
        settings.blockedCommentKeywords.append(trimmed)
        newCommentKeyword = ""
    }

    private func addDanmakuKeyword() {
        let trimmed = newDanmakuKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !settings.danmakuBlockedKeywords.contains(trimmed) else { return }
        settings.danmakuBlockedKeywords.append(trimmed)
        newDanmakuKeyword = ""
    }

    private func uploadBackup() async {
        guard let data = settings.exportBackupData() else {
            syncStatusText = "导出本地配置失败"
            return
        }
        isSyncing = true
        syncStatusText = nil
        defer { isSyncing = false }

        do {
            let config = WebDAVConfig(
                serverURL: webdavServer,
                username: webdavUsername,
                password: webdavPassword,
                fileName: webdavFileName
            )
            try await webdavService.upload(data: data, config: config)
            syncStatusText = "已成功上传备份至 WebDAV"
        } catch {
            syncStatusText = "上传失败：\(error.localizedDescription)"
        }
    }

    private func downloadBackup() async {
        isSyncing = true
        syncStatusText = nil
        defer { isSyncing = false }

        do {
            let config = WebDAVConfig(
                serverURL: webdavServer,
                username: webdavUsername,
                password: webdavPassword,
                fileName: webdavFileName
            )
            let data = try await webdavService.download(config: config)
            if settings.importBackupData(data) {
                syncStatusText = "已成功从 WebDAV 恢复全部偏好设置"
            } else {
                syncStatusText = "云端配置文件格式无效"
            }
        } catch {
            syncStatusText = "恢复失败：\(error.localizedDescription)"
        }
    }

    private func chooseGLSLShaderDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择着色器目录"
        if panel.runModal() == .OK, let url = panel.url {
            settings.glslShaderDirectoryPath = url.path
        }
    }

    private func exportLocalConfigJSON() {
        guard let data = settings.exportBackupData() else {
            syncStatusText = "导出本地配置失败"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "bilimac_settings.json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                syncStatusText = "已导出配置至 \(url.lastPathComponent)"
            } catch {
                syncStatusText = "导出失败：\(error.localizedDescription)"
            }
        }
    }

    private func importLocalConfigJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                if settings.importBackupData(data) {
                    syncStatusText = "已从 \(url.lastPathComponent) 恢复本地配置"
                } else {
                    syncStatusText = "所选 JSON 文件格式无效"
                }
            } catch {
                syncStatusText = "读取失败：\(error.localizedDescription)"
            }
        }
    }

    private func formatRate(_ rate: Float) -> String {
        if rate == floor(rate) {
            return String(format: "%.1fx", rate)
        }
        return String(format: "%gx", rate)
    }
}

private enum WebDAVPasswordKeychain {
    private static let secretFileName = "webdav_password.enc"
    private static let legacyDefaultsKey = "bilimac.webdav.password"

    static func loadAndMigrateLegacy() -> String {
        if let stored = load(), !stored.isEmpty {
            if UserDefaults.standard.object(forKey: legacyDefaultsKey) != nil {
                UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
            }
            return stored
        }
        if let legacy = UserDefaults.standard.string(forKey: legacyDefaultsKey), !legacy.isEmpty {
            save(legacy)
            UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
            return legacy
        }
        return ""
    }

    static func load() -> String? {
        EncryptedFileCredentialStore.loadLocalSecret(named: secretFileName)
    }

    static func save(_ password: String) {
        EncryptedFileCredentialStore.saveLocalSecret(password, named: secretFileName)
    }
}
