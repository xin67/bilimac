import AppKit
import SwiftUI
import BiliAPI
import BiliDesign
import BiliMedia

// MARK: - SponsorBlock 空降片段提交与投票弹窗

struct SponsorBlockPostSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let bvid: String
    let cid: Int64
    let currentTime: Double
    let videoDuration: Double
    let existingSegments: [SponsorSegment]
    let serverURL: String
    let onSubmitted: () -> Void

    @State private var startTime: Double
    @State private var endTime: Double
    @State private var category: SponsorSegmentCategory = .sponsor
    @State private var isSubmitting = false
    @State private var userStats: SponsorBlockUserStats?
    @State private var feedbackText: String?

    private let service = SponsorBlockService()

    private static var localUserID: String {
        let key = "bilimac.sponsorblock.userID"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        UserDefaults.standard.set(generated, forKey: key)
        return generated
    }

    init(
        bvid: String,
        cid: Int64,
        currentTime: Double,
        videoDuration: Double,
        existingSegments: [SponsorSegment],
        serverURL: String,
        onSubmitted: @escaping () -> Void
    ) {
        self.bvid = bvid
        self.cid = cid
        self.currentTime = currentTime
        self.videoDuration = videoDuration
        self.existingSegments = existingSegments
        self.serverURL = serverURL
        self.onSubmitted = onSubmitted
        _startTime = State(initialValue: max(0, currentTime))
        _endTime = State(initialValue: min(max(videoDuration, currentTime + 15), currentTime + 15))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliSheetHeader(title: "空降助手 · 提交与投票", onClose: { dismiss() })

            if let stats = userStats {
                HStack(spacing: BiliSpacing.md) {
                    Label("已提交 \(stats.segmentCount ?? 0) 段", systemImage: "paperplane.fill")
                    Label(String(format: "共节省 %.1f 分钟", stats.minutesSaved ?? 0), systemImage: "clock.arrow.circlepath")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .biliCardSurface(cornerRadius: BiliRadius.thumb)
            }

            Form {
                Section("提交新空降片段") {
                    HStack {
                        Text("起始时间（秒）")
                        Spacer()
                        TextField("秒", value: $startTime, format: .number.precision(.fractionLength(1)))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                        Button("设为当前") { startTime = currentTime }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    HStack {
                        Text("结束时间（秒）")
                        Spacer()
                        TextField("秒", value: $endTime, format: .number.precision(.fractionLength(1)))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                        Button("设为当前") { endTime = currentTime }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Picker("片段分类", selection: $category) {
                        ForEach(SponsorSegmentCategory.configurableCases) { cat in
                            Text(cat.displayName).tag(cat)
                        }
                    }
                    Button {
                        Task { await submitSegment() }
                    } label: {
                        if isSubmitting {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("提交到空降助手服务器", systemImage: "arrow.up.circle.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSubmitting || endTime <= startTime)
                }

                if !existingSegments.isEmpty {
                    Section("当前视频已有片段（\(existingSegments.count)）") {
                        ForEach(existingSegments) { seg in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(seg.category.displayName).font(.subheadline.weight(.medium))
                                    Text("\(Int(seg.startTime))s – \(Int(seg.endTime))s · 票数 \(seg.votes)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    Task { await vote(uuid: seg.uuid, type: 1) }
                                } label: { Image(systemName: "hand.thumbsup") }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                Button {
                                    Task { await vote(uuid: seg.uuid, type: 0) }
                                } label: { Image(systemName: "hand.thumbsdown") }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            if let feedbackText {
                Text(feedbackText).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 480, height: 500)
        .task {
            userStats = try? await service.fetchUserStats(userID: Self.localUserID, baseURL: serverURL)
        }
    }

    private func submitSegment() async {
        isSubmitting = true
        feedbackText = nil
        defer { isSubmitting = false }
        do {
            try await service.postSkipSegments(
                bvid: bvid,
                cid: cid,
                videoDuration: videoDuration,
                segments: [SponsorBlockPostInput(startTime: startTime, endTime: endTime, category: category)],
                userID: Self.localUserID,
                baseURL: serverURL
            )
            feedbackText = "提交成功！"
            onSubmitted()
        } catch {
            feedbackText = "提交失败：\(error.localizedDescription)"
        }
    }

    private func vote(uuid: String, type: Int) async {
        do {
            try await service.voteOnSponsorTime(uuid: uuid, type: type, userID: Self.localUserID, baseURL: serverURL)
            feedbackText = type == 1 ? "已点赞该片段" : "已点踩该片段"
        } catch {
            feedbackText = "投票失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 云端弹幕屏蔽规则同步弹窗

struct CloudDanmakuFilterSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let service: DanmakuCloudService
    let onSyncLocalKeywords: ([String]) -> Void

    @State private var rules: [CloudDanmakuFilterRule] = []
    @State private var newFilterText = ""
    @State private var selectedType: CloudDanmakuFilterType = .keyword
    @State private var isLoading = false
    @State private var statusText: String?

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: "云端弹幕屏蔽同步", onClose: { dismiss() })

            HStack(spacing: BiliSpacing.sm) {
                Picker("类型", selection: $selectedType) {
                    ForEach(CloudDanmakuFilterType.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 110)

                TextField("输入要屏蔽的关键词 / 正则 / 用户Hash…", text: $newFilterText)
                    .textFieldStyle(.roundedBorder)

                Button("添加") {
                    Task { await addRule() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(newFilterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if isLoading && rules.isEmpty {
                ProgressView("正在拉取云端屏蔽规则…")
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else if rules.isEmpty {
                ContentUnavailableView("云端暂无屏蔽规则", systemImage: "line.3.horizontal.decrease.circle")
                    .frame(minHeight: 180)
            } else {
                List {
                    ForEach(rules) { rule in
                        HStack {
                            Text(rule.type.displayName)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.biliThemeAccent.opacity(0.14), in: Capsule())
                            Text(rule.filter)
                                .font(.subheadline)
                            Spacer()
                            Button("删除", role: .destructive) {
                                Task { await deleteRule(id: rule.id) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .frame(minHeight: 220)
            }

            HStack {
                if let statusText {
                    Text(statusText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("同步到本地屏蔽词") {
                    let keywords = rules.filter { $0.type == .keyword }.map(\.filter)
                    onSyncLocalKeywords(keywords)
                    statusText = "已合并 \(keywords.count) 条云端关键词到本地"
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 500, height: 440)
        .task { await loadRules() }
    }

    private func loadRules() async {
        isLoading = true
        defer { isLoading = false }
        do {
            rules = try await service.fetchCloudFilters()
        } catch {
            statusText = error.localizedDescription
        }
    }

    private func addRule() async {
        let text = newFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            let added = try await service.addCloudFilter(filter: text, type: selectedType)
            rules.insert(added, at: 0)
            newFilterText = ""
            statusText = "已添加到云端"
        } catch {
            statusText = error.localizedDescription
        }
    }

    private func deleteRule(id: Int64) async {
        do {
            try await service.deleteCloudFilter(id: id)
            rules.removeAll { $0.id == id }
            statusText = "已删除云端规则"
        } catch {
            statusText = error.localizedDescription
        }
    }
}

// MARK: - 视频笔记阅读与编辑弹窗

struct VideoNotesSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let service: VideoNoteService
    let aid: Int64
    let videoTitle: String

    @State private var tab = 0 // 0: 公开笔记, 1: 写笔记
    @State private var notes: [VideoNoteItem] = []
    @State private var isLoading = false
    @State private var noteTitle = ""
    @State private var noteContent = ""
    @State private var publishPublicly = false
    @State private var statusText: String?

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: "视频笔记", onClose: { dismiss() })

            Picker("模式", selection: $tab) {
                Text("视频公开笔记").tag(0)
                Text("记录我的笔记").tag(1)
            }
            .pickerStyle(.segmented)

            if tab == 0 {
                if isLoading && notes.isEmpty {
                    ProgressView("正在加载视频笔记…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if notes.isEmpty {
                    ContentUnavailableView("暂无公开笔记", systemImage: "note.text")
                        .frame(minHeight: 240)
                } else {
                    List(notes) { note in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(note.title).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(note.authorName).font(.caption).foregroundStyle(.secondary)
                            }
                            if !note.summary.isEmpty {
                                Text(note.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(minHeight: 280)
                }
            } else {
                VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                    TextField("笔记标题", text: $noteTitle)
                        .textFieldStyle(.roundedBorder)
                    TextEditor(text: $noteContent)
                        .font(.body)
                        .frame(minHeight: 200)
                        .padding(6)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    HStack {
                        Toggle("公开分享到笔记广场", isOn: $publishPublicly)
                        Spacer()
                        Button("保存笔记") {
                            Task { await save() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(noteContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            if let statusText {
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 500, height: 460)
        .onAppear {
            if noteTitle.isEmpty { noteTitle = "\(videoTitle) 笔记" }
        }
        .task { await loadNotes() }
    }

    private func loadNotes() async {
        isLoading = true
        defer { isLoading = false }
        notes = (try? await service.fetchArchiveNotes(aid: aid)) ?? []
    }

    private func save() async {
        do {
            try await service.saveNote(aid: aid, title: noteTitle, content: noteContent, publish: publishPublicly)
            statusText = "笔记已保存"
            noteContent = ""
        } catch {
            statusText = error.localizedDescription
        }
    }
}

// MARK: - PGC 番剧长评 / 短评弹窗

struct PgcReviewsSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let service: PgcReviewService
    let mediaId: Int64
    let title: String

    @State private var isLong = false
    @State private var reviews: [PgcReviewItem] = []
    @State private var isLoading = false
    @State private var draftContent = ""
    @State private var draftStars = 5
    @State private var statusText: String?

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: "\(title) · 番剧点评", onClose: { dismiss() })

            Picker("点评类型", selection: $isLong) {
                Text("短评").tag(false)
                Text("长评").tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: isLong) { _, _ in
                Task { await load() }
            }

            if !isLong {
                HStack(spacing: BiliSpacing.sm) {
                    Picker("评分", selection: $draftStars) {
                        ForEach(1...5, id: \.self) { star in
                            Text("\(star) ★").tag(star)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 72)

                    TextField("写下你的短评…", text: $draftContent)
                        .textFieldStyle(.roundedBorder)

                    Button("发表") {
                        Task { await postShort() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(draftContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if isLoading && reviews.isEmpty {
                ProgressView("正在加载点评…")
                    .frame(maxWidth: .infinity, minHeight: 240)
            } else if reviews.isEmpty {
                ContentUnavailableView("暂无点评", systemImage: "star.bubble")
                    .frame(minHeight: 240)
            } else {
                List(reviews) { review in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(review.authorName).font(.subheadline.weight(.semibold))
                            Text("\(review.score)分")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button {
                                Task {
                                    try? await service.likeReview(mediaId: mediaId, reviewId: review.id)
                                    statusText = "已点赞"
                                }
                            } label: {
                                Label("\(review.likes)", systemImage: "hand.thumbsup")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                        if !review.title.isEmpty {
                            Text(review.title).font(.subheadline.weight(.medium))
                        }
                        Text(review.content)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(isLong ? 8 : 4)
                    }
                    .padding(.vertical, 4)
                }
                .frame(minHeight: 260)
            }

            if let statusText {
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 520, height: 500)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let result = try? await service.fetchReviews(mediaId: mediaId, isLong: isLong) {
            reviews = result.items
        }
    }

    private func postShort() async {
        let text = draftContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            try await service.postShortReview(mediaId: mediaId, score: draftStars * 2, content: text)
            draftContent = ""
            statusText = "短评已发表"
            await load()
        } catch {
            statusText = error.localizedDescription
        }
    }
}

// MARK: - 通用媒体原图保存与分享面板

struct MediaSavePanelView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let imageURLString: String

    @State private var statusText: String?
    @State private var isDownloading = false

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: title.isEmpty ? "图片保存与分享" : title, onClose: { dismiss() })

            BiliCachedImage(urlString: imageURLString)
                .frame(maxHeight: 260)
                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))

            HStack(spacing: BiliSpacing.sm) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(imageURLString, forType: .string)
                    statusText = "已复制原图链接"
                } label: {
                    Label("复制链接", systemImage: "link")
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await saveToDisk() }
                } label: {
                    if isDownloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("保存原图到本地", systemImage: "square.and.arrow.down")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isDownloading)
            }

            if let statusText {
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 440)
    }

    private func saveToDisk() async {
        guard let url = URL(string: imageURLString) else {
            statusText = "无效的图片地址"
            return
        }
        isDownloading = true
        defer { isDownloading = false }
        do {
            var req = URLRequest(url: url)
            req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            let (data, _) = try await URLSession.shared.data(for: req)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = url.lastPathComponent.isEmpty ? "bilibili_image.jpg" : url.lastPathComponent
            if panel.runModal() == .OK, let dest = panel.url {
                try data.write(to: dest)
                statusText = "已保存至 \(dest.lastPathComponent)"
            }
        } catch {
            statusText = "保存失败：\(error.localizedDescription)"
        }
    }
}
