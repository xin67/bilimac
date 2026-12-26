import AppKit
import Foundation
import Observation
import BiliAPI
import BiliDesign
import BiliMedia

@MainActor
enum BiliHaptics {
    static func perform(
        _ pattern: NSHapticFeedbackManager.FeedbackPattern = .generic,
        enabled: Bool? = nil
    ) {
        let shouldPerform = enabled ?? (UserDefaults.standard.object(forKey: "bilimac.pref.enableHapticFeedback") as? Bool ?? true)
        guard shouldPerform else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

enum AppAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色模式"
        case .dark: return "深色模式"
        }
    }
}

enum UnreadBadgeMode: String, CaseIterable, Identifiable, Sendable {
    case number
    case dot
    case hidden

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .number: return "显示数字角标"
        case .dot: return "仅显示红点"
        case .hidden: return "不显示"
        }
    }
}

enum VideoCDNPreference: String, CaseIterable, Identifiable, Sendable {
    case auto
    case backupFirst
    case mirrorCos
    case mirrorAli
    case mirrorHw
    case mirrorAkamai
    case mirrorAliOv
    case mirrorCosOv
    case primary
    case backupLast

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "智能优选（自动跳过 PCDN/MCDN）"
        case .backupFirst: return "备用线路优先"
        case .mirrorCos: return "腾讯云镜像 (cos)"
        case .mirrorAli: return "阿里云镜像 (ali)"
        case .mirrorHw: return "华为云镜像 (hw)"
        case .mirrorAkamai: return "Akamai 海外镜像"
        case .mirrorAliOv: return "阿里云海外 (aliov)"
        case .mirrorCosOv: return "腾讯云海外 (cosov)"
        case .primary: return "主用 URL（原始顺序）"
        case .backupLast: return "备用 URL（末位优先）"
        }
    }

    var cdnStrategy: BiliCDNStrategy {
        switch self {
        case .auto: return .auto
        case .primary: return .primary
        case .backupFirst: return .backupFirst
        case .backupLast: return .backupLast
        case .mirrorAli: return .mirrorAli
        case .mirrorCos: return .mirrorCos
        case .mirrorHw: return .mirrorHw
        case .mirrorAkamai: return .mirrorAkamai
        case .mirrorAliOv: return .mirrorAliOv
        case .mirrorCosOv: return .mirrorCosOv
        }
    }
}

enum SuperResolutionMode: String, CaseIterable, Identifiable, Sendable {
    case disabled
    case efficiency
    case quality

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .disabled: return "禁用"
        case .efficiency: return "效率模式 (Anime4K 轻量)"
        case .quality: return "画质模式 (Anime4K 增强)"
        }
    }
}

enum PlayRepeatMode: String, CaseIterable, Identifiable, Sendable {
    case pause
    case singleLoop
    case listOrder
    case autoNextRelated

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pause: return "播完暂停"
        case .singleLoop: return "单集循环"
        case .listOrder: return "列表顺序播放"
        case .autoNextRelated: return "自动连播推荐"
        }
    }
}

enum PlayerQuickAction: String, CaseIterable, Identifiable, Sendable {
    case watchLater
    case notes
    case offlineDownload
    case saveCover
    case sleepTimer
    case playURL
    case reload
    case rotateLeft
    case rotateRight
    case flipHorizontal
    case flipVertical
    case audioOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .watchLater: return "稍后再看"
        case .notes: return "查看笔记"
        case .offlineDownload: return "离线缓存"
        case .saveCover: return "保存封面"
        case .sleepTimer: return "定时关闭"
        case .playURL: return "播放地址"
        case .reload: return "重载视频"
        case .rotateLeft: return "左旋"
        case .rotateRight: return "右旋"
        case .flipHorizontal: return "左右翻转"
        case .flipVertical: return "上下翻转"
        case .audioOnly: return "听视频"
        }
    }

    var symbolName: String {
        switch self {
        case .watchLater: return "clock"
        case .notes: return "note.text"
        case .offlineDownload: return "arrow.down.to.line"
        case .saveCover: return "photo"
        case .sleepTimer: return "hourglass"
        case .playURL: return "link"
        case .reload: return "arrow.clockwise"
        case .rotateLeft: return "rotate.left"
        case .rotateRight: return "rotate.right"
        case .flipHorizontal: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .flipVertical: return "arrow.up.and.down.righttriangle.up.righttriangle.down"
        case .audioOnly: return "headphones"
        }
    }
}

enum DynamicLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case adaptive = "adaptive"
    case twoColumn = "twoColumn"
    case singleColumn = "singleColumn"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .adaptive: return "多列自适应瀑布流"
        case .twoColumn: return "双列"
        case .singleColumn: return "单列"
        }
    }
}

@MainActor
@Observable
final class AppSettings {
    private enum Keys {
        // Appearance
        static let appearanceMode = "bilimac.pref.appearanceMode"
        static let defaultLaunchSectionRaw = "bilimac.pref.defaultLaunchSectionRaw"
        static let hideSidebarLabels = "bilimac.pref.hideSidebarLabels"
        static let dynamicBadgeMode = "bilimac.pref.dynamicBadgeMode"
        static let messageBadgeMode = "bilimac.pref.messageBadgeMode"
        static let messageUnreadIncludeReply = "bilimac.pref.msgUnreadReply"
        static let messageUnreadIncludeAt = "bilimac.pref.msgUnreadAt"
        static let messageUnreadIncludeLike = "bilimac.pref.msgUnreadLike"
        static let messageUnreadIncludeWhisper = "bilimac.pref.msgUnreadWhisper"

        // Privacy
        static let blockedUpMids = "bilimac.pref.blockedUpMids"
        static let blockedUpNames = "bilimac.pref.blockedUpNames"

        // Recommend Feed
        static let minLikeRatioPercent = "bilimac.pref.minLikeRatioPercent"
        static let minVideoDurationSeconds = "bilimac.pref.minVideoDurationSeconds"
        static let blockedFeedTitleKeywords = "bilimac.pref.blockedFeedTitleKeywords"
        static let keepRecommendRefresh = "bilimac.pref.keepRecommendRefresh"

        // Audio / Video
        static let defaultEngine = "bilimac.pref.defaultEngine"
        static let enableHardwareDecode = "bilimac.pref.enableHardwareDecode"
        static let tryLook1080P = "bilimac.pref.tryLook1080P"
        static let cdnPreference = "bilimac.pref.cdnPreference"
        static let audioIgnoreCDN = "bilimac.pref.audioIgnoreCDN"
        static let defaultQuality = "bilimac.pref.defaultQuality"
        static let preferredCodec = "bilimac.pref.preferredCodec"
        static let preferredAudioQuality = "bilimac.pref.preferredAudioQuality"
        static let preferHighFrameRate = "bilimac.pref.preferHighFrameRate"
        static let glslShaderDirectoryPath = "bilimac.pref.glslShaderDirectoryPath"
        static let mpvAudioDevice = "bilimac.pref.mpvAudioDevice"

        // Player
        static let defaultPlaybackRate = "bilimac.pref.defaultPlaybackRate"
        static let superResolutionMode = "bilimac.pref.superResolutionMode"
        static let playRepeatMode = "bilimac.pref.playRepeatMode"
        static let pgcAutoSkipOpEd = "bilimac.pref.pgcAutoSkipOpEd"
        static let skipIntroSeconds = "bilimac.pref.skipIntroSeconds"
        static let skipOutroSeconds = "bilimac.pref.skipOutroSeconds"
        static let skipIntroOutroOnlyForBangumi = "bilimac.pref.skipIntroOutroOnlyForBangumi"
        static let autoPlayOnOpen = "bilimac.pref.autoPlayOnOpen"
        static let autoEnterFullscreen = "bilimac.pref.autoEnterFullscreen"
        static let enableHapticFeedback = "bilimac.pref.enableHapticFeedback"
        static let showHighEnergyCurve = "bilimac.pref.showHighEnergyCurve"
        static let showSeekPreviewThumbnail = "bilimac.pref.showSeekPreviewThumbnail"
        static let defaultExpandDescription = "bilimac.pref.defaultExpandDescription"
        static let showViewPointsBar = "bilimac.pref.showViewPointsBar"
        static let autoEnableSubtitle = "bilimac.pref.autoEnableSubtitle"
        static let pauseOnMinimize = "bilimac.pref.pauseOnMinimize"
        static let autoExitFullscreen = "bilimac.pref.autoExitFullscreen"
        static let enableKeyboardControl = "bilimac.pref.enableKeyboardControl"
        static let showAmbientProgressBar = "bilimac.pref.showAmbientProgressBar"
        static let enableVideoAmbientGlow = "bilimac.pref.enableVideoAmbientGlow"
        static let autoResumePlayback = "bilimac.pref.autoResumePlayback"
        static let reportPlaybackHistory = "bilimac.pref.reportPlaybackHistory"
        static let subtitleFontScale = "bilimac.pref.subtitleFontScale"
        static let subtitleBgOpacity = "bilimac.pref.subtitleBgOpacity"
        static let subtitleBottomPadding = "bilimac.pref.subtitleBottomPadding"
        static let pinnedPlayerQuickActions = "bilimac.pref.pinnedPlayerQuickActions"

