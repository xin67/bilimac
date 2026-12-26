import AppKit
import SwiftUI
import BiliAPI
import BiliDesign
import BiliMedia

/// AppKit NSTrackingArea monitor to track mouse enter/move/exit reliably without SwiftUI hover oscillation.
struct PlayerMouseTrackingView: NSViewRepresentable {
    let onActivity: () -> Void
    let onExit: () -> Void

    func makeNSView(context: Context) -> TrackingNSView {
        let view = TrackingNSView()
        view.onActivity = onActivity
        view.onExit = onExit
        return view
    }

    func updateNSView(_ nsView: TrackingNSView, context: Context) {
        nsView.onActivity = onActivity
        nsView.onExit = onExit
    }

    final class TrackingNSView: NSView {
        var onActivity: (() -> Void)?
        var onExit: (() -> Void)?
        private var trackingArea: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
            }
            let options: NSTrackingArea.Options = [
                .mouseEnteredAndExited,
                .mouseMoved,
                .activeInKeyWindow,
                .inVisibleRect,
            ]
            let area = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
            addTrackingArea(area)
            trackingArea = area
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Never intercept clicks; strictly observe pointer movement.
            nil
        }

        override func mouseEntered(with event: NSEvent) {
            onActivity?()
        }

        override func mouseMoved(with event: NSEvent) {
            onActivity?()
        }

        override func mouseExited(with event: NSEvent) {
            onExit?()
        }
    }
}

/// High-energy curve (高能进度条) smooth area shape drawn directly above the scrub track.
private struct HighEnergyCurveShape: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        guard values.count >= 2, rect.width > 0, rect.height > 0 else { return Path() }
        let maxVal = max(values.max() ?? 1, 0.001)
        let stepX = rect.width / CGFloat(values.count - 1)

        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.height))

        let points: [CGPoint] = values.enumerated().map { idx, val in
            let x = CGFloat(idx) * stepX
            let normalized = min(1, max(0, val / maxVal))
            let y = rect.height * (1 - CGFloat(normalized) * 0.92)
            return CGPoint(x: x, y: y)
        }

        path.addLine(to: points[0])
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let midX = (prev.x + curr.x) / 2
            path.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
            )
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}

private struct HighEnergyStrokeShape: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        guard values.count >= 2, rect.width > 0, rect.height > 0 else { return Path() }
        let maxVal = max(values.max() ?? 1, 0.001)
        let stepX = rect.width / CGFloat(values.count - 1)

        let points: [CGPoint] = values.enumerated().map { idx, val in
            let x = CGFloat(idx) * stepX
            let normalized = min(1, max(0, val / maxVal))
            let y = rect.height * (1 - CGFloat(normalized) * 0.92)
            return CGPoint(x: x, y: y)
        }

        var path = Path()
        path.move(to: points[0])
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let midX = (prev.x + curr.x) / 2
            path.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
            )
        }
        return path
    }
}

/// Isolated timecode subview so 60Hz `currentPlaybackTime` updates never invalidate the outer Liquid Glass HUD.
private struct PlayerTimecodeStackView: View {
    let viewModel: VideoDetailViewModel
    let dragRatio: Double?

    private var duration: Double {
        max(0, viewModel.effectiveDuration)
    }

    private var displayedTime: Double {
        if let dragRatio {
            return dragRatio * duration
        }
        return viewModel.currentPlaybackTime
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(BiliDurationParser.format(Int(displayedTime.rounded())))
                .biliFont(.hudTimePrimary)
                .foregroundStyle(.white)
            Text(BiliDurationParser.format(Int(duration.rounded())))
                .biliFont(.hudTimeSecondary)
                .foregroundStyle(.white.opacity(0.68))
        }
        .accessibilityElement(children: .combine)
    }
}

/// Isolated ambient progress bar so high-frequency playback time updates stay scoped.
private struct PlayerAmbientProgressBarView: View {
    let viewModel: VideoDetailViewModel
    let dragRatio: Double?

