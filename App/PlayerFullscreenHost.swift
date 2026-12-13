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
        .environment(fullscreenState)
    }
}

private struct FullscreenLiveAVPlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = false
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player = nil
    }
}

/// Root SwiftUI view hosted inside the dedicated fullscreen `NSWindow` for live rooms.
private struct FullscreenLivePlayerRootView: View {
    let player: AVPlayer
    let fullscreenState: PlayerFullscreenState

    var body: some View {
        ZStack(alignment: .topLeading) {
            FullscreenLiveAVPlayerRepresentable(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .onTapGesture(count: 2) {
                    fullscreenState.exitFullscreen()
                }

            Button {
                fullscreenState.exitFullscreen()
            } label: {
                Label("退出全屏", systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .biliGlass(.clear, in: Capsule(), dimming: 0.22)
            }
            .buttonStyle(.plain)
            .padding(16)
            .help("退出全屏 (Esc / F)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea(.all)
        .environment(\.colorScheme, .dark)
        .environment(fullscreenState)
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

    func enterLiveFullscreen(for player: AVPlayer, inAppOnly: Bool = false) {
        guard !isTransitioning else { return }
        if isActive(for: player) && isInAppOnly == inAppOnly {
            return
        }
        PlayerFullscreenWindowController.shared.presentLive(
            player: player,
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

    func toggleLiveFullscreen(for player: AVPlayer, inAppOnly: Bool = false) {
        guard !isTransitioning else { return }
        if isActive(for: player) {
            if inAppOnly != isInAppOnly {
                PlayerFullscreenWindowController.shared.switchLiveMode(
                    player: player,
                    state: self,
                    inAppOnly: inAppOnly
                )
            } else {
                exitFullscreen()
            }
        } else {
            enterLiveFullscreen(for: player, inAppOnly: inAppOnly)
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
            livePlayer: nil,
            state: state,
            inAppOnly: inAppOnly
        ) {
            AnyView(FullscreenPlayerRootView(viewModel: viewModel, fullscreenState: state))
        }
    }

    func presentLive(player: AVPlayer, state: PlayerFullscreenState, inAppOnly: Bool) {
        presentContent(
            viewModel: nil,
            livePlayer: player,
            state: state,
            inAppOnly: inAppOnly
        ) {
            AnyView(FullscreenLivePlayerRootView(player: player, fullscreenState: state))
        }
    }

    private func presentContent(
        viewModel: VideoDetailViewModel?,
        livePlayer: AVPlayer?,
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
        activeLivePlayer = livePlayer
        isBorderlessMode = inAppOnly
        pendingModeSwitchInAppOnly = nil

        // Detach inline player stage in main window first so AVPlayer / MPV hands off cleanly
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            state.activeViewModel = viewModel
            state.activeLivePlayer = livePlayer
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
            window.collectionBehavior = [.fullScreenPrimary, .managed]
            window.standardWindowButton(.closeButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
        }

        window.backgroundColor = .black
        window.isOpaque = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.onEscape = { [weak self] in
            self?.dismiss()
        }

        let hostingView = NSHostingView(rootView: rootViewBuilder())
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

    func switchLiveMode(player: AVPlayer, state: PlayerFullscreenState, inAppOnly: Bool) {
        if isBorderlessMode {
            cleanupImmediately(restoreHostFocus: false)
            presentLive(player: player, state: state, inAppOnly: inAppOnly)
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

    func windowWillEnterFullScreen(_ notification: Notification) {
        activeState?.isTransitioning = true
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        transitionSafetyTask?.cancel()
        transitionSafetyTask = nil
        activeState?.isTransitioning = false
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        activeState?.isTransitioning = true
        NSCursor.unhide()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        let nextMode = pendingModeSwitchInAppOnly
        let savedVM = activeViewModel
        let savedLive = activeLivePlayer
        let savedState = activeState
        pendingModeSwitchInAppOnly = nil

        cleanupImmediately(restoreHostFocus: nextMode == nil)

        if let nextMode, let savedState {
            if let savedVM {
                present(viewModel: savedVM, state: savedState, inAppOnly: nextMode)
            } else if let savedLive {
                presentLive(player: savedLive, state: savedState, inAppOnly: nextMode)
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
                state.activeLivePlayer = nil
            }
        }

        activeViewModel = nil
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

            if let live = self.activeLivePlayer {
                switch event.keyCode {
                case 53: // Esc
                    self.dismiss()
                    return nil
                case 3: // F / Shift+F
                    if flags.contains(.shift), let state = self.activeState {
                        self.switchLiveMode(player: live, state: state, inAppOnly: !self.isBorderlessMode)
                    } else {
                        self.dismiss()
                    }
                    return nil
                case 49: // Space
                    if live.timeControlStatus == .playing {
                        live.pause()
                    } else {
                        live.play()
                    }
                    return nil
                case 126: // Up
                    let next = min(1, live.volume + 0.05)
                    live.volume = next
                    if next > 0 { live.isMuted = false }
                    return nil
                case 125: // Down
                    live.volume = max(0, live.volume - 0.05)
                    return nil
                case 46: // M
                    live.isMuted.toggle()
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

/// Applies a 16:9 aspect ratio only when NOT in player fullscreen.
struct PlayerAspectRatioModifier: ViewModifier {
    let isFullscreen: Bool
    var ratio: CGFloat = 16 / 9

    func body(content: Content) -> some View {
        if isFullscreen {
            content
        } else {
            Color.black
                .aspectRatio(ratio, contentMode: .fit)
                .overlay {
                    content
                }
                .clipped()
        }
    }
}
