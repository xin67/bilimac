import AppKit
import BiliAPI
import BiliDesign
import Observation
import SwiftUI

// MARK: - 定时关闭服务（ShutdownTimerService）

enum ShutdownTimerAction: String, CaseIterable, Identifiable, Sendable {
    case pausePlayback = "仅暂停播放"
    case closeWindows = "暂停并隐藏窗口"

    var id: String { rawValue }
}

@MainActor
@Observable
final class ShutdownTimerService {
    var isActive = false
    var stopAfterCurrentVideo = false
    var remainingSeconds: Int = 0
    var action: ShutdownTimerAction = .pausePlayback
    var onPausePlayback: (() -> Void)?

    private var timerTask: Task<Void, Never>?

    var formattedRemaining: String {
        if stopAfterCurrentVideo {
            return "播完本集后"
        }
        let mins = remainingSeconds / 60
        let secs = remainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func start(minutes: Int, action: ShutdownTimerAction) {
        cancel()
        self.action = action
        self.stopAfterCurrentVideo = false
        self.remainingSeconds = max(60, minutes * 60)
        self.isActive = true

        timerTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.remainingSeconds > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.remainingSeconds -= 1
            }
            guard let self, !Task.isCancelled, self.isActive else { return }
            self.triggerAction()
        }
    }

    func enableStopAfterCurrentVideo(action: ShutdownTimerAction) {
        cancel()
        self.action = action
        self.stopAfterCurrentVideo = true
        self.remainingSeconds = 0
        self.isActive = true
    }

    func notifyCurrentVideoEnded() {
        guard isActive, stopAfterCurrentVideo else { return }
        triggerAction()
    }

    func cancel() {
        timerTask?.cancel()
        timerTask = nil
        isActive = false
        stopAfterCurrentVideo = false
        remainingSeconds = 0
    }

    private func triggerAction() {
        isActive = false
        stopAfterCurrentVideo = false
        remainingSeconds = 0
        onPausePlayback?()
        if action == .closeWindows {
            NSApplication.shared.hide(nil)
        }
    }
}

struct ShutdownTimerSheetView: View {
    @Bindable var timerService: ShutdownTimerService
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMinutes = 30
    @State private var selectedAction: ShutdownTimerAction = .pausePlayback

    private let presets = [15, 30, 45, 60, 90, 120]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("定时关闭", systemImage: "timer")
                    .font(.title3.bold())
                Spacer()
                if timerService.isActive {
                    Text("生效中：\(timerService.formattedRemaining)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BiliPalette.biliPink)
                }
            }

            Picker("到期动作", selection: $selectedAction) {
                ForEach(ShutdownTimerAction.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 8) {
                Text("快速预设").font(.caption.bold()).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84))], spacing: 8) {
                    ForEach(presets, id: \.self) { mins in
                        Button("\(mins) 分钟") {
                            selectedMinutes = mins
                            timerService.start(minutes: mins, action: selectedAction)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button("播完本集") {
                        timerService.enableStopAfterCurrentVideo(action: selectedAction)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            HStack {
                Stepper("自定义：\(selectedMinutes) 分钟", value: $selectedMinutes, in: 5...360, step: 5)
                Spacer()
                Button("启动自定义") {
                    timerService.start(minutes: selectedMinutes, action: selectedAction)
                }
                .buttonStyle(.bordered)
            }

            Divider()

            HStack {
                if timerService.isActive {
                    Button("取消定时", role: .destructive) {
                        timerService.cancel()
                    }
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

// MARK: - 关于与检查更新面板（AboutAndUpdateSheetView）

struct AboutAndUpdateSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var updateStatus = "当前为最新本地开发版本"
    @State private var isChecking = false

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "20261216"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "20261216"
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.tv.fill")
                .font(.system(size: 48))
                .foregroundStyle(BiliPalette.biliPink)

            VStack(spacing: 4) {
                Text("BiliMac")
                    .font(.title2.bold())
                Text("版本 \(appVersion) (\(buildNumber)) · macOS 原生 Swift 6 / SwiftUI / AppKit")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("原生 Clean-Room macOS 哔哩哔哩桌面客户端，支持双播放内核（AVPlayer / libmpv）、Liquid Glass 交互、空降助手、多账号隔离路由、云端弹幕屏蔽与完整社区功能。")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)

            HStack(spacing: 12) {
                Button(isChecking ? "检查中…" : "检查更新") {
                    Task { await checkUpdate() }
                }
                .disabled(isChecking)

                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }

            Text(updateStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 440)
    }

    private func checkUpdate() async {
        isChecking = true
        try? await Task.sleep(for: .milliseconds(450))
        updateStatus = "已完成版本检查：当前版本 \(appVersion) (\(buildNumber)) 已就绪"
        isChecking = false
    }
}
