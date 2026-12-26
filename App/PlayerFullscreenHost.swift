import AVFoundation
import AVKit
import AppKit
import Observation
import SwiftUI
import BiliDesign

/// Dedicated borderless/native-fullscreen NSWindow subclass modeled after Apple's official
/// AVPlayerView / QuickTime fullscreen presentation architecture:
/// Fullscreen playback runs in its own isolated, pure-black `NSWindow` (hosting ONLY the live
/// `VideoPlayerStageView` or live `AVPlayerView` with zero `NavigationSplitView`,
/// `NavigationStack`, `Inspector`, or `Toolbar`), leaving the main app window 100% untouched
/// during Space transitions.
private final class FullscreenPlayerNSWindow: NSWindow {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// Root SwiftUI view hosted inside the dedicated fullscreen `NSWindow` for VOD / PGC playback.
private struct FullscreenPlayerRootView: View {
    let viewModel: VideoDetailViewModel
    let fullscreenState: PlayerFullscreenState

    var body: some View {
        VideoPlayerStageView(
            viewModel: viewModel,
            isPlayerFullscreen: true,
            onToggleFullscreen: {
                fullscreenState.toggleFullscreen(for: viewModel, inAppOnly: false)
            },
            onToggleInAppFullscreen: {
                fullscreenState.toggleFullscreen(for: viewModel, inAppOnly: true)
            },
            onGoHome: nil
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea(.all)
        .biliToastHost(center: viewModel.toastCenter)
        .modifier(VideoPlayerModalSheetsModifier(viewModel: viewModel, isFullscreenHost: true))
        .environment(\.colorScheme, .dark)
        .environment(fullscreenState)
    }
}

/// Root SwiftUI view hosted inside the dedicated fullscreen `NSWindow` for live rooms.
private struct FullscreenLivePlayerRootView: View {
    let viewModel: LiveRoomDetailViewModel
    let fullscreenState: PlayerFullscreenState

    @AppStorage("bilimac.pref.liveFullscreenSCScale") private var scScale: Double = 1.0
    @AppStorage("bilimac.pref.liveFullscreenSCOpacity") private var scOpacity: Double = 0.9
    @AppStorage("bilimac.pref.liveDanmakuEnabled") private var isLiveDanmakuEnabled: Bool = true
    @AppStorage("bilimac.pref.liveDanmakuOpacity") private var liveDanmakuOpacity: Double = 0.9
    @AppStorage("bilimac.pref.liveDanmakuFontScale") private var liveDanmakuFontScale: Double = 1.0
    @AppStorage("bilimac.pref.liveDanmakuArea") private var liveDanmakuArea: Double = 0.75

    @State private var isPointerActive = true
    @State private var hideTask: Task<Void, Never>?

    private var shouldShowControls: Bool {
        isPointerActive || !viewModel.isPlaying
    }

