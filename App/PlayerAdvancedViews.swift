import AppKit
import SwiftUI
import BiliAPI
import BiliDesign

struct SubtitleOverlayView: View {
    let cues: [SubtitleCue]
    let currentTime: Double
    var fontScale: Double = 1.0
    var bgOpacity: Double = 0.62
    var bottomPadding: Double = 22

    private var activeText: String? {
        cues.first(where: { $0.isActive(at: currentTime) })?.content
    }

    var body: some View {
        if let text = activeText, !text.isEmpty {
            VStack {
                Spacer()
                Text(text)
                    .font(.system(size: max(12, 18 * fontScale), weight: .semibold, design: .default))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        Color.black.opacity(min(1.0, max(0.0, bgOpacity))),
                        in: RoundedRectangle(cornerRadius: BiliRadius.badge, style: .continuous)
                    )
                    .shadow(color: .black.opacity(0.6), radius: 3, x: 0, y: 1)
                    .padding(.horizontal, 36)
                    .padding(.bottom, max(8, CGFloat(bottomPadding)))
            }
            .allowsHitTesting(false)
        }
    }
}

struct ViewPointsBarView: View {
    let viewPoints: [VideoViewPoint]
    let currentTime: Double
    let onSelect: (Double) -> Void

    var body: some View {
        if !viewPoints.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet.indent")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("章节看点")
                        .biliFont(.meta)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BiliSpacing.sm) {
                        ForEach(viewPoints) { point in
                            let isCurrent = currentTime >= point.from && currentTime <= max(point.to, point.from + 1)
                            Button {
                                onSelect(point.from)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(BiliDurationParser.format(Int(point.from)))
                                        .biliFont(.metric)
                                        .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                                    Text(point.title)
                                        .biliFont(.controlLabel)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isCurrent ? Color.accentColor.opacity(0.16) : BiliPalette.subtleFill,
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

struct DanmakuComposerBarView: View {
    @Binding var text: String
    let isSending: Bool
    let blockedKeywordCount: Int
    let onSend: () -> Void
    let onOpenBlocklist: () -> Void

    var body: some View {
        HStack(spacing: BiliSpacing.sm) {
            TextField("发一条弹幕见证当下…", text: $text)
                .textFieldStyle(.plain)
                .biliFont(.body)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    BiliPalette.subtleFill,
                    in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                )
                .onSubmit(onSend)

            Button(action: onSend) {
                if isSending {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("发送弹幕", systemImage: "paperplane.fill")
                        .biliFont(.controlLabel)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)

            Button(action: onOpenBlocklist) {
                Label(
                    blockedKeywordCount > 0 ? "屏蔽词 (\(blockedKeywordCount))" : "屏蔽词",
                    systemImage: "line.3.horizontal.decrease.circle"
                )
                .biliFont(.controlLabel)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }
}

struct DanmakuBlocklistSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var keywords: [String]
    @State private var draftKeyword = ""

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "弹幕屏蔽词管理", subtitle: "共 \(keywords.count) 条规则") {
                dismiss()
            }

            Divider().opacity(0.4)

            VStack(alignment: .leading, spacing: BiliSpacing.md) {
                HStack(spacing: BiliSpacing.sm) {
                    TextField("输入要屏蔽的关键词…", text: $draftKeyword)
                        .textFieldStyle(.roundedBorder)
                        .biliFont(.body)
                        .onSubmit(addKeyword)
                    Button("添加", action: addKeyword)
                        .buttonStyle(.borderedProminent)
                        .disabled(draftKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if keywords.isEmpty {
                    ContentUnavailableView("暂无弹幕屏蔽词", systemImage: "shield.slash")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    List {
                        ForEach(keywords, id: \.self) { keyword in
                            HStack {
                                Text(keyword)
                                    .biliFont(.rowTitle)
                                Spacer()
                                Button(role: .destructive) {
                                    keywords.removeAll { $0 == keyword }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除屏蔽词 \(keyword)")
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180)
                }
            }
            .padding(BiliSpacing.md)
        }
        .frame(width: 440, height: 380)
    }

    private func addKeyword() {
        let trimmed = draftKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !keywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            keywords.append(trimmed)
        }
        draftKeyword = ""
    }
}

struct AIConclusionSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let conclusion: VideoAIConclusion?
    let isLoading: Bool
    let errorMessage: String?
    let onSeek: (Double) -> Void
    let onReload: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "AI 视频总结", subtitle: title) {
                dismiss()
            }

            Divider().opacity(0.4)

            Group {
                if isLoading {
                    VStack(spacing: BiliSpacing.sm) {
                        ProgressView()
                        Text("正在获取 AI 总结…")
                            .biliFont(.body)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = errorMessage {
                    VStack(spacing: BiliSpacing.sm) {
                        Text(error)
                            .biliFont(.body)
                            .foregroundStyle(.secondary)
                        Button("重试", action: onReload)
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let conclusion, !conclusion.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: BiliSpacing.md) {
                            if !conclusion.summary.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("核心摘要")
                                        .biliFont(.sectionTitle)
                                    Text(conclusion.summary)
                                        .biliFont(.body)
                                        .textSelection(.enabled)
                                }
                                .padding(BiliSpacing.md)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .biliCardSurface(cornerRadius: BiliRadius.card)
                            }

                            if !conclusion.outlines.isEmpty {
                                VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                                    Text("分段要点（点击时间戳跳转）")
                                        .biliFont(.sectionTitle)

                                    ForEach(conclusion.outlines) { outline in
                                        VStack(alignment: .leading, spacing: 6) {
                                            Button {
                                                onSeek(outline.timestamp)
                                                dismiss()
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Text(BiliDurationParser.format(Int(outline.timestamp)))
                                                        .biliFont(.metric)
                                                        .foregroundStyle(Color.accentColor)
                                                    Text(outline.title)
                                                        .biliFont(.rowTitle)
                                                        .fontWeight(.semibold)
                                                }
                                            }
                                            .buttonStyle(.plain)

                                            ForEach(outline.parts) { part in
                                                Button {
                                                    onSeek(part.timestamp)
                                                    dismiss()
                                                } label: {
                                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                                        Text(BiliDurationParser.format(Int(part.timestamp)))
                                                            .biliFont(.metric)
                                                            .foregroundStyle(.secondary)
                                                        Text(part.content)
                                                            .biliFont(.body)
                                                            .foregroundStyle(.secondary)
                                                            .multilineTextAlignment(.leading)
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                                .padding(.leading, 12)
                                            }
                                        }
                                        .padding(12)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .biliCardSurface(cornerRadius: BiliRadius.thumb)
                                    }
                                }
                            }
                        }
                        .padding(BiliSpacing.md)
                    }
                    .biliScrollEdgeEffect(.soft)
                } else {
                    ContentUnavailableView("当前视频暂无 AI 总结", systemImage: "sparkles.rectangle.stack")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: 560, height: 520)
    }
}

struct WindowLevelSetterView: NSViewRepresentable {
    let isFloating: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            view.window?.level = isFloating ? .floating : .normal
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            nsView.window?.level = isFloating ? .floating : .normal
        }
    }
}
