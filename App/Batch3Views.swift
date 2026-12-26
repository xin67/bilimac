import AppKit
import SwiftUI
import UniformTypeIdentifiers
import BiliAPI
import BiliDesign

// MARK: - 富媒体动态创作弹窗（9图BFS上传 / 话题 / @提及 / 投票 / 预约 / 定时）

struct RichDynamicComposerSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let service: DynamicAdvancedService
    let onPublished: (String?) -> Void

    @State private var text = ""
    @State private var uploadedPics: [UploadedBfsImage] = []
    @State private var isUploadingPic = false
    @State private var selectedTopic: DynamicTopicItem?
    @State private var topicQuery = ""
    @State private var topicResults: [DynamicTopicItem] = []
    @State private var showTopicPicker = false

    @State private var mentionQuery = ""
    @State private var mentionResults: [MentionCandidateUser] = []
    @State private var selectedMentions: [MentionCandidateUser] = []
    @State private var showMentionPicker = false
    @State private var showEmotePicker = false
    @State private var emotePackages: [ReplyEmotePackage] = []
    @State private var isLoadingEmotes = false

    @State private var attachMode = 0 // 0: 无, 1: 投票, 2: 预约
    @State private var voteTitle = ""
    @State private var voteOptions: [String] = ["", ""]
    @State private var voteChoiceCount = 1

    @State private var reserveTitle = ""
    @State private var reserveDate = Date().addingTimeInterval(3600 * 24)

    @State private var enableScheduledPublish = false
    @State private var scheduledDate = Date().addingTimeInterval(3600)

    @State private var isPublishing = false
    @State private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliSheetHeader(title: "发布动态（支持图文 / 话题 / 投票 / 预约）", onClose: { dismiss() })

            TextEditor(text: $text)
                .font(.body)
                .frame(minHeight: 110)
                .padding(8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: BiliRadius.thumb))

            // 已上传图片预览条
            if !uploadedPics.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BiliSpacing.sm) {
                        ForEach(Array(uploadedPics.enumerated()), id: \.offset) { idx, pic in
                            ZStack(alignment: .topTrailing) {
                                BiliCachedImage(urlString: pic.url)
                                    .frame(width: 68, height: 68)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                Button {
                                    uploadedPics.remove(at: idx)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.white, .black.opacity(0.7))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 4, y: -4)
                            }
                        }
                    }
                }
            }

            // 工具栏：加图 / 表情 / 选话题 / @提及
            HStack(spacing: BiliSpacing.sm) {
                Button {
                    pickAndUploadImages()
                } label: {
                    if isUploadingPic {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("添加图片 (\(uploadedPics.count)/9)", systemImage: "photo.badge.plus")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isUploadingPic || uploadedPics.count >= 9)

                Button {
                    showEmotePicker.toggle()
                    if showEmotePicker && emotePackages.isEmpty {
                        Task {
                            isLoadingEmotes = true
                            emotePackages = (try? await ReplyService(client: service.client).fetchReplyEmotePackages()) ?? []
                            isLoadingEmotes = false
                        }
                    }
                } label: {
                    Label("表情", systemImage: "face.smiling")
                }
                .buttonStyle(.bordered)
                .popover(isPresented: $showEmotePicker, arrowEdge: .bottom) {
                    ReplyEmotePopoverView(
                        packages: emotePackages.isEmpty ? ReplyEmotePackage.builtInDefaultPackages : emotePackages
                    ) { token in
                        text += token
                        showEmotePicker = false
                    }
                }

                Button {
                    showTopicPicker.toggle()
                    if showTopicPicker && topicResults.isEmpty {
                        Task { topicResults = (try? await service.fetchTopicRecommend()) ?? [] }
                    }
                } label: {
                    Label(selectedTopic?.name ?? "选择话题", systemImage: "number")
                }
                .buttonStyle(.bordered)

                Button {
                    showMentionPicker.toggle()
                } label: {
                    Label("@ 提及", systemImage: "at")
                }
                .buttonStyle(.bordered)

                Spacer()
            }

            if showTopicPicker {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("搜索话题…", text: $topicQuery)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task { topicResults = (try? await service.searchPublishTopics(keyword: topicQuery)) ?? [] }
                        }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(topicResults.prefix(12)) { topic in
                                Button("#\(topic.name)") {
                                    selectedTopic = topic
                                    showTopicPicker = false
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(8)
                .biliCardSurface(cornerRadius: BiliRadius.thumb)
            }

            if showMentionPicker {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("输入昵称搜索要 @ 的用户…", text: $mentionQuery)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            Task { mentionResults = (try? await service.searchMentionUsers(keyword: mentionQuery)) ?? [] }
                        }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(mentionResults.prefix(10)) { user in
                                Button("@\(user.name)") {
                                    text += "@\(user.name) "
                                    if !selectedMentions.contains(where: { $0.mid == user.mid }) {
                                        selectedMentions.append(user)
                                    }
                                    showMentionPicker = false
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(8)
                .biliCardSurface(cornerRadius: BiliRadius.thumb)
            }

            Picker("附加卡片", selection: $attachMode) {
                Text("无附加").tag(0)
                Text("发起投票").tag(1)
                Text("发起预约").tag(2)
            }
            .pickerStyle(.segmented)

            if attachMode == 1 {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("投票标题", text: $voteTitle).textFieldStyle(.roundedBorder)
                    ForEach(voteOptions.indices, id: \.self) { idx in
                        TextField("选项 \(idx + 1)", text: $voteOptions[idx]).textFieldStyle(.roundedBorder)
                    }
                    HStack {
                        Button("添加选项") {
                            if voteOptions.count < 6 { voteOptions.append("") }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Stepper("最多选 \(voteChoiceCount) 项", value: $voteChoiceCount, in: 1...max(1, voteOptions.count))
                            .font(.caption)
                    }
                }
                .padding(8)
                .biliCardSurface(cornerRadius: BiliRadius.thumb)
            } else if attachMode == 2 {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("预约主题标题", text: $reserveTitle).textFieldStyle(.roundedBorder)
                    DatePicker("预计开始时间", selection: $reserveDate, in: Date()...)
                        .font(.caption)
                }
                .padding(8)
                .biliCardSurface(cornerRadius: BiliRadius.thumb)
            }

            HStack {
                Toggle("定时发布", isOn: $enableScheduledPublish)
                    .font(.caption)
                if enableScheduledPublish {
                    DatePicker("", selection: $scheduledDate, in: Date().addingTimeInterval(600)...)
                        .labelsHidden()
                }
                Spacer()
                Button {
                    Task { await publish() }
                } label: {
                    if isPublishing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("发布动态", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isPublishing || (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && uploadedPics.isEmpty))
            }

            if let statusMessage {
                Text(statusMessage).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 540)
    }

    private func pickAndUploadImages() {
        guard !isUploadingPic else { return }
        let remaining = max(0, 9 - uploadedPics.count)
        guard remaining > 0 else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .webP, .gif]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = Array(panel.urls.prefix(remaining))
        guard !urls.isEmpty else { return }
        isUploadingPic = true
        Task {
            defer { isUploadingPic = false }
            for fileURL in urls {
                guard uploadedPics.count < 9 else { break }
                let data = await Task.detached(priority: .userInitiated) {
                    try? Data(contentsOf: fileURL)
                }.value
                if let data {
                    do {
                        let uploaded = try await service.uploadBfsImage(data: data, filename: fileURL.lastPathComponent)
                        uploadedPics.append(uploaded)
                    } catch {
                        statusMessage = "图片上传失败：\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func publish() async {
        isPublishing = true
        statusMessage = nil
        defer { isPublishing = false }
        do {
            var voteId: Int64?
            var reserveId: Int64?
            if attachMode == 1 {
                let validOptions = voteOptions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !voteTitle.isEmpty && validOptions.count >= 2 {
                    voteId = try await service.createVote(title: voteTitle, options: validOptions, choiceCount: voteChoiceCount)
                }
            } else if attachMode == 2, !reserveTitle.isEmpty {
                reserveId = try await service.createReserve(title: reserveTitle, livePlanStartTime: Int64(reserveDate.timeIntervalSince1970))
            }
            let dynId = try await service.createRichDynamic(
                text: text,
                pics: uploadedPics,
                topic: selectedTopic,
                voteId: voteId,
                reserveId: reserveId,
                publishTimeUnix: enableScheduledPublish ? Int64(scheduledDate.timeIntervalSince1970) : nil,
                mentions: selectedMentions
            )
            onPublished(dynId)
            dismiss()
        } catch {
            statusMessage = "发布失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 话题广场与详情弹窗

struct TopicPlazaSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let service: DynamicAdvancedService
    var initialTopic: DynamicTopicItem? = nil

    @State private var topics: [DynamicTopicItem] = []
    @State private var keyword = ""
    @State private var selectedTopic: DynamicTopicItem?
    @State private var topicFeedItems: [DynamicFeedItem] = []
    @State private var isLoading = false
    @State private var isLoadingFeed = false

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: selectedTopic.map { "#\($0.name)" } ?? "话题广场", onClose: { dismiss() })

            HStack {
                if selectedTopic != nil {
                    Button {
                        selectedTopic = nil
                        topicFeedItems = []
                    } label: {
                        Label("返回", systemImage: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                }
                TextField("搜索感兴趣的话题…", text: $keyword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await search() } }
                Button("搜索") { Task { await search() } }
                    .buttonStyle(.borderedProminent)
            }

            if let detail = selectedTopic {
                VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("#\(detail.name)").font(.subheadline.weight(.semibold))
                            Spacer()
                            if detail.viewCount > 0 || detail.discussCount > 0 {
                                Text("浏览 \(detail.viewCount) · 讨论 \(detail.discussCount)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        if !detail.description.isEmpty {
                            Text(detail.description).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .biliCardSurface(cornerRadius: BiliRadius.thumb)

                    if isLoadingFeed {
                        ProgressView("加载话题动态中…")
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else if topicFeedItems.isEmpty {
                        ContentUnavailableView("暂无话题动态", systemImage: "text.bubble")
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else {
                        List(topicFeedItems) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    BiliAvatarView(urlString: item.author.face, size: 24)
                                    Text(item.author.name)
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    if !item.author.pubTime.isEmpty {
                                        Text(item.author.pubTime)
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                if !item.text.isEmpty {
                                    Text(item.text)
                                        .font(.subheadline)
                                        .lineLimit(4)
                                }
                                if let video = item.video {
                                    HStack(spacing: 8) {
                                        BiliCachedImage(urlString: video.pic)
                                            .frame(width: 84, height: 48)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                        Text(video.title)
                                            .font(.caption)
                                            .lineLimit(2)
                                    }
                                }
                                HStack(spacing: 14) {
                                    Label("\(item.likeCount)", systemImage: "hand.thumbsup")
                                    Label("\(item.commentCount)", systemImage: "bubble.right")
                                    Label("\(item.forwardCount)", systemImage: "arrowshape.turn.up.right")
                                }
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        .frame(minHeight: 260)
                    }
                }
            } else if isLoading && topics.isEmpty {
                ProgressView("加载话题中…")
                    .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                List(topics) { topic in
                    Button {
                        Task { await selectTopic(topic) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("#\(topic.name)")
                                .font(.subheadline.weight(.semibold))
                            if !topic.description.isEmpty {
                                Text(topic.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Text("浏览 \(topic.viewCount) · 讨论 \(topic.discussCount)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 280)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 560, height: 540)
        .task {
            if let initialTopic {
                await selectTopic(initialTopic)
            } else {
                await loadRecommend()
            }
        }
    }

    private func selectTopic(_ topic: DynamicTopicItem) async {
        selectedTopic = topic
        isLoadingFeed = true
        defer { isLoadingFeed = false }
        async let detailTask = try? await service.fetchTopicDetail(topicId: topic.id)
        async let feedTask = try? await DynamicService(client: service.client).fetchTopicFeed(topicId: topic.id)
        if let detail = await detailTask {
            selectedTopic = detail
        }
        topicFeedItems = (await feedTask)?.items ?? []
    }

    private func loadRecommend() async {
        isLoading = true
        defer { isLoading = false }
        topics = (try? await service.fetchTopicRecommend()) ?? []
    }

    private func search() async {
        isLoading = true
        defer { isLoading = false }
        selectedTopic = nil
        topicFeedItems = []
        topics = (try? await service.searchPublishTopics(keyword: keyword)) ?? []
    }
}

// MARK: - 专栏文集目录连读弹窗

struct ArticleListSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let service: ArticleService
    let listId: Int64
    let onSelectArticle: (Int64) -> Void

    @State private var summary: ArticleListSummary?
    @State private var isLoading = false

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: summary?.name ?? "专栏文集", onClose: { dismiss() })

            if isLoading && summary == nil {
                ProgressView("加载文集目录…")
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else if let summary, !summary.articles.isEmpty {
                List(summary.articles) { article in
                    Button {
                        onSelectArticle(article.cvId)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(article.title).font(.subheadline.weight(.medium))
                            if !article.summary.isEmpty {
                                Text(article.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 280)
            } else {
                ContentUnavailableView("文集暂无文章", systemImage: "books.vertical")
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 460, height: 420)
        .task {
            isLoading = true
            defer { isLoading = false }
            summary = try? await service.fetchArticleList(listId: listId)
        }
    }
}

// MARK: - BGM 音乐详情与同款视频弹窗

struct BgmMusicDetailSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let service: BgmMusicService
    let musicId: String

    @State private var detail: BgmMusicDetail?
    @State private var videos: [VideoCardItem] = []
    @State private var isLiked = false
    @State private var isLoading = false

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: detail?.title ?? "BGM 音乐详情", onClose: { dismiss() })

            if isLoading && detail == nil {
                ProgressView("加载音乐信息…")
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else if let detail {
                HStack(spacing: BiliSpacing.md) {
                    BiliCachedImage(urlString: detail.cover)
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(detail.title).font(.headline)
                        if !detail.author.isEmpty {
                            Text(detail.author).font(.caption).foregroundStyle(.secondary)
                        }
                        Text("想听人数：\(detail.useCount)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button {
                        Task {
                            try? await service.toggleWish(musicId: musicId, currentlyLiked: isLiked)
                            isLiked.toggle()
                        }
                    } label: {
                        Label(isLiked ? "已想听" : "想听", systemImage: isLiked ? "heart.fill" : "heart")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(10)
                .biliCardSurface(cornerRadius: BiliRadius.card)

                if !videos.isEmpty {
                    List(videos) { video in
                        HStack(spacing: BiliSpacing.sm) {
                            BiliCachedImage(urlString: video.pic)
                                .frame(width: 88, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(video.title).font(.subheadline).lineLimit(1)
                                Text(video.owner.name).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(minHeight: 220)
                }
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 480, height: 460)
        .task {
            isLoading = true
            defer { isLoading = false }
            detail = try? await service.fetchBgmDetail(musicId: musicId)
            isLiked = detail?.wishListen ?? false
            videos = (try? await service.fetchRecommendVideos(musicId: musicId)) ?? []
        }
    }
}

// MARK: - 电竞赛事详情弹窗

struct EsportsMatchSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let service: EsportsMatchService
    let contestId: Int64

    @State private var match: EsportsMatchDetail?
    @State private var isLoading = false

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: match?.title ?? "赛事详情", onClose: { dismiss() })

            if isLoading && match == nil {
                ProgressView("加载赛事数据…")
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if let match {
                HStack(spacing: BiliSpacing.lg) {
                    VStack(spacing: 6) {
                        BiliAvatarView(urlString: match.homeLogo, size: 52)
                        Text(match.homeName).font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)

                    Text("\(match.homeScore) : \(match.awayScore)")
                        .font(.title.bold().monospacedDigit())

                    VStack(spacing: 6) {
                        BiliAvatarView(urlString: match.awayLogo, size: 52)
                        Text(match.awayName).font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(BiliSpacing.md)
                .biliCardSurface(cornerRadius: BiliRadius.card)
            } else {
                ContentUnavailableView("暂无赛事数据", systemImage: "trophy")
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 440)
        .task {
            isLoading = true
            defer { isLoading = false }
            match = try? await service.fetchMatchInfo(contestId: contestId)
        }
    }
}