        // Danmaku
        static let danmakuEnabled = "bilimac.pref.danmakuEnabled"
        static let danmakuOpacity = "bilimac.pref.danmakuOpacity"
        static let danmakuFontScale = "bilimac.pref.danmakuFontScale"
        static let danmakuFullscreenFontScale = "bilimac.pref.danmakuFullscreenFontScale"
        static let danmakuSpeed = "bilimac.pref.danmakuSpeed"
        static let danmakuAreaRatio = "bilimac.pref.danmakuAreaRatio"
        static let danmakuBlockTop = "bilimac.pref.danmakuBlockTop"
        static let danmakuBlockBottom = "bilimac.pref.danmakuBlockBottom"
        static let danmakuBlockScroll = "bilimac.pref.danmakuBlockScroll"
        static let danmakuBlockColorful = "bilimac.pref.danmakuBlockColorful"
        static let danmakuMergeDuplicate = "bilimac.pref.danmakuMergeDuplicate"
        static let danmakuBlockedKeywords = "bilimac.pref.danmakuBlockedKeywords"

        // Comments & Dynamic
        static let defaultShowCommentsTab = "bilimac.pref.defaultShowCommentsTab"
        static let defaultCommentSort = "bilimac.pref.defaultCommentSort"
        static let blockCommercialComments = "bilimac.pref.blockCommercialComments"
        static let blockedCommentKeywords = "bilimac.pref.blockedCommentKeywords"
        static let blockCommercialDynamics = "bilimac.pref.blockCommercialDynamics"

        // SponsorBlock
        static let sponsorBlockEnabled = "bilimac.pref.sponsorBlockEnabled"
        static let sponsorBlockServer = "bilimac.pref.sponsorBlockServer"
        static let sponsorBlockAutoSkipCategories = "bilimac.pref.sponsorBlockAutoSkipCategories"
        static let sponsorBlockShowToast = "bilimac.pref.sponsorBlockShowToast"

        // Other & Cache
        static let enableAIConclusion = "bilimac.pref.enableAIConclusion"
        static let enableSearchSuggest = "bilimac.pref.enableSearchSuggest"
        static let recordSearchHistory = "bilimac.pref.recordSearchHistory"
        static let maxCacheSizeMB = "bilimac.pref.maxCacheSizeMB"

        // M21–M28 Extended Preferences
        static let customSpeedPresets = "bilimac.pref.customSpeedPresets"
        static let mpvLoudnormMode = "bilimac.pref.mpvLoudnormMode"
        static let mpvMaxVolumePercent = "bilimac.pref.mpvMaxVolumePercent"
        static let mpvBufferSizeMB = "bilimac.pref.mpvBufferSizeMB"
        static let mpvVideoSync = "bilimac.pref.mpvVideoSync"
        static let mpvHwdecMode = "bilimac.pref.mpvHwdecMode"
        static let danmakuClickable = "bilimac.pref.danmakuClickable"
        static let danmakuLineHeight = "bilimac.pref.danmakuLineHeight"
        static let danmakuMaskEnabled = "bilimac.pref.danmakuMaskEnabled"
        static let subtitleBilingualEnabled = "bilimac.pref.subtitleBilingualEnabled"
        static let subtitleLanguagePreference = "bilimac.pref.subtitleLanguagePreference"
        static let commentAntiFraudEnabled = "bilimac.pref.commentAntiFraudEnabled"
        static let recordMyReplies = "bilimac.pref.recordMyReplies"
        static let commentFoldLines = "bilimac.pref.commentFoldLines"
        static let commentMaxAtCount = "bilimac.pref.commentMaxAtCount"
        static let commentBlockAtOnly = "bilimac.pref.commentBlockAtOnly"
        static let commentBlockCopyIntro = "bilimac.pref.commentBlockCopyIntro"
        static let commentTreeFoldDepth = "bilimac.pref.commentTreeFoldDepth"
        static let blockedDynamicKeywords = "bilimac.pref.blockedDynamicKeywords"
        static let dynamicAntiFraudEnabled = "bilimac.pref.dynamicAntiFraudEnabled"
        static let dynamicShowLiveUps = "bilimac.pref.dynamicShowLiveUps"
        static let dynamicWaterfallLayout = "bilimac.pref.dynamicWaterfallLayout"
        static let dynamicLayoutMode = "bilimac.pref.dynamicLayoutMode"
        static let hideLikedMessages = "bilimac.pref.hideLikedMessages"
        static let defaultQuickFavFolderId = "bilimac.pref.defaultQuickFavFolderId"
        static let recommendSourceApp = "bilimac.pref.recommendSourceApp"
        static let blockedFeedPartitions = "bilimac.pref.blockedFeedPartitions"
        static let minFeedViewCount = "bilimac.pref.minFeedViewCount"
        static let recommendExemptFollowed = "bilimac.pref.recommendExemptFollowed"
        static let recommendApplyToRelated = "bilimac.pref.recommendApplyToRelated"
        static let liveFullscreenSCScale = "bilimac.pref.liveFullscreenSCScale"
        static let liveFullscreenSCOpacity = "bilimac.pref.liveFullscreenSCOpacity"
        static let liveAutoWearMedal = "bilimac.pref.liveAutoWearMedal"
        static let liveCDNPreference = "bilimac.pref.liveCDNPreference"
        static let networkProxyURL = "bilimac.pref.networkProxyURL"
        static let networkEnableHTTP2 = "bilimac.pref.networkEnableHTTP2"
        static let networkRetryCount = "bilimac.pref.networkRetryCount"
        static let customDownloadDir = "bilimac.pref.customDownloadDir"
        static let showMenuBarExtra = "bilimac.pref.showMenuBarExtra"
        static let minimizeToTray = "bilimac.pref.minimizeToTray"
        static let quitOnCloseWindow = "bilimac.pref.quitOnCloseWindow"
        static let sidebarOrder = "bilimac.pref.sidebarOrder"
        static let hiddenSidebarItems = "bilimac.pref.hiddenSidebarItems"
        static let customAccentHex = "bilimac.pref.customAccentHex"
        static let pureBlackTheme = "bilimac.pref.pureBlackTheme"
        static let uiScalePercent = "bilimac.pref.uiScalePercent"
        static let imageQualityPercent = "bilimac.pref.imageQualityPercent"
        static let previewLivePhoto = "bilimac.pref.previewLivePhoto"
    }

    static let autoQualityQN = 0
    static let supportedRates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
    static let qualityPresets: [(qn: Int, label: String)] = [
        (0, "自动（杜比 > HDR > 最高）"),
        (129, "HDR Vivid"),
        (127, "8K 超高清"),
        (126, "杜比视界"),
        (125, "HDR 真彩"),
        (120, "4K 超清"),
        (116, "1080P 60帧"),
        (112, "1080P 高码率"),
        (80, "1080P 高清"),
        (64, "720P 高清"),
        (32, "480P 清晰"),
    ]

    private let defaults: UserDefaults

