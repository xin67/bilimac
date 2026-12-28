import AppKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign
import BiliMedia
import BiliWire


struct PlaylistQueueRoute: Hashable, Sendable {
    let title: String
    let items: [VideoCardItem]
    let startIndex: Int

    init(title: String, items: [VideoCardItem], startIndex: Int = 0) {
        self.title = title
        self.items = items
        self.startIndex = min(max(0, startIndex), max(0, items.count - 1))
    }
}

private struct PlaylistPlayerView: View {
    let route: PlaylistQueueRoute
    let client: BiliClient
    let settings: AppSettings

    @State private var queueItems: [VideoCardItem]
    @State private var currentIndex: Int
    @State private var isShowingQueuePopover = false

    init(route: PlaylistQueueRoute, client: BiliClient, settings: AppSettings) {
        self.route = route
        self.client = client
        self.settings = settings
        _queueItems = State(initialValue: route.items)
        _currentIndex = State(initialValue: route.startIndex)
    }

    private func moveQueueItemUp(at index: Int) {
        guard index > 0, queueItems.indices.contains(index) else { return }
        queueItems.swapAt(index, index - 1)
        if currentIndex == index {
            currentIndex = index - 1
        } else if currentIndex == index - 1 {
            currentIndex = index
        }
    }

    private func moveQueueItemDown(at index: Int) {
        guard index + 1 < queueItems.count, queueItems.indices.contains(index) else { return }
        queueItems.swapAt(index, index + 1)
        if currentIndex == index {
            currentIndex = index + 1
        } else if currentIndex == index + 1 {
            currentIndex = index
        }
    }

    private func removeQueueItem(at index: Int) {
        guard queueItems.indices.contains(index) else { return }
        queueItems.remove(at: index)
        if queueItems.isEmpty {
            currentIndex = 0
        } else if index < currentIndex {
            currentIndex = max(0, currentIndex - 1)
        } else if currentIndex >= queueItems.count {
            currentIndex = queueItems.count - 1
        }
    }

    var body: some View {
        if queueItems.indices.contains(currentIndex) {
            let currentItem = queueItems[currentIndex]
            VideoDetailView(
                item: currentItem,
                client: client,
                settings: settings,
                onPlaybackEndedNext: {
                    if currentIndex + 1 < queueItems.count {
                        currentIndex += 1
                    }
                }
            )
            .id(currentItem.id)
            .biliSafeAreaBar(edge: .top) {
                Group {
                BiliGlassGroup(spacing: 10) {
                    HStack(spacing: BiliSpacing.sm) {
                        HStack(spacing: BiliSpacing.sm) {
                            Label(route.title, systemImage: "list.bullet.rectangle")
                                .biliFont(.controlLabel)
                                .fontWeight(.semibold)
                                .lineLimit(1)

                            Text("\(currentIndex + 1) / \(queueItems.count)")
                                .biliFont(.metric)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(BiliPalette.subtleFill, in: Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .biliGlass(.regular, in: Capsule())

                        Spacer(minLength: 8)

                        HStack(spacing: 6) {
                            Button {
                                if currentIndex > 0 { currentIndex -= 1 }
                            } label: {
                                Label("上一个", systemImage: "backward.end.fill")
                                    .biliFont(.controlLabel)
                            }
                            .biliGlassButton()
                            .controlSize(.small)
                            .disabled(currentIndex <= 0)
                            .accessibilityLabel("上一个视频")

                            Button {
                                if currentIndex + 1 < queueItems.count { currentIndex += 1 }
                            } label: {
                                Label("下一个", systemImage: "forward.end.fill")
                                    .biliFont(.controlLabel)
                            }
                            .biliGlassButton()
                            .controlSize(.small)
                            .disabled(currentIndex + 1 >= queueItems.count)
                            .accessibilityLabel("下一个视频")

                            Button {
                                isShowingQueuePopover.toggle()
                            } label: {
                                Label("播放列表", systemImage: "list.number")
                                    .biliFont(.controlLabel)
                            }
                            .biliGlassButton()
                            .controlSize(.small)
                            .accessibilityLabel("打开播放列表")
                            .popover(isPresented: $isShowingQueuePopover) {
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: 4) {
                                        ForEach(Array(queueItems.enumerated()), id: \.element.id) { idx, item in
                                            HStack(spacing: 6) {
                                                Button {
                                                    currentIndex = idx
                                                    isShowingQueuePopover = false
                                                } label: {
                                                    HStack(spacing: BiliSpacing.sm) {
                                                        Text("\(idx + 1)")
                                                            .biliFont(.metric)
                                                            .foregroundStyle(idx == currentIndex ? Color.biliThemeAccent : Color.secondary)
                                                            .frame(width: 24, alignment: .trailing)
                                                        Text(item.title)
                                                            .biliFont(.rowTitle)
                                                            .fontWeight(idx == currentIndex ? .semibold : .regular)
                                                            .foregroundStyle(idx == currentIndex ? Color.biliThemeAccent : Color.primary)
                                                            .lineLimit(1)
                                                        Spacer(minLength: 4)
                                                    }
                                                }
                                                .buttonStyle(.plain)

                                                HStack(spacing: 2) {
                                                    Button {
                                                        moveQueueItemUp(at: idx)
                                                    } label: {
                                                        Image(systemName: "chevron.up")
                                                    }
                                                    .buttonStyle(.borderless)
                                                    .controlSize(.mini)
                                                    .disabled(idx == 0)
                                                    .help("上移")

                                                    Button {
                                                        moveQueueItemDown(at: idx)
                                                    } label: {
                                                        Image(systemName: "chevron.down")
                                                    }
                                                    .buttonStyle(.borderless)
                                                    .controlSize(.mini)
                                                    .disabled(idx + 1 >= queueItems.count)
                                                    .help("下移")

                                                    Button(role: .destructive) {
                                                        removeQueueItem(at: idx)
                                                    } label: {
                                                        Image(systemName: "xmark")
                                                    }
                                                    .buttonStyle(.borderless)
                                                    .controlSize(.mini)
                                                    .disabled(queueItems.count <= 1)
                                                    .help("移出列表")
                                                }
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 6)
                                            .background(
                                                idx == currentIndex ? Color.biliThemeAccent.opacity(0.12) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: BiliRadius.badge, style: .continuous)
                                            )
                                        }
                                    }
                                    .padding(BiliSpacing.sm)
                                }
                                .biliScrollEdgeEffect(.soft)
                                .frame(width: 400, height: 400)
                            }
                        }
                    }
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.vertical, BiliSpacing.sm)
                }
            }
        } else {
            ContentUnavailableView("播放列表为空", systemImage: "list.bullet.rectangle")
        }
    }
}

