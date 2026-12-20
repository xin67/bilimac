import SwiftUI

@MainActor
final class PlaybackCommandTarget {
    let togglePlayPause: () -> Void
    let seekRelative: (Double) -> Void
    let adjustVolume: (Float) -> Void
    let toggleMute: () -> Void
    let setRate: (Float) -> Void
    let stepRate: (Int) -> Void
    let toggleDanmaku: () -> Void
    let skipCurrentSponsorSegment: () -> Void
    let canSkipSponsorSegment: () -> Bool
    let toggleFullscreen: () -> Void
    let toggleInAppFullscreen: () -> Void
    let adjustBrightness: (Double) -> Void
    let resetBrightness: () -> Void

    init(
        togglePlayPause: @escaping () -> Void,
        seekRelative: @escaping (Double) -> Void,
        adjustVolume: @escaping (Float) -> Void,
        toggleMute: @escaping () -> Void,
        setRate: @escaping (Float) -> Void,
        stepRate: @escaping (Int) -> Void,
        toggleDanmaku: @escaping () -> Void,
        skipCurrentSponsorSegment: @escaping () -> Void,
        canSkipSponsorSegment: @escaping () -> Bool,
        toggleFullscreen: @escaping () -> Void = {},
        toggleInAppFullscreen: @escaping () -> Void = {},
        adjustBrightness: @escaping (Double) -> Void = { _ in },
        resetBrightness: @escaping () -> Void = {}
    ) {
        self.togglePlayPause = togglePlayPause
        self.seekRelative = seekRelative
        self.adjustVolume = adjustVolume
        self.toggleMute = toggleMute
        self.setRate = setRate
        self.stepRate = stepRate
        self.toggleDanmaku = toggleDanmaku
        self.skipCurrentSponsorSegment = skipCurrentSponsorSegment
        self.canSkipSponsorSegment = canSkipSponsorSegment
        self.toggleFullscreen = toggleFullscreen
        self.toggleInAppFullscreen = toggleInAppFullscreen
        self.adjustBrightness = adjustBrightness
        self.resetBrightness = resetBrightness
    }
}

private struct PlaybackCommandTargetKey: FocusedValueKey {
    typealias Value = PlaybackCommandTarget
}

extension FocusedValues {
    var playbackCommandTarget: PlaybackCommandTarget? {
        get { self[PlaybackCommandTargetKey.self] }
        set { self[PlaybackCommandTargetKey.self] = newValue }
    }
}

struct PlaybackCommands: Commands {
    @FocusedValue(\.playbackCommandTarget) private var target

    var body: some Commands {
        CommandMenu("播放") {
            Button("播放 / 暂停") {
                target?.togglePlayPause()
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(target == nil)

            Divider()

            Button("快退 5 秒") {
                target?.seekRelative(-5)
            }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .disabled(target == nil)

            Button("快进 5 秒") {
                target?.seekRelative(5)
            }
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(target == nil)

            Divider()

            Button("增大音量") {
                target?.adjustVolume(0.1)
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(target == nil)

            Button("减小音量") {
                target?.adjustVolume(-0.1)
            }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(target == nil)

            Button("静音 / 取消静音") {
                target?.toggleMute()
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(target == nil)

            Divider()

            Button("提高画面亮度") {
                target?.adjustBrightness(0.1)
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(target == nil)

            Button("降低画面亮度") {
                target?.adjustBrightness(-0.1)
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(target == nil)

            Button("重置画面亮度") {
                target?.resetBrightness()
            }
            .keyboardShortcut("0", modifiers: [.command, .option])
            .disabled(target == nil)

            Divider()

            Menu("播放倍速") {
                ForEach(AppSettings.supportedRates, id: \.self) { rate in
                    Button(rateLabel(rate)) {
                        target?.setRate(rate)
                    }
                }
                Divider()
                Button("减速") {
                    target?.stepRate(-1)
                }
                .keyboardShortcut("[", modifiers: .command)
                Button("加速") {
                    target?.stepRate(1)
                }
                .keyboardShortcut("]", modifiers: .command)
                Button("重置为 1.0x") {
                    target?.setRate(1.0)
                }
            }
            .disabled(target == nil)

            Divider()

            Button("切换弹幕显示") {
                target?.toggleDanmaku()
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(target == nil)

            Button("跳过当前空降片段") {
                target?.skipCurrentSponsorSegment()
            }
            .keyboardShortcut("j", modifiers: .command)
            .disabled(target == nil || !(target?.canSkipSponsorSegment() ?? false))

            Divider()

            Button("切换播放器全屏") {
                target?.toggleFullscreen()
            }
            .keyboardShortcut("f", modifiers: [])
            .disabled(target == nil)

            Button("切换窗口内全屏（网页全屏）") {
                target?.toggleInAppFullscreen()
            }
            .keyboardShortcut("f", modifiers: [.shift])
            .disabled(target == nil)
        }
    }

    private func rateLabel(_ rate: Float) -> String {
        if rate == floor(rate) {
            return String(format: "%.1fx", rate)
        }
        return String(format: "%gx", rate)
    }
}
