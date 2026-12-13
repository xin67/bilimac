import CoreGraphics
import Foundation
import Testing
import BiliMedia

@Test("DanmakuTrackScheduler assigns non-colliding scroll tracks and drops overflow when full")
func danmakuScrollCollisionAndOverflowDrop() {
    // Viewport height 96 with default trackHeight (~29) and area 1.0 -> max 3 tracks
    let viewport = CGSize(width: 800, height: 96)
    let config = DanmakuRenderConfig(
        isEnabled: true,
        opacity: 0.9,
        fontSizeScale: 1.0,
        speedMultiplier: 1.0,
        displayAreaRatio: 1.0
    )

    let entries = (1...5).map { idx in
        DanmakuEntry(
            id: Int64(idx),
            time: 1.0,
            text: "滚动弹幕测试条目 \(idx)",
            style: .scroll
        )
    }

    var scheduler = DanmakuTrackScheduler(entries: entries)
    let active = scheduler.advance(to: 1.0, viewportSize: viewport, config: config)

    // Only 3 tracks fit -> 2 overflow items are gracefully dropped to avoid overlap
    #expect(active.count == 3)
    let assignedTracks = Set(active.map(\.trackIndex))
    #expect(assignedTracks == Set([0, 1, 2]))

    // Verify scrolling moves from right edge leftward
    let first = active[0]
    let xStart = first.xPosition(at: 1.0, viewportWidth: 800)
    let xMid = first.xPosition(at: 5.0, viewportWidth: 800)
    #expect(xStart == 800)
    #expect(xMid < xStart)
}

@Test("DanmakuTrackScheduler manages top and bottom fixed danmaku 4-second lifecycle")
func danmakuFixedTopAndBottomLifecycle() {
    let viewport = CGSize(width: 960, height: 540)
    let config = DanmakuRenderConfig(isEnabled: true, displayAreaRatio: 0.75)

    let entries = [
        DanmakuEntry(id: 101, time: 2.0, text: "顶部固定弹幕", style: .top),
        DanmakuEntry(id: 102, time: 2.0, text: "底部固定弹幕", style: .bottom),
    ]

    var scheduler = DanmakuTrackScheduler(entries: entries)

    let atStart = scheduler.advance(to: 2.0, viewportSize: viewport, config: config)
    #expect(atStart.count == 2)
    let topItem = atStart.first(where: { $0.id == 101 })!
    let bottomItem = atStart.first(where: { $0.id == 102 })!
    #expect(topItem.duration == 4.0)
    #expect(bottomItem.duration == 4.0)
    #expect(topItem.yPosition < bottomItem.yPosition)

    // Still alive at t = 5.9s (3.9s elapsed)
    let stillVisible = scheduler.advance(to: 5.9, viewportSize: viewport, config: config)
    #expect(stillVisible.count == 2)

    // Expired at t = 6.1s (4.1s elapsed)
    let expired = scheduler.advance(to: 6.1, viewportSize: viewport, config: config)
    #expect(expired.isEmpty)
}

@Test("DanmakuTrackScheduler resets cleanly on seek and respects block filters")
func danmakuSeekResetAndBlockFilters() {
    let viewport = CGSize(width: 960, height: 540)
    let entries = [
        DanmakuEntry(id: 1, time: 1.0, text: "早期滚动", style: .scroll),
        DanmakuEntry(id: 2, time: 10.0, text: "中段滚动", style: .scroll),
        DanmakuEntry(id: 3, time: 10.2, text: "中段顶部", style: .top),
        DanmakuEntry(id: 4, time: 10.3, text: "中段底部", style: .bottom),
    ]

    var scheduler = DanmakuTrackScheduler(entries: entries)
    let fullConfig = DanmakuRenderConfig(isEnabled: true)

    let initial = scheduler.advance(to: 1.0, viewportSize: viewport, config: fullConfig)
    #expect(initial.map(\.id) == [1])

    // Seek forward to 10.0s -> clears id=1 and emits only entries >= 10.0
    scheduler.reset(to: 10.0)
    #expect(scheduler.activeItems.isEmpty)

    let blockTopBottom = DanmakuRenderConfig(
        isEnabled: true,
        blockScroll: false,
        blockTop: true,
        blockBottom: true
    )
    let afterSeek = scheduler.advance(to: 10.5, viewportSize: viewport, config: blockTopBottom)
    #expect(afterSeek.map(\.id) == [2])

    // Disabling danmaku clears active items
    let disabledConfig = DanmakuRenderConfig(isEnabled: false)
    let disabledResult = scheduler.advance(to: 10.6, viewportSize: viewport, config: disabledConfig)
    #expect(disabledResult.isEmpty)
    #expect(scheduler.activeItems.isEmpty)
}

@Test("NowPlayingController preserves active window ownership token against stale window deactivation")
@MainActor
func nowPlayingMultiWindowTokenIsolation() {
    let noopHandlers = NowPlayingCommandHandlers(
        onPlay: {},
        onPause: {},
        onTogglePlayPause: {},
        onSkipForward: { _ in },
        onSkipBackward: { _ in },
        onSeek: { _ in }
    )

    let tokenA = NowPlayingController.shared.activate(handlers: noopHandlers)
    #expect(NowPlayingController.shared.isActive(token: tokenA) == true)

    let tokenB = NowPlayingController.shared.activate(handlers: noopHandlers)
    #expect(NowPlayingController.shared.isActive(token: tokenA) == false)
    #expect(NowPlayingController.shared.isActive(token: tokenB) == true)

    // Closing stale window A must NOT clear window B's active status
    NowPlayingController.shared.deactivate(token: tokenA)
    #expect(NowPlayingController.shared.isActive(token: tokenB) == true)

    // Closing window B clears active status
    NowPlayingController.shared.deactivate(token: tokenB)
    #expect(NowPlayingController.shared.isActive(token: tokenB) == false)
}