extension Notification.Name {
    static let biliMainWindowWillHide = Notification.Name("com.bilimac.mainWindowWillHide")
    static let biliAppWillTerminate = Notification.Name("com.bilimac.appWillTerminate")
}

@MainActor
final class BiliAppTerminationCoordinator {
    static let shared = BiliAppTerminationCoordinator()
    private var pendingFlushes: [@Sendable () async -> Void] = []

    func reset() {
        pendingFlushes.removeAll()
    }

    func registerFlush(_ work: @escaping @Sendable () async -> Void) {
        pendingFlushes.append(work)
    }

    func takeFlushes() -> [@Sendable () async -> Void] {
        let current = pendingFlushes
        pendingFlushes.removeAll()
        return current
    }
}

@MainActor
final class BiliMacAppDelegate: NSObject, NSApplicationDelegate {
    private var appearanceObservation: NSKeyValueObservation?
    static var quitOnCloseWindowEnabled = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        BiliOverlayScrollerEnforcer.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        BiliOverlayScrollerEnforcer.install()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { _, _ in
            Task { @MainActor in
                BiliMacAppDelegate.updateDockIcon()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Self.quitOnCloseWindowEnabled
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        BiliAppTerminationCoordinator.shared.reset()
        NotificationCenter.default.post(name: .biliAppWillTerminate, object: nil)
        let flushes = BiliAppTerminationCoordinator.shared.takeFlushes()
        guard !flushes.isEmpty else {
            return .terminateNow
        }
        Task { @MainActor in
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await withTaskGroup(of: Void.self) { inner in
                        for flush in flushes {
                            inner.addTask { await flush() }
                        }
                        await inner.waitForAll()
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(450))
                }
                _ = await group.next()
                group.cancelAll()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let mainWindow = sender.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
                mainWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                return false
            }
        }
        return true
    }

    static func applyAppearanceMode(_ mode: AppAppearanceMode) {
        switch mode {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        updateDockIcon()
    }

    static func updateDockIcon() {
        let match = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        let iconName = (match == .darkAqua) ? "AppIcon-Dark" : "AppIcon"
        if let url = Bundle.main.url(forResource: iconName, withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = image
            NSApp.dockTile.display()
        }
    }
}

@MainActor
private final class MainWindowDelegateProxy: NSObject, NSWindowDelegate {
    nonisolated(unsafe) weak var originalDelegate: (any NSWindowDelegate)?

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if BiliMacAppDelegate.quitOnCloseWindowEnabled {
            NSApp.terminate(nil)
            return true
        }
        NotificationCenter.default.post(name: .biliMainWindowWillHide, object: sender)
        sender.orderOut(nil)
        return false
    }

    nonisolated override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return originalDelegate?.responds(to: aSelector) ?? false
    }

    nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let originalDelegate, originalDelegate.responds(to: aSelector) {
            return originalDelegate
        }
        return super.forwardingTarget(for: aSelector)
    }
}

private struct MainWindowBehaviorConfigurator: NSViewRepresentable {
    let pureBlackTheme: Bool
    let appearanceMode: AppAppearanceMode

    @MainActor
    final class Coordinator {
        let proxy = MainWindowDelegateProxy()
        weak var attachedWindow: NSWindow?
        var lastPureBlackTheme: Bool?
        var lastAppearanceMode: AppAppearanceMode?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            configure(window: view?.window, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.attachedWindow === nsView.window,
           coordinator.lastPureBlackTheme == pureBlackTheme,
           coordinator.lastAppearanceMode == appearanceMode {
            return
        }
        DispatchQueue.main.async { [weak nsView] in
            configure(window: nsView?.window, coordinator: coordinator)
        }
    }