    var body: some View {
        ZStack {
            Color.black

            LiveAVPlayerRepresentable(
                player: viewModel.player,
                videoGravity: viewModel.videoFitMode.videoGravity,
                pipController: viewModel.pipController
            )
            .allowsHitTesting(false)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    fullscreenState.exitFullscreen()
                }
                .onTapGesture(count: 1) {
                    viewModel.togglePlayPause()
                    registerActivity()
                }

            PlayerMouseTrackingView(
                onActivity: { registerActivity() },
                onExit: { scheduleAutoHide(delay: 0.6) }
            )

            if viewModel.isAudioOnlyMode {
                ZStack {
                    Color.black.opacity(0.86)
                    VStack(spacing: 14) {
                        BiliAvatarView(urlString: viewModel.displayFace, size: 78)
                            .overlay(Circle().strokeBorder(.white.opacity(0.24), lineWidth: 1.5))
                        Text("纯音频模式")
                            .biliFont(.sectionTitle)
                            .foregroundStyle(.white)
                        Text(viewModel.displayUname)
                            .biliFont(.meta)
                            .foregroundStyle(.white.opacity(0.76))
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                    .biliGlass(.clear, in: RoundedRectangle(cornerRadius: 20, style: .continuous), dimming: 0.25)
                }
                .allowsHitTesting(false)
            }

            LiveOnScreenDanmakuOverlay(
                controller: viewModel.screenDanmakuController,
                isEnabled: isLiveDanmakuEnabled && !viewModel.isAudioOnlyMode,
                opacity: liveDanmakuOpacity,
                fontScale: liveDanmakuFontScale,
                areaRatio: liveDanmakuArea,
                topInset: shouldShowControls ? 58 : 16
            )

            if !viewModel.superChats.isEmpty {
                LiveFullscreenSuperChatOverlay(
                    superChats: viewModel.superChats,
                    scale: scScale,
                    opacity: scOpacity
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 18)
                .padding(.bottom, shouldShowControls ? 76 : 20)
            }
        }
        .overlay {
            VStack(spacing: 0) {
                if shouldShowControls {
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(viewModel.isLive ? Color.green : Color.secondary)
                                .frame(width: 7, height: 7)
                            Text(viewModel.displayTitle)
                                .biliFont(.controlLabel)
                                .fontWeight(.semibold)
                                .foregroundStyle(.white.opacity(0.95))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .biliGlass(.clear, in: Capsule())

                        Spacer(minLength: 8)

                        Button {
                            fullscreenState.exitFullscreen()
                        } label: {
                            Label("退出全屏", systemImage: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .contentShape(Capsule())
                                .biliGlass(.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("退出全屏 (Esc / F)")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                    .padding(.bottom, 20)
                    .background(
                        LinearGradient(
                            colors: [Color.black.opacity(0.5), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)
                    )
                    .transition(.opacity)
                }

                Spacer(minLength: 0)

                if shouldShowControls {
                    HStack(spacing: 12) {
                        Button {
                            registerActivity()
                            viewModel.togglePlayPause()
                        } label: {
                            Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            registerActivity()
                            viewModel.triggerReloadStream()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .frame(width: 28, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 4) {
                            Button {
                                registerActivity()
                                viewModel.toggleMute()
                            } label: {
                                Image(systemName: viewModel.isMuted || viewModel.volume <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Slider(
                                value: Binding(
                                    get: { Double(viewModel.isMuted ? 0 : viewModel.volume) },
                                    set: {
                                        registerActivity()
                                        viewModel.setVolume(Float($0))
                                    }
                                ),
                                in: 0...1
                            )
                            .controlSize(.mini)
                            .frame(width: 72)
                            .tint(.white)
                        }

                        Spacer(minLength: 8)

                        Button {
                            registerActivity()
                            viewModel.toggleAudioOnlyMode()
                        } label: {
                            Image(systemName: viewModel.isAudioOnlyMode ? "headphones.circle.fill" : "headphones")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(viewModel.isAudioOnlyMode ? Color.biliThemeAccent : .white.opacity(0.86))
                                .frame(width: 28, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(viewModel.isAudioOnlyMode ? "切回视频画面" : "切换纯音频模式")

                        Button {
                            registerActivity()
                            isLiveDanmakuEnabled.toggle()
                        } label: {
                            Image(systemName: isLiveDanmakuEnabled ? "captions.bubble.fill" : "captions.bubble")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(isLiveDanmakuEnabled ? Color.biliThemeAccent : .white.opacity(0.72))
                                .frame(width: 28, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("切换弹幕 (D)")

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
                                .foregroundStyle(.white.opacity(0.94))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .contentShape(Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .tint(.white)
                        .fixedSize()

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
                        }

                        Button {
                            fullscreenState.exitFullscreen()
                        } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.95))
                                .frame(width: 28, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .biliGlass(.clear, in: RoundedRectangle(cornerRadius: BiliRadius.panel, style: .continuous))
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: shouldShowControls)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea(.all)
        .biliToastHost(center: viewModel.toastCenter)
        .environment(\.colorScheme, .dark)
        .environment(fullscreenState)
        .onAppear {
            registerActivity()
        }
        .onDisappear {
            hideTask?.cancel()
        }
    }

    private func registerActivity() {
        if !isPointerActive { isPointerActive = true }
        scheduleAutoHide(delay: 2.8)
    }

    private func scheduleAutoHide(delay: TimeInterval) {
        hideTask?.cancel()
        guard viewModel.isPlaying else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            isPointerActive = false
        }
    }
}

/// App-wide player fullscreen state backed by `PlayerFullscreenWindowController`.
@MainActor
@Observable
final class PlayerFullscreenState {
    fileprivate(set) var isPlayerFullscreen: Bool = false
    fileprivate(set) var isInAppOnly: Bool = false
    /// Active while a native macOS Space fullscreen transition is in progress.
    /// Read by `VideoPlayerStageView` and `LiquidGlassPlayerOverlay` to suspend heavy
    /// Liquid Glass shaders and 60fps danmaku Canvas redraws during the Space zoom.
    fileprivate(set) var isTransitioning: Bool = false
    fileprivate weak var activeViewModel: VideoDetailViewModel?
    fileprivate weak var activeLiveViewModel: LiveRoomDetailViewModel?
    fileprivate weak var activeLivePlayer: AVPlayer?

    func isActive(for viewModel: VideoDetailViewModel) -> Bool {
        isPlayerFullscreen && activeViewModel === viewModel
    }

    func isActive(for livePlayer: AVPlayer) -> Bool {
        isPlayerFullscreen && activeLivePlayer === livePlayer
    }

    func enterFullscreen(for viewModel: VideoDetailViewModel, inAppOnly: Bool = false) {
        guard !isTransitioning else { return }
        if isActive(for: viewModel) && isInAppOnly == inAppOnly {
            return
        }
        PlayerFullscreenWindowController.shared.present(
            viewModel: viewModel,
            state: self,
            inAppOnly: inAppOnly
        )
    }

    func enterLiveFullscreen(for viewModel: LiveRoomDetailViewModel, inAppOnly: Bool = false) {
        guard !isTransitioning else { return }
        if isActive(for: viewModel.player) && isInAppOnly == inAppOnly {
            return
        }
        PlayerFullscreenWindowController.shared.presentLive(
            viewModel: viewModel,
            state: self,
            inAppOnly: inAppOnly
        )
    }

    func exitFullscreen() {
        guard isPlayerFullscreen, !isTransitioning else { return }
        PlayerFullscreenWindowController.shared.dismiss()
    }

    func toggleFullscreen(for viewModel: VideoDetailViewModel, inAppOnly: Bool = false) {
        guard !isTransitioning else { return }
        if isActive(for: viewModel) {
            if inAppOnly != isInAppOnly {
                PlayerFullscreenWindowController.shared.switchMode(
                    viewModel: viewModel,
                    state: self,
                    inAppOnly: inAppOnly
                )
            } else {
                exitFullscreen()
            }
        } else {
            enterFullscreen(for: viewModel, inAppOnly: inAppOnly)
        }
    }

    func toggleLiveFullscreen(for viewModel: LiveRoomDetailViewModel, inAppOnly: Bool = false) {
        guard !isTransitioning else { return }
        if isActive(for: viewModel.player) {
            if inAppOnly != isInAppOnly {
                PlayerFullscreenWindowController.shared.switchLiveMode(
                    viewModel: viewModel,
                    state: self,
                    inAppOnly: inAppOnly
                )
            } else {
                exitFullscreen()
            }
        } else {
            enterLiveFullscreen(for: viewModel, inAppOnly: inAppOnly)
        }
    }
}

/// Manages the dedicated fullscreen presentation `NSWindow` so entering/exiting fullscreen
/// never mutates the main `NavigationSplitView` / `Inspector` / `Toolbar` window.
@MainActor
final class PlayerFullscreenWindowController: NSObject, NSWindowDelegate {
    static let shared = PlayerFullscreenWindowController()

    private var fullscreenWindow: FullscreenPlayerNSWindow?
    private weak var hostWindow: NSWindow?
    private weak var activeState: PlayerFullscreenState?
    private weak var activeViewModel: VideoDetailViewModel?
    private weak var activeLiveViewModel: LiveRoomDetailViewModel?
    private weak var activeLivePlayer: AVPlayer?
    private var keyMonitor: Any?
    private var transitionSafetyTask: Task<Void, Never>?
    private var isBorderlessMode = false
    private var savedPresentationOptions: NSApplication.PresentationOptions?
    private var pendingModeSwitchInAppOnly: Bool?

    private override init() {
        super.init()
    }

    func present(viewModel: VideoDetailViewModel, state: PlayerFullscreenState, inAppOnly: Bool) {
        presentContent(
            viewModel: viewModel,
            liveViewModel: nil,
            state: state,
            inAppOnly: inAppOnly
        ) {
            AnyView(FullscreenPlayerRootView(viewModel: viewModel, fullscreenState: state))
        }
    }

    func presentLive(viewModel: LiveRoomDetailViewModel, state: PlayerFullscreenState, inAppOnly: Bool) {
        presentContent(
            viewModel: nil,
            liveViewModel: viewModel,
            state: state,
            inAppOnly: inAppOnly
        ) {
            AnyView(FullscreenLivePlayerRootView(viewModel: viewModel, fullscreenState: state))
        }
    }

    private func presentContent(
        viewModel: VideoDetailViewModel?,
        liveViewModel: LiveRoomDetailViewModel?,
        state: PlayerFullscreenState,
        inAppOnly: Bool,
        rootViewBuilder: () -> AnyView
    ) {
        if fullscreenWindow != nil {
            cleanupImmediately(restoreHostFocus: false)
        }

        let currentKey = NSApp.keyWindow
        if let currentKey, currentKey !== fullscreenWindow {
            hostWindow = currentKey
        }

        activeState = state
        activeViewModel = viewModel
        activeLiveViewModel = liveViewModel
        activeLivePlayer = liveViewModel?.player
        isBorderlessMode = inAppOnly
        pendingModeSwitchInAppOnly = nil

        // Detach inline player stage in main window first so AVPlayer / MPV hands off cleanly
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            state.activeViewModel = viewModel
            state.activeLiveViewModel = liveViewModel
            state.activeLivePlayer = liveViewModel?.player
            state.isInAppOnly = inAppOnly
            state.isTransitioning = !inAppOnly
            state.isPlayerFullscreen = true
        }

        let targetScreen = hostWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = targetScreen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let window: FullscreenPlayerNSWindow
        if inAppOnly {
            window = FullscreenPlayerNSWindow(
                contentRect: screenFrame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: targetScreen
            )
            window.level = .normal
            window.collectionBehavior = [.managed, .moveToActiveSpace]
            savedPresentationOptions = NSApp.presentationOptions
            NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
        } else {
            let initialFrame = hostWindow?.frame ?? NSRect(
                x: screenFrame.midX - 640,
                y: screenFrame.midY - 360,
                width: 1280,
                height: 720
            )
            window = FullscreenPlayerNSWindow(
                contentRect: initialFrame,
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false,
                screen: targetScreen
            )
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.collectionBehavior = [.fullScreenPrimary, .managed]
            window.standardWindowButton(.closeButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
        }

        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.isOpaque = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.onEscape = { [weak self] in
            self?.dismiss()
        }

        let hostingView = NSHostingView(rootView: rootViewBuilder())
        hostingView.safeAreaRegions = []
        hostingView.frame = window.contentView?.bounds ?? screenFrame
        hostingView.autoresizingMask = [.width, .height]
        window.contentView = hostingView

        fullscreenWindow = window
        installKeyMonitor()

        window.makeKeyAndOrderFront(nil)

        if !inAppOnly {
            armTransitionSafetyReset()
            CATransaction.flush()
            DispatchQueue.main.async { [weak window] in
                guard let window, !window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
            }
        }
    }

    func switchMode(viewModel: VideoDetailViewModel, state: PlayerFullscreenState, inAppOnly: Bool) {
        if isBorderlessMode {
            cleanupImmediately(restoreHostFocus: false)
            present(viewModel: viewModel, state: state, inAppOnly: inAppOnly)
        } else {
            pendingModeSwitchInAppOnly = inAppOnly
            dismiss()
        }
    }

    func switchLiveMode(viewModel: LiveRoomDetailViewModel, state: PlayerFullscreenState, inAppOnly: Bool) {
        if isBorderlessMode {
            cleanupImmediately(restoreHostFocus: false)
            presentLive(viewModel: viewModel, state: state, inAppOnly: inAppOnly)
        } else {
            pendingModeSwitchInAppOnly = inAppOnly
            dismiss()
        }
    }

    func dismiss() {
        guard let window = fullscreenWindow else {
            cleanupImmediately(restoreHostFocus: true)
            return
        }

        NSCursor.unhide()

        if !isBorderlessMode && window.styleMask.contains(.fullScreen) {
            if let state = activeState {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) {
                    state.isTransitioning = true
                }
            }
            armTransitionSafetyReset()
            CATransaction.flush()
            DispatchQueue.main.async { [weak window] in
                guard let window, window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
            }
        } else {
            cleanupImmediately(restoreHostFocus: true)
        }
    }

    // MARK: - NSWindowDelegate

    func window(
        _ window: NSWindow,
        willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = []
    ) -> NSApplication.PresentationOptions {
        [.fullScreen, .autoHideDock, .autoHideMenuBar]
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        activeState?.isTransitioning = true
        if let window = notification.object as? NSWindow {
            suppressFullscreenTitlebarChrome(for: window)
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        transitionSafetyTask?.cancel()
        transitionSafetyTask = nil
        activeState?.isTransitioning = false
        activeViewModel?.mpvEngine.requestRedraw()
        if let window = notification.object as? NSWindow {
            suppressFullscreenTitlebarChrome(for: window)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak window] in
                guard let self, let window, window === self.fullscreenWindow else { return }
                self.suppressFullscreenTitlebarChrome(for: window)
                self.activeViewModel?.mpvEngine.requestRedraw()
            }
        }
    }

    func windowDidResize(_ notification: Notification) {
        if let window = notification.object as? NSWindow,
           window === fullscreenWindow,
           window.styleMask.contains(.fullScreen) {
            suppressFullscreenTitlebarChrome(for: window)
        }
    }

    /// Hides macOS's auxiliary fullscreen titlebar reveal window (`NSToolbarFullScreenWindow`)
    /// and titlebar container so moving the cursor to the top menu bar never drops down an empty
    /// black/white strip over the fullscreen video.
    private func suppressFullscreenTitlebarChrome(for window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none

        for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(buttonType)?.isHidden = true
        }

        if let closeButton = window.standardWindowButton(.closeButton) {
            if let titlebarView = closeButton.superview {
                titlebarView.isHidden = true
                titlebarView.alphaValue = 0
                if let containerView = titlebarView.superview {
                    containerView.isHidden = true
                    containerView.alphaValue = 0
                }
            }
            if let auxWindow = closeButton.window, auxWindow !== window {
                hideAuxiliaryTitlebarWindow(auxWindow)
            }
        }

        guard window.styleMask.contains(.fullScreen) else { return }
        for candidate in NSApp.windows where candidate !== window && candidate.isOnActiveSpace {
            let className = NSStringFromClass(type(of: candidate))
            if className.contains("NSToolbarFullScreenWindow"),
               candidate.screen == window.screen {
                hideAuxiliaryTitlebarWindow(candidate)
            }
        }
    }

    private func hideAuxiliaryTitlebarWindow(_ auxWindow: NSWindow) {
        auxWindow.backgroundColor = .clear
        auxWindow.isOpaque = false
        auxWindow.hasShadow = false
        auxWindow.alphaValue = 0
        auxWindow.ignoresMouseEvents = true
        if let contentView = auxWindow.contentView {
            contentView.isHidden = true
            contentView.alphaValue = 0
            for subview in contentView.subviews {
                subview.isHidden = true
                subview.alphaValue = 0
            }
        }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        activeState?.isTransitioning = true
        NSCursor.unhide()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        let nextMode = pendingModeSwitchInAppOnly
        let savedVM = activeViewModel
        let savedLiveVM = activeLiveViewModel
        let savedState = activeState
        pendingModeSwitchInAppOnly = nil

        cleanupImmediately(restoreHostFocus: nextMode == nil)

        if let nextMode, let savedState {
            if let savedVM {
                present(viewModel: savedVM, state: savedState, inAppOnly: nextMode)
            } else if let savedLiveVM {
                presentLive(viewModel: savedLiveVM, state: savedState, inAppOnly: nextMode)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        cleanupImmediately(restoreHostFocus: true)
    }

    // MARK: - Teardown & Key Monitor

    private func cleanupImmediately(restoreHostFocus: Bool) {
        transitionSafetyTask?.cancel()
        transitionSafetyTask = nil
        removeKeyMonitor()
        NSCursor.unhide()

        if let savedOptions = savedPresentationOptions {
            NSApp.presentationOptions = savedOptions
            savedPresentationOptions = nil
        }

        if let window = fullscreenWindow {
            window.delegate = nil
            window.onEscape = nil
            window.alphaValue = 0
            window.orderOut(nil)
            window.contentView = nil
            fullscreenWindow = nil
        }

        if let state = activeState {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                state.isPlayerFullscreen = false
                state.isInAppOnly = false
                state.isTransitioning = false
                state.activeViewModel = nil
                state.activeLiveViewModel = nil
                state.activeLivePlayer = nil
            }
        }

        activeViewModel = nil
        activeLiveViewModel = nil
        activeLivePlayer = nil
        activeState = nil
        isBorderlessMode = false

        if restoreHostFocus {
            hostWindow?.makeKeyAndOrderFront(nil)
        }
    }

    private func armTransitionSafetyReset() {
        transitionSafetyTask?.cancel()
        transitionSafetyTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            if self.activeState?.isTransitioning == true {
                self.activeState?.isTransitioning = false
            }
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let fsWindow = self.fullscreenWindow, event.window === fsWindow else {
                return event
            }
            if let firstResponder = fsWindow.firstResponder, firstResponder is NSTextView {
                return event
            }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
                return event
            }

            if let liveVM = self.activeLiveViewModel {
                switch event.keyCode {
                case 53: // Esc
                    self.dismiss()
                    return nil
                case 3: // F / Shift+F
                    if flags.contains(.shift), let state = self.activeState {
                        self.switchLiveMode(viewModel: liveVM, state: state, inAppOnly: !self.isBorderlessMode)
                    } else {
                        self.dismiss()
                    }
                    return nil
                case 49: // Space
                    liveVM.togglePlayPause()
                    return nil
                case 126: // Up
                    liveVM.setVolume(liveVM.volume + 0.05)
                    return nil
                case 125: // Down
                    liveVM.setVolume(liveVM.volume - 0.05)
                    return nil
                case 46: // M
                    liveVM.toggleMute()
                    return nil
                case 2: // D
                    let current = UserDefaults.standard.object(forKey: "bilimac.pref.liveDanmakuEnabled") as? Bool ?? true
                    UserDefaults.standard.set(!current, forKey: "bilimac.pref.liveDanmakuEnabled")
                    liveVM.toastCenter.show(!current ? "已开启直播弹幕" : "已关闭直播弹幕", systemImage: !current ? "captions.bubble.fill" : "captions.bubble")
                    return nil
                default:
                    return event
                }
            }

            guard let vm = self.activeViewModel else { return event }

            switch event.keyCode {
            case 53: // Esc
                self.dismiss()
                return nil
            case 3: // F / Shift+F
                if flags.contains(.shift), let state = self.activeState {
                    self.switchMode(viewModel: vm, state: state, inAppOnly: !self.isBorderlessMode)
                } else {
                    self.dismiss()
                }
                return nil
            case 49: // Space
                vm.togglePlayPause()
                return nil
            case 123: // Left Arrow
                Task { await vm.seekRelative(by: -5) }
                return nil
            case 124: // Right Arrow
                Task { await vm.seekRelative(by: 5) }
                return nil
            case 126: // Up Arrow
                vm.adjustVolume(by: 0.05)
                return nil
            case 125: // Down Arrow
                vm.adjustVolume(by: -0.05)
                return nil
            case 46: // M
                vm.toggleMute()
                return nil
            case 2: // D
                vm.toggleDanmaku()
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