    private var displayedRatio: Double {
        if let dragRatio { return dragRatio }
        let duration = max(0, viewModel.effectiveDuration)
        guard duration > 0 else { return 0 }
        return min(1, max(0, viewModel.currentPlaybackTime / duration))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.white.opacity(0.18))
                Rectangle()
                    .fill(Color.biliThemeAccent.opacity(0.9))
                    .frame(width: max(0, geo.size.width * displayedRatio))
            }
        }
        .frame(height: 2.5)
        .allowsHitTesting(false)
    }
}

/// Isolated scrub track + high-energy curve + thumbnail preview to contain `currentPlaybackTime` observation.
private struct PlayerScrubTrackView: View {
    let viewModel: VideoDetailViewModel
    @Binding var hoverRatio: Double?
    @Binding var dragRatio: Double?
    let onPointerActivity: () -> Void

    private var duration: Double {
        max(0, viewModel.effectiveDuration)
    }

    private var activePreviewRatio: Double? {
        dragRatio ?? hoverRatio
    }

    private var displayedRatio: Double {
        if let dragRatio { return dragRatio }
        guard duration > 0 else { return 0 }
        return min(1, max(0, viewModel.currentPlaybackTime / duration))
    }

    var body: some View {
        let hasCurve = viewModel.showHighEnergyCurve && !viewModel.highEnergyCurve.isEmpty
        GeometryReader { geometry in
            let trackWidth = max(1, geometry.size.width)
            let trackHeight: CGFloat = activePreviewRatio == nil ? 3.5 : 5.5

            ZStack(alignment: .bottomLeading) {
                if hasCurve {
                    HighEnergyCurveShape(values: viewModel.highEnergyCurve.values)
                        .fill(
                            LinearGradient(
                                colors: [Color.biliThemeAccent.opacity(0.42), Color.biliThemeAccent.opacity(0.04)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(height: 22)
                        .padding(.bottom, 7)
                        .allowsHitTesting(false)

                    HighEnergyStrokeShape(values: viewModel.highEnergyCurve.values)
                        .stroke(Color.biliThemeAccent.opacity(0.75), lineWidth: 1.2)
                        .frame(height: 22)
                        .padding(.bottom, 7)
                        .allowsHitTesting(false)
                }

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.26))
                        .frame(height: trackHeight)

                    if duration > 0 {
                        ForEach(viewModel.sponsorSegments) { segment in
                            let startFrac = min(1, max(0, segment.startTime / duration))
                            let endFrac = min(1, max(startFrac, segment.endTime / duration))
                            let segWidth = max(2, (endFrac - startFrac) * trackWidth)
                            Capsule()
                                .fill(Color.orange.opacity(0.85))
                                .frame(width: segWidth, height: trackHeight)
                                .offset(x: startFrac * trackWidth)
                        }
                    }

                    Capsule()
                        .fill(Color.biliThemeAccent)
                        .frame(width: displayedRatio * trackWidth, height: trackHeight)

                    Circle()
                        .fill(.white)
                        .frame(width: activePreviewRatio == nil ? 10 : 13, height: activePreviewRatio == nil ? 10 : 13)
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .offset(
                            x: max(
                                0,
                                min(
                                    trackWidth - (activePreviewRatio == nil ? 10 : 13),
                                    displayedRatio * trackWidth - (activePreviewRatio == nil ? 5 : 6.5)
                                )
                            )
                        )
                }
                .frame(height: 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(location):
                    onPointerActivity()
                    guard duration > 0 else {
                        hoverRatio = nil
                        return
                    }
                    hoverRatio = min(1, max(0, location.x / trackWidth))
                case .ended:
                    hoverRatio = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onPointerActivity()
                        guard duration > 0 else { return }
                        dragRatio = min(1, max(0, value.location.x / trackWidth))
                    }
                    .onEnded { value in
                        guard duration > 0 else {
                            dragRatio = nil
                            return
                        }
                        let finalRatio = min(1, max(0, value.location.x / trackWidth))
                        dragRatio = nil
                        Task { await viewModel.seek(to: finalRatio * duration) }
                    }
            )
            .overlay(alignment: .topLeading) {
                if viewModel.settings.showSeekPreviewThumbnail,
                   let previewRatio = activePreviewRatio,
                   duration > 0 {
                    let previewTime = previewRatio * duration
                    let _ = viewModel.videoshotController.sheetRevision
                    let previewImage = viewModel.videoshotController.thumbnailImage(
                        at: previewTime,
                        duration: duration
                    )
                    let cardWidth: CGFloat = 188
                    let desiredCenter = previewRatio * trackWidth
                    let clampedX = min(
                        max(0, trackWidth - cardWidth),
                        max(0, desiredCenter - cardWidth / 2)
                    )

                    VideoshotPreviewCard(
                        image: previewImage,
                        timeSeconds: previewTime,
                        isLoading: viewModel.videoshotController.isAvailable && previewImage == nil
                    )
                    .allowsHitTesting(false)
                    .offset(x: clampedX, y: hasCurve ? -124 : -132)
                }
            }
        }
        .frame(height: hasCurve ? 30 : 18)
    }
}