    @MainActor
    private func configure(window: NSWindow?, coordinator: Coordinator) {
        guard let window else { return }
        if coordinator.attachedWindow !== window {
            if window.delegate !== coordinator.proxy {
                coordinator.proxy.originalDelegate = window.delegate
                window.delegate = coordinator.proxy
            }
            coordinator.attachedWindow = window
        }
        coordinator.lastPureBlackTheme = pureBlackTheme
        coordinator.lastAppearanceMode = appearanceMode
        let isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let desiredBG: NSColor = (pureBlackTheme && isDark) ? .black : .windowBackgroundColor
        if window.backgroundColor != desiredBG {
            window.backgroundColor = desiredBG
        }
        BiliOverlayScrollerEnforcer.enforce(in: window)
    }
}

enum SidebarSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case recommended = "推荐"
    case popular = "热门"
    case partitions = "分区"
    case pgc = "番剧影视"
    case live = "直播"
    case search = "搜索"
    case dynamic = "动态"
    case messages = "消息"
    case history = "观看历史"
    case watchLater = "稍后再看"
    case favorites = "收藏夹"
    case downloads = "离线缓存"
    case account = "账号中心"

    static let discoverSections: [SidebarSection] = [.recommended, .popular, .partitions, .pgc, .live, .search]
    static let personalSections: [SidebarSection] = [.dynamic, .messages, .history, .watchLater, .favorites, .downloads, .account]

    var id: Self { self }

    var symbolName: String {
        switch self {
        case .recommended:
            return "sparkles"
        case .popular:
            return "flame.fill"
        case .partitions:
            return "square.grid.2x2.fill"
        case .pgc:
            return "film.stack"
        case .live:
            return "dot.radiowaves.left.and.right"
        case .search:
            return "magnifyingglass"
        case .dynamic:
            return "person.2.fill"
        case .messages:
            return "bell.badge.fill"
        case .history:
            return "clock.arrow.circlepath"
        case .watchLater:
            return "clock.fill"
        case .favorites:
            return "star.fill"
        case .downloads:
            return "arrow.down.circle.fill"
        case .account:
            return "person.text.rectangle.fill"
        }
    }

    var tileColor: Color {
        switch self {
        case .recommended: return BiliPalette.biliPink
        case .popular: return .orange
        case .partitions: return .indigo
        case .pgc: return .purple
        case .live: return .red
        case .search: return .blue
        case .dynamic: return .teal
        case .messages: return .pink
        case .history: return .cyan
        case .watchLater: return .orange
        case .favorites: return .yellow
        case .downloads: return .green
        case .account: return .gray
        }
    }
}

@main
struct BiliMacApp: App {
    @NSApplicationDelegateAdaptor(BiliMacAppDelegate.self) private var appDelegate
    private let sharedClient = BiliClient()
    @State private var appSettings = AppSettings()

    var body: some Scene {
        let accentColor = Color.biliAccent(fromHex: appSettings.customAccentHex)
        let menuBarInserted = Binding<Bool>(
            get: { appSettings.showMenuBarExtra || !appSettings.quitOnCloseWindow },
            set: { appSettings.showMenuBarExtra = $0 }
        )

        WindowGroup("BiliMac") {
            ContentView(client: sharedClient, settings: appSettings)
                .environment(\.biliPureBlackTheme, appSettings.pureBlackTheme)
                .environment(\.biliAccentColor, accentColor)
                .biliFontScale(Double(appSettings.uiScalePercent) / 100.0)
                .tint(accentColor)
                .accentColor(accentColor)
                .background(
                    MainWindowBehaviorConfigurator(
                        pureBlackTheme: appSettings.pureBlackTheme,
                        appearanceMode: appSettings.appearanceMode
                    )
                )
                .onAppear {
                    BiliMacAppDelegate.applyAppearanceMode(appSettings.appearanceMode)
                    BiliMacAppDelegate.quitOnCloseWindowEnabled = appSettings.quitOnCloseWindow
                }
                .onChange(of: appSettings.appearanceMode) { _, newMode in
                    BiliMacAppDelegate.applyAppearanceMode(newMode)
                }
                .onChange(of: appSettings.quitOnCloseWindow) { _, enabled in
                    BiliMacAppDelegate.quitOnCloseWindowEnabled = enabled
                }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1180, height: 780)
        .commands {
            PlaybackCommands()
        }

        Settings {
            SettingsView(settings: appSettings, client: sharedClient)
                .environment(\.biliPureBlackTheme, appSettings.pureBlackTheme)
                .environment(\.biliAccentColor, accentColor)
                .biliFontScale(Double(appSettings.uiScalePercent) / 100.0)
                .tint(accentColor)
                .accentColor(accentColor)
        }

        MenuBarExtra("BiliMac", systemImage: "play.tv.fill", isInserted: menuBarInserted) {
            BiliMenuBarExtraContent(
                onShowMainWindow: {
                    if let mainWindow = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
                        mainWindow.makeKeyAndOrderFront(nil)
                    }
                    NSApp.activate(ignoringOtherApps: true)
                },
                onOpenSettings: {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                    NSApp.activate(ignoringOtherApps: true)
                }
            )
        }
    }
}

