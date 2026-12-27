import AppKit
import AVFoundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import BiliAPI
import BiliDesign
import BiliMedia

struct QualityOption: Identifiable, Hashable, Sendable {
    let qn: Int
    let label: String

    var id: Int { qn }
}

enum VideoSidebarTab: String, CaseIterable, Identifiable, Sendable {
    case related = "相关视频"
    case comments = "评论"

    var id: String { rawValue }
}

struct SelectedDanmakuState: Equatable, Sendable {
    let entry: DanmakuEntry
    let anchorPoint: CGPoint
}

struct PgcSeasonPlaybackMemory: Codable, Sendable, Equatable {
    var epId: Int64
    var cid: Int64
    var sectionIndex: Int?
    var timeSeconds: Double
    var updatedAt: TimeInterval
}

struct CidPlaybackMemory: Codable, Sendable, Equatable {
    var timeSeconds: Double
    var duration: Double
    var updatedAt: TimeInterval
}

/// Lightweight local playback memory synced alongside Bilibili server heartbeats.
/// Guarantees instant episode & timestamp restoration for PGC seasons, multi-P UGC videos,
/// and offline/unauthenticated sessions.
@MainActor
final class PlaybackMemoryStore {
    static let shared = PlaybackMemoryStore()

    private let defaults = UserDefaults.standard
    private let pgcKey = "bilimac.playbackMemory.pgcSeasons.v1"
    private let cidKey = "bilimac.playbackMemory.cidProgress.v1"
    private let ugcPageKey = "bilimac.playbackMemory.ugcPages.v1"
    private let maxEntries = 200

    private var pgcSeasons: [String: PgcSeasonPlaybackMemory] = [:]
    private var cidProgress: [String: CidPlaybackMemory] = [:]
    private var ugcPages: [String: Int64] = [:]

    private init() {
        if let data = defaults.data(forKey: pgcKey),
           let decoded = try? JSONDecoder().decode([String: PgcSeasonPlaybackMemory].self, from: data) {
            pgcSeasons = decoded
        }
        if let data = defaults.data(forKey: cidKey),
           let decoded = try? JSONDecoder().decode([String: CidPlaybackMemory].self, from: data) {
            cidProgress = decoded
        }
        if let data = defaults.data(forKey: ugcPageKey),
           let decoded = try? JSONDecoder().decode([String: Int64].self, from: data) {
            ugcPages = decoded
        }
    }

    func pgcMemory(forSeasonId seasonId: Int64) -> PgcSeasonPlaybackMemory? {
        guard seasonId > 0 else { return nil }
        return pgcSeasons[String(seasonId)]
    }

    func savePgcEpisode(
        seasonId: Int64,
        epId: Int64,
        cid: Int64,
        sectionIndex: Int?,
        timeSeconds: Double,
        duration: Double
    ) {
        guard seasonId > 0, epId > 0 else { return }
        let effectiveTime = normalizedResumeTime(timeSeconds: timeSeconds, duration: duration)
        let now = Date().timeIntervalSince1970
        pgcSeasons[String(seasonId)] = PgcSeasonPlaybackMemory(
            epId: epId,
            cid: cid,
            sectionIndex: sectionIndex,
            timeSeconds: effectiveTime,
            updatedAt: now
        )
        if pgcSeasons.count > maxEntries {
            let sortedKeys = pgcSeasons.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(maxEntries).map(\.key)
            pgcSeasons = pgcSeasons.filter { sortedKeys.contains($0.key) }
        }
        if let data = try? JSONEncoder().encode(pgcSeasons) {
            defaults.set(data, forKey: pgcKey)
        }
        if cid > 0 {
            saveCidProgress(cid: cid, timeSeconds: timeSeconds, duration: duration)
        }
    }

    func progress(forCid cid: Int64) -> CidPlaybackMemory? {
        guard cid > 0 else { return nil }
        return cidProgress[String(cid)]
    }

    func saveCidProgress(cid: Int64, timeSeconds: Double, duration: Double) {
        guard cid > 0 else { return }
        let effectiveTime = normalizedResumeTime(timeSeconds: timeSeconds, duration: duration)
        let now = Date().timeIntervalSince1970
        cidProgress[String(cid)] = CidPlaybackMemory(
            timeSeconds: effectiveTime,
            duration: max(0, duration),
            updatedAt: now
        )
        if cidProgress.count > maxEntries {
            let sortedKeys = cidProgress.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(maxEntries).map(\.key)
            cidProgress = cidProgress.filter { sortedKeys.contains($0.key) }
        }
        if let data = try? JSONEncoder().encode(cidProgress) {
            defaults.set(data, forKey: cidKey)
        }
    }

    func clearCidProgress(cid: Int64) {
        guard cid > 0 else { return }
        if cidProgress.removeValue(forKey: String(cid)) != nil,
           let data = try? JSONEncoder().encode(cidProgress) {
            defaults.set(data, forKey: cidKey)
        }
    }

    func resetPgcEpisodeTime(seasonId: Int64, epId: Int64, cid: Int64) {
        if seasonId > 0, let existing = pgcSeasons[String(seasonId)], existing.epId == epId {
            pgcSeasons[String(seasonId)] = PgcSeasonPlaybackMemory(
                epId: existing.epId,
                cid: existing.cid,
                sectionIndex: existing.sectionIndex,
                timeSeconds: 0,
                updatedAt: Date().timeIntervalSince1970
            )
            if let data = try? JSONEncoder().encode(pgcSeasons) {
                defaults.set(data, forKey: pgcKey)
            }
        }
        clearCidProgress(cid: cid)
    }

    func lastCid(forBvid bvid: String) -> Int64? {
        guard !bvid.isEmpty else { return nil }
        return ugcPages[bvid]
    }

    func saveUgcPage(bvid: String, cid: Int64) {
        guard !bvid.isEmpty, cid > 0 else { return }
        ugcPages[bvid] = cid
        if ugcPages.count > maxEntries, let firstKey = ugcPages.keys.first {
            ugcPages.removeValue(forKey: firstKey)
        }
        if let data = try? JSONEncoder().encode(ugcPages) {
            defaults.set(data, forKey: ugcPageKey)
        }
    }

    private func normalizedResumeTime(timeSeconds: Double, duration: Double) -> Double {
        guard timeSeconds >= 5 else { return 0 }
        if duration > 15 && timeSeconds >= duration - 5 {
            return 0
        }
        return timeSeconds
    }
}

@MainActor
@Observable
final class VideoDetailViewModel {
    let client: BiliClient
    var settings: AppSettings
    private let videoService: VideoService
    private let libraryService: LibraryService
    private let danmakuService: DanmakuService
    private let playerExtrasService: PlayerExtrasService
    private let sponsorBlockService: SponsorBlockService
    private let spaceService: SpaceService

    let commentsViewModel: CommentsViewModel
    var seedItem: VideoCardItem
    let danmakuController = DanmakuOverlayController()
    let danmakuMaskController = DanmakuPortraitMaskController()
    let videoshotController = VideoshotPreviewController()
    let toastCenter = BiliToastCenter()

    let avPlayerEngine = AVPlayerEngine()
    let mpvEngine = MPVPlaybackEngine()
    let pipController = NativePiPController()

    var detail: VideoDetail?
    var relatedVideos: [VideoCardItem] = []
    var videoTags: [VideoTag] = []
    var highEnergyCurve = HighEnergyCurve(stepSeconds: 1, values: [])
    var showHighEnergyCurve: Bool
    var selectedPage: VideoPage?
    var playStreamInfo: PlayStreamInfo?
    var qualityOptions: [QualityOption] = []
    var preferredQuality: Int
    var selectedQuality: Int
    var selectedCodec: VideoCodecPreference
    var selectedAudioQuality: AudioQualityPreference
    var selectedEngineKind: PlaybackEngineKind
    var playbackRate: Float
    var isDanmakuEnabled: Bool
    var danmakuIsClosed = false
    var activeCodecSummary: String = ""
    var activeStreamBadge: String = ""
    var activeVideoURLString: String = ""
    var activeAudioURLString: String = ""
    var engineNotice: String?

    var videoRotationDegrees: Double = 0
    var flipHorizontal = false
    var flipVertical = false
    var cdnPreference: VideoCDNPreference
    var superResolutionMode: SuperResolutionMode
    var playRepeatMode: PlayRepeatMode
    var sleepTimerEndDate: Date?
    var sleepTimerRemainingText: String?
    var loadedDanmakuSnapshot: [DanmakuEntry] = []
    var selectedDanmaku: SelectedDanmakuState? = nil
    var likedDanmakuIDs: Set<Int64> = []

    var resumedFromSeconds: Double?
    var isPresentingCoinSheet = false
    var isPresentingFavSheet = false
    var isPresentingDanmakuBlocklist = false
    var isPresentingAIConclusion = false
    var isPresentingCastSheet = false
    var isPresentingShareSheet = false
    var isPresentingMoreSettings = false
    var isPresentingGifExport = false
    var isPresentingDanmakuList = false
    var isPresentingDanmakuSettings = false
    var isPresentingSubtitleSettings = false
    var isPresentingPlaybackInfo = false
    var isPresentingPlayURLSheet = false
    var isPresentingNotesSheet = false
    var isPresentingCoverPreview = false
    var onlineWatchingInfo: OnlineWatchingInfo? = nil
    var videoArgueInfo: VideoArgueInfo? = nil
    var interactiveEdgeInfo: InteractiveEdgeInfo? = nil
    private var pendingInteractiveEdge: InteractiveEdgeInfo? = nil
    private var interactiveGraphVersion: Int64 = 0
    private var currentInteractiveEdgeId: Int64 = 0
    var danmakuMaskInfo: DanmakuMaskMetadata? = nil
    var favFolders: [FavFolderMembership] = []
    var isLoadingFavFolders = false
    var favFoldersError: String?

    var subtitleTracks: [SubtitleTrack] = []
    var selectedSubtitleTrack: SubtitleTrack?
    var subtitleCues: [SubtitleCue] = []
    var secondarySubtitleTrack: SubtitleTrack?
    var secondarySubtitleCues: [SubtitleCue] = []
    var viewPoints: [VideoViewPoint] = []
    var aiConclusion: VideoAIConclusion?
    var isLoadingAIConclusion = false
    var aiConclusionError: String?
    var danmakuDraftText = ""
    var danmakuSendMode: Int = 1
    var danmakuSendFontSize: Int = 25
    var danmakuSendColorRGB: UInt32 = 0xFFFFFF
    var danmakuSendColorful: Bool = false
    var isSendingDanmaku = false
    var isSeasonSubscribed: Bool = false
    var isUpdatingSeasonSub: Bool = false
    var coinAnimationTrigger: Int = 0
    var tripleAnimationTrigger: Int = 0
    var isAudioOnlyMode = false
    var isFloatingWindow = false
    var videoAspectMode: VideoAspectMode = .contain
    var isVideoAspectFill: Bool { videoAspectMode == .cover }
    var videoBrightness: Double = 0.0
    var isTemporarySpeedBoostActive = false
    private var rateBeforeSpeedBoost: Float?

    var sponsorSegments: [SponsorSegment] = []
    @ObservationIgnored private var pgcClipSegments: [SponsorSegment] = []
    @ObservationIgnored private var externalSponsorSegments: [SponsorSegment] = []
    var pendingManualSponsorSegment: SponsorSegment?
    var undoToastSegment: SponsorSegment?
    private var undoRestoreTime: Double?
    private var skippedSponsorUUIDs: Set<String> = []

    var relation = VideoRelationStatus()
    var ownerProfile: UserSpaceProfile?
    var isFollowedOwner = false
    var isUpdatingFollow = false
    var currentUserMid: Int64 = 0
    var isUpdatingInteraction = false

    var isLoadingDetail = false
    var isLoadingStream = false
    var isSilentEngineSwitch = false
    var pgcType: Int = 0
    var activePgcSectionIndex: Int? = nil
    var errorMessage: String?

    var isMPVAvailable: Bool {
        MPVLibraryLoader.isAvailable
    }
    private var playbackLoadTask: Task<Void, Never>?
    private var playbackLoadGeneration: UInt64 = 0
    private var sponsorLoadTask: Task<Void, Never>?
    private var videoshotLoadTask: Task<Void, Never>?
    private var initialDanmakuLoadTask: Task<Void, Never>?
    private var syncLoopTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var resumeBannerDismissTask: Task<Void, Never>?
    private var loadedDanmakuSegments: Set<Int64> = []
    private var inFlightDanmakuSegments: Set<Int64> = []
    private var nowPlayingToken: UUID?
    @ObservationIgnored private var lifecycleObservers: [NSObjectProtocol] = []
    private var lastObservedTime: Double = 0
    private var lastNowPlayingPushUptime: TimeInterval = 0
    private var lastNowPlayingPlayingState: Bool?
    private var lastHeartbeatReportUptime: TimeInterval = 0
    private var hasReportedInitialHeartbeat = false
    private var hasHandledPlaybackEnd = false
    private var hasTriggeredAutoEnterFullscreen = false
    var onPlaybackEndedNext: (() -> Void)?
    var onAutoPlayRelated: ((VideoCardItem) -> Void)?
    var onPlaybackCompletedStop: (() -> Void)?
    var onAutoEnterFullscreenRequested: (() -> Void)?

    var activeEngine: any PlaybackEngine {
        selectedEngineKind == .mpv ? mpvEngine : avPlayerEngine
    }

    var stagePlaybackErrorMessage: String? {
        if let errorMessage, !errorMessage.isEmpty {
            return errorMessage
        }
        if !isLoadingStream {
            if selectedEngineKind == .avplayer, case let .failed(reason) = avPlayerEngine.state {
                return "播放失败：\(reason)"
            }
            if selectedEngineKind == .mpv, case let .failed(reason) = mpvEngine.state {
                return "播放失败：\(reason)"
            }
        }
        return nil
    }

    var fallbackNonHDRQualityOption: QualityOption? {
        if selectedQuality >= 125,
           let standardHigh = qualityOptions.first(where: { $0.qn <= 120 && $0.qn != selectedQuality }) {
            return standardHigh
        }
        return qualityOptions.first(where: { $0.qn < selectedQuality })
    }

    var isCurrentlyPlaying: Bool {
        selectedEngineKind == .mpv
            ? mpvEngine.state == .playing
            : avPlayerEngine.state == .playing
    }

    var currentVolume: Float {
        selectedEngineKind == .mpv ? mpvEngine.volume : avPlayerEngine.volume
    }

    var isMuted: Bool {
        selectedEngineKind == .mpv ? mpvEngine.isMuted : avPlayerEngine.isMuted
    }

    var currentPlaybackTime: Double {
        selectedEngineKind == .mpv ? mpvEngine.currentTime : avPlayerEngine.currentTime
    }

    var effectiveDuration: Double {
        let engineDuration = selectedEngineKind == .mpv ? mpvEngine.duration : avPlayerEngine.duration
        if engineDuration > 0 {
            return engineDuration
        }
        return Double(selectedPage?.duration ?? detail?.duration ?? seedItem.duration)
    }

    var effectiveDanmakuConfig: DanmakuRenderConfig {
        effectiveDanmakuConfig(isFullscreen: false)
    }

    func effectiveDanmakuConfig(isFullscreen: Bool) -> DanmakuRenderConfig {
        var config = settings.danmakuRenderConfig
        config.isEnabled = isDanmakuEnabled && !danmakuIsClosed
        if isFullscreen {
            config.fontSizeScale = settings.danmakuFullscreenFontScale
        }
        return config
    }

    var currentCardItem: VideoCardItem {
        if let detail {
            return VideoCardItem(
                bvid: detail.bvid,
                aid: detail.aid,
                cid: selectedPage?.cid ?? detail.cid,
                title: detail.title,
                pic: detail.pic,
                duration: detail.duration,
                pubdate: detail.pubdate,
                owner: detail.owner,
                stat: detail.stat,
                epId: seedItem.epId,
                seasonId: seedItem.seasonId
            )
        }
        return seedItem
    }

    func makeCommandTarget(
        toggleFullscreen: @escaping () -> Void,
        toggleInAppFullscreen: @escaping () -> Void = {}
    ) -> PlaybackCommandTarget {
        PlaybackCommandTarget(
            togglePlayPause: { [weak self] in
                self?.togglePlayPause()
            },
            seekRelative: { [weak self] delta in
                guard let self else { return }
                Task { await self.seekRelative(by: delta) }
            },
            adjustVolume: { [weak self] delta in
                self?.adjustVolume(by: delta)
            },
            toggleMute: { [weak self] in
                self?.toggleMute()
            },
            setRate: { [weak self] rate in
                self?.setPlaybackRate(rate)
            },
            stepRate: { [weak self] step in
                self?.stepPlaybackRate(by: step)
            },
            toggleDanmaku: { [weak self] in
                self?.toggleDanmaku()
            },
            skipCurrentSponsorSegment: { [weak self] in
                guard let self else { return }
                Task { await self.skipActiveSponsorSegmentManually() }
            },
            canSkipSponsorSegment: { [weak self] in
                self?.findActiveSkippableSponsorSegment() != nil
            },
            toggleFullscreen: toggleFullscreen,
            toggleInAppFullscreen: toggleInAppFullscreen,
            adjustBrightness: { [weak self] delta in
                self?.adjustVideoBrightness(by: delta)
            },
            resetBrightness: { [weak self] in
                self?.resetVideoBrightness()
            }
        )
    }

    init(
        seedItem: VideoCardItem,
        client: BiliClient,
        settings: AppSettings,
        onPlaybackEndedNext: (() -> Void)? = nil,
        onAutoPlayRelated: ((VideoCardItem) -> Void)? = nil
    ) {
        self.seedItem = seedItem
        self.client = client
        self.settings = settings
        self.onPlaybackEndedNext = onPlaybackEndedNext
        self.onAutoPlayRelated = onAutoPlayRelated
        self.videoService = VideoService(client: client)
        self.libraryService = LibraryService(client: client)
        self.danmakuService = DanmakuService(client: client)
        self.playerExtrasService = PlayerExtrasService(client: client)
        self.sponsorBlockService = SponsorBlockService(baseURL: settings.sponsorBlockServer)
        self.spaceService = SpaceService(client: client)
        self.commentsViewModel = CommentsViewModel(replyService: ReplyService(client: client), settings: settings)

        let mpvAvailable = MPVLibraryLoader.isAvailable
        self.preferredQuality = settings.defaultQuality
        self.selectedQuality = settings.defaultQuality
        self.selectedCodec = settings.preferredCodec
        self.selectedAudioQuality = settings.preferredAudioQuality
        self.playbackRate = settings.defaultPlaybackRate
        self.isDanmakuEnabled = settings.danmakuEnabled
        self.showHighEnergyCurve = settings.showHighEnergyCurve
        self.cdnPreference = settings.cdnPreference
        self.superResolutionMode = settings.superResolutionMode
        self.playRepeatMode = settings.playRepeatMode

        if settings.defaultEngine == .mpv && !mpvAvailable {
            self.selectedEngineKind = .avplayer
            self.engineNotice = "默认内核 libmpv 未安装，已自动回退至 AVPlayer"
        } else {
            self.selectedEngineKind = settings.defaultEngine
        }

        self.avPlayerEngine.rate = settings.defaultPlaybackRate
        self.mpvEngine.rate = settings.defaultPlaybackRate
    }