/// Native macOS 26/27 Liquid Glass Player Overlay with GlassEffectContainer morphing and flicker-free tracking.
struct LiquidGlassPlayerOverlay: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glassNS

    @Bindable var viewModel: VideoDetailViewModel
    var isPlayerFullscreen: Bool = false
    var isTransitioning: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    var onToggleInAppFullscreen: (() -> Void)? = nil
    var onGoHome: (() -> Void)? = nil

    @State private var isPointerActive = false
    @State private var hoverRatio: Double?
    @State private var dragRatio: Double?
    @State private var autoHideTask: Task<Void, Never>?

    private var shouldShowControls: Bool {
        guard !isTransitioning else { return false }
        return isPointerActive || !viewModel.isCurrentlyPlaying || dragRatio != nil || hoverRatio != nil
    }

    var body: some View {
        GeometryReader { stageGeo in
            ZStack {
                // Click-to-select-danmaku / play-pause, double-click fullscreen, & press-and-hold 2x speed layer
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        viewModel.selectedDanmaku = nil
                        if let onToggleFullscreen {
                            onToggleFullscreen()
                        } else {
                            NSApp.keyWindow?.toggleFullScreen(nil)
                        }
                    }
                    .onTapGesture(count: 1, coordinateSpace: .local) { location in
                        handleSingleTap(at: location, in: stageGeo.size)
                    }
                    .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 24, perform: {
                        viewModel.beginTemporarySpeedBoost()
                    }, onPressingChanged: { pressing in
                        if !pressing {
                            viewModel.endTemporarySpeedBoost()
                        }
                    })

                if viewModel.isTemporarySpeedBoostActive {
                    VStack {
                        HStack(spacing: 6) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("2.0x 倍速播放中")
                                .biliFont(.controlLabel)
                                .monospacedDigit()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .biliGlass(.clear, in: Capsule(), dimming: 0.28)
                        .padding(.top, 18)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }

                // Full-frame non-intercepting AppKit mouse tracker (prevents SwiftUI hover flicker)
                PlayerMouseTrackingView(
                    onActivity: { registerPointerActivity() },
                    onExit: { scheduleHide(delay: 0.45) }
                )

                // Floating Clear Glass action card for clicked live danmaku
                if !isTransitioning, let selected = viewModel.selectedDanmaku {
                    let cardWidth: CGFloat = 292
                    let cardHeight: CGFloat = 104
                    let clampedX = min(
                        max(cardWidth * 0.5 + 12, selected.anchorPoint.x),
                        max(cardWidth * 0.5 + 12, stageGeo.size.width - cardWidth * 0.5 - 12)
                    )
                    let preferBelowY = selected.anchorPoint.y + cardHeight * 0.5 + 10
                    let preferAboveY = selected.anchorPoint.y - cardHeight * 0.5 - 38
                    let maxSafeY = max(cardHeight * 0.5 + 12, stageGeo.size.height - cardHeight * 0.5 - 88)
                    let clampedY = preferBelowY <= maxSafeY
                        ? max(cardHeight * 0.5 + 12, preferBelowY)
                        : max(cardHeight * 0.5 + 12, min(maxSafeY, preferAboveY))

                    ClickableDanmakuPopoverView(
                        cid: viewModel.selectedPage?.cid ?? viewModel.detail?.cid ?? viewModel.seedItem.cid,
                        dmid: selected.entry.id,
                        text: selected.entry.text,
                        client: viewModel.client,
                        onBlockKeyword: { kw in
                            if !viewModel.settings.danmakuBlockedKeywords.contains(kw) {
                                viewModel.settings.danmakuBlockedKeywords.append(kw)
                            }
                        },
                        toastCenter: viewModel.toastCenter,
                        isInitiallyLiked: viewModel.likedDanmakuIDs.contains(selected.entry.id),
                        onLikeChanged: { liked in
                            if liked {
                                viewModel.likedDanmakuIDs.insert(selected.entry.id)
                            } else {
                                viewModel.likedDanmakuIDs.remove(selected.entry.id)
                            }
                        },
                        onDismiss: {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                                viewModel.selectedDanmaku = nil
                            }
                        }
                    )
                    .biliGlass(.clear, in: RoundedRectangle(cornerRadius: BiliRadius.panel, style: .continuous), dimming: 0.65)
                    .overlay {
                        RoundedRectangle(cornerRadius: BiliRadius.panel, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 0.7)
                            .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
                    .environment(\.colorScheme, .dark)
                    .position(x: clampedX, y: clampedY)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                    .zIndex(30)
                }

                // Controls container: only mount Liquid Glass top/bottom bars when visible so
                // normal playback & comments scrolling incur zero hidden glass compositing or 4Hz HUD redraws.
            if !isTransitioning {
                VStack(spacing: 0) {
                    if shouldShowControls {
                        topOverlayBar
                            .transition(.opacity)
                    }

                    Spacer(minLength: 0)

                    floatingNotificationPills
                        .padding(.horizontal, 14)
                        .padding(.bottom, shouldShowControls ? 8 : 10)

                    ZStack(alignment: .bottom) {
                        if viewModel.settings.showAmbientProgressBar && !shouldShowControls {
                            PlayerAmbientProgressBarView(viewModel: viewModel, dragRatio: dragRatio)
                                .transition(.opacity)
                        }

                        if shouldShowControls {
                            bottomControlCapsule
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
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: shouldShowControls)
            }
            }
        }
        .onChange(of: shouldShowControls) { _, visible in
            if isPlayerFullscreen && !visible {
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
        .onChange(of: isPlayerFullscreen) { _, isFS in
            if !isFS {
                NSCursor.unhide()
            }
        }
        .onDisappear {
            autoHideTask?.cancel()
            autoHideTask = nil
            viewModel.selectedDanmaku = nil
            NSCursor.unhide()
        }
    }

    private func handleSingleTap(at location: CGPoint, in stageSize: CGSize) {
        if viewModel.settings.danmakuClickable,
           viewModel.effectiveDanmakuConfig.isEnabled,
           let hit = viewModel.danmakuController.hitTest(at: location, in: stageSize) {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.16)) {
                if viewModel.selectedDanmaku?.entry.id == hit.entry.id {
                    viewModel.selectedDanmaku = nil
                } else {
                    viewModel.selectedDanmaku = SelectedDanmakuState(
                        entry: hit.entry,
                        anchorPoint: CGPoint(x: hit.frame.midX, y: hit.frame.maxY)
                    )
                }
            }
            registerPointerActivity()
            return
        }

        if viewModel.selectedDanmaku != nil {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                viewModel.selectedDanmaku = nil
            }
            registerPointerActivity()
            return
        }

        viewModel.togglePlayPause()
        registerPointerActivity()
    }

    private func registerPointerActivity() {
        if !isPointerActive {
            isPointerActive = true
        }
        scheduleHide(delay: 2.8)
    }

    private func scheduleHide(delay: TimeInterval) {
        autoHideTask?.cancel()
        autoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if dragRatio == nil && hoverRatio == nil {
                isPointerActive = false
            }
        }
    }

    // MARK: - Top Liquid Glass Bar (Unified GlassEffectContainer + Two Logical Right Clusters)

    private var topOverlayBar: some View {
        BiliGlassGroup(spacing: 14) {
            HStack(spacing: 8) {
                // Top-left: Exit Fullscreen (windowed mode already uses native toolbar back button)
                if isPlayerFullscreen {
                    HStack(spacing: 2) {
                        overlayIconButton(
                            icon: "arrow.down.right.and.arrow.up.left",
                            help: "退出全屏 (Esc)"
                        ) {
                            if let onToggleFullscreen {
                                onToggleFullscreen()
                            } else {
                                dismiss()
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
                    .biliGlass(.clear, in: Capsule(), interactive: true)
                    .biliGlassID("nav", in: glassNS)
                }

                if isPlayerFullscreen {
                    let titleText = viewModel.detail?.title ?? viewModel.seedItem.title
                    if !titleText.isEmpty {
                        Text(titleText)
                            .biliFont(.controlLabel)
                            .fontWeight(.semibold)
                            .foregroundStyle(.white.opacity(0.95))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .biliGlass(.clear, in: Capsule())
                            .biliGlassID("fsTitle", in: glassNS)
                    }
                }

                if let remaining = viewModel.sleepTimerRemainingText {
                    Label(remaining, systemImage: "hourglass")
                        .biliFont(.hudTimeSecondary)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .biliGlass(.clear, in: Capsule())
                        .biliGlassID("sleepTimer", in: glassNS)
                        .biliGlassTransition(.matchedGeometry)
                }

                Spacer(minLength: 8)

                // User-pinned custom quick actions from "更多设置"
                if !viewModel.settings.pinnedPlayerQuickActions.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(viewModel.settings.pinnedPlayerQuickActions) { quickAction in
                            pinnedQuickActionButton(for: quickAction)
                        }
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .biliGlass(.clear, in: Capsule(), interactive: true)
                    .biliGlassID("customQuickCluster", in: glassNS)
                }

                // Top-right Cluster A: Window & Output (Pin, Cast, Snapshot)
                HStack(spacing: 2) {
                    overlayIconButton(
                        icon: viewModel.isFloatingWindow ? "pin.fill" : "pin",
                        isActive: viewModel.isFloatingWindow,
                        help: viewModel.isFloatingWindow ? "取消置顶" : "窗口置顶"
                    ) {
                        viewModel.toggleFloatingWindow()
                    }

                    overlayIconButton(icon: "airplayvideo", help: "投屏") {
                        viewModel.isPresentingCastSheet = true
                    }

                    overlayIconButton(icon: "camera.viewfinder", help: "截图保存到桌面") {
                        viewModel.capturePlaybackSnapshot()
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .biliGlass(.clear, in: Capsule(), interactive: true)
                .biliGlassID("outputCluster", in: glassNS)

                // Top-right Cluster B: Assist & More (SponsorBlock, AI Summary, Danmaku, Settings, More)
                HStack(spacing: 2) {
                    overlayIconButton(
                        icon: viewModel.sponsorSegments.isEmpty ? "shield" : "shield.lefthalf.filled",
                        isActive: !viewModel.sponsorSegments.isEmpty,
                        help: viewModel.sponsorSegments.isEmpty ? "空降助手" : "空降片段 (\(viewModel.sponsorSegments.count))"
                    ) {
                        if viewModel.sponsorSegments.isEmpty {
                            viewModel.toastCenter.show("当前视频暂无空降片段", systemImage: "shield")
                        } else {
                            Task { await viewModel.skipActiveSponsorSegmentManually() }
                        }
                    }

                    if viewModel.settings.enableAIConclusion {
                        overlayIconButton(icon: "text.bubble", help: "AI 视频总结") {
                            viewModel.openAIConclusion()
                        }
                    }

                    if isPlayerFullscreen {
                        overlayIconButton(
                            icon: viewModel.isDanmakuEnabled ? "captions.bubble.fill" : "captions.bubble",
                            isActive: viewModel.isDanmakuEnabled,
                            help: viewModel.isDanmakuEnabled ? "关闭弹幕" : "开启弹幕"
                        ) {
                            viewModel.toggleDanmaku()
                        }
                        .symbolEffect(.bounce, value: reduceMotion ? false : viewModel.isDanmakuEnabled)

                        overlayIconButton(icon: "gearshape.2", help: "弹幕设置") {
                            viewModel.isPresentingDanmakuSettings = true
                        }
                    }

                    overlayIconButton(icon: "ellipsis", help: "更多设置") {
                        viewModel.isPresentingMoreSettings = true
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .biliGlass(.clear, in: Capsule(), interactive: true)
                .biliGlassID("assistCluster", in: glassNS)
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

    @ViewBuilder
    private func pinnedQuickActionButton(for quickAction: PlayerQuickAction) -> some View {
        switch quickAction {
        case .watchLater:
            overlayIconButton(icon: quickAction.symbolName, help: "添加至「稍后再看」") {
                Task { await viewModel.addToWatchLater() }
            }
        case .notes:
            overlayIconButton(icon: quickAction.symbolName, help: quickAction.title) {
                viewModel.isPresentingNotesSheet = true
            }
        case .offlineDownload:
            overlayIconButton(icon: quickAction.symbolName, help: quickAction.title) {
                viewModel.enqueueOfflineDownload()
            }
        case .saveCover:
            overlayIconButton(icon: quickAction.symbolName, help: quickAction.title) {
                viewModel.isPresentingCoverPreview = true
            }
        case .sleepTimer:
            Menu {
                Button("关闭定时") { viewModel.setSleepTimer(minutes: nil) }
                Divider()
                Button("15 分钟后暂停") { viewModel.setSleepTimer(minutes: 15) }
                Button("30 分钟后暂停") { viewModel.setSleepTimer(minutes: 30) }
                Button("45 分钟后暂停") { viewModel.setSleepTimer(minutes: 45) }
                Button("60 分钟后暂停") { viewModel.setSleepTimer(minutes: 60) }
            } label: {
                Image(systemName: quickAction.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(viewModel.sleepTimerRemainingText != nil ? Color.biliThemeAccent : .white.opacity(0.95))
                    .frame(width: 30, height: 28)
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(viewModel.sleepTimerRemainingText.map { "定时关闭（剩余 \($0)）" } ?? "定时关闭")
        case .playURL:
            overlayIconButton(icon: quickAction.symbolName, help: quickAction.title) {
                viewModel.isPresentingPlayURLSheet = true
            }
        case .reload:
            overlayIconButton(icon: quickAction.symbolName, help: quickAction.title) {
                viewModel.reloadCurrentStream()
            }
        case .rotateLeft:
            overlayIconButton(icon: quickAction.symbolName, help: quickAction.title) {
                viewModel.rotateVideo(by: -90)
            }
        case .rotateRight:
            overlayIconButton(icon: quickAction.symbolName, help: quickAction.title) {
                viewModel.rotateVideo(by: 90)
            }
        case .flipHorizontal:
            overlayIconButton(icon: quickAction.symbolName, isActive: viewModel.flipHorizontal, help: quickAction.title) {
                viewModel.flipHorizontal.toggle()
            }
        case .flipVertical:
            overlayIconButton(icon: quickAction.symbolName, isActive: viewModel.flipVertical, help: quickAction.title) {
                viewModel.flipVertical.toggle()
            }
        case .audioOnly:
            overlayIconButton(icon: quickAction.symbolName, isActive: viewModel.isAudioOnlyMode, help: "听视频（纯音频模式）") {
                viewModel.toggleAudioOnlyMode()
            }
        }
    }

    private func overlayIconButton(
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
                .foregroundStyle(isActive ? Color.biliThemeAccent : .white.opacity(0.95))
                .frame(width: 30, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .help(help)
    }

    // MARK: - Floating Notification Pills

    private var floatingNotificationPills: some View {
        BiliGlassGroup(spacing: 10) {
            HStack(spacing: BiliSpacing.sm) {
                if let resumeAt = viewModel.resumedFromSeconds {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 12, weight: .medium))
                        Text("已续播至 \(BiliDurationParser.format(Int(resumeAt)))")
                            .biliFont(.metric)
                        Button("从头播放") {
                            Task { await viewModel.restartFromBeginning() }
                        }
                        .buttonStyle(.borderless)
                        .biliFont(.controlLabel)
                        .foregroundStyle(Color.biliThemeAccent)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .biliGlass(.clear, in: Capsule(), interactive: true)
                    .biliGlassID("resumePill", in: glassNS)
                    .biliGlassTransition(.matchedGeometry)
                    .environment(\.colorScheme, .dark)
                }

                if let skipped = viewModel.undoToastSegment {
                    HStack(spacing: 8) {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 12, weight: .medium))
                        Text("已跳过：\(skipped.category.displayName)")
                            .biliFont(.controlLabel)
                        Button("撤销") {
                            Task { await viewModel.undoLastSponsorSkip() }
                        }
                        .buttonStyle(.borderless)
                        .biliFont(.controlLabel)
                        .foregroundStyle(Color.biliThemeAccent)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .biliGlass(.clear, in: Capsule(), interactive: true)
                    .biliGlassID("sponsorUndoPill", in: glassNS)
                    .biliGlassTransition(.matchedGeometry)
                    .environment(\.colorScheme, .dark)
                } else if let manual = viewModel.pendingManualSponsorSegment {
                    Button {
                        Task { await viewModel.skipActiveSponsorSegmentManually() }
                    } label: {
                        Label("跳过：\(manual.category.displayName)", systemImage: "forward.end.alt")
                            .biliFont(.controlLabel)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                    .biliGlass(.clear, in: Capsule(), interactive: true)
                    .biliGlassID("sponsorManualPill", in: glassNS)
                    .biliGlassTransition(.matchedGeometry)
                    .environment(\.colorScheme, .dark)
                }

                Spacer()
            }
        }
    }

    // MARK: - Bottom Pure Clear Liquid Glass Capsule

    private var bottomControlCapsule: some View {
        VStack(spacing: 6) {
            PlayerScrubTrackView(
                viewModel: viewModel,
                hoverRatio: $hoverRatio,
                dragRatio: $dragRatio,
                onPointerActivity: { registerPointerActivity() }
            )

            HStack(spacing: 12) {
                // Bottom-left: Play/Pause + Stacked Timecode + Volume
                Button {
                    registerPointerActivity()
                    viewModel.togglePlayPause()
                } label: {
                    Image(systemName: viewModel.isCurrentlyPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 28)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(viewModel.isCurrentlyPlaying ? "暂停" : "播放")
                .help(viewModel.isCurrentlyPlaying ? "暂停 (Space)" : "播放 (Space)")

                PlayerTimecodeStackView(viewModel: viewModel, dragRatio: dragRatio)

                // Compact Volume Control
                HStack(spacing: 4) {
                    Button {
                        registerPointerActivity()
                        viewModel.toggleMute()
                    } label: {
                        Image(systemName: volumeIconName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(width: 24, height: 24)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(viewModel.isMuted ? "取消静音" : "静音")

                    Slider(
                        value: Binding(
                            get: { viewModel.isMuted ? 0 : Double(viewModel.currentVolume) },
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
                    .accessibilityLabel("音量")
                }

                Spacer(minLength: 8)

                // Bottom-right: High-Energy Curve Toggle, Codec, Speed, Quality, Fullscreen
                if !viewModel.highEnergyCurve.isEmpty {
                    Button {
                        registerPointerActivity()
                        viewModel.showHighEnergyCurve.toggle()
                    } label: {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(viewModel.showHighEnergyCurve ? Color.biliThemeAccent : .white.opacity(0.68))
                            .frame(width: 28, height: 26)
                            .symbolEffect(.bounce, value: reduceMotion ? false : viewModel.showHighEnergyCurve)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(viewModel.showHighEnergyCurve ? "隐藏高能进度条" : "显示高能进度条")
                    .help(viewModel.showHighEnergyCurve ? "隐藏高能进度条" : "显示高能进度条")
                }

                // Codec Menu
                Menu {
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
                } label: {
                    Text(shortCodecLabel)
                        .biliFont(.controlLabel)
                        .foregroundStyle(.white.opacity(0.94))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("切换解码格式")
                .help("切换解码格式")

                // Playback Speed
                Menu {
                    ForEach(
                        viewModel.settings.customSpeedPresets.isEmpty
                            ? AppSettings.supportedRates
                            : viewModel.settings.customSpeedPresets,
                        id: \.self
                    ) { rate in
                        Button {
                            viewModel.setPlaybackRate(rate)
                        } label: {
                            let label = formatRate(rate)
                            if abs(rate - viewModel.playbackRate) < 0.01 {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                } label: {
                    Text(formatRate(viewModel.playbackRate))
                        .biliFont(.controlLabel)
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.94))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("播放倍速")
                .help("播放倍速")

                // Quality
                Menu {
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
                } label: {
                    Text(shortQualityLabel)
                        .biliFont(.controlLabel)
                        .foregroundStyle(.white.opacity(0.96))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(viewModel.qualityOptions.isEmpty)
                .accessibilityLabel("选择清晰度")
                .help("选择清晰度")

                // Aspect Mode Menu (PiliPlus-aligned 5 modes: contain/cover/fill/16:9/4:3)
                Menu {
                    ForEach(VideoAspectMode.allCases) { mode in
                        Button {
                            registerPointerActivity()
                            viewModel.selectVideoAspectMode(mode)
                        } label: {
                            if mode == viewModel.videoAspectMode {
                                Label(mode.displayName, systemImage: "checkmark")
                            } else {
                                Text(mode.displayName)
                            }
                        }
                    }
                } label: {
                    Text(viewModel.videoAspectMode.shortLabel)
                        .biliFont(.controlLabel)
                        .foregroundStyle(viewModel.videoAspectMode == .contain ? .white.opacity(0.92) : Color.biliThemeAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("切换画面比例")
                .help("画面比例：\(viewModel.videoAspectMode.displayName)")

                // Fullscreen (click: native macOS fullscreen like PiliPlus; right-click: in-app window fullscreen)
                Button {
                    registerPointerActivity()
                    if let onToggleFullscreen {
                        onToggleFullscreen()
                    } else {
                        NSApp.keyWindow?.toggleFullScreen(nil)
                    }
                } label: {
                    Image(systemName: isPlayerFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .frame(width: 28, height: 26)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        onToggleFullscreen?()
                    } label: {
                        Label(isPlayerFullscreen ? "退出全屏 (Esc / F)" : "原生全屏播放 (F)", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    if let onToggleInAppFullscreen {
                        Button {
                            onToggleInAppFullscreen()
                        } label: {
                            Label("窗口内全屏 / 网页全屏 (Shift+F)", systemImage: "macwindow")
                        }
                    }
                }
                .accessibilityLabel(isPlayerFullscreen ? "退出全屏" : "全屏播放")
                .help(isPlayerFullscreen ? "退出全屏 (Esc / F) · Shift+F 切换窗口内全屏" : "全屏播放 (F) · Shift+F 或右键切换窗口内全屏")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 9)
        .biliGlass(.clear, in: RoundedRectangle(cornerRadius: BiliRadius.panel, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var shortCodecLabel: String {
        switch viewModel.selectedCodec {
        case .auto: return "自动"
        case .avc: return "AVC"
        case .hevc: return "HEVC"
        case .av1: return "AV1"
        }
    }

    private var shortQualityLabel: String {
        guard let full = viewModel.qualityOptions.first(where: { $0.qn == viewModel.selectedQuality })?.label else {
            return "画质"
        }
        return full.components(separatedBy: " ").first ?? full
    }

    private var volumeIconName: String {
        if viewModel.isMuted || viewModel.currentVolume <= 0.01 {
            return "speaker.slash.fill"
        }
        if viewModel.currentVolume < 0.5 {
            return "speaker.wave.1.fill"
        }
        return "speaker.wave.2.fill"
    }

    private func formatRate(_ rate: Float) -> String {
        if rate == floor(rate) {
            return String(format: "%.1fX", rate)
        }
        return String(format: "%gX", rate)
    }
}