private struct ContentView: View {
    private let client: BiliClient
    private let settings: AppSettings
    private let dynamicService: DynamicService
    private let messageService: MessageService

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedSection: SidebarSection?
    @State private var navigationPath = NavigationPath()
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var fullscreenState = PlayerFullscreenState()
    @State private var heroCoordinator = VideoHeroTransitionCoordinator()
    private struct WebSheetDestination: Identifiable { let id = UUID(); let url: URL; let title: String }
    private struct AudioDeepLinkDestination: Identifiable { let id: Int64 }

    @State private var isBootstrapReady = false
    @State private var sidebarTapTracker = SidebarTapTracker()
    @State private var unreadDynamicCount = 0
    @State private var unreadMessageSummary = MessageUnreadSummary()
    @State private var webSheetDestination: WebSheetDestination?
    @State private var audioDeepLinkDestination: AudioDeepLinkDestination?
    @State private var authViewModel: AuthSessionViewModel
    @State private var recommendedViewModel: FeedViewModel
    @State private var popularViewModel: FeedViewModel
    @State private var partitionsViewModel: PartitionsViewModel
    @State private var pgcViewModel: PgcFeedViewModel
    @State private var liveViewModel: LiveFeedViewModel
    @State private var searchViewModel: SearchViewModel
    @State private var dynamicViewModel: DynamicFeedViewModel
    @State private var messagesViewModel: MessagesViewModel
    @State private var historyViewModel: HistoryViewModel
    @State private var watchLaterViewModel: WatchLaterViewModel
    @State private var favoritesViewModel: FavoritesViewModel
    @State private var accountCenterViewModel: AccountCenterViewModel

    init(client: BiliClient, settings: AppSettings) {
        let feedService = FeedService(client: client)
        let pgcService = PgcService(client: client)
        let liveService = LiveService(client: client)
        let searchService = SearchService(client: client)
        let dynamicService = DynamicService(client: client)
        let messageService = MessageService(client: client)
        let libraryService = LibraryService(client: client)
        let spaceService = SpaceService(client: client)
        let accountToolsService = AccountToolsService(client: client)
        let launchSection = SidebarSection(rawValue: settings.defaultLaunchSectionRaw) ?? .recommended

        self.client = client
        self.settings = settings
        self.dynamicService = dynamicService
        self.messageService = messageService
        _selectedSection = State(initialValue: launchSection)
        _authViewModel = State(initialValue: AuthSessionViewModel(client: client))
        _recommendedViewModel = State(
            initialValue: FeedViewModel(
                feedService: feedService,
                libraryService: libraryService,
                spaceService: spaceService,
                settings: settings,
                mode: .recommended
            )
        )
        _popularViewModel = State(
            initialValue: FeedViewModel(
                feedService: feedService,
                libraryService: libraryService,
                spaceService: spaceService,
                settings: settings,
                mode: .popular
            )
        )
        _partitionsViewModel = State(initialValue: PartitionsViewModel(feedService: feedService, libraryService: libraryService))
        _pgcViewModel = State(initialValue: PgcFeedViewModel(pgcService: pgcService))
        _liveViewModel = State(initialValue: LiveFeedViewModel(liveService: liveService))
        _searchViewModel = State(initialValue: SearchViewModel(searchService: searchService, settings: settings))
        _dynamicViewModel = State(initialValue: DynamicFeedViewModel(dynamicService: dynamicService, settings: settings))
        _messagesViewModel = State(initialValue: MessagesViewModel(messageService: messageService))
        _historyViewModel = State(initialValue: HistoryViewModel(libraryService: libraryService))
        _watchLaterViewModel = State(initialValue: WatchLaterViewModel(libraryService: libraryService))
        _favoritesViewModel = State(initialValue: FavoritesViewModel(libraryService: libraryService))
        _accountCenterViewModel = State(initialValue: AccountCenterViewModel(service: accountToolsService))
    }