    // MARK: - Appearance & Badges
    var appearanceMode: AppAppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: Keys.appearanceMode) }
    }
    var defaultLaunchSectionRaw: String {
        didSet { defaults.set(defaultLaunchSectionRaw, forKey: Keys.defaultLaunchSectionRaw) }
    }
    var hideSidebarLabels: Bool {
        didSet { defaults.set(hideSidebarLabels, forKey: Keys.hideSidebarLabels) }
    }
    var dynamicBadgeMode: UnreadBadgeMode {
        didSet { defaults.set(dynamicBadgeMode.rawValue, forKey: Keys.dynamicBadgeMode) }
    }
    var messageBadgeMode: UnreadBadgeMode {
        didSet { defaults.set(messageBadgeMode.rawValue, forKey: Keys.messageBadgeMode) }
    }
    var messageUnreadIncludeReply: Bool {
        didSet { defaults.set(messageUnreadIncludeReply, forKey: Keys.messageUnreadIncludeReply) }
    }
    var messageUnreadIncludeAt: Bool {
        didSet { defaults.set(messageUnreadIncludeAt, forKey: Keys.messageUnreadIncludeAt) }
    }
    var messageUnreadIncludeLike: Bool {
        didSet { defaults.set(messageUnreadIncludeLike, forKey: Keys.messageUnreadIncludeLike) }
    }
    var messageUnreadIncludeWhisper: Bool {
        didSet { defaults.set(messageUnreadIncludeWhisper, forKey: Keys.messageUnreadIncludeWhisper) }
    }

    // MARK: - Privacy
    @ObservationIgnored private var _blockedUpMidSet: Set<Int64> = []

    var blockedUpMidSet: Set<Int64> {
        _ = blockedUpMids // 注册 Observation 依赖，确保热门流等仅读取 Set 的视图能感知拉黑变更
        return _blockedUpMidSet
    }

    var blockedUpMids: [Int64] {
        didSet {
            _blockedUpMidSet = Set(blockedUpMids)
            defaults.set(blockedUpMids.map(String.init), forKey: Keys.blockedUpMids)
        }
    }
    var blockedUpNames: [String: String] {
        didSet { defaults.set(blockedUpNames, forKey: Keys.blockedUpNames) }
    }

    // MARK: - Recommend Feed
    var minLikeRatioPercent: Double {
        didSet { defaults.set(minLikeRatioPercent, forKey: Keys.minLikeRatioPercent) }
    }
    var minVideoDurationSeconds: Int {
        didSet { defaults.set(minVideoDurationSeconds, forKey: Keys.minVideoDurationSeconds) }
    }
    var blockedFeedTitleKeywords: [String] {
        didSet { defaults.set(blockedFeedTitleKeywords, forKey: Keys.blockedFeedTitleKeywords) }
    }
    var keepRecommendRefresh: Bool {
        didSet { defaults.set(keepRecommendRefresh, forKey: Keys.keepRecommendRefresh) }
    }

    // MARK: - Audio & Video
    var defaultEngine: PlaybackEngineKind {
        didSet { defaults.set(defaultEngine.rawValue, forKey: Keys.defaultEngine) }
    }
    var enableHardwareDecode: Bool {
        didSet { defaults.set(enableHardwareDecode, forKey: Keys.enableHardwareDecode) }
    }
    var tryLook1080P: Bool {
        didSet { defaults.set(tryLook1080P, forKey: Keys.tryLook1080P) }
    }
    var cdnPreference: VideoCDNPreference {
        didSet { defaults.set(cdnPreference.rawValue, forKey: Keys.cdnPreference) }
    }
    var audioIgnoreCDN: Bool {
        didSet { defaults.set(audioIgnoreCDN, forKey: Keys.audioIgnoreCDN) }
    }
    var defaultQuality: Int {
        didSet { defaults.set(defaultQuality, forKey: Keys.defaultQuality) }
    }
    var preferredCodec: VideoCodecPreference {
        didSet { defaults.set(preferredCodec.rawValue, forKey: Keys.preferredCodec) }
    }
    var preferredAudioQuality: AudioQualityPreference {
        didSet { defaults.set(preferredAudioQuality.rawValue, forKey: Keys.preferredAudioQuality) }
    }
    var preferHighFrameRate: Bool {
        didSet { defaults.set(preferHighFrameRate, forKey: Keys.preferHighFrameRate) }
    }
    var glslShaderDirectoryPath: String {
        didSet { defaults.set(glslShaderDirectoryPath, forKey: Keys.glslShaderDirectoryPath) }
    }
    var mpvAudioDevice: String {
        didSet { defaults.set(mpvAudioDevice, forKey: Keys.mpvAudioDevice) }
    }

    // MARK: - Player
    var defaultPlaybackRate: Float {
        didSet { defaults.set(defaultPlaybackRate, forKey: Keys.defaultPlaybackRate) }
    }
    var superResolutionMode: SuperResolutionMode {
        didSet { defaults.set(superResolutionMode.rawValue, forKey: Keys.superResolutionMode) }
    }
    var playRepeatMode: PlayRepeatMode {
        didSet { defaults.set(playRepeatMode.rawValue, forKey: Keys.playRepeatMode) }
    }
    var pgcAutoSkipOpEd: Bool {
        didSet { defaults.set(pgcAutoSkipOpEd, forKey: Keys.pgcAutoSkipOpEd) }
    }
    var skipIntroSeconds: Int {
        didSet { defaults.set(max(0, skipIntroSeconds), forKey: Keys.skipIntroSeconds) }
    }
    var skipOutroSeconds: Int {
        didSet { defaults.set(max(0, skipOutroSeconds), forKey: Keys.skipOutroSeconds) }
    }
    var skipIntroOutroOnlyForBangumi: Bool {
        didSet { defaults.set(skipIntroOutroOnlyForBangumi, forKey: Keys.skipIntroOutroOnlyForBangumi) }
    }
    var autoPlayOnOpen: Bool {
        didSet { defaults.set(autoPlayOnOpen, forKey: Keys.autoPlayOnOpen) }
    }
    var autoEnterFullscreen: Bool {
        didSet { defaults.set(autoEnterFullscreen, forKey: Keys.autoEnterFullscreen) }
    }
    var enableHapticFeedback: Bool {
        didSet { defaults.set(enableHapticFeedback, forKey: Keys.enableHapticFeedback) }
    }
    var showHighEnergyCurve: Bool {
        didSet { defaults.set(showHighEnergyCurve, forKey: Keys.showHighEnergyCurve) }
    }
    var showSeekPreviewThumbnail: Bool {
        didSet { defaults.set(showSeekPreviewThumbnail, forKey: Keys.showSeekPreviewThumbnail) }
    }
    var defaultExpandDescription: Bool {
        didSet { defaults.set(defaultExpandDescription, forKey: Keys.defaultExpandDescription) }
    }
    var showViewPointsBar: Bool {
        didSet { defaults.set(showViewPointsBar, forKey: Keys.showViewPointsBar) }
    }
    var autoEnableSubtitle: Bool {
        didSet { defaults.set(autoEnableSubtitle, forKey: Keys.autoEnableSubtitle) }
    }
    var pauseOnMinimize: Bool {
        didSet { defaults.set(pauseOnMinimize, forKey: Keys.pauseOnMinimize) }
    }
    var autoExitFullscreen: Bool {
        didSet { defaults.set(autoExitFullscreen, forKey: Keys.autoExitFullscreen) }
    }
    var enableKeyboardControl: Bool {
        didSet { defaults.set(enableKeyboardControl, forKey: Keys.enableKeyboardControl) }
    }
    var showAmbientProgressBar: Bool {
        didSet { defaults.set(showAmbientProgressBar, forKey: Keys.showAmbientProgressBar) }
    }
    var enableVideoAmbientGlow: Bool {
        didSet { defaults.set(enableVideoAmbientGlow, forKey: Keys.enableVideoAmbientGlow) }
    }
    var autoResumePlayback: Bool {
        didSet { defaults.set(autoResumePlayback, forKey: Keys.autoResumePlayback) }
    }
    var reportPlaybackHistory: Bool {
        didSet { defaults.set(reportPlaybackHistory, forKey: Keys.reportPlaybackHistory) }
    }
    var subtitleFontScale: Double {
        didSet { defaults.set(subtitleFontScale, forKey: Keys.subtitleFontScale) }
    }
    var subtitleBgOpacity: Double {
        didSet { defaults.set(subtitleBgOpacity, forKey: Keys.subtitleBgOpacity) }
    }
    var subtitleBottomPadding: Double {
        didSet { defaults.set(subtitleBottomPadding, forKey: Keys.subtitleBottomPadding) }
    }
    var pinnedPlayerQuickActions: [PlayerQuickAction] {
        didSet { defaults.set(pinnedPlayerQuickActions.map(\.rawValue), forKey: Keys.pinnedPlayerQuickActions) }
    }

    // MARK: - Danmaku
    var danmakuEnabled: Bool {
        didSet { defaults.set(danmakuEnabled, forKey: Keys.danmakuEnabled) }
    }
    var danmakuOpacity: Double {
        didSet { defaults.set(danmakuOpacity, forKey: Keys.danmakuOpacity) }
    }
    var danmakuFontScale: Double {
        didSet { defaults.set(danmakuFontScale, forKey: Keys.danmakuFontScale) }
    }
    var danmakuFullscreenFontScale: Double {
        didSet { defaults.set(danmakuFullscreenFontScale, forKey: Keys.danmakuFullscreenFontScale) }
    }
    var danmakuSpeed: Double {
        didSet { defaults.set(danmakuSpeed, forKey: Keys.danmakuSpeed) }
    }
    var danmakuAreaRatio: Double {
        didSet { defaults.set(danmakuAreaRatio, forKey: Keys.danmakuAreaRatio) }
    }
    var danmakuBlockTop: Bool {
        didSet { defaults.set(danmakuBlockTop, forKey: Keys.danmakuBlockTop) }
    }
    var danmakuBlockBottom: Bool {
        didSet { defaults.set(danmakuBlockBottom, forKey: Keys.danmakuBlockBottom) }
    }
    var danmakuBlockScroll: Bool {
        didSet { defaults.set(danmakuBlockScroll, forKey: Keys.danmakuBlockScroll) }
    }
    var danmakuBlockColorful: Bool {
        didSet { defaults.set(danmakuBlockColorful, forKey: Keys.danmakuBlockColorful) }
    }
    var danmakuMergeDuplicate: Bool {
        didSet { defaults.set(danmakuMergeDuplicate, forKey: Keys.danmakuMergeDuplicate) }
    }
    var danmakuBlockedKeywords: [String] {
        didSet { defaults.set(danmakuBlockedKeywords, forKey: Keys.danmakuBlockedKeywords) }
    }

    // MARK: - Comments & Dynamic
    var defaultShowCommentsTab: Bool {
        didSet { defaults.set(defaultShowCommentsTab, forKey: Keys.defaultShowCommentsTab) }
    }
    var defaultCommentSort: ReplySortMode {
        didSet { defaults.set(defaultCommentSort.rawValue, forKey: Keys.defaultCommentSort) }
    }
    var blockCommercialComments: Bool {
        didSet { defaults.set(blockCommercialComments, forKey: Keys.blockCommercialComments) }
    }
    var blockedCommentKeywords: [String] {
        didSet { defaults.set(blockedCommentKeywords, forKey: Keys.blockedCommentKeywords) }
    }
    var blockCommercialDynamics: Bool {
        didSet { defaults.set(blockCommercialDynamics, forKey: Keys.blockCommercialDynamics) }
    }

    // MARK: - SponsorBlock
    var sponsorBlockEnabled: Bool {
        didSet { defaults.set(sponsorBlockEnabled, forKey: Keys.sponsorBlockEnabled) }
    }
    var sponsorBlockServer: String {
        didSet { defaults.set(sponsorBlockServer, forKey: Keys.sponsorBlockServer) }
    }
    var sponsorBlockAutoSkipCategories: Set<SponsorSegmentCategory> {
        didSet {
            let rawValues = sponsorBlockAutoSkipCategories.map(\.rawValue).sorted()
            defaults.set(rawValues, forKey: Keys.sponsorBlockAutoSkipCategories)
        }
    }
    var sponsorBlockShowToast: Bool {
        didSet { defaults.set(sponsorBlockShowToast, forKey: Keys.sponsorBlockShowToast) }
    }

    // MARK: - Other & Cache
    var enableAIConclusion: Bool {
        didSet { defaults.set(enableAIConclusion, forKey: Keys.enableAIConclusion) }
    }
    var enableSearchSuggest: Bool {
        didSet { defaults.set(enableSearchSuggest, forKey: Keys.enableSearchSuggest) }
    }
    var recordSearchHistory: Bool {
        didSet { defaults.set(recordSearchHistory, forKey: Keys.recordSearchHistory) }
    }
    var maxCacheSizeMB: Int {
        didSet {
            let clamped = max(32, min(2048, maxCacheSizeMB))
            defaults.set(clamped, forKey: Keys.maxCacheSizeMB)
            URLCache.shared.memoryCapacity = 8 * 1024 * 1024
            URLCache.shared.diskCapacity = min(clamped, 24) * 1024 * 1024
            BiliImageCache.shared.updateDiskLimit(megabytes: clamped)
        }
    }

    // MARK: - M21–M28 Extended Preferences
    var customSpeedPresets: [Float] {
        didSet { defaults.set(customSpeedPresets.map(Double.init), forKey: Keys.customSpeedPresets) }
    }
    var mpvLoudnormMode: MpvLoudnormMode {
        didSet { defaults.set(mpvLoudnormMode.rawValue, forKey: Keys.mpvLoudnormMode) }
    }
    var mpvMaxVolumePercent: Int {
        didSet { defaults.set(min(200, max(100, mpvMaxVolumePercent)), forKey: Keys.mpvMaxVolumePercent) }
    }
    var mpvBufferSizeMB: Int {
        didSet { defaults.set(min(256, max(16, mpvBufferSizeMB)), forKey: Keys.mpvBufferSizeMB) }
    }
    var mpvVideoSync: String {
        didSet { defaults.set(mpvVideoSync, forKey: Keys.mpvVideoSync) }
    }
    var mpvHwdecMode: MpvHwdecMode {
        didSet { defaults.set(mpvHwdecMode.rawValue, forKey: Keys.mpvHwdecMode) }
    }
    var danmakuClickable: Bool {
        didSet { defaults.set(danmakuClickable, forKey: Keys.danmakuClickable) }
    }
    var danmakuLineHeight: Double {
        didSet { defaults.set(danmakuLineHeight, forKey: Keys.danmakuLineHeight) }
    }
    var danmakuMaskEnabled: Bool {
        didSet { defaults.set(danmakuMaskEnabled, forKey: Keys.danmakuMaskEnabled) }
    }
    var subtitleBilingualEnabled: Bool {
        didSet { defaults.set(subtitleBilingualEnabled, forKey: Keys.subtitleBilingualEnabled) }
    }
    var subtitleLanguagePreference: String {
        didSet { defaults.set(subtitleLanguagePreference, forKey: Keys.subtitleLanguagePreference) }
    }
    var commentAntiFraudEnabled: Bool {
        didSet { defaults.set(commentAntiFraudEnabled, forKey: Keys.commentAntiFraudEnabled) }
    }
    var recordMyReplies: Bool {
        didSet { defaults.set(recordMyReplies, forKey: Keys.recordMyReplies) }
    }
    var commentFoldLines: Int {
        didSet { defaults.set(max(0, commentFoldLines), forKey: Keys.commentFoldLines) }
    }
    var commentMaxAtCount: Int {
        didSet { defaults.set(max(0, commentMaxAtCount), forKey: Keys.commentMaxAtCount) }
    }
    var commentBlockAtOnly: Bool {
        didSet { defaults.set(commentBlockAtOnly, forKey: Keys.commentBlockAtOnly) }
    }
    var commentBlockCopyIntro: Bool {
        didSet { defaults.set(commentBlockCopyIntro, forKey: Keys.commentBlockCopyIntro) }
    }
    var commentTreeFoldDepth: Int {
        didSet { defaults.set(min(6, max(1, commentTreeFoldDepth)), forKey: Keys.commentTreeFoldDepth) }
    }
    var blockedDynamicKeywords: [String] {
        didSet { defaults.set(blockedDynamicKeywords, forKey: Keys.blockedDynamicKeywords) }
    }
    var dynamicAntiFraudEnabled: Bool {
        didSet { defaults.set(dynamicAntiFraudEnabled, forKey: Keys.dynamicAntiFraudEnabled) }
    }
    var dynamicShowLiveUps: Bool {
        didSet { defaults.set(dynamicShowLiveUps, forKey: Keys.dynamicShowLiveUps) }
    }
    var dynamicLayoutMode: DynamicLayoutMode {
        didSet {
            defaults.set(dynamicLayoutMode.rawValue, forKey: Keys.dynamicLayoutMode)
            let waterfall = dynamicLayoutMode != .singleColumn
            if dynamicWaterfallLayout != waterfall {
                dynamicWaterfallLayout = waterfall
            }
        }
    }
    var dynamicWaterfallLayout: Bool {
        didSet { defaults.set(dynamicWaterfallLayout, forKey: Keys.dynamicWaterfallLayout) }
    }
    var hideLikedMessages: Bool {
        didSet { defaults.set(hideLikedMessages, forKey: Keys.hideLikedMessages) }
    }
    var defaultQuickFavFolderId: Int64 {
        didSet { defaults.set(Int(defaultQuickFavFolderId), forKey: Keys.defaultQuickFavFolderId) }
    }
    var recommendSourceApp: Bool {
        didSet { defaults.set(recommendSourceApp, forKey: Keys.recommendSourceApp) }
    }
    var blockedFeedPartitions: [String] {
        didSet { defaults.set(blockedFeedPartitions, forKey: Keys.blockedFeedPartitions) }
    }
    var minFeedViewCount: Int {
        didSet { defaults.set(max(0, minFeedViewCount), forKey: Keys.minFeedViewCount) }
    }
    var recommendExemptFollowed: Bool {
        didSet { defaults.set(recommendExemptFollowed, forKey: Keys.recommendExemptFollowed) }
    }
    var recommendApplyToRelated: Bool {
        didSet { defaults.set(recommendApplyToRelated, forKey: Keys.recommendApplyToRelated) }
    }
    var liveFullscreenSCScale: Double {
        didSet { defaults.set(liveFullscreenSCScale, forKey: Keys.liveFullscreenSCScale) }
    }
    var liveFullscreenSCOpacity: Double {
        didSet { defaults.set(liveFullscreenSCOpacity, forKey: Keys.liveFullscreenSCOpacity) }
    }
    var liveAutoWearMedal: Bool {
        didSet { defaults.set(liveAutoWearMedal, forKey: Keys.liveAutoWearMedal) }
    }
    var liveCDNPreference: String {
        didSet { defaults.set(liveCDNPreference, forKey: Keys.liveCDNPreference) }
    }
    var networkProxyURL: String {
        didSet { defaults.set(networkProxyURL, forKey: Keys.networkProxyURL) }
    }
    var networkEnableHTTP2: Bool {
        didSet { defaults.set(networkEnableHTTP2, forKey: Keys.networkEnableHTTP2) }
    }
    var networkRetryCount: Int {
        didSet { defaults.set(min(5, max(0, networkRetryCount)), forKey: Keys.networkRetryCount) }
    }
    var customDownloadDir: String {
        didSet { defaults.set(customDownloadDir, forKey: Keys.customDownloadDir) }
    }
    var showMenuBarExtra: Bool {
        didSet { defaults.set(showMenuBarExtra, forKey: Keys.showMenuBarExtra) }
    }
    var minimizeToTray: Bool {
        didSet { defaults.set(minimizeToTray, forKey: Keys.minimizeToTray) }
    }
    var quitOnCloseWindow: Bool {
        didSet { defaults.set(quitOnCloseWindow, forKey: Keys.quitOnCloseWindow) }
    }
    var sidebarOrder: [String] {
        didSet { defaults.set(sidebarOrder, forKey: Keys.sidebarOrder) }
    }
    var hiddenSidebarItems: [String] {
        didSet { defaults.set(hiddenSidebarItems, forKey: Keys.hiddenSidebarItems) }
    }
    var customAccentHex: String {
        didSet {
            defaults.set(customAccentHex, forKey: Keys.customAccentHex)
            BiliThemeAccentStore.update(hex: customAccentHex)
        }
    }
    var pureBlackTheme: Bool {
        didSet { defaults.set(pureBlackTheme, forKey: Keys.pureBlackTheme) }
    }
    var uiScalePercent: Int {
        didSet { defaults.set(min(130, max(80, uiScalePercent)), forKey: Keys.uiScalePercent) }
    }
    var imageQualityPercent: Int {
        didSet {
            let clamped = min(100, max(30, imageQualityPercent))
            defaults.set(clamped, forKey: Keys.imageQualityPercent)
            BiliImageQualityStore.update(clamped)
        }
    }
    var previewLivePhoto: Bool {
        didSet { defaults.set(previewLivePhoto, forKey: Keys.previewLivePhoto) }
    }

    var commentFilterPolicy: CommentFilterPolicy {
        CommentFilterPolicy(
            maxAtCount: commentMaxAtCount,
            blockAtOnly: commentBlockAtOnly,
            blockCopyIntro: commentBlockCopyIntro,
            blockCommercial: blockCommercialComments,
            blockedKeywords: blockedCommentKeywords
        )
    }

    var mpvAdvancedConfig: MpvAdvancedConfig {
        MpvAdvancedConfig(
            loudnormMode: mpvLoudnormMode,
            maxVolumePercent: mpvMaxVolumePercent,
            videoBufferMB: mpvBufferSizeMB,
            videoSync: mpvVideoSync,
            hwdecMode: mpvHwdecMode
        )
    }

    var networkAdvancedConfig: NetworkAdvancedConfig {
        NetworkAdvancedConfig(
            proxyHostPort: networkProxyURL,
            enableHTTP2: networkEnableHTTP2,
            retryCount: networkRetryCount,
            liveCDNHost: liveCDNPreference
        )
    }

    var danmakuRenderConfig: DanmakuRenderConfig {
        DanmakuRenderConfig(
            isEnabled: danmakuEnabled,
            opacity: danmakuOpacity,
            fontSizeScale: danmakuFontScale,
            lineHeight: danmakuLineHeight,
            speedMultiplier: danmakuSpeed,
            displayAreaRatio: danmakuAreaRatio,
            blockScroll: danmakuBlockScroll,
            blockTop: danmakuBlockTop,
            blockBottom: danmakuBlockBottom,
            blockColorful: danmakuBlockColorful,
            mergeDuplicate: danmakuMergeDuplicate,
            blockedKeywords: danmakuBlockedKeywords
        )
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        self.appearanceMode = AppAppearanceMode(rawValue: defaults.string(forKey: Keys.appearanceMode) ?? "") ?? .system
        self.defaultLaunchSectionRaw = defaults.string(forKey: Keys.defaultLaunchSectionRaw) ?? "推荐"
        self.hideSidebarLabels = defaults.bool(forKey: Keys.hideSidebarLabels)
        self.dynamicBadgeMode = UnreadBadgeMode(rawValue: defaults.string(forKey: Keys.dynamicBadgeMode) ?? "") ?? .number
        self.messageBadgeMode = UnreadBadgeMode(rawValue: defaults.string(forKey: Keys.messageBadgeMode) ?? "") ?? .number
        self.messageUnreadIncludeReply = defaults.object(forKey: Keys.messageUnreadIncludeReply) as? Bool ?? true
        self.messageUnreadIncludeAt = defaults.object(forKey: Keys.messageUnreadIncludeAt) as? Bool ?? true
        self.messageUnreadIncludeLike = defaults.object(forKey: Keys.messageUnreadIncludeLike) as? Bool ?? true
        self.messageUnreadIncludeWhisper = defaults.object(forKey: Keys.messageUnreadIncludeWhisper) as? Bool ?? true

        let loadedBlocked = (defaults.stringArray(forKey: Keys.blockedUpMids) ?? []).compactMap(Int64.init)
        self.blockedUpMids = loadedBlocked
        self._blockedUpMidSet = Set(loadedBlocked)
        self.blockedUpNames = (defaults.dictionary(forKey: Keys.blockedUpNames) as? [String: String]) ?? [:]

        self.minLikeRatioPercent = defaults.object(forKey: Keys.minLikeRatioPercent) as? Double ?? 0
        self.minVideoDurationSeconds = defaults.integer(forKey: Keys.minVideoDurationSeconds)
        self.blockedFeedTitleKeywords = defaults.stringArray(forKey: Keys.blockedFeedTitleKeywords) ?? []
        self.keepRecommendRefresh = defaults.object(forKey: Keys.keepRecommendRefresh) as? Bool ?? true

        self.defaultEngine = PlaybackEngineKind(rawValue: defaults.string(forKey: Keys.defaultEngine) ?? "") ?? .avplayer
        self.enableHardwareDecode = defaults.object(forKey: Keys.enableHardwareDecode) as? Bool ?? true
        self.tryLook1080P = defaults.object(forKey: Keys.tryLook1080P) as? Bool ?? true
        self.cdnPreference = VideoCDNPreference(rawValue: defaults.string(forKey: Keys.cdnPreference) ?? "") ?? .auto
        self.audioIgnoreCDN = defaults.bool(forKey: Keys.audioIgnoreCDN)
        if defaults.object(forKey: Keys.defaultQuality) != nil {
            self.defaultQuality = max(0, defaults.integer(forKey: Keys.defaultQuality))
        } else {
            self.defaultQuality = 80
        }
        self.preferredCodec = VideoCodecPreference(rawValue: defaults.string(forKey: Keys.preferredCodec) ?? "") ?? .auto
        self.preferredAudioQuality = AudioQualityPreference(rawValue: defaults.string(forKey: Keys.preferredAudioQuality) ?? "") ?? .auto
        self.preferHighFrameRate = defaults.object(forKey: Keys.preferHighFrameRate) as? Bool ?? true
        self.glslShaderDirectoryPath = defaults.string(forKey: Keys.glslShaderDirectoryPath) ?? ""
        let storedAudioDev = defaults.string(forKey: Keys.mpvAudioDevice)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.mpvAudioDevice = (storedAudioDev?.isEmpty == false) ? storedAudioDev! : "auto"

        let storedRate = defaults.float(forKey: Keys.defaultPlaybackRate)
        self.defaultPlaybackRate = storedRate > 0 ? storedRate : 1.0
        self.superResolutionMode = SuperResolutionMode(rawValue: defaults.string(forKey: Keys.superResolutionMode) ?? "") ?? .disabled
        self.playRepeatMode = PlayRepeatMode(rawValue: defaults.string(forKey: Keys.playRepeatMode) ?? "") ?? .pause
        self.pgcAutoSkipOpEd = defaults.object(forKey: Keys.pgcAutoSkipOpEd) as? Bool ?? true
        self.skipIntroSeconds = max(0, defaults.integer(forKey: Keys.skipIntroSeconds))
        self.skipOutroSeconds = max(0, defaults.integer(forKey: Keys.skipOutroSeconds))
        self.skipIntroOutroOnlyForBangumi = defaults.object(forKey: Keys.skipIntroOutroOnlyForBangumi) as? Bool ?? true
        self.autoPlayOnOpen = defaults.object(forKey: Keys.autoPlayOnOpen) as? Bool ?? true
        self.autoEnterFullscreen = defaults.bool(forKey: Keys.autoEnterFullscreen)
        self.enableHapticFeedback = defaults.object(forKey: Keys.enableHapticFeedback) as? Bool ?? true
        self.showHighEnergyCurve = defaults.object(forKey: Keys.showHighEnergyCurve) as? Bool ?? true
        self.showSeekPreviewThumbnail = defaults.object(forKey: Keys.showSeekPreviewThumbnail) as? Bool ?? true
        self.defaultExpandDescription = defaults.bool(forKey: Keys.defaultExpandDescription)
        self.showViewPointsBar = defaults.object(forKey: Keys.showViewPointsBar) as? Bool ?? true
        self.autoEnableSubtitle = defaults.object(forKey: Keys.autoEnableSubtitle) as? Bool ?? true
        self.pauseOnMinimize = defaults.bool(forKey: Keys.pauseOnMinimize)
        self.autoExitFullscreen = defaults.object(forKey: Keys.autoExitFullscreen) as? Bool ?? true
        self.enableKeyboardControl = defaults.object(forKey: Keys.enableKeyboardControl) as? Bool ?? true
        self.showAmbientProgressBar = defaults.object(forKey: Keys.showAmbientProgressBar) as? Bool ?? true
        self.enableVideoAmbientGlow = defaults.object(forKey: Keys.enableVideoAmbientGlow) as? Bool ?? true
        self.autoResumePlayback = defaults.object(forKey: Keys.autoResumePlayback) as? Bool ?? true
        self.reportPlaybackHistory = defaults.object(forKey: Keys.reportPlaybackHistory) as? Bool ?? true
        self.subtitleFontScale = min(2.0, max(0.6, defaults.object(forKey: Keys.subtitleFontScale) as? Double ?? 1.0))
        self.subtitleBgOpacity = min(1.0, max(0.0, defaults.object(forKey: Keys.subtitleBgOpacity) as? Double ?? 0.67))
        self.subtitleBottomPadding = min(120, max(8, defaults.object(forKey: Keys.subtitleBottomPadding) as? Double ?? 24))
        if let savedPinned = defaults.stringArray(forKey: Keys.pinnedPlayerQuickActions) {
            self.pinnedPlayerQuickActions = savedPinned.compactMap(PlayerQuickAction.init(rawValue:))
        } else {
            self.pinnedPlayerQuickActions = [.audioOnly]
        }

        self.danmakuEnabled = defaults.object(forKey: Keys.danmakuEnabled) as? Bool ?? true
        self.danmakuOpacity = min(1.0, max(0.2, defaults.object(forKey: Keys.danmakuOpacity) as? Double ?? 0.85))
        self.danmakuFontScale = min(1.5, max(0.7, defaults.object(forKey: Keys.danmakuFontScale) as? Double ?? 1.0))
        self.danmakuFullscreenFontScale = min(2.0, max(0.7, defaults.object(forKey: Keys.danmakuFullscreenFontScale) as? Double ?? 1.25))
        self.danmakuSpeed = min(1.6, max(0.6, defaults.object(forKey: Keys.danmakuSpeed) as? Double ?? 1.0))
        self.danmakuAreaRatio = min(1.0, max(0.25, defaults.object(forKey: Keys.danmakuAreaRatio) as? Double ?? 0.75))
        self.danmakuBlockTop = defaults.bool(forKey: Keys.danmakuBlockTop)
        self.danmakuBlockBottom = defaults.bool(forKey: Keys.danmakuBlockBottom)
        self.danmakuBlockScroll = defaults.bool(forKey: Keys.danmakuBlockScroll)
        self.danmakuBlockColorful = defaults.bool(forKey: Keys.danmakuBlockColorful)
        self.danmakuMergeDuplicate = defaults.bool(forKey: Keys.danmakuMergeDuplicate)
        self.danmakuBlockedKeywords = defaults.stringArray(forKey: Keys.danmakuBlockedKeywords) ?? []

        self.defaultShowCommentsTab = defaults.object(forKey: Keys.defaultShowCommentsTab) as? Bool ?? true
        if defaults.object(forKey: Keys.defaultCommentSort) != nil,
           let parsedSort = ReplySortMode(rawValue: defaults.integer(forKey: Keys.defaultCommentSort)) {
            self.defaultCommentSort = parsedSort
        } else {
            self.defaultCommentSort = .hot
        }
        self.blockCommercialComments = defaults.bool(forKey: Keys.blockCommercialComments)
        self.blockedCommentKeywords = defaults.stringArray(forKey: Keys.blockedCommentKeywords) ?? []
        self.blockCommercialDynamics = defaults.bool(forKey: Keys.blockCommercialDynamics)

        self.sponsorBlockEnabled = defaults.object(forKey: Keys.sponsorBlockEnabled) as? Bool ?? true
        let storedServer = defaults.string(forKey: Keys.sponsorBlockServer)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sponsorBlockServer = (storedServer?.isEmpty == false) ? storedServer! : BiliHost.sponsorBlock
        if let savedRaw = defaults.stringArray(forKey: Keys.sponsorBlockAutoSkipCategories) {
            self.sponsorBlockAutoSkipCategories = Set(savedRaw.compactMap(SponsorSegmentCategory.init(rawValue:)))
        } else {
            self.sponsorBlockAutoSkipCategories = [.sponsor]
        }
        self.sponsorBlockShowToast = defaults.object(forKey: Keys.sponsorBlockShowToast) as? Bool ?? true

        self.enableAIConclusion = defaults.object(forKey: Keys.enableAIConclusion) as? Bool ?? true
        self.enableSearchSuggest = defaults.object(forKey: Keys.enableSearchSuggest) as? Bool ?? true
        self.recordSearchHistory = defaults.object(forKey: Keys.recordSearchHistory) as? Bool ?? true
        let storedMaxCache = defaults.integer(forKey: Keys.maxCacheSizeMB)
        let resolvedMaxCache = storedMaxCache >= 32 ? min(2048, storedMaxCache) : 64
        self.maxCacheSizeMB = resolvedMaxCache
        URLCache.shared.memoryCapacity = 8 * 1024 * 1024
        URLCache.shared.diskCapacity = min(resolvedMaxCache, 24) * 1024 * 1024
        BiliImageCache.shared.updateDiskLimit(megabytes: resolvedMaxCache)

        if let savedSpeeds = defaults.array(forKey: Keys.customSpeedPresets) as? [Double], !savedSpeeds.isEmpty {
            self.customSpeedPresets = savedSpeeds.map(Float.init)
        } else {
            self.customSpeedPresets = AppSettings.supportedRates
        }
        self.mpvLoudnormMode = MpvLoudnormMode(rawValue: defaults.string(forKey: Keys.mpvLoudnormMode) ?? "") ?? .off
        let storedMaxVol = defaults.integer(forKey: Keys.mpvMaxVolumePercent)
        self.mpvMaxVolumePercent = storedMaxVol >= 100 ? min(200, storedMaxVol) : 100
        let storedBuf = defaults.integer(forKey: Keys.mpvBufferSizeMB)
        self.mpvBufferSizeMB = storedBuf >= 16 ? min(256, storedBuf) : 128
        self.mpvVideoSync = defaults.string(forKey: Keys.mpvVideoSync) ?? "audio"
        self.mpvHwdecMode = MpvHwdecMode(rawValue: defaults.string(forKey: Keys.mpvHwdecMode) ?? "") ?? .autoSafe
        self.danmakuClickable = defaults.object(forKey: Keys.danmakuClickable) as? Bool ?? true
        self.danmakuLineHeight = defaults.object(forKey: Keys.danmakuLineHeight) as? Double ?? 1.25
        self.danmakuMaskEnabled = defaults.object(forKey: Keys.danmakuMaskEnabled) as? Bool ?? true
        self.subtitleBilingualEnabled = defaults.bool(forKey: Keys.subtitleBilingualEnabled)
        self.subtitleLanguagePreference = defaults.string(forKey: Keys.subtitleLanguagePreference) ?? "zh-CN"
        self.commentAntiFraudEnabled = defaults.object(forKey: Keys.commentAntiFraudEnabled) as? Bool ?? true
        self.recordMyReplies = defaults.object(forKey: Keys.recordMyReplies) as? Bool ?? true
        self.commentFoldLines = defaults.object(forKey: Keys.commentFoldLines) as? Int ?? 6
        self.commentMaxAtCount = defaults.integer(forKey: Keys.commentMaxAtCount)
        self.commentBlockAtOnly = defaults.bool(forKey: Keys.commentBlockAtOnly)
        self.commentBlockCopyIntro = defaults.bool(forKey: Keys.commentBlockCopyIntro)
        let storedDepth = defaults.integer(forKey: Keys.commentTreeFoldDepth)
        self.commentTreeFoldDepth = storedDepth >= 1 ? min(6, storedDepth) : 3
        self.blockedDynamicKeywords = defaults.stringArray(forKey: Keys.blockedDynamicKeywords) ?? []
        self.dynamicAntiFraudEnabled = defaults.object(forKey: Keys.dynamicAntiFraudEnabled) as? Bool ?? true
        self.dynamicShowLiveUps = defaults.object(forKey: Keys.dynamicShowLiveUps) as? Bool ?? true
        let savedLayoutMode: DynamicLayoutMode = {
            if let raw = defaults.string(forKey: Keys.dynamicLayoutMode),
               let parsed = DynamicLayoutMode(rawValue: raw) {
                return parsed
            }
            if let legacyBool = defaults.object(forKey: Keys.dynamicWaterfallLayout) as? Bool {
                return legacyBool ? .adaptive : .singleColumn
            }
            return .adaptive
        }()
        self.dynamicLayoutMode = savedLayoutMode
        self.dynamicWaterfallLayout = savedLayoutMode != .singleColumn
        self.hideLikedMessages = defaults.bool(forKey: Keys.hideLikedMessages)
        self.defaultQuickFavFolderId = Int64(defaults.integer(forKey: Keys.defaultQuickFavFolderId))
        self.recommendSourceApp = defaults.bool(forKey: Keys.recommendSourceApp)
        self.blockedFeedPartitions = defaults.stringArray(forKey: Keys.blockedFeedPartitions) ?? []
        self.minFeedViewCount = max(0, defaults.integer(forKey: Keys.minFeedViewCount))
        self.recommendExemptFollowed = defaults.object(forKey: Keys.recommendExemptFollowed) as? Bool ?? true
        self.recommendApplyToRelated = defaults.bool(forKey: Keys.recommendApplyToRelated)
        self.liveFullscreenSCScale = defaults.object(forKey: Keys.liveFullscreenSCScale) as? Double ?? 1.0
        self.liveFullscreenSCOpacity = defaults.object(forKey: Keys.liveFullscreenSCOpacity) as? Double ?? 0.9
        self.liveAutoWearMedal = defaults.bool(forKey: Keys.liveAutoWearMedal)
        self.liveCDNPreference = defaults.string(forKey: Keys.liveCDNPreference) ?? "auto"
        self.networkProxyURL = defaults.string(forKey: Keys.networkProxyURL) ?? ""
        self.networkEnableHTTP2 = defaults.object(forKey: Keys.networkEnableHTTP2) as? Bool ?? true
        let storedRetry = defaults.object(forKey: Keys.networkRetryCount) as? Int ?? 2
        self.networkRetryCount = min(5, max(0, storedRetry))
        self.customDownloadDir = defaults.string(forKey: Keys.customDownloadDir) ?? ""
        self.showMenuBarExtra = defaults.object(forKey: Keys.showMenuBarExtra) as? Bool ?? true
        self.minimizeToTray = defaults.bool(forKey: Keys.minimizeToTray)
        self.quitOnCloseWindow = defaults.object(forKey: Keys.quitOnCloseWindow) as? Bool ?? false
        self.sidebarOrder = defaults.stringArray(forKey: Keys.sidebarOrder) ?? []
        self.hiddenSidebarItems = defaults.stringArray(forKey: Keys.hiddenSidebarItems) ?? []
        let loadedAccentHex = defaults.string(forKey: Keys.customAccentHex) ?? ""
        self.customAccentHex = loadedAccentHex
        BiliThemeAccentStore.update(hex: loadedAccentHex)
        self.pureBlackTheme = defaults.bool(forKey: Keys.pureBlackTheme)
        let storedScale = defaults.integer(forKey: Keys.uiScalePercent)
        self.uiScalePercent = storedScale >= 80 ? min(130, storedScale) : 100
        let storedImgQ = defaults.integer(forKey: Keys.imageQualityPercent)
        let resolvedImgQ = storedImgQ >= 30 ? min(100, storedImgQ) : 85
        self.imageQualityPercent = resolvedImgQ
        self.previewLivePhoto = defaults.object(forKey: Keys.previewLivePhoto) as? Bool ?? true
        BiliImageQualityStore.update(resolvedImgQ)
    }

    func blockUp(mid: Int64, name: String) {
        guard mid > 0 else { return }
        if !blockedUpMids.contains(mid) {
            blockedUpMids.append(mid)
        }
        if !name.isEmpty {
            var copy = blockedUpNames
            copy[String(mid)] = name
            blockedUpNames = copy
        }
    }

    func unblockUp(mid: Int64) {
        blockedUpMids.removeAll { $0 == mid }
        var copy = blockedUpNames
        copy.removeValue(forKey: String(mid))
        blockedUpNames = copy
    }

    func mergeServerBlacklist(_ entries: [(mid: Int64, name: String)]) {
        guard !entries.isEmpty else { return }
        var existingSet = Set(blockedUpMids)
        var mids = blockedUpMids
        var names = blockedUpNames
        var changedMids = false
        var changedNames = false

        for entry in entries where entry.mid > 0 {
            if existingSet.insert(entry.mid).inserted {
                mids.append(entry.mid)
                changedMids = true
            }
            if !entry.name.isEmpty && names[String(entry.mid)] != entry.name {
                names[String(entry.mid)] = entry.name
                changedNames = true
            }
        }
        if changedMids {
            blockedUpMids = mids
        }
        if changedNames {
            blockedUpNames = names
        }
    }

    func shouldFilterFeedItem(_ item: VideoCardItem) -> Bool {
        if item.owner.mid > 0 && blockedUpMids.contains(item.owner.mid) {
            return true
        }
        if recommendExemptFollowed && item.isFollowed {
            return false
        }
        if minVideoDurationSeconds > 0 && item.duration > 0 && item.duration < minVideoDurationSeconds {
            return true
        }
        if minFeedViewCount > 0 && item.stat.view > 0 && item.stat.view < minFeedViewCount {
            return true
        }
        if minLikeRatioPercent > 0 && item.stat.view > 100 && item.stat.like > 0 {
            let ratio = (Double(item.stat.like) / Double(item.stat.view)) * 100.0
            if ratio < minLikeRatioPercent {
                return true
            }
        }
        if !blockedFeedTitleKeywords.isEmpty {
            let lowerTitle = item.title.lowercased()
            for kw in blockedFeedTitleKeywords where !kw.isEmpty {
                if lowerTitle.contains(kw.lowercased()) {
                    return true
                }
            }
        }
        if !blockedFeedPartitions.isEmpty {
            let lowerTitle = item.title.lowercased()
            let lowerOwner = item.owner.name.lowercased()
            for partition in blockedFeedPartitions where !partition.isEmpty {
                let p = partition.lowercased()
                if lowerTitle.contains(p) || lowerOwner.contains(p) {
                    return true
                }
            }
        }
        return false
    }

    func toggleSponsorCategory(_ category: SponsorSegmentCategory, enabled: Bool) {
        var copy = sponsorBlockAutoSkipCategories
        if enabled {
            copy.insert(category)
        } else {
            copy.remove(category)
        }
        sponsorBlockAutoSkipCategories = copy
    }

    func resetSponsorBlockServer() {
        sponsorBlockServer = BiliHost.sponsorBlock
    }

    func isPlayerQuickActionPinned(_ action: PlayerQuickAction) -> Bool {
        pinnedPlayerQuickActions.contains(action)
    }

    func togglePlayerQuickAction(_ action: PlayerQuickAction) {
        var copy = pinnedPlayerQuickActions
        if let idx = copy.firstIndex(of: action) {
            copy.remove(at: idx)
        } else {
            copy.append(action)
        }
        pinnedPlayerQuickActions = copy
    }

    // MARK: - WebDAV 配置同步快照

    struct SettingsBackupSnapshot: Codable, Sendable {
        let defaultEngine: String
        let defaultQuality: Int
        let defaultPlaybackRate: Float
        let preferredCodec: String
        let preferredAudioQuality: String
        let autoResumePlayback: Bool
        let reportPlaybackHistory: Bool
        let pgcAutoSkipOpEd: Bool?
        let danmakuEnabled: Bool
        let danmakuOpacity: Double
        let danmakuFontScale: Double
        let danmakuFullscreenFontScale: Double?
        let danmakuSpeed: Double
        let danmakuAreaRatio: Double
        let danmakuBlockTop: Bool
        let danmakuBlockBottom: Bool
        let danmakuBlockScroll: Bool
        let danmakuBlockedKeywords: [String]
        let sponsorBlockEnabled: Bool
        let sponsorBlockServer: String
        let sponsorBlockAutoSkipCategories: [String]
        let sponsorBlockShowToast: Bool
    }

    func exportBackupData() -> Data? {
        let snapshot = SettingsBackupSnapshot(
            defaultEngine: defaultEngine.rawValue,
            defaultQuality: defaultQuality,
            defaultPlaybackRate: defaultPlaybackRate,
            preferredCodec: preferredCodec.rawValue,
            preferredAudioQuality: preferredAudioQuality.rawValue,
            autoResumePlayback: autoResumePlayback,
            reportPlaybackHistory: reportPlaybackHistory,
            pgcAutoSkipOpEd: pgcAutoSkipOpEd,
            danmakuEnabled: danmakuEnabled,
            danmakuOpacity: danmakuOpacity,
            danmakuFontScale: danmakuFontScale,
            danmakuFullscreenFontScale: danmakuFullscreenFontScale,
            danmakuSpeed: danmakuSpeed,
            danmakuAreaRatio: danmakuAreaRatio,
            danmakuBlockTop: danmakuBlockTop,
            danmakuBlockBottom: danmakuBlockBottom,
            danmakuBlockScroll: danmakuBlockScroll,
            danmakuBlockedKeywords: danmakuBlockedKeywords,
            sponsorBlockEnabled: sponsorBlockEnabled,
            sponsorBlockServer: sponsorBlockServer,
            sponsorBlockAutoSkipCategories: sponsorBlockAutoSkipCategories.map(\.rawValue).sorted(),
            sponsorBlockShowToast: sponsorBlockShowToast
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(snapshot)
    }

    func importBackupData(_ data: Data) -> Bool {
        guard let snapshot = try? JSONDecoder().decode(SettingsBackupSnapshot.self, from: data) else {
            return false
        }
        if let engine = PlaybackEngineKind(rawValue: snapshot.defaultEngine) {
            defaultEngine = engine
        }
        if snapshot.defaultQuality > 0 {
            defaultQuality = snapshot.defaultQuality
        }
        if snapshot.defaultPlaybackRate > 0 {
            defaultPlaybackRate = snapshot.defaultPlaybackRate
        }
        if let codec = VideoCodecPreference(rawValue: snapshot.preferredCodec) {
            preferredCodec = codec
        }
        if let audio = AudioQualityPreference(rawValue: snapshot.preferredAudioQuality) {
            preferredAudioQuality = audio
        }
        autoResumePlayback = snapshot.autoResumePlayback
        reportPlaybackHistory = snapshot.reportPlaybackHistory
        if let autoSkipOpEd = snapshot.pgcAutoSkipOpEd {
            pgcAutoSkipOpEd = autoSkipOpEd
        }
        danmakuEnabled = snapshot.danmakuEnabled
        danmakuOpacity = min(1.0, max(0.2, snapshot.danmakuOpacity))
        danmakuFontScale = min(1.5, max(0.7, snapshot.danmakuFontScale))
        if let fsScale = snapshot.danmakuFullscreenFontScale {
            danmakuFullscreenFontScale = min(2.0, max(0.7, fsScale))
        }
        danmakuSpeed = min(1.6, max(0.6, snapshot.danmakuSpeed))
        danmakuAreaRatio = min(1.0, max(0.25, snapshot.danmakuAreaRatio))
        danmakuBlockTop = snapshot.danmakuBlockTop
        danmakuBlockBottom = snapshot.danmakuBlockBottom
        danmakuBlockScroll = snapshot.danmakuBlockScroll
        danmakuBlockedKeywords = snapshot.danmakuBlockedKeywords
        sponsorBlockEnabled = snapshot.sponsorBlockEnabled
        if !snapshot.sponsorBlockServer.isEmpty {
            sponsorBlockServer = snapshot.sponsorBlockServer
        }
        sponsorBlockAutoSkipCategories = Set(snapshot.sponsorBlockAutoSkipCategories.compactMap(SponsorSegmentCategory.init(rawValue:)))
        sponsorBlockShowToast = snapshot.sponsorBlockShowToast
        return true
    }
}