    func loadInitial() async {
        guard !isLoadingDetail else { return }
        isLoadingDetail = true
        errorMessage = nil
        defer { isLoadingDetail = false }

        activateNowPlaying()
        installLifecycleObserversIfNeeded()
        startSyncLoop()

        let resolvedBvid = BiliIdConverter.resolveBvid(bvid: seedItem.bvid, aid: seedItem.aid)

        // Zero-waterfall fast startup: if `seedItem.cid` is already known (most feed/search/history cards),
        // kick off playurl + media buffering immediately in parallel with `fetchDetail`, instead of blocking
        // on `fetchDetail` and an extra `/x/player/wbi/v2` progress RTT.
        var earlyStartedCid: Int64 = 0
        if seedItem.cid > 0 {
            earlyStartedCid = seedItem.cid
            var earlyResume: Double = 0
            if settings.autoResumePlayback,
               let local = PlaybackMemoryStore.shared.progress(forCid: seedItem.cid),
               local.timeSeconds >= 5 {
                let maxValid = Double(max(0, seedItem.duration - 5))
                if maxValid == 0 || local.timeSeconds < maxValid {
                    earlyResume = local.timeSeconds
                    showResumeBanner(at: earlyResume)
                }
            }
            selectedPage = VideoPage(cid: seedItem.cid, page: 1, part: seedItem.title, duration: seedItem.duration)
            triggerPlaybackLoad(cid: seedItem.cid, qn: preferredQuality, startTime: earlyResume, allowServerResume: true)
        }

        do {
            let shouldCheckEarlyServerProgress = seedItem.epId == 0 && settings.autoResumePlayback && !resolvedBvid.isEmpty && seedItem.cid > 0
            async let earlyServerProgressTask: VideoPlaybackProgress? = { [videoService] in
                guard shouldCheckEarlyServerProgress else { return nil }
                return try? await videoService.fetchPlaybackProgress(bvid: resolvedBvid, cid: seedItem.cid)
            }()

            let fetched: VideoDetail
            if resolvedBvid.isEmpty && seedItem.aid <= 0 && seedItem.cid > 0 {
                fetched = VideoDetail(
                    bvid: seedItem.bvid,
                    aid: seedItem.aid,
                    cid: seedItem.cid,
                    title: seedItem.title,
                    desc: "",
                    pic: seedItem.pic,
                    duration: seedItem.duration,
                    pubdate: seedItem.pubdate,
                    owner: seedItem.owner,
                    stat: seedItem.stat,
                    pages: [VideoPage(cid: seedItem.cid, page: 1, part: seedItem.title, duration: seedItem.duration)]
                )
            } else {
                fetched = try await videoService.fetchDetail(bvid: resolvedBvid, aid: seedItem.aid)
            }
            let earlyServerProgress = await earlyServerProgressTask
            detail = fetched
            PlaybackQueueManager.shared.syncCurrent(bvid: fetched.bvid, aid: fetched.aid)
            var initialPage = (seedItem.cid > 0 ? fetched.pages.first(where: { $0.cid == seedItem.cid }) : nil)
                ?? fetched.pages.first
                ?? VideoPage(
                    cid: seedItem.cid > 0 ? seedItem.cid : fetched.cid,
                    page: 1,
                    part: fetched.title,
                    duration: fetched.duration
                )

            let isDefaultFirstPart = seedItem.cid == 0 || seedItem.cid == fetched.pages.first?.cid
            if isDefaultFirstPart && settings.autoResumePlayback && fetched.pages.count > 1 {
                if let sp = earlyServerProgress,
                   sp.lastPlayCid > 0,
                   let matchedPage = fetched.pages.first(where: { $0.cid == sp.lastPlayCid }) {
                    initialPage = matchedPage
                    PlaybackMemoryStore.shared.saveUgcPage(bvid: fetched.bvid, cid: matchedPage.cid)
                } else if let rememberedCid = PlaybackMemoryStore.shared.lastCid(forBvid: fetched.bvid),
                          let matchedPage = fetched.pages.first(where: { $0.cid == rememberedCid }) {
                    initialPage = matchedPage
                }
            }
            selectedPage = initialPage

            guard !Task.isCancelled else { return }
            if earlyStartedCid != initialPage.cid {
                var resumeSeconds: Double = 0
                if settings.autoResumePlayback {
                    let maxValid = Double(max(0, initialPage.duration - 5))
                    if let sp = earlyServerProgress,
                       sp.lastPlayCid == initialPage.cid,
                       sp.lastPlayTimeMs >= 5_000 {
                        let serverSec = Double(sp.lastPlayTimeMs) / 1000.0
                        if maxValid == 0 || serverSec < maxValid {
                            resumeSeconds = serverSec
                        }
                    }
                    if let local = PlaybackMemoryStore.shared.progress(forCid: initialPage.cid),
                       local.timeSeconds >= 5,
                       (maxValid == 0 || local.timeSeconds < maxValid),
                       local.timeSeconds > resumeSeconds {
                        resumeSeconds = local.timeSeconds
                    }
                    if resumeSeconds >= 5 {
                        showResumeBanner(at: resumeSeconds)
                    }
                }
                triggerPlaybackLoad(cid: initialPage.cid, qn: preferredQuality, startTime: resumeSeconds, allowServerResume: true)
            }

            async let relatedFetch: [VideoCardItem] = (try? await videoService.fetchRelated(bvid: fetched.bvid)) ?? []
            async let tagsFetch: [VideoTag] = (try? await videoService.fetchVideoTags(bvid: fetched.bvid, aid: fetched.aid)) ?? []
            async let credsFetch = try? client.router.credentials(for: .main)
            async let relationFetch: VideoRelationStatus? = { [client, videoService] in
                guard (try? await client.router.credentials(for: .main)?.isLoggedIn) == true else {
                    return nil
                }
                return try? await videoService.fetchRelation(bvid: fetched.bvid)
            }()

            async let ownerProfileFetch: UserSpaceProfile? = { [spaceService] in
                guard fetched.owner.mid > 0 else { return nil }
                return try? await spaceService.fetchProfile(mid: fetched.owner.mid)
            }()

            if let creds = await credsFetch, creds.isLoggedIn {
                currentUserMid = creds.mid
            }
            let fetchedRelated = await relatedFetch
        relatedVideos = settings.recommendApplyToRelated
            ? fetchedRelated.filter { !settings.shouldFilterFeedItem($0) }
            : fetchedRelated
            videoTags = await tagsFetch
            if let fetchedRelation = await relationFetch {
                relation = fetchedRelation
            }
            if let fetchedProfile = await ownerProfileFetch {
                ownerProfile = fetchedProfile
                isFollowedOwner = fetchedProfile.isFollowed
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectPage(_ page: VideoPage) {
        guard selectedPage?.cid != page.cid else { return }
        persistCurrentProgressLocally()
        let prevAid = detail?.aid ?? seedItem.aid
        let prevCid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        let prevBvid = detail?.bvid ?? seedItem.bvid
        let prevTime = Int(activeEngine.currentTime.rounded())
        if settings.reportPlaybackHistory && prevCid > 0 && prevAid > 0 && prevTime > 0 {
            Task { [videoService] in
                try? await videoService.reportHeartbeat(
                    aid: prevAid,
                    cid: prevCid,
                    playedTime: prevTime,
                    playType: 2,
                    bvid: prevBvid
                )
            }
        }
        selectedPage = page
        if let bvid = detail?.bvid, !bvid.isEmpty {
            PlaybackMemoryStore.shared.saveUgcPage(bvid: bvid, cid: page.cid)
        }
        resumedFromSeconds = nil
        let startTime: Double = {
            guard settings.autoResumePlayback,
                  let saved = PlaybackMemoryStore.shared.progress(forCid: page.cid),
                  saved.timeSeconds >= 5 else {
                return 0
            }
            let maxValid = Double(max(0, page.duration - 5))
            return (maxValid == 0 || saved.timeSeconds < maxValid) ? saved.timeSeconds : 0
        }()
        if startTime >= 5 {
            showResumeBanner(at: startTime)
        }
        triggerPlaybackLoad(cid: page.cid, qn: preferredQuality, startTime: startTime)
    }

    func selectInteractiveChoice(_ option: InteractiveEdgeOption) {
        interactiveEdgeInfo = nil
        pendingInteractiveEdge = nil
        currentInteractiveEdgeId = option.id
        let page = VideoPage(cid: option.cid, page: 1, part: option.title, duration: 0)
        selectedPage = page
        resumedFromSeconds = nil
        triggerPlaybackLoad(cid: option.cid, qn: preferredQuality, startTime: 0)
    }

    /// In-place episode switcher for PGC / Bangumi playback without recreating the player engine or view hierarchy.
    func switchToEpisode(
        _ newItem: VideoCardItem,
        preferredStartTime: Double = 0,
        pgcType: Int? = nil,
        sectionIndex: Int? = nil
    ) async {
        if selectedPage?.cid ?? 0 > 0, (selectedPage?.cid != newItem.cid || seedItem.epId != newItem.epId) {
            persistCurrentProgressLocally()
            await reportHeartbeatIfEligible(playType: 2, force: true)
        }
        if let pgcType, pgcType > 0 {
            self.pgcType = pgcType
        }
        self.activePgcSectionIndex = sectionIndex
        seedItem = newItem
        resumedFromSeconds = nil
        errorMessage = nil
        activateNowPlaying()
        installLifecycleObserversIfNeeded()
        startSyncLoop()

        let page = VideoPage(
            cid: newItem.cid,
            page: 1,
            part: newItem.title,
            duration: newItem.duration
        )
        detail = VideoDetail(
            bvid: newItem.bvid,
            aid: newItem.aid,
            cid: newItem.cid,
            title: newItem.title,
            desc: "",
            pic: newItem.pic,
            duration: newItem.duration,
            pubdate: newItem.pubdate,
            owner: newItem.owner,
            stat: newItem.stat,
            pages: [page]
        )
        selectedPage = page

        var startSeconds = preferredStartTime
        if startSeconds < 5, settings.autoResumePlayback,
           let local = PlaybackMemoryStore.shared.progress(forCid: newItem.cid),
           local.timeSeconds >= 5 {
            let maxValid = Double(max(0, newItem.duration - 5))
            if maxValid == 0 || local.timeSeconds < maxValid {
                startSeconds = local.timeSeconds
            }
        }
        if startSeconds >= 5 {
            showResumeBanner(at: startSeconds)
        } else {
            startSeconds = 0
        }

        if newItem.seasonId > 0 && newItem.epId > 0 {
            PlaybackMemoryStore.shared.savePgcEpisode(
                seasonId: newItem.seasonId,
                epId: newItem.epId,
                cid: newItem.cid,
                sectionIndex: sectionIndex,
                timeSeconds: startSeconds,
                duration: Double(newItem.duration)
            )
        }

        if newItem.cid > 0 {
            triggerPlaybackLoad(cid: newItem.cid, qn: preferredQuality, startTime: startSeconds)
        }

        async let credsFetch = try? client.router.credentials(for: .main)
        async let relationFetch: VideoRelationStatus? = { [client, videoService] in
            guard !newItem.bvid.isEmpty,
                  (try? await client.router.credentials(for: .main)?.isLoggedIn) == true else {
                return nil
            }
            return try? await videoService.fetchRelation(bvid: newItem.bvid)
        }()
        async let episodeDetailFetch: VideoDetail? = { [videoService] in
            guard !newItem.bvid.isEmpty || newItem.aid > 0 else { return nil }
            return try? await videoService.fetchDetail(bvid: newItem.bvid, aid: newItem.aid)
        }()

        if let creds = await credsFetch, creds.isLoggedIn {
            currentUserMid = creds.mid
        }
        if let fetchedRelation = await relationFetch {
            relation = fetchedRelation
        } else {
            relation = VideoRelationStatus()
        }
        if let fetchedDetail = await episodeDetailFetch, seedItem.cid == newItem.cid {
            detail = VideoDetail(
                bvid: fetchedDetail.bvid.isEmpty ? newItem.bvid : fetchedDetail.bvid,
                aid: fetchedDetail.aid > 0 ? fetchedDetail.aid : newItem.aid,
                cid: newItem.cid,
                title: newItem.title.isEmpty ? fetchedDetail.title : newItem.title,
                desc: fetchedDetail.desc,
                pic: newItem.pic.isEmpty ? fetchedDetail.pic : newItem.pic,
                duration: newItem.duration > 0 ? newItem.duration : fetchedDetail.duration,
                pubdate: newItem.pubdate > 0 ? newItem.pubdate : fetchedDetail.pubdate,
                owner: fetchedDetail.owner.mid > 0 ? fetchedDetail.owner : newItem.owner,
                stat: fetchedDetail.stat,
                pages: [page],
                ugcSeason: fetchedDetail.ugcSeason,
                staff: fetchedDetail.staff
            )
        }
    }

    func selectQuality(_ qn: Int, persist: Bool = true) {
        let preferenceChanged = persist && preferredQuality != qn
        let isAutoRequest = qn == AppSettings.autoQualityQN
        guard selectedQuality != qn || preferenceChanged || isAutoRequest else { return }
        if !isAutoRequest {
            selectedQuality = qn
        }
        if persist {
            preferredQuality = qn
            settings.defaultQuality = qn
        }
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        let resumeTime = activeEngine.currentTime
        triggerPlaybackLoad(cid: cid, qn: qn, startTime: resumeTime)
    }

    func selectCodec(_ codec: VideoCodecPreference) {
        guard selectedCodec != codec else { return }
        selectedCodec = codec
        reloadKeepingPosition()
    }

    func selectAudioQuality(_ audioQuality: AudioQualityPreference) {
        guard selectedAudioQuality != audioQuality else { return }
        selectedAudioQuality = audioQuality
        reloadKeepingPosition()
    }

    func selectCDNPreference(_ cdn: VideoCDNPreference) {
        cdnPreference = cdn
        settings.cdnPreference = cdn
        toastCenter.show("CDN 策略已切换为：\(cdn.displayName)", systemImage: "icloud.and.arrow.down")
        reloadKeepingPosition()
    }

    func selectSuperResolution(_ mode: SuperResolutionMode) {
        superResolutionMode = mode
        settings.superResolutionMode = mode
        applyMPVSuperResolutionAndAudio()
        toastCenter.show("超分辨率：\(mode.displayName)", systemImage: "sparkles.tv")
    }

    private func applyMPVSuperResolutionAndAudio() {
        mpvEngine.audioDevice = settings.mpvAudioDevice
        let adv = settings.mpvAdvancedConfig
        let loudnorm: String? = (adv.loudnormMode == .off) ? nil : adv.customLoudnormParams
        mpvEngine.tuningOptions = MpvTuningOptions(
            loudnormFilter: loudnorm,
            maxVolumePercent: adv.maxVolumePercent,
            demuxerMaxBytesMB: adv.videoBufferMB,
            cacheSeconds: adv.videoBufferSeconds,
            videoSync: adv.videoSync,
            autosync: adv.autosync,
            hwdec: adv.hwdecMode.rawValue
        )
        let shaderDir = settings.glslShaderDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let discoveredShaders = shaderDir.isEmpty
            ? []
            : MPVPlaybackEngine.discoverGLSLShaders(in: URL(fileURLWithPath: shaderDir))

        switch superResolutionMode {
        case .disabled:
            mpvEngine.glslShaderPaths = []
            mpvEngine.sharpenAmount = 0.0
        case .efficiency:
            mpvEngine.glslShaderPaths = discoveredShaders.isEmpty ? [] : Array(discoveredShaders.prefix(3))
            mpvEngine.sharpenAmount = discoveredShaders.isEmpty ? 0.35 : 0.0
        case .quality:
            mpvEngine.glslShaderPaths = discoveredShaders
            mpvEngine.sharpenAmount = discoveredShaders.isEmpty ? 0.75 : 0.0
        }
    }

    func selectPlayRepeatMode(_ mode: PlayRepeatMode) {
        playRepeatMode = mode
        settings.playRepeatMode = mode
        toastCenter.show("播放顺序：\(mode.displayName)", systemImage: "repeat")
    }

    func rotateVideo(by deltaDegrees: Double) {
        videoRotationDegrees = (videoRotationDegrees + deltaDegrees).truncatingRemainder(dividingBy: 360)
        if videoRotationDegrees < 0 { videoRotationDegrees += 360 }
        toastCenter.show("画面已旋转至 \(Int(videoRotationDegrees))°", systemImage: "rotate.right")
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
        toastCenter.show("已设定 \(minutes) 分钟后自动暂停", systemImage: "hourglass")
    }

    func saveCoverImage() async {
        let picStr = detail?.pic ?? seedItem.pic
        guard !picStr.isEmpty else {
            toastCenter.show("未找到视频封面地址", systemImage: "exclamationmark.triangle")
            return
        }
        let normalized = picStr.hasPrefix("http://") ? "https://" + picStr.dropFirst(7) : picStr
        guard let url = URL(string: normalized) else { return }
        do {
            var req = URLRequest(url: url)
            req.setValue(BiliHost.web + "/", forHTTPHeaderField: "Referer")
            let (data, _) = try await URLSession.shared.data(for: req)
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let bvid = detail?.bvid ?? seedItem.bvid
            let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
            let dest = desktop.appendingPathComponent("\(bvid)_cover.\(ext)")
            try data.write(to: dest)
            toastCenter.show("封面已保存至桌面：\(dest.lastPathComponent)", systemImage: "photo")
        } catch {
            toastCenter.show("保存封面失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func openVideoNotesInBrowser() {
        let bvid = detail?.bvid ?? seedItem.bvid
        guard let url = URL(string: "\(BiliHost.web)/video/\(bvid)/") else { return }
        NSWorkspace.shared.open(url)
        toastCenter.show("已在浏览器中打开视频笔记页面", systemImage: "note.text")
    }

    func openReportInBrowser() {
        let aid = detail?.aid ?? seedItem.aid
        let urlStr = aid > 0
            ? "\(BiliHost.web)/appeal/?avid=\(aid)"
            : "\(BiliHost.web)/video/\(detail?.bvid ?? seedItem.bvid)/"
        guard let url = URL(string: urlStr) else { return }
        NSWorkspace.shared.open(url)
    }

    func loadLocalSubtitleFile() {
        let panel = NSOpenPanel()
        panel.title = "选择本地字幕文件 (SRT / VTT / ASS / JSON)"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        var types: [UTType] = [.json, .plainText]
        for ext in ["srt", "vtt", "ass", "ssa"] {
            if let ut = UTType(filenameExtension: ext) { types.append(ut) }
        }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let fileURL = panel.url else { return }
        do {
            let ext = fileURL.pathExtension.lowercased()
            let parsed: [SubtitleCue]
            if ext == "ass" || ext == "ssa" || ext == "srt" || ext == "vtt" {
                let extCues = try ExternalSubtitleParser.parse(fileURL: fileURL)
                parsed = extCues.enumerated().map { idx, c in
                    SubtitleCue(id: idx, from: c.startTime, to: c.endTime, content: c.text)
                }
            } else {
                let rawText = try String(contentsOf: fileURL, encoding: .utf8)
                parsed = parseLocalSubtitleText(rawText, ext: ext)
            }
            if parsed.isEmpty {
                toastCenter.show("未能从该文件中解析出有效字幕", systemImage: "exclamationmark.triangle")
            } else {
                subtitleCues = parsed
                selectedSubtitleTrack = SubtitleTrack(id: "local", lan: "local", lanDoc: fileURL.lastPathComponent, subtitleURL: fileURL.absoluteString)
                toastCenter.show("已加载本地字幕：\(parsed.count) 条", systemImage: "captions.bubble.fill")
            }
        } catch {
            toastCenter.show("读取字幕失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    private func parseLocalSubtitleText(_ text: String, ext: String) -> [SubtitleCue] {
        if ext == "json", let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let body = obj["body"] as? [[String: Any]] {
            return body.enumerated().compactMap { idx, item -> SubtitleCue? in
                guard let from = item["from"] as? Double,
                      let to = item["to"] as? Double,
                      let content = item["content"] as? String else { return nil }
                return SubtitleCue(id: idx, from: from, to: to, content: content)
            }
        }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [SubtitleCue] = []
        for block in blocks {
            let lines = block.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard let timeLineIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeLineIdx].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(parts[1]) else { continue }
            let content = lines.dropFirst(timeLineIdx + 1).joined(separator: "\n")
            if !content.isEmpty {
                cues.append(SubtitleCue(id: cues.count, from: start, to: end, content: content))
            }
        }
        return cues
    }

    private func parseTimestamp(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let token = cleaned.components(separatedBy: " ").first ?? cleaned
        let parts = token.components(separatedBy: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        if parts.count == 3,
           let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) {
            return h * 3600 + m * 60 + s
        }
        if parts.count == 2,
           let m = Double(parts[0]), let s = Double(parts[1]) {
            return m * 60 + s
        }
        return nil
    }

    func setPlaybackRate(_ newRate: Float) {
        let clamped = max(0.25, min(newRate, 4.0))
        playbackRate = clamped
        avPlayerEngine.rate = clamped
        mpvEngine.rate = clamped
        danmakuController.syncClock(
            currentTime: activeEngine.currentTime,
            isPlaying: isCurrentlyPlaying,
            playbackRate: clamped
        )
        pushNowPlayingMetadata()
        BiliHaptics.perform(.generic, enabled: settings.enableHapticFeedback)
        toastCenter.show("播放倍速 \(formatRateText(clamped))", systemImage: "gauge.with.needle")
    }

    func stepPlaybackRate(by delta: Int) {
        let rates = settings.customSpeedPresets.isEmpty ? AppSettings.supportedRates : settings.customSpeedPresets
        let closestIndex = rates.enumerated().min {
            abs($0.element - playbackRate) < abs($1.element - playbackRate)
        }?.offset ?? 2
        let targetIndex = max(0, min(rates.count - 1, closestIndex + delta))
        setPlaybackRate(rates[targetIndex])
    }

    func togglePlayPause() {
        if activeEngine.state == .playing {
            activeEngine.pause()
            Task { await reportHeartbeatIfEligible(playType: 2, force: true) }
        } else {
            if activeEngine.state == .ended {
                hasHandledPlaybackEnd = false
                danmakuController.reset(to: 0)
                lastObservedTime = 0
            }
            activeEngine.play()
        }
        pushNowPlayingMetadata()
    }

    func seek(to seconds: Double) async {
        let clamped = max(0, seconds)
        let succeeded = await activeEngine.seek(to: clamped)
        if succeeded {
            hasHandledPlaybackEnd = false
            skippedSponsorUUIDs = SponsorBlockMatcher.pruneSkippedUUIDs(
                for: clamped,
                segments: sponsorSegments,
                skippedUUIDs: skippedSponsorUUIDs
            )
            danmakuController.reset(to: clamped)
            lastObservedTime = clamped
            pushNowPlayingMetadata()
            if clamped >= 5 {
                persistCurrentProgressLocally(explicitTime: clamped)
            } else {
                clearLocalProgressForCurrentItem()
            }
            if clamped >= 1 {
                let seekPlayType = isCurrentlyPlaying ? 0 : 3
                Task { await reportHeartbeatIfEligible(playType: seekPlayType, force: true, explicitTime: clamped) }
            }
            await ensureDanmakuLoaded(around: clamped)
        }
    }

    func restartFromBeginning() async {
        resumeBannerDismissTask?.cancel()
        resumeBannerDismissTask = nil
        resumedFromSeconds = nil
        clearLocalProgressForCurrentItem()
        await seek(to: 0)
    }

    func seekRelative(by delta: Double) async {
        let target = max(0, activeEngine.currentTime + delta)
        await seek(to: target)
        let sign = delta >= 0 ? "+" : "-"
        toastCenter.show("\(sign)\(Int(abs(delta).rounded())) 秒", systemImage: delta >= 0 ? "goforward" : "gobackward")
    }

    func setVolume(_ value: Float) {
        let next = max(0.0, min(1.0, value))
        avPlayerEngine.volume = next
        mpvEngine.volume = next
        if next > 0 && activeEngine.isMuted {
            avPlayerEngine.isMuted = false
            mpvEngine.isMuted = false
        }
    }

    func adjustVolume(by delta: Float) {
        let next = max(0.0, min(1.0, activeEngine.volume + delta))
        setVolume(next)
        toastCenter.show("音量 \(Int((next * 100).rounded()))%", systemImage: next <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
    }

    func toggleMute() {
        let next = !activeEngine.isMuted
        avPlayerEngine.isMuted = next
        mpvEngine.isMuted = next
        toastCenter.show(next ? "已静音" : "已取消静音", systemImage: next ? "speaker.slash.fill" : "speaker.wave.2.fill")
    }

    func toggleFollowOwner() async {
        let mid = detail?.owner.mid ?? seedItem.owner.mid
        guard mid > 0, !isUpdatingFollow else { return }
        isUpdatingFollow = true
        defer { isUpdatingFollow = false }

        let targetFollow = !isFollowedOwner
        do {
            try await spaceService.modifyRelation(mid: mid, follow: targetFollow)
            isFollowedOwner = targetFollow
            toastCenter.show(targetFollow ? "已关注 UP 主" : "已取消关注", systemImage: targetFollow ? "person.badge.plus" : "person.badge.minus")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先在侧边栏扫码登录账号后再关注", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleDanmaku() {
        isDanmakuEnabled.toggle()
        settings.danmakuEnabled = isDanmakuEnabled
        if !isDanmakuEnabled {
            selectedDanmaku = nil
            danmakuController.reset(to: activeEngine.currentTime)
        }
        toastCenter.show(
            isDanmakuEnabled ? "弹幕已开启" : "弹幕已关闭",
            systemImage: isDanmakuEnabled ? "captions.bubble.fill" : "captions.bubble"
        )
    }

    func selectEngine(_ kind: PlaybackEngineKind) {
        if kind == .mpv && !isMPVAvailable {
            selectedEngineKind = .avplayer
            return
        }
        guard selectedEngineKind != kind else { return }
        let resumeTime = activeEngine.currentTime
        isSilentEngineSwitch = true
        avPlayerEngine.shutdown()
        mpvEngine.shutdown()
        engineNotice = nil
        selectedEngineKind = kind

        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        triggerPlaybackLoad(cid: cid, qn: preferredQuality, startTime: resumeTime)
    }

    func reloadCurrentStream() {
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        guard cid > 0 else {
            Task { await loadInitial() }
            return
        }
        triggerPlaybackLoad(cid: cid, qn: preferredQuality, startTime: activeEngine.currentTime)
    }

    func skipActiveSponsorSegmentManually() async {
        guard let segment = findActiveSkippableSponsorSegment() else { return }
        await performSponsorSkip(segment, showUndoToast: settings.sponsorBlockShowToast)
    }

    func undoLastSponsorSkip() async {
        guard let restoreTime = undoRestoreTime else { return }
        toastDismissTask?.cancel()
        toastDismissTask = nil
        undoToastSegment = nil
        undoRestoreTime = nil
        await seek(to: restoreTime)
    }

    func toggleLike() async {
        guard !isUpdatingInteraction else { return }
        isUpdatingInteraction = true
        defer { isUpdatingInteraction = false }

        let targetLike = !relation.liked
        do {
            try await videoService.setLike(bvid: currentCardItem.bvid, like: targetLike)
            relation = VideoRelationStatus(
                liked: targetLike,
                coinCount: relation.coinCount,
                favorited: relation.favorited
            )
            BiliHaptics.perform(.generic, enabled: settings.enableHapticFeedback)
            toastCenter.show(targetLike ? "已点赞" : "已取消点赞", systemImage: "hand.thumbsup.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先在侧边栏扫码登录账号后再点赞", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func submitCoin(multiply: Int, selectLike: Bool) async -> Bool {
        guard !isUpdatingInteraction else { return false }
        isUpdatingInteraction = true
        defer { isUpdatingInteraction = false }

        do {
            try await videoService.addCoin(
                bvid: currentCardItem.bvid,
                multiply: multiply,
                selectLike: selectLike
            )
            relation = VideoRelationStatus(
                liked: relation.liked || selectLike,
                coinCount: min(2, relation.coinCount + multiply),
                favorited: relation.favorited
            )
            coinAnimationTrigger += 1
            BiliHaptics.perform(.generic, enabled: settings.enableHapticFeedback)
            toastCenter.show("成功投币 \(multiply) 枚", systemImage: "bitcoinsign.circle.fill")
            return true
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先在侧边栏扫码登录账号后再投币", systemImage: "person.crop.circle.badge.exclamationmark")
            return false
        } catch {
            toastCenter.show("投币失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
            return false
        }
    }

    func openFavSheet() {
        isPresentingFavSheet = true
        Task { await loadFavFoldersForCurrentVideo() }
    }

    func loadFavFoldersForCurrentVideo() async {
        let aid = detail?.aid ?? seedItem.aid
        guard aid > 0 else {
            favFoldersError = "当前视频信息尚未就绪"
            return
        }
        guard let creds = try? await client.router.credentials(for: .main),
              creds.isLoggedIn,
              creds.mid > 0 else {
            favFolders = []
            favFoldersError = "请先在侧边栏扫码登录账号后再管理收藏夹"
            return
        }

        isLoadingFavFolders = true
        favFoldersError = nil
        defer { isLoadingFavFolders = false }

        do {
            favFolders = try await libraryService.fetchFavFoldersForResource(mid: creds.mid, rid: aid)
        } catch {
            favFoldersError = error.localizedDescription
        }
    }

    func saveFavFolders(addIDs: [Int64], delIDs: [Int64]) async -> Bool {
        let aid = detail?.aid ?? seedItem.aid
        guard aid > 0 else { return false }
        guard !isUpdatingInteraction else { return false }
        isUpdatingInteraction = true
        defer { isUpdatingInteraction = false }

        do {
            try await libraryService.updateResourceFavFolders(
                rid: aid,
                addMediaIDs: addIDs,
                delMediaIDs: delIDs
            )
            if let creds = try? await client.router.credentials(for: .main), creds.mid > 0 {
                if let refreshed = try? await libraryService.fetchFavFoldersForResource(mid: creds.mid, rid: aid) {
                    favFolders = refreshed
                    let stillFav = refreshed.contains(where: \.isFavorited)
                    relation = VideoRelationStatus(
                        liked: relation.liked,
                        coinCount: relation.coinCount,
                        favorited: stillFav
                    )
                }
            }
            BiliHaptics.perform(.generic, enabled: settings.enableHapticFeedback)
            toastCenter.show("已更新收藏夹", systemImage: "star.fill")
            return true
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再收藏", systemImage: "person.crop.circle.badge.exclamationmark")
            return false
        } catch {
            toastCenter.show("更新收藏失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
            return false
        }
    }

    func createFavFolderQuickly(title: String, isPublic: Bool) async -> FavFolder? {
        do {
            let created = try await libraryService.createFavFolder(title: title, intro: "", isPublic: isPublic)
            toastCenter.show("已新建收藏夹「\(created.title)」", systemImage: "folder.badge.plus")
            return created
        } catch {
            toastCenter.show("新建收藏夹失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
            return nil
        }
    }

    func performTriple() async {
        guard !isUpdatingInteraction else { return }
        isUpdatingInteraction = true
        defer { isUpdatingInteraction = false }

        do {
            let result = try await videoService.tripleAction(bvid: currentCardItem.bvid)
            relation = VideoRelationStatus(
                liked: result.liked || relation.liked,
                coinCount: result.coined ? max(relation.coinCount, 2) : relation.coinCount,
                favorited: result.favorited || relation.favorited
            )
            tripleAnimationTrigger += 1
            coinAnimationTrigger += 1
            BiliHaptics.perform(.generic, enabled: settings.enableHapticFeedback)
            toastCenter.show("一键三连成功", systemImage: "sparkles")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先在侧边栏扫码登录账号后再执行一键三连", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("一键三连失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleSeasonSubscription(seasonId: Int64) async {
        guard seasonId > 0, !isUpdatingSeasonSub else { return }
        isUpdatingSeasonSub = true
        defer { isUpdatingSeasonSub = false }
        let target = !isSeasonSubscribed
        do {
            try await libraryService.subscribeSeason(seasonId: seasonId, subscribe: target)
            isSeasonSubscribed = target
            toastCenter.show(
                target ? "已订阅该合集" : "已取消订阅合集",
                systemImage: target ? "star.fill" : "star.slash"
            )
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再订阅合集", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("合集订阅失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func addToWatchLater() async {
        guard !isUpdatingInteraction else { return }
        isUpdatingInteraction = true
        defer { isUpdatingInteraction = false }

        do {
            try await libraryService.addToWatchLater(bvid: currentCardItem.bvid)
            toastCenter.show("已加入稍后再看", systemImage: "clock.badge.checkmark")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先在侧边栏扫码登录账号后再加入稍后再看", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("加入稍后再看失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func pauseForWindowHandoff() {
        avPlayerEngine.pause()
        mpvEngine.pause()
        pushNowPlayingMetadata()
    }

    func shutdown() {
        persistCurrentProgressLocally()
        let finalTime = Int(activeEngine.currentTime.rounded())
        let finalAid = detail?.aid ?? seedItem.aid
        let finalCid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        let finalBvid = detail?.bvid ?? seedItem.bvid
        let finalEpId = seedItem.epId
        let finalSeasonId = seedItem.seasonId
        let finalPgcType = pgcType
        let shouldReport = settings.reportPlaybackHistory && finalCid > 0 && (finalAid > 0 || finalEpId > 0) && finalTime > 0
        let service = videoService

        if shouldReport {
            Task {
                try? await service.reportHeartbeat(
                    aid: finalAid,
                    cid: finalCid,
                    playedTime: finalTime,
                    playType: 4,
                    bvid: finalBvid,
                    epId: finalEpId,
                    seasonId: finalSeasonId,
                    pgcType: finalPgcType
                )
            }
        }

        playbackLoadGeneration &+= 1
        playbackLoadTask?.cancel()
        playbackLoadTask = nil
        sponsorLoadTask?.cancel()
        sponsorLoadTask = nil
        pgcClipSegments = []
        externalSponsorSegments = []
        sponsorSegments = []
        videoshotLoadTask?.cancel()
        videoshotLoadTask = nil
        initialDanmakuLoadTask?.cancel()
        initialDanmakuLoadTask = nil
        syncLoopTask?.cancel()
        syncLoopTask = nil
        toastDismissTask?.cancel()
        toastDismissTask = nil
        resumeBannerDismissTask?.cancel()
        resumeBannerDismissTask = nil

        for obs in lifecycleObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        lifecycleObservers.removeAll()

        if let token = nowPlayingToken {
            NowPlayingController.shared.deactivate(token: token)
            nowPlayingToken = nil
        }

        danmakuController.clear()
        danmakuMaskController.stop()
        videoshotController.reset()
        loadedDanmakuSegments.removeAll()
        inFlightDanmakuSegments.removeAll()
        loadedDanmakuSnapshot.removeAll()
        selectedDanmaku = nil
        interactiveEdgeInfo = nil
        pendingInteractiveEdge = nil
        interactiveGraphVersion = 0
        currentInteractiveEdgeId = 0
        sleepTimerEndDate = nil
        sleepTimerRemainingText = nil
        sponsorSegments = []
        pendingManualSponsorSegment = nil
        undoToastSegment = nil
        undoRestoreTime = nil
        skippedSponsorUUIDs.removeAll()

        avPlayerEngine.shutdown()
        mpvEngine.shutdown()
    }

    private func reloadKeepingPosition() {
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        let resumeTime = activeEngine.currentTime
        triggerPlaybackLoad(cid: cid, qn: preferredQuality, startTime: resumeTime)
    }

    private func showResumeBanner(at seconds: Double) {
        resumedFromSeconds = seconds
        resumeBannerDismissTask?.cancel()
        resumeBannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self.resumedFromSeconds = nil
            }
        }
    }

    private func activateNowPlaying() {
        if let existing = nowPlayingToken, NowPlayingController.shared.isActive(token: existing) {
            return
        }
        let handlers = NowPlayingCommandHandlers(
            onPlay: { [weak self] in
                guard let self else { return }
                if self.activeEngine.state == .ended {
                    self.hasHandledPlaybackEnd = false
                }
                self.activeEngine.play()
                self.pushNowPlayingMetadata()
            },
            onPause: { [weak self] in
                self?.activeEngine.pause()
                self?.pushNowPlayingMetadata()
            },
            onTogglePlayPause: { [weak self] in
                self?.togglePlayPause()
            },
            onSkipForward: { [weak self] interval in
                guard let self else { return }
                Task { await self.seekRelative(by: interval) }
            },
            onSkipBackward: { [weak self] interval in
                guard let self else { return }
                Task { await self.seekRelative(by: -interval) }
            },
            onSeek: { [weak self] target in
                guard let self else { return }
                Task { await self.seek(to: target) }
            }
        )
        nowPlayingToken = NowPlayingController.shared.activate(handlers: handlers)
    }

    private func pushNowPlayingMetadata() {
        guard let token = nowPlayingToken else { return }
        let title = detail?.title ?? seedItem.title
        let artist = detail?.owner.name ?? seedItem.owner.name
        let totalDuration = activeEngine.duration > 0
            ? activeEngine.duration
            : Double(selectedPage?.duration ?? detail?.duration ?? seedItem.duration)

        let artworkURLString: String? = {
            if let pic = detail?.pic, !pic.isEmpty {
                return pic
            }
            return seedItem.pic.isEmpty ? nil : seedItem.pic
        }()

        NowPlayingController.shared.update(
            token: token,
            metadata: NowPlayingMetadata(
                title: title,
                artist: artist,
                duration: totalDuration,
                elapsedTime: activeEngine.currentTime,
                playbackRate: Double(playbackRate),
                isPlaying: isCurrentlyPlaying,
                artworkURLString: artworkURLString
            )
        )
    }

    private func startSyncLoop() {
        syncLoopTask?.cancel()
        syncLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                await self.handlePeriodicTick()
            }
        }
    }

    private func handlePeriodicTick() async {
        if !isLoadingStream, errorMessage == nil {
            if selectedEngineKind == .avplayer, case let .failed(reason) = avPlayerEngine.state {
                errorMessage = "播放失败：\(reason)"
            } else if selectedEngineKind == .mpv, case let .failed(reason) = mpvEngine.state {
                errorMessage = "播放失败：\(reason)"
            }
        }

        let currentTime = activeEngine.currentTime
        let playing = isCurrentlyPlaying

        if interactiveEdgeInfo == nil,
           let pending = pendingInteractiveEdge,
           !pending.choices.isEmpty,
           effectiveDuration > 2,
           (activeEngine.state == .ended || currentTime >= max(0, effectiveDuration - 6.0)) {
            interactiveEdgeInfo = pending
        }

        let reachedEnd = activeEngine.state == .ended
        if reachedEnd && !hasHandledPlaybackEnd && !isLoadingStream {
            if interactiveEdgeInfo != nil {
                activeEngine.pause()
                return
            }
            if await handlePlaybackEnd(reachedSkipOutro: false) {
                return
            }
        }

        if currentTime < lastObservedTime - 2.0 {
            skippedSponsorUUIDs = SponsorBlockMatcher.pruneSkippedUUIDs(
                for: currentTime,
                segments: sponsorSegments,
                skippedUUIDs: skippedSponsorUUIDs
            )
            danmakuController.reset(to: currentTime)
        }
        lastObservedTime = currentTime

        danmakuController.syncClock(
            currentTime: currentTime,
            isPlaying: playing && !isLoadingStream,
            playbackRate: playbackRate
        )
        let nowUptime = ProcessInfo.processInfo.systemUptime
        if lastNowPlayingPlayingState != playing || (playing && nowUptime - lastNowPlayingPushUptime >= 5.0) {
            lastNowPlayingPlayingState = playing
            lastNowPlayingPushUptime = nowUptime
            pushNowPlayingMetadata()
        }

        if let endDate = sleepTimerEndDate {
            let remaining = endDate.timeIntervalSinceNow
            if remaining <= 0 {
                sleepTimerEndDate = nil
                sleepTimerRemainingText = nil
                activeEngine.pause()
                toastCenter.show("定时关闭已到点，已自动暂停播放", systemImage: "hourglass")
            } else {
                let mins = Int(ceil(remaining / 60.0))
                sleepTimerRemainingText = "\(mins)m"
            }
        }

        if playing {
            await reportHeartbeatIfEligible(playType: hasReportedInitialHeartbeat ? 0 : 1, force: false)
        }

        await ensureDanmakuLoaded(around: currentTime)

        if settings.pgcAutoSkipOpEd && !pgcClipSegments.isEmpty && playing {
            if let autoMatch = SponsorBlockMatcher.matchSegment(
                at: currentTime,
                segments: pgcClipSegments,
                enabledCategories: [.intro, .outro],
                skippedUUIDs: skippedSponsorUUIDs
            ) {
                if autoMatch.category == .outro,
                   effectiveDuration > 10,
                   autoMatch.endTime >= effectiveDuration - 2.0 {
                    skippedSponsorUUIDs.insert(autoMatch.uuid)
                    pendingManualSponsorSegment = nil
                    toastCenter.show("已智能跳过片尾", systemImage: "forward.end.fill")
                    _ = await handlePlaybackEnd(reachedSkipOutro: true)
                    return
                }
                await performSponsorSkip(autoMatch, showUndoToast: settings.sponsorBlockShowToast)
                return
            }
        }

        if settings.sponsorBlockEnabled && !externalSponsorSegments.isEmpty && playing {
            if let autoMatch = SponsorBlockMatcher.matchSegment(
                at: currentTime,
                segments: externalSponsorSegments,
                enabledCategories: settings.sponsorBlockAutoSkipCategories,
                skippedUUIDs: skippedSponsorUUIDs
            ) {
                await performSponsorSkip(autoMatch, showUndoToast: settings.sponsorBlockShowToast)
                return
            }

            let nextManual = SponsorBlockMatcher.matchManualSegment(
                at: currentTime,
                segments: externalSponsorSegments,
                autoSkipCategories: settings.sponsorBlockAutoSkipCategories,
                skippedUUIDs: skippedSponsorUUIDs
            )
            if pendingManualSponsorSegment?.uuid != nextManual?.uuid {
                pendingManualSponsorSegment = nextManual
            }
        } else if pendingManualSponsorSegment != nil {
            pendingManualSponsorSegment = nil
        }
    }

    @discardableResult
    private func handlePlaybackEnd(reachedSkipOutro: Bool) async -> Bool {
        guard !hasHandledPlaybackEnd, !isLoadingStream else { return false }
        hasHandledPlaybackEnd = true
        persistCurrentProgressLocally(isCompleted: true)
        Task { await reportHeartbeatIfEligible(playType: 4, force: true, isCompleted: true) }
        switch playRepeatMode {
        case .pause:
            if reachedSkipOutro {
                activeEngine.pause()
            }
            onPlaybackCompletedStop?()
            return false
        case .singleLoop:
            await seek(to: 0)
            activeEngine.play()
            return true
        case .listOrder:
            if let pages = detail?.pages,
               let current = selectedPage,
               let idx = pages.firstIndex(where: { $0.cid == current.cid }),
               idx + 1 < pages.count {
                selectPage(pages[idx + 1])
                return true
            } else if let onPlaybackEndedNext {
                onPlaybackEndedNext()
                return true
            } else if let nextInQueue = PlaybackQueueManager.shared.nextItem(
                after: detail?.bvid ?? seedItem.bvid,
                aid: detail?.aid ?? seedItem.aid
            ), let onAutoPlayRelated {
                toastCenter.show("即将连播队列下一首：\(nextInQueue.title)", systemImage: "list.bullet.rectangle")
                onAutoPlayRelated(nextInQueue)
                return true
            } else if let detail,
                      let season = detail.ugcSeason,
                      let nextEp = season.nextEpisode(afterBvid: detail.bvid, aid: detail.aid),
                      let onAutoPlayRelated {
                let nextCard = nextEp.toVideoCardItem(fallbackOwner: detail.owner)
                PlaybackQueueManager.shared.loadSeason(
                    season,
                    fallbackOwner: detail.owner,
                    currentBvid: nextCard.bvid,
                    currentAid: nextCard.aid
                )
                toastCenter.show("即将连播合集下一集：\(nextEp.title)", systemImage: "rectangle.stack.badge.play")
                onAutoPlayRelated(nextCard)
                return true
            } else {
                onPlaybackCompletedStop?()
                return false
            }
        case .autoNextRelated:
            if let next = relatedVideos.first, let onAutoPlayRelated {
                onAutoPlayRelated(next)
                return true
            } else {
                onPlaybackCompletedStop?()
                return false
            }
        }
    }

    private func installLifecycleObserversIfNeeded() {
        guard lifecycleObservers.isEmpty else { return }
        let hideObs = NotificationCenter.default.addObserver(
            forName: .biliMainWindowWillHide,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isCurrentlyPlaying {
                    self.activeEngine.pause()
                }
                self.persistCurrentProgressLocally()
                Task { @MainActor [weak self] in
                    await self?.reportHeartbeatIfEligible(playType: 2, force: true)
                }
            }
        }
        let terminateObs = NotificationCenter.default.addObserver(
            forName: .biliAppWillTerminate,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.persistCurrentProgressLocally()
                guard self.settings.reportPlaybackHistory else { return }
                let finalTime = Int(self.activeEngine.currentTime.rounded())
                let aid = self.detail?.aid ?? self.seedItem.aid
                let cid = self.selectedPage?.cid ?? self.detail?.cid ?? self.seedItem.cid
                let bvid = self.detail?.bvid ?? self.seedItem.bvid
                let epId = self.seedItem.epId
                let seasonId = self.seedItem.seasonId
                let pgcType = self.pgcType
                guard cid > 0, (aid > 0 || epId > 0), finalTime > 0 else { return }
                let service = self.videoService
                BiliAppTerminationCoordinator.shared.registerFlush {
                    try? await service.reportHeartbeat(
                        aid: aid,
                        cid: cid,
                        playedTime: finalTime,
                        playType: 4,
                        bvid: bvid,
                        epId: epId,
                        seasonId: seasonId,
                        pgcType: pgcType
                    )
                }
            }
        }
        lifecycleObservers = [hideObs, terminateObs]
    }

    private func clearLocalProgressForCurrentItem() {
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        guard cid > 0 else { return }
        if seedItem.seasonId > 0 && seedItem.epId > 0 {
            PlaybackMemoryStore.shared.resetPgcEpisodeTime(
                seasonId: seedItem.seasonId,
                epId: seedItem.epId,
                cid: cid
            )
        } else {
            PlaybackMemoryStore.shared.clearCidProgress(cid: cid)
        }
    }

    private func persistCurrentProgressLocally(isCompleted: Bool = false, explicitTime: Double? = nil) {
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        guard cid > 0 else { return }
        let time = isCompleted ? 0 : (explicitTime ?? activeEngine.currentTime)
        if !isCompleted && time < 5 {
            return
        }
        let duration = effectiveDuration
        if seedItem.seasonId > 0 && seedItem.epId > 0 {
            PlaybackMemoryStore.shared.savePgcEpisode(
                seasonId: seedItem.seasonId,
                epId: seedItem.epId,
                cid: cid,
                sectionIndex: activePgcSectionIndex,
                timeSeconds: time,
                duration: duration
            )
        } else {
            PlaybackMemoryStore.shared.saveCidProgress(cid: cid, timeSeconds: time, duration: duration)
            let bvid = detail?.bvid ?? seedItem.bvid
            if !bvid.isEmpty && (detail?.pages.count ?? 0) > 1 {
                PlaybackMemoryStore.shared.saveUgcPage(bvid: bvid, cid: cid)
            }
        }
    }

    private func reportHeartbeatIfEligible(
        playType: Int,
        force: Bool,
        isCompleted: Bool = false,
        explicitTime: Double? = nil
    ) async {
        guard !isLoadingStream || explicitTime != nil || isCompleted else { return }
        let rawTime = explicitTime ?? activeEngine.currentTime
        let effectiveCompleted = isCompleted || (effectiveDuration > 10 && abs(effectiveDuration - rawTime) <= 1.0)
        let reportedTime = effectiveCompleted ? -1 : Int(rawTime.rounded())
        guard effectiveCompleted || reportedTime > 0 else { return }

        let now = ProcessInfo.processInfo.systemUptime
        if !force && now - lastHeartbeatReportUptime < 5.0 {
            return
        }
        lastHeartbeatReportUptime = now
        persistCurrentProgressLocally(isCompleted: effectiveCompleted, explicitTime: explicitTime)

        guard settings.reportPlaybackHistory else { return }
        let aid = detail?.aid ?? seedItem.aid
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        let bvid = detail?.bvid ?? seedItem.bvid
        let epId = seedItem.epId
        let seasonId = seedItem.seasonId
        guard cid > 0, (aid > 0 || epId > 0) else { return }

        do {
            try await videoService.reportHeartbeat(
                aid: aid,
                cid: cid,
                playedTime: reportedTime,
                playType: playType,
                bvid: bvid,
                epId: epId,
                seasonId: seasonId,
                pgcType: pgcType
            )
            hasReportedInitialHeartbeat = true
        } catch {
            // Silently ignore unauthenticated / transient heartbeat errors
        }
    }

    private func findActiveSkippableSponsorSegment() -> SponsorSegment? {
        if let pending = pendingManualSponsorSegment {
            return pending
        }
        let currentTime = activeEngine.currentTime
        return sponsorSegments.first { seg in
            seg.actionType == .skip &&
                currentTime >= seg.startTime &&
                currentTime < seg.endTime - 0.5
        }
    }

    private func performSponsorSkip(_ segment: SponsorSegment, showUndoToast: Bool) async {
        let previousTime = activeEngine.currentTime
        skippedSponsorUUIDs.insert(segment.uuid)
        pendingManualSponsorSegment = nil

        let moved = await activeEngine.seek(to: segment.endTime)
        guard moved else { return }

        danmakuController.reset(to: segment.endTime)
        lastObservedTime = segment.endTime
        pushNowPlayingMetadata()

        guard showUndoToast else { return }
        undoRestoreTime = previousTime
        undoToastSegment = segment

        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.undoToastSegment = nil
            self.undoRestoreTime = nil
        }
    }

    private func triggerPlaybackLoad(cid: Int64, qn: Int, startTime: Double, allowServerResume: Bool = false) {
        playbackLoadGeneration &+= 1
        let gen = playbackLoadGeneration
        playbackLoadTask?.cancel()
        resetPerCIDOverlays(startTime: startTime)

        playbackLoadTask = Task { [weak self] in
            guard let self else { return }
            await self.loadPlaybackStream(
                cid: cid,
                qn: qn,
                startTime: startTime,
                generation: gen,
                allowServerResume: allowServerResume
            )
        }
    }

    private func resetPerCIDOverlays(startTime: Double) {
        sponsorLoadTask?.cancel()
        sponsorLoadTask = nil
        videoshotLoadTask?.cancel()
        videoshotLoadTask = nil
        initialDanmakuLoadTask?.cancel()
        initialDanmakuLoadTask = nil

        loadedDanmakuSegments.removeAll()
        inFlightDanmakuSegments.removeAll()
        loadedDanmakuSnapshot.removeAll()
        selectedDanmaku = nil
        interactiveEdgeInfo = nil
        pendingInteractiveEdge = nil
        danmakuMaskInfo = nil
        danmakuMaskController.reset()
        highEnergyCurve = HighEnergyCurve(stepSeconds: 1, values: [])
        danmakuIsClosed = false
        danmakuController.clear()
        danmakuController.reset(to: startTime)
        videoshotController.reset()

        pgcClipSegments = []
        externalSponsorSegments = []
        sponsorSegments = []
        pendingManualSponsorSegment = nil
        undoToastSegment = nil
        undoRestoreTime = nil
        skippedSponsorUUIDs.removeAll()
        lastObservedTime = startTime
        lastNowPlayingPushUptime = 0
        lastNowPlayingPlayingState = nil
        hasReportedInitialHeartbeat = false
        lastHeartbeatReportUptime = 0
        hasHandledPlaybackEnd = false
    }

    private func loadPlaybackStream(
        cid: Int64,
        qn: Int,
        startTime: Double,
        generation: UInt64,
        allowServerResume: Bool = false
    ) async {
        guard cid > 0 else { return }
        isLoadingStream = true
        errorMessage = nil
        defer {
            if playbackLoadGeneration == generation {
                isLoadingStream = false
                isSilentEngineSwitch = false
            }
        }

        let aid = detail?.aid ?? seedItem.aid
        let bvid = BiliIdConverter.resolveBvid(bvid: detail?.bvid ?? seedItem.bvid, aid: aid)

        sponsorLoadTask?.cancel()
        sponsorLoadTask = Task { [weak self] in
            await self?.loadSponsorSegments(bvid: bvid, cid: cid)
        }
        videoshotLoadTask?.cancel()
        videoshotLoadTask = Task { [weak self] in
            await self?.loadVideoshot(bvid: bvid, cid: cid)
            guard !Task.isCancelled, let self, self.playbackLoadGeneration == generation else { return }
            await self.loadPlayerExtras(bvid: bvid, cid: cid)
            guard !Task.isCancelled, self.playbackLoadGeneration == generation else { return }
            await self.loadHighEnergyCurve(aid: aid, bvid: bvid, cid: cid)
            guard !Task.isCancelled, self.playbackLoadGeneration == generation else { return }
            let m22 = PlayerM22Service(client: self.client)
            if let online = try? await m22.fetchOnlineWatching(bvid: bvid, cid: cid) {
                guard !Task.isCancelled, self.playbackLoadGeneration == generation else { return }
                self.onlineWatchingInfo = online
            }
            if let argue = try? await m22.fetchVideoArgueInfo(bvid: bvid) {
                guard !Task.isCancelled, self.playbackLoadGeneration == generation else { return }
                self.videoArgueInfo = argue
            }
            if self.settings.danmakuMaskEnabled,
               let mask = try? await m22.fetchDanmakuMaskMetadata(bvid: bvid, cid: cid) {
                guard !Task.isCancelled, self.playbackLoadGeneration == generation else { return }
                self.danmakuMaskInfo = mask
            }
            guard !Task.isCancelled, self.playbackLoadGeneration == generation else { return }
            self.syncDanmakuPortraitMask()
            if self.interactiveGraphVersion == 0,
               let meta = try? await m22.fetchInteractiveGraphMetadata(bvid: bvid, cid: cid),
               meta.graphVersion > 0 {
                guard !Task.isCancelled, self.playbackLoadGeneration == generation else { return }
                self.interactiveGraphVersion = meta.graphVersion
                if self.currentInteractiveEdgeId == 0 {
                    self.currentInteractiveEdgeId = meta.currentNodeId
                }
            }
            if self.interactiveGraphVersion > 0,
               let edge = try? await m22.fetchInteractiveEdgeInfo(
                   bvid: bvid,
                   graphVersion: self.interactiveGraphVersion,
                   edgeId: self.currentInteractiveEdgeId
               ),
               !edge.choices.isEmpty {
                guard !Task.isCancelled, self.playbackLoadGeneration == generation else { return }
                self.pendingInteractiveEdge = edge
            }
        }
        initialDanmakuLoadTask?.cancel()
        initialDanmakuLoadTask = Task { [weak self] in
            let initialSeg = DanmakuService.segmentIndex(for: startTime)
            await self?.fetchDanmakuSegmentIfNeeded(cid: cid, aid: aid, segmentIndex: initialSeg)
        }

        do {
            let shouldFetchServerProgress = allowServerResume && seedItem.epId == 0 && settings.autoResumePlayback && !bvid.isEmpty
            async let serverProgressTask: VideoPlaybackProgress? = { [videoService] in
                guard shouldFetchServerProgress else { return nil }
                return try? await videoService.fetchPlaybackProgress(bvid: bvid, cid: cid)
            }()

            let streamInfo = try await videoService.fetchPlayURL(
                bvid: bvid,
                cid: cid,
                qn: max(qn, 129),
                tryLook: settings.tryLook1080P,
                epId: seedItem.epId,
                seasonId: seedItem.seasonId,
                aid: aid
            )
            let serverProgress = await serverProgressTask
            guard !Task.isCancelled, playbackLoadGeneration == generation else { return }

            let isDefaultFirstPart = seedItem.cid == 0 || seedItem.cid == detail?.pages.first?.cid
            if allowServerResume,
               seedItem.epId == 0,
               isDefaultFirstPart,
               settings.autoResumePlayback,
               let sp = serverProgress,
               sp.lastPlayCid > 0,
               sp.lastPlayCid != cid,
               let matchedPage = detail?.pages.first(where: { $0.cid == sp.lastPlayCid }) {
                selectedPage = matchedPage
                PlaybackMemoryStore.shared.saveUgcPage(bvid: bvid, cid: matchedPage.cid)
                var resumeSec = sp.lastPlayTimeMs >= 5_000 ? Double(sp.lastPlayTimeMs) / 1000.0 : 0
                if matchedPage.duration > 15 && resumeSec >= Double(matchedPage.duration - 5) {
                    resumeSec = 0
                }
                if resumeSec >= 5 {
                    showResumeBanner(at: resumeSec)
                }
                triggerPlaybackLoad(cid: matchedPage.cid, qn: qn, startTime: resumeSec)
                return
            }

            playStreamInfo = streamInfo
            updateQualityOptions(from: streamInfo, preferredQN: qn)

            let knownVideoDuration = Double(selectedPage?.duration ?? detail?.duration ?? seedItem.duration)
            pgcClipSegments = streamInfo.clipInfoList.compactMap { clip -> SponsorSegment? in
                let category: SponsorSegmentCategory
                if clip.isIntro {
                    category = .intro
                } else if clip.isOutro {
                    category = .outro
                } else {
                    return nil
                }
                return SponsorSegment(
                    uuid: "pgc_clip_\(clip.clipType)_\(Int(clip.start))_\(Int(clip.end))",
                    category: category,
                    actionType: .skip,
                    startTime: clip.start,
                    endTime: clip.end,
                    votes: 0,
                    videoDuration: knownVideoDuration
                )
            }
            rebuildSponsorSegments()

            var didAutoSwitchToMPV = false
            if selectedEngineKind == .avplayer,
               isMPVAvailable,
               let dashVideos = streamInfo.dash?.video,
               !dashVideos.isEmpty {
                let candidate = selectVideoStream(
                    from: dashVideos,
                    preferredQN: qn,
                    codecPreference: selectedCodec,
                    preferAppleHardwareCodec: true
                )
                let lowerCodec = candidate.codecs.lowercased()
                if isHDRorDolbyVisionStream(candidate) || lowerCodec.hasPrefix("av01") {
                    didAutoSwitchToMPV = true
                    isSilentEngineSwitch = true
                    selectedEngineKind = .mpv
                }
            }

            let effectiveStartTime: Double = {
                let serverResumeMs: Int64 = {
                    if streamInfo.lastPlayTimeMs >= 5_000 {
                        return streamInfo.lastPlayTimeMs
                    }
                    if let sp = serverProgress,
                       sp.lastPlayTimeMs >= 5_000,
                       (sp.lastPlayCid == 0 || sp.lastPlayCid == cid) {
                        return sp.lastPlayTimeMs
                    }
                    return 0
                }()
                if startTime > 0 {
                    if allowServerResume && settings.autoResumePlayback && serverResumeMs >= 5_000 {
                        let serverSec = Double(serverResumeMs) / 1000.0
                        if serverSec > startTime + 10,
                           (knownVideoDuration <= 0 || serverSec < knownVideoDuration - 5) {
                            showResumeBanner(at: serverSec)
                            return serverSec
                        }
                    }
                    return startTime
                }
                if settings.autoResumePlayback && serverResumeMs >= 5_000 {
                    let streamResume = Double(serverResumeMs) / 1000.0
                    if knownVideoDuration <= 0 || streamResume < knownVideoDuration - 5 {
                        showResumeBanner(at: streamResume)
                        return streamResume
                    }
                }
                if settings.pgcAutoSkipOpEd,
                   let opClip = pgcClipSegments.first(where: {
                       $0.category == .intro && $0.startTime <= 2.0 && $0.endTime > $0.startTime + 1.0
                   }) {
                    skippedSponsorUUIDs.insert(opClip.uuid)
                    toastCenter.show("已智能跳过片头", systemImage: "forward.end.fill")
                    return opClip.endTime
                }
                return 0
            }()

            let effectiveSource = try buildPlaybackSource(
                from: streamInfo,
                bvid: bvid,
                preferredQN: qn,
                engineKind: selectedEngineKind,
                startTime: effectiveStartTime
            )

            if selectedEngineKind == .mpv {
                do {
                    if didAutoSwitchToMPV {
                        avPlayerEngine.shutdown()
                    }
                    mpvEngine.enableHardwareDecode = settings.enableHardwareDecode
                    applyMPVSuperResolutionAndAudio()
                    try await mpvEngine.load(effectiveSource)
                    guard playbackLoadGeneration == generation else { return }
                    isSilentEngineSwitch = false
                    guard !Task.isCancelled else {
                        mpvEngine.shutdown()
                        return
                    }
                    mpvEngine.rate = playbackRate
                    if settings.autoPlayOnOpen {
                        mpvEngine.play()
                        triggerAutoEnterFullscreenIfNeeded()
                    } else {
                        mpvEngine.pause()
                    }
                } catch BiliMediaError.mpvUnavailable {
                    guard playbackLoadGeneration == generation else { return }
                    isSilentEngineSwitch = false
                    selectedEngineKind = .avplayer
                    let fallbackSource = try buildPlaybackSource(
                        from: streamInfo,
                        bvid: bvid,
                        preferredQN: qn,
                        engineKind: .avplayer,
                        startTime: effectiveStartTime
                    )
                    try await avPlayerEngine.load(fallbackSource)
                    guard playbackLoadGeneration == generation else { return }
                    guard !Task.isCancelled else {
                        avPlayerEngine.shutdown()
                        return
                    }
                    avPlayerEngine.rate = playbackRate
                    if settings.autoPlayOnOpen {
                        avPlayerEngine.play()
                        triggerAutoEnterFullscreenIfNeeded()
                    } else {
                        avPlayerEngine.pause()
                    }
                }
            } else {
                try await avPlayerEngine.load(effectiveSource)
                guard playbackLoadGeneration == generation else { return }
                isSilentEngineSwitch = false
                guard !Task.isCancelled else {
                    avPlayerEngine.shutdown()
                    return
                }
                avPlayerEngine.rate = playbackRate
                if settings.autoPlayOnOpen {
                    avPlayerEngine.play()
                    triggerAutoEnterFullscreenIfNeeded()
                } else {
                    avPlayerEngine.pause()
                }
            }

            pushNowPlayingMetadata()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, playbackLoadGeneration == generation else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func triggerAutoEnterFullscreenIfNeeded() {
        guard settings.autoEnterFullscreen, !hasTriggeredAutoEnterFullscreen else { return }
        hasTriggeredAutoEnterFullscreen = true
        onAutoEnterFullscreenRequested?()
    }

    func reloadSponsorSegments() async {
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        let aid = detail?.aid ?? seedItem.aid
        let bvid = BiliIdConverter.resolveBvid(bvid: detail?.bvid ?? seedItem.bvid, aid: aid)
        guard !bvid.isEmpty, cid > 0 else { return }
        await loadSponsorSegments(bvid: bvid, cid: cid)
        toastCenter.show("空降片段已提交并刷新", systemImage: "checkmark.circle.fill")
    }

    private func rebuildSponsorSegments() {
        sponsorSegments = (pgcClipSegments + externalSponsorSegments).sorted { $0.startTime < $1.startTime }
    }

    private func loadSponsorSegments(bvid: String, cid: Int64) async {
        guard settings.sponsorBlockEnabled else {
            externalSponsorSegments = []
            rebuildSponsorSegments()
            return
        }
        do {
            let fetched = try await sponsorBlockService.fetchSkipSegments(
                bvid: bvid,
                cid: cid,
                baseURL: settings.sponsorBlockServer
            )
            guard !Task.isCancelled, selectedPage?.cid == cid || detail?.cid == cid else { return }
            externalSponsorSegments = fetched
            rebuildSponsorSegments()
        } catch {
            // Silently degrade on SponsorBlock network failure without interrupting playback
        }
    }

    private func loadVideoshot(bvid: String, cid: Int64) async {
        do {
            let shot = try await videoService.fetchVideoshot(bvid: bvid, cid: cid)
            guard !Task.isCancelled, selectedPage?.cid == cid || detail?.cid == cid else { return }
            videoshotController.configure(with: shot)
        } catch {
            // Silently degrade when videoshot metadata is unavailable
        }
    }

    private func loadHighEnergyCurve(aid: Int64, bvid: String, cid: Int64) async {
        do {
            let curve = try await videoService.fetchHighEnergyCurve(aid: aid, bvid: bvid, cid: cid)
            guard !Task.isCancelled, selectedPage?.cid == cid || detail?.cid == cid else { return }
            highEnergyCurve = curve
        } catch {
            // Silently degrade when high-energy curve is unavailable
        }
    }

    private func loadPlayerExtras(bvid: String, cid: Int64) async {
        do {
            let extras = try await playerExtrasService.fetchPlayerV2Extras(bvid: bvid, cid: cid)
            guard !Task.isCancelled, selectedPage?.cid == cid || detail?.cid == cid else { return }
            subtitleTracks = extras.subtitles
            viewPoints = extras.viewPoints
            if settings.autoEnableSubtitle, !extras.subtitles.isEmpty {
                let pref = settings.subtitleLanguagePreference
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if pref != "off" && pref != "none" {
                    let preferredTrack: SubtitleTrack? = {
                        if let exact = extras.subtitles.first(where: { $0.lan.lowercased() == pref }) {
                            return exact
                        }
                        let aliases: [String] = {
                            if pref.hasPrefix("zh-cn") || pref == "zh" || pref == "zh-hans" || pref == "ai-zh" {
                                return ["zh-cn", "zh-hans", "ai-zh", "zh"]
                            } else if pref.hasPrefix("zh-hk") || pref.hasPrefix("zh-tw") || pref == "zh-hant" {
                                return ["zh-hant", "zh-hk", "zh-tw", "zh"]
                            } else if pref.hasPrefix("en") || pref == "ai-en" {
                                return ["en-us", "en", "ai-en"]
                            } else if pref.hasPrefix("ja") || pref == "ai-ja" {
                                return ["ja", "ai-ja"]
                            }
                            return [pref]
                        }()
                        for alias in aliases {
                            if let matched = extras.subtitles.first(where: { track in
                                let lan = track.lan.lowercased()
                                return lan == alias || lan.hasPrefix(alias)
                            }) {
                                return matched
                            }
                        }
                        return extras.subtitles.first
                    }()
                    if let chosenTrack = preferredTrack {
                        selectedSubtitleTrack = chosenTrack
                        if let cues = try? await playerExtrasService.fetchSubtitleCues(urlString: chosenTrack.subtitleURL) {
                            subtitleCues = cues
                        }
                        if settings.subtitleBilingualEnabled,
                           let secondTrack = extras.subtitles.first(where: { $0.id != chosenTrack.id }) {
                            secondarySubtitleTrack = secondTrack
                            if let secCues = try? await playerExtrasService.fetchSubtitleCues(urlString: secondTrack.subtitleURL) {
                                secondarySubtitleCues = secCues
                            }
                        } else {
                            secondarySubtitleTrack = nil
                            secondarySubtitleCues = []
                        }
                    }
                }
            } else {
                selectedSubtitleTrack = nil
                subtitleCues = []
                secondarySubtitleTrack = nil
                secondarySubtitleCues = []
            }
        } catch {
            // Silently degrade when player extras are unavailable
        }
    }

    func selectSubtitleTrack(_ track: SubtitleTrack?) {
        selectedSubtitleTrack = track
        guard let track else {
            settings.autoEnableSubtitle = false
            subtitleCues = []
            secondarySubtitleTrack = nil
            secondarySubtitleCues = []
            return
        }
        settings.autoEnableSubtitle = true
        if track.id != "local" && !track.lan.isEmpty {
            settings.subtitleLanguagePreference = track.lan
        }
        Task { [weak self] in
            guard let self else { return }
            if let cues = try? await playerExtrasService.fetchSubtitleCues(urlString: track.subtitleURL) {
                subtitleCues = cues
            }
        }
        if settings.subtitleBilingualEnabled {
            if secondarySubtitleTrack == nil || secondarySubtitleTrack?.id == track.id {
                if let fallback = subtitleTracks.first(where: { $0.id != track.id }) {
                    selectSecondarySubtitleTrack(fallback)
                } else {
                    secondarySubtitleTrack = nil
                    secondarySubtitleCues = []
                }
            }
        }
    }

    func setSubtitleBilingualEnabled(_ enabled: Bool) {
        settings.subtitleBilingualEnabled = enabled
        if enabled {
            if secondarySubtitleTrack == nil,
               let primary = selectedSubtitleTrack,
               let second = subtitleTracks.first(where: { $0.id != primary.id }) {
                selectSecondarySubtitleTrack(second)
            }
        } else {
            secondarySubtitleTrack = nil
            secondarySubtitleCues = []
        }
    }

    func selectSecondarySubtitleTrack(_ track: SubtitleTrack?) {
        secondarySubtitleTrack = track
        guard let track else {
            secondarySubtitleCues = []
            return
        }
        settings.subtitleBilingualEnabled = true
        Task { [weak self] in
            guard let self else { return }
            if let cues = try? await playerExtrasService.fetchSubtitleCues(urlString: track.subtitleURL) {
                secondarySubtitleCues = cues
            }
        }
    }

    func openAIConclusion() {
        isPresentingAIConclusion = true
        Task { await loadAIConclusion() }
    }

    func loadAIConclusion() async {
        let bvid = detail?.bvid ?? seedItem.bvid
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        let upMid = detail?.owner.mid ?? seedItem.owner.mid
        guard !bvid.isEmpty, cid > 0 else { return }

        isLoadingAIConclusion = true
        aiConclusionError = nil
        defer { isLoadingAIConclusion = false }
        do {
            aiConclusion = try await playerExtrasService.fetchAIConclusion(bvid: bvid, cid: cid, upMid: upMid)
        } catch {
            aiConclusionError = error.localizedDescription
        }
    }

    func sendCurrentDanmaku() async {
        let trimmed = danmakuDraftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let aid = detail?.aid ?? seedItem.aid
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        guard !trimmed.isEmpty, cid > 0, !isSendingDanmaku else { return }
        isSendingDanmaku = true
        defer { isSendingDanmaku = false }

        let progressMs = Int(max(0, currentPlaybackTime) * 1000)
        let sendMode = danmakuSendMode
        let sendFontSize = danmakuSendFontSize
        let sendColor = danmakuSendColorRGB
        let sendColorful = danmakuSendColorful
        do {
            let item = try await danmakuService.sendDanmaku(
                aid: aid,
                cid: cid,
                message: trimmed,
                progressMs: progressMs,
                mode: sendMode,
                colorRGB: sendColor,
                fontSize: sendFontSize,
                colorful: sendColorful
            )
            danmakuDraftText = ""
            let localStyle: DanmakuStyle = sendMode == 5 ? .top : (sendMode == 4 ? .bottom : .scroll)
            danmakuController.mergeEntries(
                [
                    DanmakuEntry(
                        id: item.id,
                        time: max(0, currentPlaybackTime + 0.1),
                        text: item.content,
                        style: localStyle,
                        colorRGB: item.colorRGB,
                        fontSize: Double(item.fontSize),
                        isColorful: item.isColorful || sendColorful
                    ),
                ],
                currentTime: currentPlaybackTime
            )
            toastCenter.show("弹幕已发送", systemImage: "paperplane.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再发送弹幕", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("发送弹幕失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleAudioOnlyMode() {
        isAudioOnlyMode.toggle()
        mpvEngine.audioOnly = isAudioOnlyMode
        if let item = avPlayerEngine.player.currentItem {
            for track in item.tracks where track.assetTrack?.mediaType == .video {
                track.isEnabled = !isAudioOnlyMode
            }
        }
        toastCenter.show(
            isAudioOnlyMode ? "已切换为纯音频模式（已关闭视频解码轨）" : "已恢复视频画面",
            systemImage: isAudioOnlyMode ? "headphones" : "tv"
        )
    }

    func toggleFloatingWindow() {
        isFloatingWindow.toggle()
        toastCenter.show(
            isFloatingWindow ? "已开启窗口置顶（迷你画中画模式）" : "已取消窗口置顶",
            systemImage: isFloatingWindow ? "pip.enter" : "pip.exit"
        )
    }

    func toggleNativePiP() {
        if selectedEngineKind == .avplayer, pipController.togglePiP() {
            toastCenter.show(
                pipController.isActive ? "已退出系统画中画" : "已进入 macOS 系统画中画",
                systemImage: "pip.enter"
            )
        } else {
            toggleFloatingWindow()
        }
    }

    func syncDanmakuPortraitMask() {
        let avPlayer = (selectedEngineKind == .avplayer) ? avPlayerEngine.player : nil
        danmakuMaskController.configure(
            isEnabled: settings.danmakuMaskEnabled && isDanmakuEnabled && !danmakuIsClosed,
            player: avPlayer,
            webmaskURL: danmakuMaskInfo?.maskURL,
            webmaskFPS: danmakuMaskInfo?.fps ?? 10
        )
    }

    func selectVideoAspectMode(_ mode: VideoAspectMode) {
        videoAspectMode = mode
        mpvEngine.aspectMode = mode
        toastCenter.show(
            "画面比例：\(mode.displayName)",
            systemImage: "aspectratio"
        )
    }

    func toggleVideoAspectFill() {
        selectVideoAspectMode(videoAspectMode == .cover ? .contain : .cover)
    }

    func setVideoBrightness(_ value: Double, showToast: Bool = false) {
        let clamped = max(-0.5, min(0.5, value))
        videoBrightness = clamped
        mpvEngine.brightness = clamped
        if showToast {
            let percent = Int((clamped * 100.0).rounded())
            let sign = percent > 0 ? "+" : ""
            toastCenter.show(
                percent == 0 ? "画面亮度：默认 (0%)" : "画面亮度：\(sign)\(percent)%",
                systemImage: "sun.max.fill"
            )
        }
    }

    func adjustVideoBrightness(by delta: Double) {
        setVideoBrightness(videoBrightness + delta, showToast: true)
    }

    func resetVideoBrightness() {
        setVideoBrightness(0.0, showToast: true)
    }

    func beginTemporarySpeedBoost() {
        guard !isTemporarySpeedBoostActive else { return }
        rateBeforeSpeedBoost = playbackRate
        isTemporarySpeedBoostActive = true
        let target: Float = max(2.0, playbackRate)
        avPlayerEngine.rate = target
        mpvEngine.rate = target
    }

    func endTemporarySpeedBoost() {
        guard isTemporarySpeedBoostActive else { return }
        isTemporarySpeedBoostActive = false
        let restore = rateBeforeSpeedBoost ?? playbackRate
        rateBeforeSpeedBoost = nil
        avPlayerEngine.rate = restore
        mpvEngine.rate = restore
    }

    var currentPrimaryVideoStreamURL: URL? {
        if !activeVideoURLString.isEmpty, let url = URL(string: activeVideoURLString) {
            return url
        }
        guard let urlStr = playStreamInfo?.dash?.video.first?.baseURL, !urlStr.isEmpty else {
            return nil
        }
        return URL(string: urlStr)
    }

    var currentPrimaryAudioStreamURL: URL? {
        if !activeAudioURLString.isEmpty, let url = URL(string: activeAudioURLString) {
            return url
        }
        guard let urlStr = playStreamInfo?.dash?.audio.first?.baseURL, !urlStr.isEmpty else {
            return nil
        }
        return URL(string: urlStr)
    }

    func resolveCastableStreamURL() async -> String {
        let bvid = detail?.bvid ?? seedItem.bvid
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        if let durl = try? await videoService.fetchCastableStreamURL(bvid: bvid, cid: cid, qn: selectedQuality),
           !durl.isEmpty {
            return durl
        }
        if let existingDurl = playStreamInfo?.durl.first?.url, !existingDurl.isEmpty {
            return existingDurl
        }
        return currentPrimaryVideoStreamURL?.absoluteString ?? ""
    }

    func enqueueOfflineDownload() {
        let card = currentCardItem
        guard let videoURL = currentPrimaryVideoStreamURL else {
            toastCenter.show("播放流尚未就绪，请稍候再试", systemImage: "exclamationmark.triangle")
            return
        }
        DownloadManager.shared.enqueueDownload(
            bvid: card.bvid.isEmpty ? "ep\(card.epId)" : card.bvid,
            cid: selectedPage?.cid ?? card.cid,
            aid: detail?.aid ?? card.aid,
            durationSeconds: selectedPage?.duration ?? detail?.duration ?? card.duration,
            title: card.title,
            ownerName: card.owner.name,
            coverURL: card.pic,
            qualityLabel: activeStreamBadge,
            videoStreamURL: videoURL,
            audioStreamURL: currentPrimaryAudioStreamURL,
            preferredQN: selectedQuality,
            tryLook: settings.tryLook1080P,
            saveDanmaku: true,
            saveSubtitle: true,
            client: client
        )
        toastCenter.show("已加入离线缓存队列（含音轨、弹幕与字幕）", systemImage: "arrow.down.circle.fill")
    }

    func capturePlaybackSnapshot() {
        let title = (detail?.bvid ?? seedItem.bvid).isEmpty ? "BiliMac" : (detail?.bvid ?? seedItem.bvid)
        let timestamp = Int(currentPlaybackTime)
        let desktopURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let fileURL = desktopURL.appendingPathComponent("\(title)_\(timestamp)s.png")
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

    private func ensureDanmakuLoaded(around currentTime: Double) async {
        guard isDanmakuEnabled, !danmakuIsClosed else { return }
        let cid = selectedPage?.cid ?? detail?.cid ?? seedItem.cid
        guard cid > 0 else { return }
        let aid = detail?.aid ?? seedItem.aid

        let currentSegment = DanmakuService.segmentIndex(for: currentTime)
        let prefetchSegment = DanmakuService.segmentIndex(for: currentTime + 30.0)

        await fetchDanmakuSegmentIfNeeded(cid: cid, aid: aid, segmentIndex: currentSegment)
        if prefetchSegment != currentSegment {
            await fetchDanmakuSegmentIfNeeded(cid: cid, aid: aid, segmentIndex: prefetchSegment)
        }
    }

    private func fetchDanmakuSegmentIfNeeded(cid: Int64, aid: Int64, segmentIndex: Int64) async {
        guard !loadedDanmakuSegments.contains(segmentIndex),
              !inFlightDanmakuSegments.contains(segmentIndex) else {
            return
        }
        inFlightDanmakuSegments.insert(segmentIndex)
        defer { inFlightDanmakuSegments.remove(segmentIndex) }

        do {
            let page = try await danmakuService.fetchSegment(
                cid: cid,
                aid: aid,
                segmentIndex: segmentIndex
            )
            guard selectedPage?.cid == cid || detail?.cid == cid else { return }
            loadedDanmakuSegments.insert(segmentIndex)
            if page.isClosed {
                danmakuIsClosed = true
                return
            }

            let converted: [DanmakuEntry] = page.items.compactMap { item in
                let style: DanmakuStyle
                let advancedSpec: AdvancedDanmakuSpec?
                let displayText: String
                switch item.mode {
                case .scroll, .reverse:
                    style = .scroll
                    advancedSpec = nil
                    displayText = item.content
                case .top:
                    style = .top
                    advancedSpec = nil
                    displayText = item.content
                case .bottom:
                    style = .bottom
                    advancedSpec = nil
                    displayText = item.content
                case .other(7):
                    guard let parsed = AdvancedDanmakuSpec.parse(from: item.content) else {
                        return nil
                    }
                    style = .advanced
                    advancedSpec = parsed
                    displayText = parsed.text
                case .other:
                    return nil
                }
                return DanmakuEntry(
                    id: item.id,
                    time: item.progressSeconds,
                    text: displayText,
                    style: style,
                    colorRGB: item.colorRGB,
                    fontSize: Double(item.fontSize),
                    isColorful: item.isColorful,
                    advancedSpec: advancedSpec
                )
            }

            danmakuController.mergeEntries(converted, currentTime: activeEngine.currentTime)
            if !converted.isEmpty {
                let existingIDs = Set(loadedDanmakuSnapshot.map(\.id))
                let fresh = converted.filter { !existingIDs.contains($0.id) }
                if !fresh.isEmpty {
                    loadedDanmakuSnapshot = (loadedDanmakuSnapshot + fresh).sorted { $0.time < $1.time }
                }
            }
        } catch {
            // Danmaku loading failures degrade gracefully without stopping playback
        }
    }

    private static func canonicalQualityLabel(for qn: Int) -> String {
        switch qn {
        case 129: return "HDR Vivid"
        case 127: return "8K 超高清"
        case 126: return "杜比视界"
        case 125: return "HDR 真彩"
        case 120: return "4K 超清"
        case 116: return "1080P 60帧"
        case 112: return "1080P 高码率"
        case 80: return "1080P 高清"
        case 64: return "720P 高清"
        case 32: return "480P 清晰"
        case 16: return "360P 流畅"
        default: return "画质 \(qn)"
        }
    }

    private func updateQualityOptions(from info: PlayStreamInfo, preferredQN: Int) {
        var labelByQN: [Int: String] = [:]
        var orderedQNs: [Int] = []

        // 1. Prefer support_formats (matches PiliPlus PlayUrlModel.supportFormats)
        for fmt in info.supportFormats {
            let label = !fmt.newDescription.isEmpty
                ? fmt.newDescription
                : (!fmt.displayDesc.isEmpty ? fmt.displayDesc : Self.canonicalQualityLabel(for: fmt.quality))
            if labelByQN[fmt.quality] == nil {
                orderedQNs.append(fmt.quality)
            }
            labelByQN[fmt.quality] = label
        }

        // 2. Merge accept_quality / accept_description
        let count = min(info.acceptQuality.count, info.acceptDescription.count)
        for idx in 0..<count {
            let qn = info.acceptQuality[idx]
            let desc = info.acceptDescription[idx]
            if labelByQN[qn] == nil {
                orderedQNs.append(qn)
                labelByQN[qn] = desc.isEmpty ? Self.canonicalQualityLabel(for: qn) : desc
            }
        }

        // 3. Ensure every DASH video stream quality (including HDR 125 / Dolby Vision 126 / 8K 127) is selectable
        if let dashVideos = info.dash?.video {
            let streamQNs = Set(dashVideos.map(\.id)).sorted(by: >)
            for qn in streamQNs where labelByQN[qn] == nil {
                orderedQNs.append(qn)
                labelByQN[qn] = Self.canonicalQualityLabel(for: qn)
            }
        }

        let uniqueSorted = Array(Set(orderedQNs)).sorted(by: >)
        var options = uniqueSorted.map { qn in
            QualityOption(qn: qn, label: labelByQN[qn] ?? Self.canonicalQualityLabel(for: qn))
        }

        if options.isEmpty {
            options.append(QualityOption(qn: info.quality, label: Self.canonicalQualityLabel(for: info.quality)))
        }

        qualityOptions = options
        if info.dash?.video.isEmpty ?? true {
            if preferredQN == AppSettings.autoQualityQN {
                if let dv = options.first(where: { $0.qn == 126 }) {
                    selectedQuality = dv.qn
                } else if let hdrVivid = options.first(where: { $0.qn == 129 }) {
                    selectedQuality = hdrVivid.qn
                } else if let hdr = options.first(where: { $0.qn == 125 }) {
                    selectedQuality = hdr.qn
                } else {
                    selectedQuality = options.first?.qn ?? info.quality
                }
            } else if let exact = options.first(where: { $0.qn == preferredQN }) {
                selectedQuality = exact.qn
            } else if let bestLower = options.first(where: { $0.qn <= preferredQN }) {
                selectedQuality = bestLower.qn
            } else {
                selectedQuality = options.first(where: { $0.qn == info.quality })?.qn ?? options.last?.qn ?? info.quality
            }
        }
    }

    private func orderedStreamURLs(base: String, backups: [String], applyCDN: Bool) -> [URL] {
        BiliCDNResolver.resolveStreamURLs(
            base: base,
            backups: backups,
            strategy: applyCDN ? cdnPreference.cdnStrategy : .auto
        )
    }

    private func isHDRorDolbyVisionStream(_ stream: DashMediaStream) -> Bool {
        if stream.id == 125 || stream.id == 126 || stream.id == 129 {
            return true
        }
        let lower = stream.codecs.lowercased()
        return lower.hasPrefix("dvh1")
            || lower.hasPrefix("dvhe")
            || lower.hasPrefix("dav1")
            || lower.hasPrefix("hev1.2.")
            || lower.hasPrefix("hvc1.2.")
    }

    private func buildPlaybackSource(
        from info: PlayStreamInfo,
        bvid: String,
        preferredQN: Int,
        engineKind: PlaybackEngineKind,
        startTime: Double
    ) throws -> MediaPlaybackSource {
        guard let dash = info.dash, !dash.video.isEmpty else {
            throw BiliMediaError.invalidSource("当前视频未返回可用 DASH 视频流")
        }

        let selectedVideo = selectVideoStream(
            from: dash.video,
            preferredQN: preferredQN,
            codecPreference: selectedCodec,
            preferAppleHardwareCodec: engineKind == .avplayer
        )
        selectedQuality = selectedVideo.id
        let selectedAudio = selectAudioStream(
            from: dash.audio,
            preference: selectedAudioQuality,
            engineKind: engineKind
        )

        let videoURLs = orderedStreamURLs(
            base: selectedVideo.baseURL,
            backups: selectedVideo.backupURL,
            applyCDN: true
        )
        guard !videoURLs.isEmpty else {
            throw BiliMediaError.invalidSource("视频流 URL 无效")
        }
        activeVideoURLString = videoURLs.first?.absoluteString ?? ""

        let videoTrack = MediaTrackDescriptor(
            urls: videoURLs,
            bandwidth: selectedVideo.bandwidth,
            codecs: selectedVideo.codecs,
            width: selectedVideo.width,
            height: selectedVideo.height,
            initializationRange: selectedVideo.segmentBase?.initialization,
            indexRange: selectedVideo.segmentBase?.indexRange,
            videoRange: isHDRorDolbyVisionStream(selectedVideo) ? "PQ" : nil
        )

        var audioTrack: MediaTrackDescriptor?
        if let audio = selectedAudio {
            let audioURLs = orderedStreamURLs(
                base: audio.baseURL,
                backups: audio.backupURL,
                applyCDN: !settings.audioIgnoreCDN
            )
            activeAudioURLString = audioURLs.first?.absoluteString ?? ""
            if !audioURLs.isEmpty {
                audioTrack = MediaTrackDescriptor(
                    urls: audioURLs,
                    bandwidth: audio.bandwidth,
                    codecs: audio.codecs,
                    width: audio.width,
                    height: audio.height,
                    initializationRange: audio.segmentBase?.initialization,
                    indexRange: audio.segmentBase?.indexRange
                )
            }
        } else {
            activeAudioURLString = ""
        }

        let shortCodec = shortCodecName(selectedVideo.codecs)
        let mbps = Double(selectedVideo.bandwidth) / 1_000_000.0
        let rateLabel = mbps > 0 ? String(format: "%.1f Mbps", mbps) : ""
        activeCodecSummary = "\(selectedVideo.width)×\(selectedVideo.height) · \(shortCodec)"
        activeStreamBadge = [
            qualityOptions.first(where: { $0.qn == selectedVideo.id })?.label ?? "\(selectedVideo.height)P",
            shortCodec,
            rateLabel,
        ].filter { !$0.isEmpty }.joined(separator: " · ")

        let referer: URL = {
            if seedItem.epId > 0, let pgcURL = URL(string: "\(BiliHost.web)/bangumi/play/ep\(seedItem.epId)") {
                return pgcURL
            }
            return URL(string: "\(BiliHost.web)/video/\(bvid)/") ?? URL(string: BiliHost.web)!
        }()

        return MediaPlaybackSource(
            video: videoTrack,
            audio: audioTrack,
            referer: referer,
            userAgent: BiliAppCreds.webUserAgent,
            startTime: startTime
        )
    }

    private func selectVideoStream(
        from streams: [DashMediaStream],
        preferredQN: Int,
        codecPreference: VideoCodecPreference,
        preferAppleHardwareCodec: Bool
    ) -> DashMediaStream {
        func codecPriority(_ codecs: String, qn: Int) -> Int {
            let lower = codecs.lowercased()
            let isDV = lower.hasPrefix("dvh1") || lower.hasPrefix("dvhe") || lower.hasPrefix("dav1")
            let isHEVC = lower.hasPrefix("hev") || lower.hasPrefix("hvc")
            let isAVC = lower.hasPrefix("avc")
            let isAV1 = lower.hasPrefix("av01")

            if qn == 126 {
                if lower.hasPrefix("dvh1") { return 12 }
                if lower.hasPrefix("dvhe") { return 11 }
                if isHEVC { return 8 }
                if isDV { return 6 }
                return 1
            }
            if qn == 125 || qn == 129 {
                if lower.hasPrefix("hvc1") { return 12 }
                if isHEVC { return 10 }
                if isAV1 { return preferAppleHardwareCodec ? 4 : 9 }
                if isAVC { return 3 }
                return 1
            }

            switch codecPreference {
            case .avc:
                if isAVC { return 10 }
                if isHEVC || isDV { return 5 }
                return 1
            case .hevc:
                if isHEVC || isDV { return 10 }
                if isAVC { return 5 }
                return 1
            case .av1:
                if isAV1 { return 10 }
                if isHEVC || isDV { return 5 }
                return 1
            case .auto:
                if isDV { return 4 }
                if isAVC { return 3 }
                if isHEVC { return 2 }
                if isAV1 { return preferAppleHardwareCodec ? 0 : 5 }
                return 1
            }
        }

        let candidates: [DashMediaStream]
        if preferredQN == AppSettings.autoQualityQN {
            let dolbyStreams = streams.filter { $0.id == 126 }
            let hdrVividStreams = streams.filter { $0.id == 129 }
            let hdrStreams = streams.filter { $0.id == 125 }
            if !dolbyStreams.isEmpty {
                candidates = dolbyStreams
            } else if !hdrVividStreams.isEmpty {
                candidates = hdrVividStreams
            } else if !hdrStreams.isEmpty {
                candidates = hdrStreams
            } else if let maxQN = streams.map(\.id).max() {
                candidates = streams.filter { $0.id == maxQN }
            } else {
                candidates = streams
            }
        } else {
            let exactMatches = streams.filter { $0.id == preferredQN }
            if !exactMatches.isEmpty {
                candidates = exactMatches
            } else {
                let lowerOrEqual = streams.filter { $0.id <= preferredQN }
                if let bestQN = lowerOrEqual.map(\.id).max() {
                    candidates = lowerOrEqual.filter { $0.id == bestQN }
                } else if let minQN = streams.map(\.id).min() {
                    candidates = streams.filter { $0.id == minQN }
                } else {
                    candidates = streams
                }
            }
        }

        func parsedFrameRate(_ raw: String) -> Double {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return 0 }
            if let direct = Double(trimmed) { return direct }
            let parts = trimmed.split(separator: "/")
            if parts.count == 2,
               let num = Double(parts[0]),
               let den = Double(parts[1]),
               den > 0 {
                return num / den
            }
            return 0
        }

        let preferHFR = settings.preferHighFrameRate
        return candidates.max { lhs, rhs in
            if preferHFR {
                let lhsFps = parsedFrameRate(lhs.frameRate)
                let rhsFps = parsedFrameRate(rhs.frameRate)
                let lhsHigh = lhsFps >= 48
                let rhsHigh = rhsFps >= 48
                if lhsHigh != rhsHigh {
                    return !lhsHigh && rhsHigh
                }
            }
            let lhsCodec = codecPriority(lhs.codecs, qn: lhs.id)
            let rhsCodec = codecPriority(rhs.codecs, qn: rhs.id)
            if lhsCodec != rhsCodec {
                return lhsCodec < rhsCodec
            }
            if preferHFR {
                let lhsFps = parsedFrameRate(lhs.frameRate)
                let rhsFps = parsedFrameRate(rhs.frameRate)
                if abs(lhsFps - rhsFps) > 1.0 {
                    return lhsFps < rhsFps
                }
            }
            return lhs.bandwidth < rhs.bandwidth
        } ?? streams[0]
    }

    private func isAVPlayerCompatibleAudio(_ stream: DashMediaStream) -> Bool {
        if stream.id == 30251 { return false }
        let lower = stream.codecs.lowercased()
        if lower.contains("flac") || lower.contains("opus") {
            return false
        }
        return true
    }

    private func selectAudioStream(
        from streams: [DashMediaStream],
        preference: AudioQualityPreference,
        engineKind: PlaybackEngineKind
    ) -> DashMediaStream? {
        guard !streams.isEmpty else { return nil }

        if engineKind == .avplayer {
            // Apple AVPlayer HLS fMP4 does not support FLAC (30251) or Opus audio tracks.
            let compatible = streams.filter(isAVPlayerCompatibleAudio)
            let pool = compatible.isEmpty ? streams : compatible
            let aacTracks = pool.filter { $0.codecs.lowercased().hasPrefix("mp4a") }

            switch preference {
            case .auto, .hiRes:
                // Prefer highest-bitrate AAC (e.g. 30280 192K) for universal macOS output compatibility,
                // falling back to other AVPlayer-compatible streams (e.g. ec-3) when AAC is absent.
                return aacTracks.max(by: { $0.bandwidth < $1.bandwidth })
                    ?? pool.max(by: { $0.bandwidth < $1.bandwidth })
            case .dolby:
                return pool.first(where: { $0.id == 30250 || $0.codecs.lowercased().contains("ec-3") })
                    ?? aacTracks.max(by: { $0.bandwidth < $1.bandwidth })
                    ?? pool.max(by: { $0.bandwidth < $1.bandwidth })
            case .standard:
                return pool.first(where: { $0.id == 30280 })
                    ?? aacTracks.min(by: { abs($0.bandwidth - 192_000) < abs($1.bandwidth - 192_000) })
                    ?? pool.min(by: { abs($0.bandwidth - 192_000) < abs($1.bandwidth - 192_000) })
            }
        }

        switch preference {
        case .auto:
            return streams.max(by: { $0.bandwidth < $1.bandwidth })
        case .hiRes:
            return streams.first(where: { $0.id == 30251 || $0.codecs.lowercased().contains("flac") })
                ?? streams.max(by: { $0.bandwidth < $1.bandwidth })
        case .dolby:
            return streams.first(where: { $0.id == 30250 || $0.codecs.lowercased().contains("ec-3") })
                ?? streams.max(by: { $0.bandwidth < $1.bandwidth })
        case .standard:
            return streams.first(where: { $0.id == 30280 })
                ?? streams.min(by: { abs($0.bandwidth - 192_000) < abs($1.bandwidth - 192_000) })
        }
    }

    private func shortCodecName(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.hasPrefix("dvh1") || lower.hasPrefix("dvhe") || lower.hasPrefix("dav1") {
            return "杜比视界"
        }
        if lower.hasPrefix("hev1.2.") || lower.hasPrefix("hvc1.2.") {
            return "HEVC HDR"
        }
        if lower.hasPrefix("av01") { return "AV1" }
        if lower.hasPrefix("hev") || lower.hasPrefix("hvc") { return "HEVC" }
        if lower.hasPrefix("avc") { return "AVC" }
        return raw.uppercased()
    }

    private func formatRateText(_ rate: Float) -> String {
        rate == floor(rate) ? String(format: "%.1fx", rate) : String(format: "%gx", rate)
    }
}

/// Isolated subtitle overlay so 60Hz `currentPlaybackTime` updates never re-evaluate `VideoDetailView`.
private struct IsolatedSubtitleOverlay: View {
    let viewModel: VideoDetailViewModel
    var isPlayerFullscreen: Bool = false

    var body: some View {
        if viewModel.settings.subtitleBilingualEnabled {
            let t = viewModel.currentPlaybackTime
            let active = viewModel.subtitleCues.first { t >= $0.from && t <= $0.to }
            let secondary = viewModel.secondarySubtitleCues.first { t >= $0.from && t <= $0.to }
            VStack {
                Spacer()
                DraggableBilingualSubtitleView(
                    primaryText: active?.content,
                    secondaryText: secondary?.content,
                    fontScale: viewModel.settings.subtitleFontScale * (isPlayerFullscreen ? 1.25 : 1.0),
                    bgOpacity: viewModel.settings.subtitleBgOpacity,
                    bottomPadding: Binding(
                        get: { viewModel.settings.subtitleBottomPadding },
                        set: { viewModel.settings.subtitleBottomPadding = $0 }
                    )
                )
            }
        } else {
            SubtitleOverlayView(
                cues: viewModel.subtitleCues,
                currentTime: viewModel.currentPlaybackTime,
                fontScale: viewModel.settings.subtitleFontScale * (isPlayerFullscreen ? 1.25 : 1.0),
                bgOpacity: viewModel.settings.subtitleBgOpacity,
                bottomPadding: viewModel.settings.subtitleBottomPadding + (isPlayerFullscreen ? 12 : 0)
            )
        }
    }
}

/// Isolated viewpoints bar so `currentPlaybackTime` updates stay scoped to the chapter strip.
private struct IsolatedViewPointsBar: View {
    let viewModel: VideoDetailViewModel

    var body: some View {
        ViewPointsBarView(
            viewPoints: viewModel.viewPoints,
            currentTime: viewModel.currentPlaybackTime,
            onSelect: { target in
                Task { await viewModel.seek(to: target) }
            }
        )
        .padding(12)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }
}

/// Reusable live player stage shared by `VideoDetailView` and `PgcSeasonDetailView`.
/// Kept at a stable structural identity across normal and fullscreen modes so `AVPlayerView`
/// / `MPVVideoPlayerView` never recreates or flickers during native macOS fullscreen transitions.
struct VideoPlayerStageView: View {
    @Environment(PlayerFullscreenState.self) private var fullscreenState
    let viewModel: VideoDetailViewModel
    let isPlayerFullscreen: Bool
    let onToggleFullscreen: () -> Void
    let onToggleInAppFullscreen: () -> Void
    var onGoHome: (() -> Void)? = nil

    var body: some View {
        let isTransitioning = fullscreenState.isTransitioning
        ZStack {
            Color.black

            Group {
                if viewModel.selectedEngineKind == .avplayer {
                    let gravity: AVLayerVideoGravity = {
                        switch viewModel.videoAspectMode {
                        case .cover: return .resizeAspectFill
                        case .fill: return .resize
                        case .contain, .ratio16x9, .ratio4x3: return .resizeAspect
                        }
                    }()
                    let forcedRatio: CGFloat? = {
                        switch viewModel.videoAspectMode {
                        case .ratio16x9: return 16.0 / 9.0
                        case .ratio4x3: return 4.0 / 3.0
                        default: return nil
                        }
                    }()
                    if let forcedRatio {
                        BiliVideoPlayerView(
                            engine: viewModel.avPlayerEngine,
                            controlsStyle: .none,
                            videoGravity: .resize,
                            pipController: viewModel.pipController
                        )
                        .aspectRatio(forcedRatio, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        BiliVideoPlayerView(
                            engine: viewModel.avPlayerEngine,
                            controlsStyle: .none,
                            videoGravity: gravity,
                            pipController: viewModel.pipController
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    MPVVideoPlayerView(
                        engine: viewModel.mpvEngine,
                        isFullscreen: isPlayerFullscreen
                    )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .rotationEffect(.degrees(viewModel.videoRotationDegrees))
            .scaleEffect(
                x: viewModel.flipHorizontal ? -1 : 1,
                y: viewModel.flipVertical ? -1 : 1
            )
            .brightness(viewModel.selectedEngineKind == .avplayer ? viewModel.videoBrightness : 0)
            .contrast(viewModel.superResolutionMode == .quality ? 1.06 : (viewModel.superResolutionMode == .efficiency ? 1.03 : 1.0))
            .saturation(viewModel.superResolutionMode == .quality ? 1.05 : (viewModel.superResolutionMode == .efficiency ? 1.02 : 1.0))

            if viewModel.isAudioOnlyMode {
                ZStack {
                    Color.black.opacity(0.92)
                    VStack(spacing: BiliSpacing.sm) {
                        Image(systemName: "headphones")
                            .font(.system(size: 40))
                            .foregroundStyle(.white)
                        Text("纯音频后台播放中")
                            .biliFont(.sectionTitle)
                            .foregroundStyle(.white)
                        Button("恢复视频画面") {
                            viewModel.toggleAudioOnlyMode()
                        }
                        .biliGlassButton()
                    }
                }
            }

            DanmakuOverlayView(
                controller: viewModel.danmakuController,
                config: viewModel.effectiveDanmakuConfig(isFullscreen: isPlayerFullscreen),
                isPlaying: viewModel.isCurrentlyPlaying && !viewModel.isLoadingStream && !isTransitioning,
                maskController: viewModel.danmakuMaskController,
                isVideoAspectFill: viewModel.isVideoAspectFill,
                selectedDanmakuID: viewModel.selectedDanmaku?.entry.id
            )
            .onAppear {
                viewModel.syncDanmakuPortraitMask()
            }
            .onChange(of: viewModel.settings.danmakuMaskEnabled) { _, _ in
                viewModel.syncDanmakuPortraitMask()
            }
            .onChange(of: viewModel.isDanmakuEnabled) { _, _ in
                viewModel.syncDanmakuPortraitMask()
            }
            .onChange(of: viewModel.danmakuMaskInfo) { _, _ in
                viewModel.syncDanmakuPortraitMask()
            }
            .onChange(of: viewModel.selectedEngineKind) { _, _ in
                viewModel.syncDanmakuPortraitMask()
            }

            IsolatedSubtitleOverlay(viewModel: viewModel, isPlayerFullscreen: isPlayerFullscreen)

            if let edge = viewModel.interactiveEdgeInfo {
                InteractiveChoicesOverlayView(
                    edgeInfo: edge,
                    onSelect: { option in
                        viewModel.selectInteractiveChoice(option)
                    },
                    onDismiss: { viewModel.interactiveEdgeInfo = nil }
                )
            }

            LiquidGlassPlayerOverlay(
                viewModel: viewModel,
                isPlayerFullscreen: isPlayerFullscreen,
                isTransitioning: isTransitioning,
                onToggleFullscreen: onToggleFullscreen,
                onToggleInAppFullscreen: onToggleInAppFullscreen,
                onGoHome: onGoHome
            )

            let isInitialColdLoad = (viewModel.isLoadingDetail || viewModel.isLoadingStream) && !viewModel.isSilentEngineSwitch
            if isInitialColdLoad {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .padding(12)
                    .biliGlass(.clear, in: Circle())
                    .environment(\.colorScheme, .dark)
            } else if let stageError = viewModel.stagePlaybackErrorMessage {
                VStack(spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(stageError)
                            .biliFont(.controlLabel)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.leading)
                            .lineLimit(4)
                    }

                    let streamMeta = viewModel.activeStreamBadge.isEmpty
                        ? viewModel.activeCodecSummary
                        : viewModel.activeStreamBadge
                    if !streamMeta.isEmpty {
                        Text(streamMeta)
                            .biliFont(.badge)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }

                    if viewModel.selectedEngineKind == .avplayer,
                       !viewModel.isMPVAvailable,
                       (viewModel.selectedQuality >= 125
                        || viewModel.activeCodecSummary.contains("AV1")
                        || viewModel.activeCodecSummary.contains("杜比")) {
                        Text("当前系统环境未启用 HDR 或该编码不被 AVPlayer 原生支持，可尝试切换画质或安装 libmpv")
                            .biliFont(.meta)
                            .foregroundStyle(.white.opacity(0.72))
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 10) {
                        Button("重试") {
                            viewModel.reloadCurrentStream()
                        }
                        .biliGlassButton(prominent: true)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)

                        if viewModel.selectedEngineKind == .avplayer, viewModel.isMPVAvailable {
                            Button("切换至 libmpv") {
                                viewModel.selectEngine(.mpv)
                            }
                            .biliGlassButton(prominent: false)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                        }

                        if let fallback = viewModel.fallbackNonHDRQualityOption {
                            Button("切换至 \(fallback.label)") {
                                viewModel.selectQuality(fallback.qn, persist: false)
                            }
                            .biliGlassButton(prominent: false)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: 440)
                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .biliGlass(.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .environment(\.colorScheme, .dark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

/// Reusable sheet bundle attached to `VideoDetailView`, `PgcSeasonDetailView`, and `FullscreenPlayerRootView`.
/// Automatically routes sheets to the active window (main vs. fullscreen) so modals never hide behind fullscreen.
struct VideoPlayerModalSheetsModifier: ViewModifier {
    @Environment(PlayerFullscreenState.self) private var fullscreenState
    @Bindable var viewModel: VideoDetailViewModel
    var isFullscreenHost: Bool = false

    private var isHostActive: Bool {
        let inFS = fullscreenState.isActive(for: viewModel)
        return isFullscreenHost ? inFS : !inFS
    }

    private func gated(_ keyPath: ReferenceWritableKeyPath<VideoDetailViewModel, Bool>) -> Binding<Bool> {
        Binding(
            get: { isHostActive && viewModel[keyPath: keyPath] },
            set: { newValue in
                if isHostActive || !newValue {
                    viewModel[keyPath: keyPath] = newValue
                }
            }
        )
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: gated(\.isPresentingCoinSheet)) {
                CoinActionSheetView(
                    title: viewModel.detail?.title ?? viewModel.seedItem.title,
                    existingCoinCount: viewModel.relation.coinCount,
                    onSubmit: { multiply, alsoLike in
                        await viewModel.submitCoin(multiply: multiply, selectLike: alsoLike)
                    }
                )
            }
            .sheet(isPresented: gated(\.isPresentingFavSheet)) {
                FavFolderPickerSheetView(
                    title: viewModel.detail?.title ?? viewModel.seedItem.title,
                    folders: viewModel.favFolders,
                    isLoading: viewModel.isLoadingFavFolders,
                    errorMessage: viewModel.favFoldersError,
                    onReload: {
                        await viewModel.loadFavFoldersForCurrentVideo()
                    },
                    onSave: { addIDs, delIDs in
                        await viewModel.saveFavFolders(addIDs: addIDs, delIDs: delIDs)
                    },
                    onCreateFolder: { title, isPublic in
                        await viewModel.createFavFolderQuickly(title: title, isPublic: isPublic)
                    }
                )
            }
            .sheet(isPresented: gated(\.isPresentingDanmakuBlocklist)) {
                DanmakuBlocklistSheetView(
                    keywords: Binding(
                        get: { viewModel.settings.danmakuBlockedKeywords },
                        set: { viewModel.settings.danmakuBlockedKeywords = $0 }
                    )
                )
            }
            .sheet(isPresented: gated(\.isPresentingAIConclusion)) {
                AIConclusionSheetView(
                    title: viewModel.detail?.title ?? viewModel.seedItem.title,
                    conclusion: viewModel.aiConclusion,
                    isLoading: viewModel.isLoadingAIConclusion,
                    errorMessage: viewModel.aiConclusionError,
                    onSeek: { target in
                        Task { await viewModel.seek(to: target) }
                    },
                    onReload: {
                        Task { await viewModel.loadAIConclusion() }
                    }
                )
            }
            .sheet(isPresented: gated(\.isPresentingCastSheet)) {
                CastSheetView(
                    title: viewModel.detail?.title ?? viewModel.seedItem.title,
                    fallbackStreamURLString: viewModel.currentPrimaryVideoStreamURL?.absoluteString ?? "",
                    resolveCastableURL: { await viewModel.resolveCastableStreamURL() }
                )
            }
            .sheet(isPresented: gated(\.isPresentingShareSheet)) {
                SharePosterSheetView(item: viewModel.currentCardItem, client: viewModel.client)
            }
            .sheet(isPresented: gated(\.isPresentingMoreSettings)) {
                PlayerMoreSettingsSheet(viewModel: viewModel)
            }
            .sheet(isPresented: gated(\.isPresentingGifExport)) {
                GifExportSheetView(
                    asset: viewModel.avPlayerEngine.player.currentItem?.asset,
                    currentTime: viewModel.currentPlaybackTime,
                    duration: viewModel.effectiveDuration,
                    videoTitle: viewModel.detail?.title ?? viewModel.seedItem.title,
                    toastCenter: viewModel.toastCenter
                )
            }
            .sheet(isPresented: gated(\.isPresentingDanmakuList)) {
                PlayerDanmakuListSheet(viewModel: viewModel)
            }
            .sheet(isPresented: gated(\.isPresentingDanmakuSettings)) {
                PlayerDanmakuSettingsSheet(viewModel: viewModel)
            }
            .sheet(isPresented: gated(\.isPresentingSubtitleSettings)) {
                PlayerSubtitleSettingsSheet(viewModel: viewModel)
            }
            .sheet(isPresented: gated(\.isPresentingPlaybackInfo)) {
                PlayerInfoSheet(viewModel: viewModel)
            }
            .sheet(isPresented: gated(\.isPresentingPlayURLSheet)) {
                PlayURLInspectorSheet(viewModel: viewModel)
            }
            .sheet(isPresented: gated(\.isPresentingNotesSheet)) {
                VideoNotesSheetView(
                    service: VideoNoteService(client: viewModel.client),
                    aid: viewModel.detail?.aid ?? viewModel.seedItem.aid,
                    videoTitle: viewModel.detail?.title ?? viewModel.seedItem.title
                )
            }
            .sheet(isPresented: gated(\.isPresentingCoverPreview)) {
                MediaSavePanelView(
                    title: viewModel.detail?.title ?? viewModel.seedItem.title,
                    imageURLString: viewModel.detail?.pic ?? viewModel.seedItem.pic
                )
            }
    }
}

struct VideoDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(PlayerFullscreenState.self) private var fullscreenState
    @Environment(VideoHeroTransitionCoordinator.self) private var heroCoordinator: VideoHeroTransitionCoordinator?
    @AppStorage("bilimac.videoInspectorWidth.v2") private var storedInspectorWidth: Double = 320
    @State private var liveInspectorWidth: Double? = nil
    @State private var viewModel: VideoDetailViewModel
    @State private var activeSidebarTab: VideoSidebarTab
    @State private var hasVisitedCommentsTab: Bool
    @State private var isDescriptionExpanded: Bool
    @State private var isInspectorPresented = true
    @State private var inspectorDragStartWidth: Double? = nil
    @State private var isPresentingCloudDanmakuSheet = false
    @State private var isPresentingSponsorPostSheet = false
    @State private var isPresentingBatchDownloadSheet = false
    @State private var isPresentingPlaybackQueue = false
    @State private var selectedSeasonSectionID: Int64?
    @State private var isSeasonExpanded = false
    private let onGoHome: (() -> Void)?
    private let onSearchTag: ((String) -> Void)?

    private var isPlayerFullscreen: Bool {
        fullscreenState.isActive(for: viewModel)
    }

    init(
        item: VideoCardItem,
        client: BiliClient,
        settings: AppSettings,
        onGoHome: (() -> Void)? = nil,
        onSearchTag: ((String) -> Void)? = nil,
        onPlaybackEndedNext: (() -> Void)? = nil,
        onAutoPlayRelated: ((VideoCardItem) -> Void)? = nil
    ) {
        _viewModel = State(
            initialValue: VideoDetailViewModel(
                seedItem: item,
                client: client,
                settings: settings,
                onPlaybackEndedNext: onPlaybackEndedNext,
                onAutoPlayRelated: onAutoPlayRelated
            )
        )
        _activeSidebarTab = State(initialValue: settings.defaultShowCommentsTab ? .comments : .related)
        _hasVisitedCommentsTab = State(initialValue: settings.defaultShowCommentsTab)
        _isDescriptionExpanded = State(initialValue: settings.defaultExpandDescription)
        self.onGoHome = onGoHome
        self.onSearchTag = onSearchTag
    }

    private static let defaultInspectorWidth: Double = 326
    private static let minInspectorWidth: Double = 260
    private static let maxInspectorWidth: Double = 600

    var body: some View {
        VideoDetailResponsiveSplitLayout(
            inspectorPresented: isInspectorPresented,
            desiredInspectorWidth: CGFloat(liveInspectorWidth ?? storedInspectorWidth),
            minInspectorWidth: CGFloat(Self.minInspectorWidth),
            maxInspectorWidth: CGFloat(Self.maxInspectorWidth),
            minPrimaryWidth: 440,
            handleWidth: 8
        ) {
            VideoStageDeclarativeColumnLayout(
                horizontalPadding: 6,
                topPadding: 4,
                bottomPadding: 10,
                maxPlayerHeightRatio: 0.85,
                minPlayerHeight: 240
            ) {
                Group {
                    if isPlayerFullscreen {
                        ZStack {
                            Color.black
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
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                    } else {
                        VideoPlayerStageView(
                            viewModel: viewModel,
                            isPlayerFullscreen: false,
                            onToggleFullscreen: { fullscreenState.toggleFullscreen(for: viewModel, inAppOnly: false) },
                            onToggleInAppFullscreen: { fullscreenState.toggleFullscreen(for: viewModel, inAppOnly: true) },
                            onGoHome: onGoHome
                        )
                        .biliToastHost(center: viewModel.toastCenter)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
                .background {
                    videoAmbientGlow
                }
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { rect in
                    heroCoordinator?.updateMeasuredPlayerStageGlobalRect(rect)
                }

                ScrollView {
                    belowPlayerContent
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .padding(.bottom, 18)
                        .biliHideEnclosingScrollbars()
                }
                .scrollIndicators(.hidden)
                .biliScrollEdgeEffect(.soft, for: .all)
                .biliSafeAreaBar(edge: .top, spacing: 0) {
                    danmakuComposerBar
                        .padding(.horizontal, 12)
                        .padding(.top, 2)
                        .padding(.bottom, 6)
                }
                .zIndex(1)
            }

            if isInspectorPresented {
                InspectorResizeHandle(
                    onDragChanged: { translationX in
                        if inspectorDragStartWidth == nil {
                            inspectorDragStartWidth = liveInspectorWidth ?? storedInspectorWidth
                        }
                        let base = inspectorDragStartWidth ?? storedInspectorWidth
                        let next = min(
                            Self.maxInspectorWidth,
                            max(Self.minInspectorWidth, base - Double(translationX))
                        )
                        liveInspectorWidth = next
                    },
                    onDragEnded: {
                        if let finalWidth = liveInspectorWidth {
                            storedInspectorWidth = finalWidth
                        }
                        inspectorDragStartWidth = nil
                    },
                    onReset: {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                            liveInspectorWidth = Self.defaultInspectorWidth
                            storedInspectorWidth = Self.defaultInspectorWidth
                        }
                    }
                )
                .zIndex(20)

                inspectorContent
                    .background {
                        if reduceTransparency {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        } else {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(.ultraThinMaterial)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        .navigationTitle(viewModel.detail?.title ?? viewModel.seedItem.title)
        .focusedSceneValue(
            \.playbackCommandTarget,
            viewModel.settings.enableKeyboardControl
                ? viewModel.makeCommandTarget(
                    toggleFullscreen: togglePlayerFullscreen,
                    toggleInAppFullscreen: toggleInAppPlayerFullscreen
                )
                : nil
        )
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willMiniaturizeNotification)) { _ in
            if viewModel.settings.pauseOnMinimize && viewModel.isCurrentlyPlaying {
                viewModel.togglePlayPause()
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                let queueCount = PlaybackQueueManager.shared.items.count
                Button {
                    isPresentingPlaybackQueue = true
                } label: {
                    Label(
                        queueCount > 0 ? "播放队列（\(queueCount)）" : "播放队列",
                        systemImage: "list.bullet.rectangle"
                    )
                }
                .accessibilityLabel("打开播放队列")
                .help("查看与管理播放队列")
            }

            ToolbarItem(placement: .automatic) {
                Menu {
                    Button {
                        viewModel.isPresentingNotesSheet = true
                    } label: {
                        Label("视频笔记", systemImage: "note.text")
                    }
                    Button {
                        isPresentingCloudDanmakuSheet = true
                    } label: {
                        Label("云端弹幕屏蔽同步", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    Button {
                        isPresentingSponsorPostSheet = true
                    } label: {
                        Label("空降助手 · 提交与投票", systemImage: "forward.end.alt")
                    }
                    Divider()
                    Button {
                        viewModel.isPresentingGifExport = true
                    } label: {
                        Label("截取导出 GIF", systemImage: "photo.on.rectangle.angled")
                    }
                    Button {
                        viewModel.isPresentingDanmakuList = true
                    } label: {
                        Label("弹幕列表与点击交互", systemImage: "text.bubble")
                    }
                    Button {
                        viewModel.loadLocalSubtitleFile()
                    } label: {
                        Label("导入外挂字幕 (SRT/VTT/ASS)", systemImage: "doc.badge.plus")
                    }
                    Button {
                        viewModel.toggleNativePiP()
                    } label: {
                        Label("系统画中画 (PiP)", systemImage: "pip.enter")
                    }
                    if let pages = viewModel.detail?.pages, pages.count > 1 {
                        Divider()
                        Button {
                            isPresentingBatchDownloadSheet = true
                        } label: {
                            Label("多 P 批量离线缓存（\(pages.count) 集）", systemImage: "square.stack.3d.down.right")
                        }
                    }
                } label: {
                    Label("进阶工具", systemImage: "ellipsis.circle")
                }
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.reloadCurrentStream()
                } label: {
                    Label("重新加载播放流", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isLoadingDetail || viewModel.isLoadingStream)
                .accessibilityLabel("重新加载播放流")
            }

            BiliToolbarSpacer(.fixed)

            ToolbarItem(placement: .automatic) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        isInspectorPresented.toggle()
                    }
                } label: {
                    Label(
                        isInspectorPresented ? "隐藏右侧栏" : "显示右侧栏",
                        systemImage: "sidebar.trailing"
                    )
                }
                .accessibilityLabel(isInspectorPresented ? "隐藏相关视频与评论栏" : "显示相关视频与评论栏")
                .help(isInspectorPresented ? "收起右侧栏（影院宽幅模式）" : "展开相关视频与评论")
            }
        }
        .sheet(isPresented: $isPresentingCloudDanmakuSheet) {
            CloudDanmakuFilterSheetView(
                service: DanmakuCloudService(client: viewModel.client),
                onSyncLocalKeywords: { keywords in
                    let merged = Array(Set(viewModel.settings.danmakuBlockedKeywords + keywords)).sorted()
                    viewModel.settings.danmakuBlockedKeywords = merged
                }
            )
        }
        .sheet(isPresented: $isPresentingSponsorPostSheet) {
            SponsorBlockPostSheetView(
                bvid: viewModel.detail?.bvid ?? viewModel.seedItem.bvid,
                cid: viewModel.selectedPage?.cid ?? viewModel.detail?.cid ?? viewModel.seedItem.cid,
                currentTime: viewModel.currentPlaybackTime,
                videoDuration: viewModel.effectiveDuration,
                existingSegments: viewModel.sponsorSegments,
                serverURL: viewModel.settings.sponsorBlockServer,
                onSubmitted: {
                    Task { await viewModel.reloadSponsorSegments() }
                }
            )
        }
        .sheet(isPresented: $isPresentingBatchDownloadSheet) {
            if let detail = viewModel.detail, !detail.pages.isEmpty {
                BatchDownloadSheetView(
                    bvid: detail.bvid,
                    aid: detail.aid,
                    videoTitle: detail.title,
                    ownerName: detail.owner.name,
                    coverURL: detail.pic,
                    pages: detail.pages,
                    preferredQN: viewModel.preferredQuality,
                    tryLook: viewModel.settings.tryLook1080P,
                    client: viewModel.client
                )
            }
        }
        .sheet(isPresented: $isPresentingPlaybackQueue) {
            PlaybackQueueSheetView(
                currentBvid: viewModel.detail?.bvid ?? viewModel.seedItem.bvid,
                currentAid: viewModel.detail?.aid ?? viewModel.seedItem.aid,
                relatedVideos: viewModel.relatedVideos,
                onSelectItem: { selected in
                    viewModel.onAutoPlayRelated?(selected)
                }
            )
        }
        .modifier(VideoPlayerModalSheetsModifier(viewModel: viewModel))
        .background(WindowLevelSetterView(isFloating: viewModel.isFloatingWindow))
        .task {
            viewModel.onPlaybackCompletedStop = { [weak fullscreenState] in
                if viewModel.settings.autoExitFullscreen, fullscreenState?.isPlayerFullscreen == true {
                    fullscreenState?.exitFullscreen()
                }
            }
            viewModel.onAutoEnterFullscreenRequested = { [weak fullscreenState] in
                if viewModel.settings.autoEnterFullscreen, fullscreenState?.isPlayerFullscreen == false {
                    fullscreenState?.toggleFullscreen(for: viewModel, inAppOnly: false)
                }
            }
            await viewModel.loadInitial()
        }
        .onDisappear {
            if fullscreenState.isActive(for: viewModel) {
                fullscreenState.exitFullscreen()
            }
            viewModel.shutdown()
        }
    }

    private func togglePlayerFullscreen() {
        fullscreenState.toggleFullscreen(for: viewModel, inAppOnly: false)
    }

    private func toggleInAppPlayerFullscreen() {
        fullscreenState.toggleFullscreen(for: viewModel, inAppOnly: true)
    }

    /// Real-time ambient video glow reusing Apple's `AVPlayerItemVideoOutput` + background CoreImage pre-blur.
    @ViewBuilder
    private var videoAmbientGlow: some View {
        if viewModel.settings.enableVideoAmbientGlow
            && !isPlayerFullscreen
            && !viewModel.isAudioOnlyMode
            && !reduceTransparency
            && !reduceMotion {
            Group {
                if viewModel.selectedEngineKind == .avplayer {
                    BiliVideoAmbientGlowView(
                        engine: viewModel.avPlayerEngine,
                        saturation: colorScheme == .dark ? 2.0 : 1.9
                    )
                    .scaleEffect(x: 1.52, y: 1.88)
                } else {
                    BiliCachedImage(urlString: viewModel.detail?.pic ?? viewModel.seedItem.pic, variant: .thumbnail) {
                        Color.clear
                    }
                    .saturation(colorScheme == .dark ? 2.0 : 1.9)
                    .blur(radius: 42)
                    .scaleEffect(x: 1.12, y: 1.18)
                }
            }
            .opacity(colorScheme == .dark ? 0.88 : 0.78)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    // MARK: - Below-Player Scrollable Content (Content Layer Surfaces)

    private var belowPlayerContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            authorAndActionsCard
            videoInfoCard

            if viewModel.settings.showViewPointsBar && !viewModel.viewPoints.isEmpty {
                IsolatedViewPointsBar(viewModel: viewModel)
            }

            if let pages = viewModel.detail?.pages, pages.count > 1 {
                pagesCard(pages: pages)
            }

            if let detail = viewModel.detail,
               let season = detail.ugcSeason,
               !season.allEpisodes.isEmpty {
                ugcSeasonCard(season: season, fallbackOwner: detail.owner)
            }
        }
    }

    /// Redesigned PiliPlus-inspired Liquid Glass danmaku composer bar positioned directly below the video player.
    private var danmakuComposerBar: some View {
        DanmakuComposerBarView(
            isDanmakuEnabled: $viewModel.isDanmakuEnabled,
            draftText: $viewModel.danmakuDraftText,
            sendMode: $viewModel.danmakuSendMode,
            sendFontSize: $viewModel.danmakuSendFontSize,
            sendColorRGB: $viewModel.danmakuSendColorRGB,
            sendColorful: $viewModel.danmakuSendColorful,
            isSending: viewModel.isSendingDanmaku,
            onToggleDanmaku: { viewModel.toggleDanmaku() },
            onOpenSettings: { viewModel.isPresentingDanmakuSettings = true },
            onSend: { Task { await viewModel.sendCurrentDanmaku() } }
        )
    }

    private var authorAndActionsCard: some View {
        let owner = viewModel.detail?.owner ?? viewModel.seedItem.owner
        let stat = viewModel.detail?.stat ?? viewModel.seedItem.stat
        let staff = viewModel.detail?.staff ?? []

        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    authorIdentityBlock(owner: owner)
                    Spacer(minLength: 8)
                    HStack(spacing: 3) {
                        actionButtonsContent(stat: stat)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    authorIdentityBlock(owner: owner)
                    VideoTagFlowLayout(spacing: 4) {
                        actionButtonsContent(stat: stat)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !staff.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("联合投稿成员（\(staff.count)）")
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(staff) { member in
                                NavigationLink(
                                    value: UserSpaceRoute(
                                        mid: member.mid,
                                        name: member.name,
                                        face: member.face
                                    )
                                ) {
                                    HStack(spacing: 7) {
                                        BiliAvatarView(urlString: member.face, size: 24)
                                        VStack(alignment: .leading, spacing: 1) {
                                            HStack(spacing: 4) {
                                                Text(member.name)
                                                    .biliFont(.controlLabel)
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                if !member.title.isEmpty {
                                                    Text(member.title)
                                                        .biliFont(.badge)
                                                        .foregroundStyle(Color.biliThemeAccent)
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(Color.biliThemeAccent.opacity(0.12), in: Capsule())
                                                }
                                            }
                                            if member.follower > 0 {
                                                Text("\(BiliNumberFormatter.formatCount(member.follower))粉丝")
                                                    .biliFont(.badge)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .biliGlass(.regular, in: Capsule(), interactive: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    private func authorIdentityBlock(owner: VideoOwner) -> some View {
        HStack(spacing: 10) {
            if owner.mid > 0 {
                NavigationLink(
                    value: UserSpaceRoute(
                        mid: owner.mid,
                        name: owner.name,
                        face: owner.face
                    )
                ) {
                    HStack(spacing: 10) {
                        BiliAvatarView(urlString: owner.face, size: 38)
                        ownerTextMeta(owner: owner)
                    }
                }
                .buttonStyle(.plain)
            } else {
                BiliAvatarView(urlString: owner.face, size: 38)
                ownerTextMeta(owner: owner)
            }

            if owner.mid > 0 {
                if viewModel.isFollowedOwner {
                    Button {
                        Task { await viewModel.toggleFollowOwner() }
                    } label: {
                        Label("已关注", systemImage: "checkmark")
                            .biliFont(.controlLabel)
                            .foregroundStyle(.primary.opacity(0.85))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .disabled(viewModel.isUpdatingFollow)
                } else {
                    Button {
                        Task { await viewModel.toggleFollowOwner() }
                    } label: {
                        Label("关注", systemImage: "plus")
                            .biliFont(.controlLabel)
                            .foregroundStyle(.white)
                    }
                    .biliGlassButton(prominent: true)
                    .tint(BiliPalette.biliPink)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .disabled(viewModel.isUpdatingFollow)
                }
            }
        }
    }

    private func ownerTextMeta(owner: VideoOwner) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(owner.name.isEmpty ? "未知 UP" : owner.name)
                .biliFont(.rowTitle)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .lineLimit(1)

            if let profile = viewModel.ownerProfile, profile.followerCount > 0 {
                Text("\(BiliNumberFormatter.formatCount(profile.followerCount))粉丝")
                    .biliFont(.metric)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if owner.mid > 0 {
                Text("UID \(String(owner.mid))")
                    .biliFont(.metric)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func actionButtonsContent(stat: VideoStat) -> some View {
            CompactVideoActionButton(
                icon: viewModel.relation.liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                label: stat.like > 0 ? BiliNumberFormatter.formatCount(stat.like) : "点赞",
                isActive: viewModel.relation.liked,
                disabled: viewModel.isUpdatingInteraction,
                animationTrigger: viewModel.tripleAnimationTrigger,
                onLongPress: {
                    Task { await viewModel.performTriple() }
                }
            ) {
                Task { await viewModel.toggleLike() }
            }
            .help("点击点赞，长按一键三连")

            CompactVideoActionButton(
                icon: viewModel.relation.coinCount > 0 ? "bitcoinsign.circle.fill" : "bitcoinsign.circle",
                label: stat.coin > 0 ? BiliNumberFormatter.formatCount(stat.coin) : "投币",
                isActive: viewModel.relation.coinCount > 0,
                disabled: viewModel.isUpdatingInteraction,
                animationTrigger: viewModel.coinAnimationTrigger
            ) {
                viewModel.isPresentingCoinSheet = true
            }

            CompactVideoActionButton(
                icon: viewModel.relation.favorited ? "star.fill" : "star",
                label: stat.favorite > 0 ? BiliNumberFormatter.formatCount(stat.favorite) : "收藏",
                isActive: viewModel.relation.favorited,
                disabled: viewModel.isUpdatingInteraction,
                animationTrigger: viewModel.tripleAnimationTrigger
            ) {
                viewModel.openFavSheet()
            }

            CompactVideoActionButton(
                icon: "sparkles",
                label: "三连",
                isActive: viewModel.relation.liked && viewModel.relation.coinCount > 0 && viewModel.relation.favorited,
                disabled: viewModel.isUpdatingInteraction,
                animationTrigger: viewModel.tripleAnimationTrigger
            ) {
                Task { await viewModel.performTriple() }
            }

            CompactVideoActionButton(
                icon: "arrow.down.circle",
                label: "缓存",
                isActive: false
            ) {
                viewModel.enqueueOfflineDownload()
            }

            CompactVideoActionButton(
                icon: "clock",
                label: "再看",
                isActive: false,
                disabled: viewModel.isUpdatingInteraction
            ) {
                Task { await viewModel.addToWatchLater() }
            }

            CompactVideoActionButton(
                icon: "square.and.arrow.up",
                label: stat.share > 0 ? BiliNumberFormatter.formatCount(stat.share) : "分享",
                isActive: false
            ) {
                viewModel.isPresentingShareSheet = true
            }
    }

    private var videoInfoCard: some View {
        let detail = viewModel.detail
        let stat = detail?.stat ?? viewModel.seedItem.stat
        let bvid = detail?.bvid ?? viewModel.seedItem.bvid
        let aid = detail?.aid ?? viewModel.seedItem.aid
        let pubdate = detail?.pubdate ?? viewModel.seedItem.pubdate

        let hasExpandableDetails = !(detail?.desc ?? "").isEmpty || !viewModel.videoTags.isEmpty

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(detail?.title ?? viewModel.seedItem.title)
                    .biliFont(.pageTitle)
                    .foregroundStyle(BiliPalette.text1)
                    .lineLimit(isDescriptionExpanded ? nil : 2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if hasExpandableDetails {
                    Button {
                        isDescriptionExpanded.toggle()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BiliPalette.ga5)
                            .rotationEffect(.degrees(isDescriptionExpanded ? 180 : 0))
                            .frame(width: 24, height: 24)
                            .background(BiliPalette.subtleFill, in: Circle())
                            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: isDescriptionExpanded)
                    }
                    .buttonStyle(.plain)
                    .help(isDescriptionExpanded ? "收起简介与标签" : "展开简介与标签")
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    Label(BiliNumberFormatter.formatCount(stat.view), systemImage: "play.circle")
                    Label(BiliNumberFormatter.formatCount(stat.danmaku), systemImage: "text.bubble")
                    if let online = viewModel.onlineWatchingInfo {
                        OnlineWatchingBadgeView(info: online)
                    }
                    if pubdate > 0 {
                        Text(formatPublishDate(pubdate))
                    }
                    Spacer(minLength: 8)
                    if !viewModel.activeCodecSummary.isEmpty {
                        Text(viewModel.activeCodecSummary)
                            .biliFont(.badge)
                            .foregroundStyle(BiliPalette.ga5)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) {
                        Label(BiliNumberFormatter.formatCount(stat.view), systemImage: "play.circle")
                        Label(BiliNumberFormatter.formatCount(stat.danmaku), systemImage: "text.bubble")
                        if pubdate > 0 {
                            Text(formatPublishDate(pubdate))
                        }
                    }
                    if !viewModel.activeCodecSummary.isEmpty {
                        Text(viewModel.activeCodecSummary)
                            .biliFont(.badge)
                            .foregroundStyle(BiliPalette.ga5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .biliFont(.metric)
            .foregroundStyle(BiliPalette.ga7)

            HStack(spacing: 10) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bvid, forType: .string)
                    viewModel.toastCenter.show("已复制 \(bvid)", systemImage: "doc.on.doc")
                } label: {
                    HStack(spacing: 8) {
                        Text(bvid)
                        if aid > 0 {
                            Text("av\(aid)")
                        }
                    }
                    .biliFont(.technicalCode)
                    .foregroundStyle(BiliPalette.ga5)
                }
                .buttonStyle(.plain)
                .help("点击复制 BV 号")

                Spacer()
            }

            if let argue = viewModel.videoArgueInfo {
                VideoArgueBannerView(argue: argue)
            }

            if let error = viewModel.errorMessage {
                HStack(spacing: BiliSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(error)
                        .biliFont(.body)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        viewModel.reloadCurrentStream()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if hasExpandableDetails {
                BiliHeightReveal(isOpen: isDescriptionExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let desc = detail?.desc, !desc.isEmpty {
                            Rectangle()
                                .fill(BiliPalette.hairline)
                                .frame(height: 0.5)
                            Text(desc)
                                .biliFont(.body)
                                .foregroundStyle(BiliPalette.text1.opacity(0.88))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if !viewModel.videoTags.isEmpty {
                            VideoTagFlowLayout(spacing: 7) {
                                ForEach(viewModel.videoTags) { tag in
                                    Button {
                                        if let onSearchTag {
                                            onSearchTag(tag.tagName)
                                        } else {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(tag.tagName, forType: .string)
                                            viewModel.toastCenter.show("已复制标签「\(tag.tagName)」", systemImage: "tag")
                                        }
                                    } label: {
                                        Text(tag.tagType == "topic" ? "#\(tag.tagName)" : tag.tagName)
                                            .biliFont(.controlLabel)
                                            .foregroundStyle(BiliPalette.ga7)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4.5)
                                            .background(BiliPalette.ga1, in: Capsule())
                                            .overlay {
                                                Capsule()
                                                    .strokeBorder(BiliPalette.hairline, lineWidth: 0.5)
                                            }
                                    }
                                    .buttonStyle(.plain)
                                    .help("搜索标签：\(tag.tagName)")
                                }
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    private func pagesCard(pages: [VideoPage]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("分 P 选集", systemImage: "list.number")
                    .biliFont(.sectionTitle)
                Text("共 \(pages.count) P")
                    .biliFont(.metric)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    isPresentingBatchDownloadSheet = true
                } label: {
                    Label("批量缓存", systemImage: "square.stack.3d.down.right")
                        .biliFont(.meta)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: 8)],
                spacing: 8
            ) {
                ForEach(pages) { page in
                    let isSelected = viewModel.selectedPage?.cid == page.cid
                    Button {
                        viewModel.selectPage(page)
                    } label: {
                        HStack {
                            Text("P\(page.page) \(page.part)")
                                .biliFont(.controlLabel)
                                .fontWeight(isSelected ? .semibold : .regular)
                                .foregroundStyle(isSelected ? Color.biliThemeAccent : .primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(BiliDurationParser.format(page.duration))
                                .biliFont(.metric)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? Color.biliThemeAccent.opacity(0.15) : BiliPalette.subtleFill,
                            in: RoundedRectangle(cornerRadius: BiliRadius.control, style: .continuous)
                        )
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: BiliRadius.control, style: .continuous)
                                    .strokeBorder(Color.biliThemeAccent.opacity(0.45), lineWidth: 1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    private func ugcSeasonCard(season: VideoUgcSeason, fallbackOwner: VideoOwner) -> some View {
        let currentBvid = viewModel.detail?.bvid ?? viewModel.seedItem.bvid
        let currentAid = viewModel.detail?.aid ?? viewModel.seedItem.aid
        let allEpisodes = season.allEpisodes
        let allCards = allEpisodes.map { $0.toVideoCardItem(fallbackOwner: fallbackOwner) }
        let currentIdx = season.indexOf(bvid: currentBvid, aid: currentAid)
        let activeSection: VideoUgcSection? = {
            if let selectedID = selectedSeasonSectionID,
               let found = season.sections.first(where: { $0.id == selectedID }) {
                return found
            }
            if let containing = season.sections.first(where: { sec in
                sec.episodes.contains { ep in
                    (!currentBvid.isEmpty && ep.bvid == currentBvid) || (currentAid > 0 && ep.aid == currentAid)
                }
            }) {
                return containing
            }
            return season.sections.first
        }()
        let displayedEpisodes = activeSection?.episodes ?? allEpisodes

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                isSeasonExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.biliThemeAccent)
                    Text(season.title.isEmpty ? "视频合集" : "合集 · \(season.title)")
                        .biliFont(.controlLabel)
                        .fontWeight(.semibold)
                        .foregroundStyle(BiliPalette.text1)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let currentIdx {
                        Text("\(currentIdx + 1) / \(allEpisodes.count)")
                            .biliFont(.metric)
                            .foregroundStyle(BiliPalette.ga5)
                    } else {
                        Text("共 \(allEpisodes.count) 集")
                            .biliFont(.metric)
                            .foregroundStyle(BiliPalette.ga5)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(BiliPalette.ga5)
                        .rotationEffect(.degrees(isSeasonExpanded ? 180 : 0))
                        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: isSeasonExpanded)
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(BiliPalette.ga1, in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            BiliHeightReveal(isOpen: isSeasonExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await viewModel.toggleSeasonSubscription(seasonId: season.id) }
                        } label: {
                            Label(
                                viewModel.isSeasonSubscribed ? "已订阅合集" : "订阅合集",
                                systemImage: viewModel.isSeasonSubscribed ? "star.fill" : "star"
                            )
                            .biliFont(.meta)
                        }
                        .biliGlassButton(prominent: viewModel.isSeasonSubscribed)
                        .buttonBorderShape(.capsule)
                        .controlSize(.mini)
                        .disabled(viewModel.isUpdatingSeasonSub)

                        Spacer()
                        Button {
                            PlaybackQueueManager.shared.loadSeason(
                                season,
                                fallbackOwner: fallbackOwner,
                                currentBvid: currentBvid,
                                currentAid: currentAid
                            )
                            viewModel.toastCenter.show("已将合集（共 \(allEpisodes.count) 集）载入播放队列", systemImage: "list.bullet.rectangle")
                        } label: {
                            Label("加入队列", systemImage: "text.badge.plus")
                                .biliFont(.meta)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        NavigationLink(
                            value: PlaylistQueueRoute(
                                title: "合集 · \(season.title)",
                                items: allCards,
                                startIndex: currentIdx ?? 0
                            )
                        ) {
                            Label("合集连播", systemImage: "play.square.stack")
                                .biliFont(.meta)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    .padding(.top, 10)

            if season.sections.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(season.sections) { sec in
                            let isActiveSec = activeSection?.id == sec.id
                            Button {
                                selectedSeasonSectionID = sec.id
                            } label: {
                                Text("\(sec.title)（\(sec.episodes.count)）")
                                    .biliFont(.meta)
                                    .foregroundStyle(isActiveSec ? Color.biliThemeAccent : Color.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        isActiveSec ? Color.biliThemeAccent.opacity(0.15) : BiliPalette.subtleFill,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 8)],
                spacing: 8
            ) {
                ForEach(Array(displayedEpisodes.enumerated()), id: \.element.id) { idx, ep in
                    let isSelected = (!currentBvid.isEmpty && ep.bvid == currentBvid)
                        || (currentAid > 0 && ep.aid == currentAid)
                    Button {
                        guard !isSelected else { return }
                        let card = ep.toVideoCardItem(fallbackOwner: fallbackOwner)
                        PlaybackQueueManager.shared.loadSeason(
                            season,
                            fallbackOwner: fallbackOwner,
                            currentBvid: card.bvid,
                            currentAid: card.aid
                        )
                        viewModel.onAutoPlayRelated?(card)
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(idx + 1). \(ep.title)")
                                .biliFont(.controlLabel)
                                .fontWeight(isSelected ? .semibold : .regular)
                                .foregroundStyle(isSelected ? Color.biliThemeAccent : .primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if ep.duration > 0 {
                                Text(BiliDurationParser.format(ep.duration))
                                    .biliFont(.metric)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? Color.biliThemeAccent.opacity(0.15) : BiliPalette.subtleFill,
                            in: RoundedRectangle(cornerRadius: BiliRadius.control, style: .continuous)
                        )
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: BiliRadius.control, style: .continuous)
                                    .strokeBorder(Color.biliThemeAccent.opacity(0.45), lineWidth: 1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
                }
            }
        }
        .padding(10)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    // MARK: - Native macOS Liquid Glass Inspector (相关视频 | 评论)

    private var inspectorContent: some View {
        let replyCount = viewModel.detail?.stat.reply ?? viewModel.seedItem.stat.reply
        let replyBadge = replyCount > 0 ? BiliNumberFormatter.formatCount(replyCount) : nil
        let showingComments = activeSidebarTab == .comments

        return ZStack {
            relatedVideosSidebarList
                .opacity(showingComments ? 0 : 1)
                .allowsHitTesting(!showingComments)
                .accessibilityHidden(showingComments)

            if hasVisitedCommentsTab || showingComments {
                CommentsPanelView(
                    oid: viewModel.detail?.aid ?? viewModel.seedItem.aid,
                    viewModel: viewModel.commentsViewModel,
                    currentUserMid: viewModel.currentUserMid,
                    upMid: viewModel.detail?.owner.mid ?? viewModel.seedItem.owner.mid,
                    toastCenter: viewModel.toastCenter,
                    isCompactSidebar: true,
                    onSeekTimestamp: { seconds in
                        Task { await viewModel.seek(to: seconds) }
                    }
                )
                .opacity(showingComments ? 1 : 0)
                .allowsHitTesting(showingComments)
                .accessibilityHidden(!showingComments)
            }
        }
        .transaction { $0.animation = nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: activeSidebarTab) { _, newTab in
            if newTab == .comments {
                hasVisitedCommentsTab = true
            }
        }
        .biliSafeAreaBar(edge: .top, spacing: 0) {
            BiliFilterChipBar(
                options: [
                    BiliTabOption(id: VideoSidebarTab.related, title: "相关视频"),
                    BiliTabOption(id: VideoSidebarTab.comments, title: "评论", badge: replyBadge),
                ],
                selection: $activeSidebarTab,
                fullWidth: true,
                useGlass: true
            )
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
    }

    private var relatedVideosSidebarList: some View {
        Group {
            if viewModel.relatedVideos.isEmpty {
                ContentUnavailableView("暂无相关视频", systemImage: "play.rectangle.on.rectangle")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(viewModel.relatedVideos) { related in
                            NavigationLink(value: related) {
                                RelatedVideoSidebarRow(related: related)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    PlaybackQueueManager.shared.playNext(
                                        related,
                                        currentBvid: viewModel.detail?.bvid ?? viewModel.seedItem.bvid,
                                        currentAid: viewModel.detail?.aid ?? viewModel.seedItem.aid
                                    )
                                    viewModel.toastCenter.show("已设为下一首播放", systemImage: "text.insert")
                                } label: {
                                    Label("下一首播放", systemImage: "text.insert")
                                }

                                Button {
                                    PlaybackQueueManager.shared.append(related)
                                    viewModel.toastCenter.show("已加入播放队列", systemImage: "text.badge.plus")
                                } label: {
                                    Label("加入播放队列", systemImage: "text.badge.plus")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .biliHideEnclosingScrollbars()
                }
                .scrollIndicators(.hidden)
                .biliScrollEdgeEffect(.soft, for: .all)
            }
        }
    }

    private func formatPublishDate(_ timestamp: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return date.formatted(
            Date.FormatStyle()
                .year().month(.twoDigits).day(.twoDigits)
                .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        )
    }
}

/// Compact inline horizontal action capsule for the video author & actions bar.
/// Supports symbol bounce animations on coin/triple and optional long-press charging ring (点赞长按三连).
private struct CompactVideoActionButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let icon: String
    let label: String
    let isActive: Bool
    var disabled: Bool = false
    var animationTrigger: Int = 0
    var onLongPress: (() -> Void)? = nil
    let action: () -> Void

    @State private var isHovered = false
    @State private var isCharging = false
    @State private var chargeProgress: CGFloat = 0
    @State private var didFireLongPress = false

    var body: some View {
        let pill = HStack(spacing: 4) {
            ZStack {
                if isCharging {
                    Circle()
                        .trim(from: 0, to: chargeProgress)
                        .stroke(BiliPalette.biliPink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 20, height: 20)
                }
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : animationTrigger)
                    .symbolEffect(.bounce, value: reduceMotion ? false : isActive)
            }
            Text(label)
                .biliFont(.metric)
                .fontWeight(isActive ? .semibold : .regular)
                .contentTransition(.numericText())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle((isActive || isCharging) ? BiliPalette.biliPink : Color.primary.opacity(isHovered ? 0.92 : 0.78))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            (isActive || isCharging)
                ? BiliPalette.biliPinkSoft
                : (isHovered ? BiliPalette.subtleFillHover : Color.clear),
            in: Capsule()
        )
        .overlay {
            if isActive || isCharging {
                Capsule()
                    .strokeBorder(BiliPalette.biliPink.opacity(isCharging ? 0.55 : 0.24), lineWidth: isCharging ? 1.0 : 0.75)
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(isCharging ? 1.05 : 1.0)
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: isCharging)
        .contentShape(Capsule())

        Button {
            if didFireLongPress {
                didFireLongPress = false
                return
            }
            action()
        } label: {
            pill
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.85)
                .onEnded { _ in
                    guard !disabled, let onLongPress else { return }
                    didFireLongPress = true
                    isCharging = false
                    chargeProgress = 0
                    onLongPress()
                }
        )
        .onLongPressGesture(minimumDuration: 0.85, pressing: { pressing in
            guard !disabled, onLongPress != nil else { return }
            if pressing {
                isCharging = true
                chargeProgress = 0
                withAnimation(.linear(duration: 0.85)) {
                    chargeProgress = 1.0
                }
            } else {
                isCharging = false
                chargeProgress = 0
            }
        }, perform: {})
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityLabel(label)
    }
}

/// Native hover-responsive related video row for the Liquid Glass inspector.
private struct RelatedVideoSidebarRow: View, Equatable {
    let related: VideoCardItem

    nonisolated static func == (lhs: RelatedVideoSidebarRow, rhs: RelatedVideoSidebarRow) -> Bool {
        lhs.related == rhs.related
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                rowContent(thumbWidth: 128, thumbHeight: 72)
                    .frame(minWidth: 320)
                rowContent(thumbWidth: 104, thumbHeight: 59)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .biliCardHoverHighlight(cornerRadius: BiliRadius.control)

            Divider()
                .opacity(0.45)
                .padding(.horizontal, 6)
        }
    }

    private func rowContent(thumbWidth: CGFloat, thumbHeight: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                BiliCachedImage(urlString: related.pic, variant: .thumbnail) {
                    Rectangle().fill(BiliPalette.subtleFill)
                }
                .frame(width: thumbWidth, height: thumbHeight)
                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))

                if related.duration > 0 {
                    Text(BiliDurationParser.format(related.duration))
                        .biliFont(.badge)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .padding(4)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(related.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 2)

                Label(related.owner.name.isEmpty ? "Bilibili" : related.owner.name, systemImage: "person.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 10) {
                    Label(BiliNumberFormatter.formatCount(related.stat.view), systemImage: "play.fill")
                    Label(BiliNumberFormatter.formatCount(related.stat.danmaku), systemImage: "text.bubble")
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.secondary.opacity(0.8))
            }
            .frame(maxWidth: .infinity, minHeight: thumbHeight, alignment: .topLeading)
        }
    }
}

/// Declarative split layout pairing the fluid video stage column with a freely resizable inspector panel.
/// Automatically clamps the inspector width against available container space so resizing the window
/// or toggling the native macOS sidebar never clips or overlaps either column.
struct VideoDetailResponsiveSplitLayout: Layout {
    var inspectorPresented: Bool
    var desiredInspectorWidth: CGFloat
    var minInspectorWidth: CGFloat
    var maxInspectorWidth: CGFloat
    var minPrimaryWidth: CGFloat
    var handleWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(
            width: proposal.width ?? 960,
            height: proposal.height ?? 640
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }

        if !inspectorPresented || subviews.count < 3 {
            subviews[0].place(
                at: bounds.origin,
                proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
            )
            return
        }

        let available = max(0, bounds.width - handleWidth)
        let clampedMaxInspector = min(maxInspectorWidth, max(minInspectorWidth, available - minPrimaryWidth))
        let effectiveInspectorWidth: CGFloat
        if available < minPrimaryWidth + minInspectorWidth {
            effectiveInspectorWidth = max(220, min(desiredInspectorWidth, available * 0.42))
        } else {
            effectiveInspectorWidth = min(clampedMaxInspector, max(minInspectorWidth, desiredInspectorWidth))
        }
        let primaryWidth = max(240, available - effectiveInspectorWidth)

        subviews[0].place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: primaryWidth, height: bounds.height)
        )

        subviews[1].place(
            at: CGPoint(x: bounds.minX + primaryWidth, y: bounds.minY),
            proposal: ProposedViewSize(width: handleWidth, height: bounds.height)
        )

        subviews[2].place(
            at: CGPoint(x: bounds.minX + primaryWidth + handleWidth, y: bounds.minY),
            proposal: ProposedViewSize(width: effectiveInspectorWidth, height: bounds.height)
        )
    }
}

/// Declarative vertical layout for the video player stage and scrollable metadata section.
/// Keeps the player locked to 16:9 within safe viewport bounds with zero GeometryReader jitter.
private struct VideoStageDeclarativeColumnLayout: Layout {
    var horizontalPadding: CGFloat
    var topPadding: CGFloat
    var bottomPadding: CGFloat
    var maxPlayerHeightRatio: CGFloat
    var minPlayerHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(
            width: proposal.width ?? 640,
            height: proposal.height ?? 640
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }

        let playerWidth = max(200, bounds.width - horizontalPadding * 2)
        let ideal16x9Height = playerWidth / (16.0 / 9.0)
        let maxAllowedHeight = max(minPlayerHeight, bounds.height * maxPlayerHeightRatio)
        let playerHeight = min(ideal16x9Height, maxAllowedHeight)
        let fittedPlayerWidth = min(playerWidth, playerHeight * (16.0 / 9.0))
        let playerX = bounds.minX + (bounds.width - fittedPlayerWidth) / 2.0
        let playerY = bounds.minY + topPadding

        subviews[0].place(
            at: CGPoint(x: playerX, y: playerY),
            proposal: ProposedViewSize(width: fittedPlayerWidth, height: playerHeight)
        )

        if subviews.count > 1 {
            let scrollY = playerY + playerHeight + bottomPadding
            let scrollHeight = max(0, bounds.maxY - scrollY)
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: scrollY),
                proposal: ProposedViewSize(width: bounds.width, height: scrollHeight)
            )
        }
    }
}

/// Native AppKit-backed draggable vertical divider between the video stage and right inspector.
/// Uses screen-space `NSEvent.mouseLocation` + `resetCursorRects()` for 120Hz zero-jitter dragging
/// even across `AVPlayerView` boundaries, plus double-click to reset to default width.
struct InspectorResizeHandle: View {
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onReset: () -> Void

    @State private var isHovered = false
    @State private var isDragging = false

    var body: some View {
        ZStack {
            InspectorResizeHandleRepresentable(
                onHoverChanged: { hovering in isHovered = hovering },
                onDraggingChanged: { dragging in isDragging = dragging },
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded,
                onReset: onReset
            )

            Capsule(style: .continuous)
                .fill(
                    isDragging
                        ? Color.biliThemeAccent.opacity(0.85)
                        : (isHovered ? Color.primary.opacity(0.36) : Color.primary.opacity(0.14))
                )
                .frame(
                    width: (isHovered || isDragging) ? 3.5 : 2.2,
                    height: (isHovered || isDragging) ? 48 : 30
                )
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .animation(.easeOut(duration: 0.12), value: isDragging)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help("左右拖拽调整评论区宽度，双击恢复默认")
        .accessibilityLabel("调整右侧栏宽度")
    }
}

private struct InspectorResizeHandleRepresentable: NSViewRepresentable {
    let onHoverChanged: (Bool) -> Void
    let onDraggingChanged: (Bool) -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onReset: () -> Void

    func makeNSView(context: Context) -> ResizeDividerNSView {
        let view = ResizeDividerNSView()
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: ResizeDividerNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: ResizeDividerNSView) {
        view.onHoverChanged = onHoverChanged
        view.onDraggingChanged = onDraggingChanged
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
        view.onReset = onReset
    }
}

private final class ResizeDividerNSView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onDraggingChanged: ((Bool) -> Void)?
    var onDragChanged: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?
    var onReset: (() -> Void)?

    private var trackingAreaRef: NSTrackingArea?
    private var dragOriginScreenX: CGFloat?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if dragOriginScreenX == nil {
            onHoverChanged?(false)
        }
    }

    private func screenX(for event: NSEvent) -> CGFloat {
        if let window = event.window ?? self.window {
            return window.convertPoint(toScreen: event.locationInWindow).x
        }
        return NSEvent.mouseLocation.x
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            dragOriginScreenX = nil
            onDraggingChanged?(false)
            onReset?()
            return
        }
        dragOriginScreenX = screenX(for: event)
        onDraggingChanged?(true)
        NSCursor.resizeLeftRight.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let originX = dragOriginScreenX else { return }
        let deltaX = screenX(for: event) - originX
        onDragChanged?(deltaX)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragOriginScreenX != nil else { return }
        dragOriginScreenX = nil
        onDraggingChanged?(false)
        onDragEnded?()
    }
}

/// Horizontal wrapping flow layout for video tag pills.
private struct VideoTagFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + spacing
            totalWidth = max(totalWidth, currentX - spacing)
        }
        return CGSize(width: min(maxWidth, totalWidth), height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > bounds.maxX && currentX > bounds.minX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + spacing
        }
    }
}