    private var computedMessageUnreadCount: Int {
        var total = 0
        if settings.messageUnreadIncludeReply { total += unreadMessageSummary.reply }
        if settings.messageUnreadIncludeAt { total += unreadMessageSummary.at }
        if settings.messageUnreadIncludeLike { total += unreadMessageSummary.like }
        if settings.messageUnreadIncludeWhisper { total += unreadMessageSummary.totalWhisperUnread }
        total += unreadMessageSummary.sysMsg
        return total
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selectedSection) {
                if settings.hideSidebarLabels {
                    Section {
                        ForEach(orderedSidebarSections(from: SidebarSection.discoverSections)) { section in
                            sidebarRow(for: section)
                                .tag(section)
                        }
                    }
                    Section {
                        ForEach(orderedSidebarSections(from: SidebarSection.personalSections)) { section in
                            sidebarRow(for: section)
                                .tag(section)
                        }
                    }
                } else {
                    Section("发现") {
                        ForEach(orderedSidebarSections(from: SidebarSection.discoverSections)) { section in
                            sidebarRow(for: section)
                                .tag(section)
                        }
                    }

                    Section("我的") {
                        ForEach(orderedSidebarSections(from: SidebarSection.personalSections)) { section in
                            sidebarRow(for: section)
                                .tag(section)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(
                min: settings.hideSidebarLabels ? 64 : 180,
                ideal: settings.hideSidebarLabels ? 72 : 216,
                max: settings.hideSidebarLabels ? 86 : 270
            )
            .safeAreaInset(edge: .bottom) {
                SidebarAccountFooter(
                    viewModel: authViewModel,
                    compact: settings.hideSidebarLabels,
                    onOpenAccountCenter: {
                        navigationPath = NavigationPath()
                        selectedSection = .account
                    }
                )
            }
        } detail: {
            NavigationStack(path: $navigationPath) {
                detailRootView
                    .navigationDestination(for: VideoCardItem.self) { item in
                        VideoDetailView(
                            item: item,
                            client: client,
                            settings: settings,
                            onGoHome: {
                                navigationPath = NavigationPath()
                                selectedSection = .recommended
                            },
                            onSearchTag: { tag in
                                navigationPath = NavigationPath()
                                selectedSection = .search
                                searchViewModel.keyword = tag
                                Task { await searchViewModel.submitSearch() }
                            },
                            onAutoPlayRelated: { next in
                                navigationPath.append(next)
                            }
                        )
                    }
                    .navigationDestination(for: PlaylistQueueRoute.self) { queueRoute in
                        PlaylistPlayerView(route: queueRoute, client: client, settings: settings)
                    }
                    .navigationDestination(for: UserSpaceRoute.self) { spaceRoute in
                        UserSpaceView(
                            route: spaceRoute,
                            client: client,
                            currentUserMid: authViewModel.currentUser?.isLogin == true ? (authViewModel.currentUser?.mid ?? 0) : 0,
                            onOpenVideo: { video in
                                navigationPath.append(video)
                            },
                            onOpenPgc: { pgc in
                                navigationPath.append(pgc)
                            },
                            onOpenDynamic: { dyn in
                                navigationPath.append(dyn)
                            }
                        )
                    }
                    .navigationDestination(for: LiveRoomCard.self) { room in
                        LiveRoomDetailView(room: room, client: client, settings: settings)
                    }
                    .navigationDestination(for: PgcCardItem.self) { pgc in
                        PgcSeasonDetailView(
                            item: pgc,
                            client: client,
                            settings: settings,
                            onGoHome: {
                                navigationPath = NavigationPath()
                                selectedSection = .recommended
                            }
                        )
                    }
                    .navigationDestination(for: DynamicFeedItem.self) { dyn in
                        DynamicDetailView(
                            item: dyn,
                            client: client,
                            settings: settings,
                            currentUserMid: authViewModel.currentUser?.mid ?? 0
                        )
                    }
                    .navigationDestination(for: ArticleCardItem.self) { article in
                        ArticleReaderView(
                            article: article,
                            client: client,
                            settings: settings,
                            currentUserMid: authViewModel.currentUser?.mid ?? 0
                        )
                    }
            }
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { newFrame in
                heroCoordinator.detailStageGlobalFrame = newFrame
            }
            .overlay {
                VideoHeroTransitionOverlay(coordinator: heroCoordinator)
            }
            .background(settings.pureBlackTheme && colorScheme == .dark ? Color.black : Color.clear)
        }

        .environment(fullscreenState)
        .environment(heroCoordinator)
        .sheet(isPresented: $authViewModel.isPresentingLoginSheet) {
            LoginSheetView(viewModel: authViewModel)
        }
        .sheet(item: $webSheetDestination) { dest in
            BiliWebViewSheet(url: dest.url, title: dest.title, client: client)
        }
        .sheet(item: $audioDeepLinkDestination) { dest in
            AudioPlayerSheetView(client: client, auid: dest.id, initialTrack: nil)
        }
        .onOpenURL { url in
            handleDeepLink(url)
        }
        .onChange(of: selectedSection) { _, newSection in
            sidebarTapTracker.lastSectionChangeAt = Date()
            navigationPath = NavigationPath()
            if newSection == .dynamic {
                unreadDynamicCount = 0
            } else if newSection == .messages {
                Task { await refreshUnreadBadges() }
            }
            DispatchQueue.main.async {
                BiliOverlayScrollerEnforcer.enforceAllWindows()
            }
        }
        .onChange(of: navigationPath.count) { _, _ in
            DispatchQueue.main.async {
                BiliOverlayScrollerEnforcer.enforceAllWindows()
            }
        }
        .onChange(of: authViewModel.currentUser?.isLogin ?? false) { _, loggedIn in
            if loggedIn {
                Task {
                    await syncServerBlacklist()
                    await refreshUnreadBadges()
                }
            } else {
                unreadDynamicCount = 0
                unreadMessageSummary = MessageUnreadSummary()
            }
            if isBootstrapReady {
                Task { await recommendedViewModel.refresh(userInitiated: false) }
            }
        }
        .onChange(of: settings.networkProxyURL) { _, _ in
            Task { await client.applyNetworkConfig(settings.networkAdvancedConfig) }
        }
        .onChange(of: settings.networkEnableHTTP2) { _, _ in
            Task { await client.applyNetworkConfig(settings.networkAdvancedConfig) }
        }
        .onChange(of: settings.networkRetryCount) { _, _ in
            Task { await client.applyNetworkConfig(settings.networkAdvancedConfig) }
        }
        .onChange(of: settings.recommendSourceApp) { _, _ in
            if isBootstrapReady {
                Task { await recommendedViewModel.refresh(userInitiated: false) }
            }
        }
        .onChange(of: settings.customDownloadDir) { _, newDir in
            DownloadManager.shared.updateBaseDirectory(customPath: newDir)
        }
        .task {
            await client.applyNetworkConfig(settings.networkAdvancedConfig)
            DownloadManager.shared.registerClient(client)
            DownloadManager.shared.updateBaseDirectory(customPath: settings.customDownloadDir)
            BiliCacheManager.performStartupMaintenance(maxCacheSizeMB: settings.maxCacheSizeMB)
            _ = try? await client.router.ensureAnonymousFingerprint(using: client)
            await authViewModel.loadSavedSession()
            isBootstrapReady = true
            await syncServerBlacklist()
            await refreshUnreadBadges()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                guard !Task.isCancelled else { break }
                await refreshUnreadBadges()
            }
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard let target = BiliURLRouter.parseNormalized(url.absoluteString) else { return }
        BiliLogStore.shared.record(category: "Router", message: "处理外部链接: \(url.absoluteString)")
        switch target {
        case let .video(bvid, aid):
            let item = VideoCardItem(
                bvid: bvid ?? "",
                aid: aid ?? 0,
                title: bvid ?? "av\(aid ?? 0)",
                pic: "",
                duration: 0,
                owner: VideoOwner(mid: 0, name: "", face: "")
            )
            navigationPath.append(item)
        case let .space(mid):
            navigationPath.append(UserSpaceRoute(mid: mid, name: "UID \(mid)", face: ""))
        case let .live(roomId):
            navigationPath.append(LiveRoomCard(roomId: roomId, title: "直播间 \(roomId)"))
        case let .search(keyword):
            selectedSection = .search
            searchViewModel.keyword = keyword
            Task { await searchViewModel.submitSearch() }
        case let .web(webURL):
            webSheetDestination = WebSheetDestination(url: webURL, title: webURL.host ?? "内置浏览器")
        case let .audio(auid):
            audioDeepLinkDestination = AudioDeepLinkDestination(id: auid)
        case .pgc, .article:
            webSheetDestination = WebSheetDestination(url: url, title: "哔哩哔哩")
        }
    }

    private func orderedSidebarSections(from defaults: [SidebarSection]) -> [SidebarSection] {
        let hidden = Set(settings.hiddenSidebarItems)
        let visible = defaults.filter { !hidden.contains($0.rawValue) }
        guard !settings.sidebarOrder.isEmpty else { return visible }
        let rank = Dictionary(
            settings.sidebarOrder.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        return visible.sorted { (rank[$0.rawValue] ?? Int.max) < (rank[$1.rawValue] ?? Int.max) }
    }

    private func syncServerBlacklist() async {
        guard authViewModel.currentUser?.isLogin == true else { return }
        let tools = AccountToolsService(client: client)
        var synced: [(mid: Int64, name: String)] = []
        for page in 1...5 {
            guard let result = try? await tools.fetchBlacklist(page: page, pageSize: 50) else {
                break
            }
            synced.append(contentsOf: result.items.map { (mid: $0.mid, name: $0.uname) })
            if !result.hasMore { break }
        }
        settings.mergeServerBlacklist(synced)
    }

    private func refreshUnreadBadges() async {
        guard authViewModel.currentUser?.isLogin == true else {
            unreadDynamicCount = 0
            unreadMessageSummary = MessageUnreadSummary()
            return
        }

        async let dynTask: Int? = { [dynamicService] in
            try? await dynamicService.fetchUnreadCount()
        }()
        async let msgTask: MessageUnreadSummary? = { [messageService] in
            try? await messageService.fetchUnreadSummary()
        }()

        let (dynCount, msgSummary) = await (dynTask, msgTask)
        if let dynCount, selectedSection != .dynamic {
            unreadDynamicCount = dynCount
        }
        if let msgSummary {
            unreadMessageSummary = msgSummary
        }
    }

    private func handleSidebarTap(_ section: SidebarSection) {
        guard selectedSection == section else { return }
        // 刚通过点击切换过来的首次选中事件不触发重载，仅再次点击当前已选侧边栏项时才回到顶部或刷新
        guard Date().timeIntervalSince(sidebarTapTracker.lastSectionChangeAt) >= 0.35 else { return }
        if !navigationPath.isEmpty {
            navigationPath = NavigationPath()
            return
        }
        switch section {
        case .recommended:
            Task { await recommendedViewModel.refresh(userInitiated: true) }
        case .popular:
            Task { await popularViewModel.refresh(userInitiated: true) }
        case .partitions:
            Task { await partitionsViewModel.refresh() }
        case .pgc:
            let mid = authViewModel.currentUser?.isLogin == true ? authViewModel.currentUser?.mid : nil
            Task { await pgcViewModel.refresh(userMid: mid) }
        case .live:
            Task { await liveViewModel.refresh() }
        case .dynamic:
            Task { await dynamicViewModel.refresh() }
        case .messages:
            Task { await messagesViewModel.refresh() }
        case .history:
            Task { await historyViewModel.refresh() }
        case .watchLater:
            Task { await watchLaterViewModel.refresh() }
        default:
            break
        }
    }

    private func sidebarRow(for section: SidebarSection) -> some View {
        let badgeCount: Int = {
            if section == .dynamic { return unreadDynamicCount }
            if section == .messages { return computedMessageUnreadCount }
            return 0
        }()
        let badgeMode: UnreadBadgeMode = {
            if section == .dynamic { return settings.dynamicBadgeMode }
            if section == .messages { return settings.messageBadgeMode }
            return .hidden
        }()
        return SidebarRowView(
            section: section,
            isSelected: selectedSection == section,
            compact: settings.hideSidebarLabels,
            badgeCount: badgeCount,
            badgeMode: badgeMode,
            onTapSelected: { handleSidebarTap(section) }
        )
    }

    @ViewBuilder
    private var detailRootView: some View {
        let isLoggedIn = authViewModel.currentUser?.isLogin == true
        let currentMid = isLoggedIn ? authViewModel.currentUser?.mid : nil
        let activeSection = selectedSection ?? .recommended

        // Render only the active tab's view hierarchy so macOS 26's unified toolbar
        // scrollEdgeEffect (NSScrollPocket) always binds cleanly to the active ScrollView.
        // All ViewModels stay alive as @State on ContentView, keeping tab switches instant.
        Group {
            switch activeSection {
            case .recommended:
                FeedGridScreen(
                    viewModel: recommendedViewModel,
                    onOpenUserSpace: { route in
                        navigationPath.append(route)
                    },
                    onOpenVideo: { item, coverRect in
                        heroCoordinator.beginOpen(
                            item: item,
                            sourceGlobalRect: coverRect,
                            reduceMotion: reduceMotion
                        ) {
                            navigationPath.append(item)
                        }
                    },
                    isActiveTab: true,
                    isBootstrapReady: isBootstrapReady
                )
            case .popular:
                FeedGridScreen(
                    viewModel: popularViewModel,
                    onOpenUserSpace: { route in
                        navigationPath.append(route)
                    },
                    onOpenVideo: { item, coverRect in
                        heroCoordinator.beginOpen(
                            item: item,
                            sourceGlobalRect: coverRect,
                            reduceMotion: reduceMotion
                        ) {
                            navigationPath.append(item)
                        }
                    },
                    isActiveTab: true,
                    isBootstrapReady: isBootstrapReady
                )
            case .partitions:
                PartitionsScreen(
                    viewModel: partitionsViewModel,
                    onOpenUserSpace: { route in
                        navigationPath.append(route)
                    },
                    isActiveTab: true
                )
            case .pgc:
                PgcFeedScreen(
                    viewModel: pgcViewModel,
                    userMid: currentMid,
                    onRequestLogin: { authViewModel.openLoginSheet() },
                    isActiveTab: true
                )
            case .live:
                LiveFeedScreen(
                    viewModel: liveViewModel,
                    isActiveTab: true
                )
            case .search:
                SearchScreen(viewModel: searchViewModel)
            case .dynamic:
                DynamicFeedScreen(
                    viewModel: dynamicViewModel,
                    isLoggedIn: isLoggedIn,
                    currentUserMid: currentMid ?? 0,
                    currentUserFace: authViewModel.currentUser?.face ?? "",
                    onRequestLogin: { authViewModel.openLoginSheet() },
                    isActiveTab: true
                )
            case .messages:
                MessagesScreen(
                    viewModel: messagesViewModel,
                    currentUserMid: currentMid ?? 0,
                    isLoggedIn: isLoggedIn,
                    onRequestLogin: { authViewModel.openLoginSheet() },
                    isActiveTab: true,
                    hideLikedTab: settings.hideLikedMessages
                )
            case .history:
                HistoryScreen(
                    viewModel: historyViewModel,
                    isLoggedIn: isLoggedIn,
                    onRequestLogin: { authViewModel.openLoginSheet() },
                    isActiveTab: true
                )
            case .watchLater:
                WatchLaterScreen(
                    viewModel: watchLaterViewModel,
                    isLoggedIn: isLoggedIn,
                    onRequestLogin: { authViewModel.openLoginSheet() },
                    isActiveTab: true
                )
            case .favorites:
                FavoritesScreen(
                    viewModel: favoritesViewModel,
                    userMid: currentMid,
                    onRequestLogin: { authViewModel.openLoginSheet() },
                    onOpenVideo: { video in
                        navigationPath.append(video)
                    },
                    isActiveTab: true
                )
            case .downloads:
                DownloadsScreen(client: client)
            case .account:
                AccountCenterScreen(
                    viewModel: accountCenterViewModel,
                    userMid: currentMid,
                    currentUser: authViewModel.currentUser,
                    onRequestLogin: { authViewModel.openLoginSheet() },
                    onRequestLoginForRole: { targetRole, onComplete in
                        authViewModel.openLoginSheet(for: targetRole) { loggedRole, _ in
                            onComplete()
                            if loggedRole == .main {
                                Task { await authViewModel.loadSavedSession() }
                            } else if loggedRole == .recommend {
                                Task { await recommendedViewModel.refresh() }
                            }
                        }
                    },
                    onAccountRoleChanged: { changedRole in
                        if changedRole == nil || changedRole == .main {
                            Task { await authViewModel.loadSavedSession() }
                        }
                        if changedRole == nil || changedRole == .recommend || changedRole == .main {
                            Task { await recommendedViewModel.refresh() }
                        }
                    },
                    isActiveTab: true
                )
            }
        }
        .navigationTitle(activeSection.rawValue)
    }
}

@MainActor
private final class SidebarTapTracker {
    var lastSectionChangeAt: Date = .distantPast
}

private struct SidebarRowView: View {
    let section: SidebarSection
    let isSelected: Bool
    let compact: Bool
    let badgeCount: Int
    let badgeMode: UnreadBadgeMode
    let onTapSelected: () -> Void

    @State private var isHovered = false

    var body: some View {
        Group {
            if compact {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: section.symbolName)
                        .font(.system(size: 15, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 24)
                    if badgeCount > 0 && badgeMode != .hidden {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 7, height: 7)
                            .offset(x: -4, y: 1)
                    }
                }
                .help(section.rawValue)
                .accessibilityLabel(section.rawValue)
            } else {
                HStack(spacing: 8) {
                    Label {
                        Text(section.rawValue)
                            .biliFont(.rowTitle)
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: section.symbolName)
                    }
                    Spacer(minLength: 4)
                    if badgeCount > 0 {
                        switch badgeMode {
                        case .hidden:
                            EmptyView()
                        case .dot:
                            Circle()
                                .fill(Color.red)
                                .frame(width: 7, height: 7)
                        case .number:
                            Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                .biliFont(.badge)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.red, in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(.horizontal, compact ? 4 : 6)
        .padding(.vertical, 4)
        .background {
            if !isSelected && isHovered {
                RoundedRectangle(cornerRadius: BiliRadius.control, style: .continuous)
                    .fill(BiliPalette.subtleFillHover)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: BiliRadius.control, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                onTapSelected()
            }
        )
    }
}

private struct SidebarAccountFooter: View {
    let viewModel: AuthSessionViewModel
    var compact: Bool = false
    var onOpenAccountCenter: () -> Void = {}
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: compact ? .center : .leading, spacing: BiliSpacing.sm) {
            if let user = viewModel.currentUser, user.isLogin {
                if compact {
                    Button(action: onOpenAccountCenter) {
                        BiliAvatarView(urlString: user.face, size: 32)
                            .padding(6)
                            .background(
                                isHovered ? BiliPalette.subtleFillHover : BiliPalette.subtleFill,
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { isHovered = $0 }
                    .help("\(user.uname.isEmpty ? "已登录账号" : user.uname) (UID \(user.mid)) · 点击进入账号中心，右键退出登录")
                    .contextMenu {
                        Button("打开账号中心") {
                            onOpenAccountCenter()
                        }
                        Divider()
                        Button("退出登录", role: .destructive) {
                            Task { await viewModel.logout() }
                        }
                        .disabled(viewModel.isLoggingOut)
                    }
                } else {
                    HStack(spacing: BiliSpacing.sm) {
                        Button(action: onOpenAccountCenter) {
                            HStack(spacing: BiliSpacing.sm) {
                                BiliAvatarView(urlString: user.face, size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(user.uname.isEmpty ? "已登录账号" : user.uname)
                                            .biliFont(.rowTitle)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if user.vipStatus > 0 {
                                            Text("大会员")
                                                .biliFont(.badge)
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(BiliPalette.biliPink, in: Capsule())
                                                .layoutPriority(1)
                                        }
                                    }
                                    Text("UID \(String(user.mid))")
                                        .biliFont(.metric)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("进入账号中心")

                        Button("退出") {
                            Task {
                                await viewModel.logout()
                            }
                        }
                        .buttonStyle(.borderless)
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(viewModel.isLoggingOut)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        isHovered ? BiliPalette.subtleFillHover : BiliPalette.subtleFill,
                        in: RoundedRectangle(cornerRadius: BiliRadius.control, style: .continuous)
                    )
                    .onHover { isHovered = $0 }
                }
            } else {
                Button {
                    viewModel.openLoginSheet()
                } label: {
                    if compact {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 34, height: 34)
                    } else {
                        Label("登录账号", systemImage: "person.crop.circle.badge.plus")
                            .biliFont(.controlLabel)
                            .frame(maxWidth: .infinity)
                    }
                }
                .biliGlassButton(prominent: true)
                .help("登录账号")
            }
        }
        .padding(.horizontal, compact ? 8 : BiliSpacing.md)
        .padding(.bottom, BiliSpacing.md)
        .biliActiveWindowOpacity()
    }
}
