import AppKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

@MainActor
@Observable
final class CommentsViewModel {
    let replyService: ReplyService
    let replyType: Int
    let settings: AppSettings?
    private(set) var oid: Int64 = 0

    var sortMode: ReplySortMode = .hot
    var comments: [ReplyComment] = []
    var currentPage = 1
    var hasMore = true
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    var composerText = ""
    var uploadedImages: [UploadedBfsImage] = []
    var lastAntiFraudResult: AntiFraudCheckResult? = nil
    var myReplyRecords: [MyReplyRecord] = []
    var filterKeyword = ""
    var isSubmitting = false
    var likingCommentIDs: Set<Int64> = []
    var deletingCommentIDs: Set<Int64> = []
    var translations: [Int64: CommentTranslationResult] = [:]
    var translatingIDs: Set<Int64> = []
    private let translateService = CommentTranslateService()

    var emotes: [ReplyEmoteItem] = ReplyEmoteItem.builtInDefaults
    var hasLoadedEmotes = false

    var activeSubReplyRoot: ReplyComment?
    var previewImageURL: String?

    private static let commercialMarkers: [String] = [
        "tb.cn", "jd.com", "pinduoduo", "yangkeduo", "b23.tv/mall",
        "领券", "券后", "好物推荐", "下单立减", "点击蓝字", "商品链接", "拼多多", "淘宝", "京东",
    ]

    private static let commentDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static func formatCommentTime(_ ctime: Int64) -> String {
        commentDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(ctime)))
    }

    var filteredComments: [ReplyComment] {
        let kw = filterKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let policy = settings?.commentFilterPolicy ?? CommentFilterPolicy()
        let blockCommercial = settings?.blockCommercialComments ?? false

        return comments.filter { comment in
            if blockCommercial {
                let lower = comment.message.lowercased()
                if Self.commercialMarkers.contains(where: { lower.contains($0) }) {
                    return false
                }
            }
            if CommentFilterEngine.shouldBlock(message: comment.message, policy: policy) {
                return false
            }
            if !kw.isEmpty {
                return comment.message.localizedCaseInsensitiveContains(kw)
                    || comment.uname.localizedCaseInsensitiveContains(kw)
            }
            return true
        }
    }

    func loadEmotesIfNeeded() async {
        guard !hasLoadedEmotes else { return }
        hasLoadedEmotes = true
        if let fetched = try? await replyService.fetchReplyEmotes(), !fetched.isEmpty {
            emotes = Array(fetched.prefix(60))
        }
    }

    init(replyService: ReplyService, replyType: Int = 1, settings: AppSettings? = nil) {
        self.replyService = replyService
        self.replyType = replyType > 0 ? replyType : 1
        self.settings = settings
        self.sortMode = settings?.defaultCommentSort ?? .hot
    }

    func loadIfNeeded(oid: Int64) async {
        guard oid > 0 else { return }
        if self.oid == oid && !comments.isEmpty {
            return
        }
        self.oid = oid
        await refresh()
    }

    func refresh() async {
        guard oid > 0, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            currentPage = 1
            let fetched = try await replyService.fetchReplies(
                oid: oid,
                type: replyType,
                page: 1,
                sort: sortMode.rawValue
            )
            comments = fetched
            hasMore = !fetched.isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard oid > 0, hasMore, !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        errorMessage = nil
        defer { isLoadingMore = false }

        do {
            let nextPage = currentPage + 1
            let fetched = try await replyService.fetchReplies(
                oid: oid,
                type: replyType,
                page: nextPage,
                sort: sortMode.rawValue
            )
            if fetched.isEmpty {
                hasMore = false
                return
            }
            var existingIDs = Set(comments.map(\.id))
            for reply in fetched where existingIDs.insert(reply.id).inserted {
                comments.append(reply)
            }
            currentPage = nextPage
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func postRootComment(toastCenter: BiliToastCenter?) async {
        let trimmed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard oid > 0, !trimmed.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let m24 = ReplyM24Service(client: replyService.client)
            let postedRpid: Int64
            if !uploadedImages.isEmpty {
                postedRpid = try await m24.postReplyWithImages(
                    oid: oid,
                    type: replyType,
                    message: trimmed,
                    pictures: uploadedImages
                )
                uploadedImages = []
                await refresh()
            } else {
                let created = try await replyService.postReply(
                    oid: oid,
                    message: trimmed,
                    type: replyType,
                    root: 0,
                    parent: 0
                )
                postedRpid = created.rpid
                if let firstNonPinned = comments.firstIndex(where: { !$0.isPinned }) {
                    comments.insert(created, at: firstNonPinned)
                } else {
                    comments.append(created)
                }
            }
            composerText = ""
            if settings?.recordMyReplies == true {
                myReplyRecords.insert(
                    MyReplyRecord(id: postedRpid, oid: oid, type: replyType, message: trimmed, ctime: Int64(Date().timeIntervalSince1970)),
                    at: 0
                )
            }
            toastCenter?.show("评论发布成功", systemImage: "paperplane.fill")
            if settings?.commentAntiFraudEnabled == true, postedRpid > 0 {
                let res = await m24.checkCommentVisibility(oid: oid, type: replyType, rpid: postedRpid)
                lastAntiFraudResult = res
                if res != .visible {
                    toastCenter?.show("发评反诈提示：\(res.displayLabel)", systemImage: "exclamationmark.shield")
                }
            }
        } catch BiliAPIError.unauthenticated {
            toastCenter?.show("请先在侧边栏扫码登录账号后再发表评论", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter?.show("发表评论失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleLike(for comment: ReplyComment, toastCenter: BiliToastCenter?) async {
        guard !likingCommentIDs.contains(comment.rpid) else { return }
        likingCommentIDs.insert(comment.rpid)
        defer { likingCommentIDs.remove(comment.rpid) }

        let targetLiked = !comment.isLiked
        let targetLikeCount = max(0, comment.like + (targetLiked ? 1 : -1))
        replaceComment(comment.withLikeState(isLiked: targetLiked, like: targetLikeCount))

        do {
            try await replyService.setReplyLike(
                oid: comment.oid,
                rpid: comment.rpid,
                liked: targetLiked,
                type: replyType
            )
        } catch BiliAPIError.unauthenticated {
            replaceComment(comment)
            toastCenter?.show("请先在侧边栏扫码登录账号后再点赞评论", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            replaceComment(comment)
            toastCenter?.show("评论点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func deleteComment(_ comment: ReplyComment, toastCenter: BiliToastCenter?) async {
        guard !deletingCommentIDs.contains(comment.rpid) else { return }
        deletingCommentIDs.insert(comment.rpid)
        defer { deletingCommentIDs.remove(comment.rpid) }

        do {
            try await replyService.deleteReply(oid: comment.oid, rpid: comment.rpid, type: replyType)
            comments.removeAll { $0.rpid == comment.rpid }
            toastCenter?.show("评论已删除", systemImage: "trash")
        } catch BiliAPIError.unauthenticated {
            toastCenter?.show("请先登录后再删除评论", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter?.show("删除评论失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleTranslate(for comment: ReplyComment, toastCenter: BiliToastCenter?) async {
        if translations[comment.rpid] != nil {
            translations.removeValue(forKey: comment.rpid)
            return
        }
        guard !translatingIDs.contains(comment.rpid) else { return }
        translatingIDs.insert(comment.rpid)
        defer { translatingIDs.remove(comment.rpid) }
        do {
            let result = try await translateService.translate(text: comment.message, targetLanguage: "zh-CN")
            translations[comment.rpid] = result
        } catch {
            toastCenter?.show("翻译失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
        }
    }

    func syncRootAfterSubReplyChange(rootRpid: Int64, replyCountDelta: Int, addedPreview: ReplyComment? = nil) {
        guard let idx = comments.firstIndex(where: { $0.rpid == rootRpid }) else { return }
        let existing = comments[idx]
        var nextPreviews = existing.previewReplies
        if let addedPreview {
            nextPreviews.append(addedPreview)
            if nextPreviews.count > 3 {
                nextPreviews = Array(nextPreviews.suffix(3))
            }
        }
        comments[idx] = existing.withReplyCount(
            max(0, existing.replyCount + replyCountDelta),
            previewReplies: nextPreviews
        )
    }

    private func replaceComment(_ updated: ReplyComment) {
        if let idx = comments.firstIndex(where: { $0.rpid == updated.rpid }) {
            comments[idx] = updated
        }
    }
}

struct CommentsPanelView: View {
    let oid: Int64
    @Bindable var viewModel: CommentsViewModel
    var currentUserMid: Int64 = 0
    var toastCenter: BiliToastCenter? = nil
    var isCompactSidebar: Bool = false
    @State private var isShowingEmotePopover = false
    @State private var isPresentingMyReplies = false
    @State private var expandedCommentIDs: Set<Int64> = []

    var body: some View {
        Group {
            if isCompactSidebar {
                compactSidebarBody
            } else {
                standardBody
            }
        }
        .sheet(item: $viewModel.activeSubReplyRoot) { rootComment in
            SubRepliesSheetView(
                oid: oid,
                replyType: viewModel.replyType,
                rootComment: rootComment,
                replyService: viewModel.replyService,
                currentUserMid: currentUserMid,
                foldDepth: viewModel.settings?.commentTreeFoldDepth ?? 3,
                onSubReplyChanged: { delta, added in
                    viewModel.syncRootAfterSubReplyChange(
                        rootRpid: rootComment.rpid,
                        replyCountDelta: delta,
                        addedPreview: added
                    )
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { viewModel.previewImageURL != nil },
            set: { if !$0 { viewModel.previewImageURL = nil } }
        )) {
            if let imageURL = viewModel.previewImageURL {
                CommentImagePreviewSheet(imageURL: imageURL) {
                    viewModel.previewImageURL = nil
                }
            }
        }
        .sheet(isPresented: $isPresentingMyReplies) {
            MyRepliesSheetView(records: viewModel.myReplyRecords) { _ in }
        }
        .task(id: oid) {
            await viewModel.loadIfNeeded(oid: oid)
        }
    }

    private func composerBar(isCompactDock: Bool = false) -> some View {
        let isDisabled = viewModel.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSubmitting
        return HStack(spacing: 6) {
            Button {
                isShowingEmotePopover.toggle()
                if isShowingEmotePopover {
                    Task { await viewModel.loadEmotesIfNeeded() }
                }
            } label: {
                Image(systemName: "face.smiling")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.primary.opacity(0.76))
                    .frame(width: 26, height: 26)
                    .background(BiliPalette.subtleFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("插入 B 站表情")
            .popover(isPresented: $isShowingEmotePopover) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], spacing: 6) {
                        ForEach(viewModel.emotes) { emote in
                            Button {
                                viewModel.composerText += emote.text
                                isShowingEmotePopover = false
                            } label: {
                                HStack(spacing: 4) {
                                    if !emote.url.isEmpty {
                                        BiliCachedImage(urlString: emote.url, contentMode: .fit) {
                                            Color.clear
                                        }
                                        .frame(width: 18, height: 18)
                                    }
                                    Text(emote.text)
                                        .biliFont(.meta)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                                .frame(maxWidth: .infinity)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(BiliSpacing.sm)
                }
                .frame(width: 320, height: 240)
            }

            Menu {
                Button("插入 @") {
                    viewModel.composerText += "@"
                }
                let uniqueUsers = Array(Set(viewModel.comments.prefix(12).map(\.uname).filter { !$0.isEmpty })).sorted()
                if !uniqueUsers.isEmpty {
                    Divider()
                    ForEach(uniqueUsers, id: \.self) { uname in
                        Button("@\(uname)") {
                            viewModel.composerText += "@\(uname) "
                        }
                    }
                }
            } label: {
                Image(systemName: "at")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.76))
                    .frame(width: 26, height: 26)
                    .background(BiliPalette.subtleFill, in: Circle())
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("提及用户 (@)")

            HStack(spacing: 6) {
                TextField("发一条友善的评论…", text: $viewModel.composerText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .lineLimit(1...3)
                    .onSubmit {
                        Task { await viewModel.postRootComment(toastCenter: toastCenter) }
                    }

                Button {
                    Task { await viewModel.postRootComment(toastCenter: toastCenter) }
                } label: {
                    if viewModel.isSubmitting {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 22, height: 22)
                    } else if isCompactDock {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(isDisabled ? Color.secondary.opacity(0.65) : Color.white)
                            .frame(width: 22, height: 22)
                            .background(isDisabled ? BiliPalette.subtleFill : Color.accentColor, in: Circle())
                    } else {
                        Label("发布", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .help("发布评论")
            }
            .padding(.leading, 12)
            .padding(.trailing, 5)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(BiliPalette.hairline, lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
        }
        .padding(isCompactDock ? 0 : 10)
        .background {
            if !isCompactDock {
                RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
            }
        }
    }

    private func commentRow(_ comment: ReplyComment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if comment.mid > 0 {
                NavigationLink(
                    value: UserSpaceRoute(
                        mid: comment.mid,
                        name: comment.uname,
                        face: comment.avatar
                    )
                ) {
                    commentAvatar(url: comment.avatar, size: 34)
                }
                .buttonStyle(.plain)
            } else {
                commentAvatar(url: comment.avatar, size: 34)
            }

            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        if comment.mid > 0 {
                            NavigationLink(
                                value: UserSpaceRoute(
                                    mid: comment.mid,
                                    name: comment.uname,
                                    face: comment.avatar
                                )
                            ) {
                                Text(comment.uname.isEmpty ? "哔哩用户" : comment.uname)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(comment.uname.isEmpty ? "哔哩用户" : comment.uname)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }

                        if comment.isPinned {
                            Text("置顶")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 1.5)
                                .background(BiliPalette.biliPink, in: Capsule())
                        }

                        if comment.isUpLiked {
                            Text("UP主觉得很赞")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 1.5)
                                .background(BiliPalette.subtleFill, in: Capsule())
                        }
                    }

                    if comment.ctime > 0 || !comment.location.isEmpty {
                        HStack(spacing: 7) {
                            if comment.ctime > 0 {
                                Text(CommentsViewModel.formatCommentTime(comment.ctime))
                            }
                            if !comment.location.isEmpty {
                                Text(comment.location)
                                    .foregroundStyle(.secondary.opacity(0.85))
                            }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                }

                let foldLines = viewModel.settings?.commentFoldLines ?? 6
                let isLongComment = foldLines > 0 && (
                    comment.message.count > foldLines * 26
                    || comment.message.filter { $0 == "\n" }.count >= foldLines
                )
                let isExpanded = expandedCommentIDs.contains(comment.rpid)
                VStack(alignment: .leading, spacing: 4) {
                    BiliRichEmoteTextView(
                        message: comment.message,
                        emotes: comment.emotes,
                        font: .system(size: 15),
                        textColor: .primary
                    )
                    .lineSpacing(3.5)
                    .lineLimit((foldLines > 0 && !isExpanded) ? foldLines : nil)
                    .textSelection(.enabled)

                    if isLongComment {
                        Button(isExpanded ? "收起" : "展开全文") {
                            if isExpanded {
                                expandedCommentIDs.remove(comment.rpid)
                            } else {
                                expandedCommentIDs.insert(comment.rpid)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    }
                }

                if let translated = viewModel.translations[comment.rpid] {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Label("译文（\(translated.detectedSourceLanguage) → \(translated.targetLanguage)）", systemImage: "character.book.closed")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(translated.translatedText, forType: .string)
                                toastCenter?.show("已复制译文", systemImage: "doc.on.doc")
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 11.5))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("复制译文")
                        }
                        Text(translated.translatedText)
                            .font(.system(size: 14))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                }

                if !comment.pictures.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: BiliSpacing.sm) {
                            ForEach(comment.pictures.prefix(6), id: \.self) { imageURL in
                                Button {
                                    viewModel.previewImageURL = imageURL
                                } label: {
                                    BiliCachedImage(urlString: imageURL, variant: .thumbnail) {
                                        Rectangle()
                                            .fill(Color.secondary.opacity(0.14))
                                    }
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack(spacing: 14) {
                    Button {
                        Task { await viewModel.toggleLike(for: comment, toastCenter: toastCenter) }
                    } label: {
                        Label(
                            BiliNumberFormatter.formatCount(comment.like),
                            systemImage: comment.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
                        )
                        .foregroundStyle(comment.isLiked ? Color.accentColor : Color.primary.opacity(0.68))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.likingCommentIDs.contains(comment.rpid))

                    Button {
                        viewModel.activeSubReplyRoot = comment
                    } label: {
                        Label(
                            comment.replyCount > 0 ? "\(comment.replyCount) 条回复" : "回复",
                            systemImage: "bubble.right"
                        )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.primary.opacity(0.68))

                    Button {
                        Task { await viewModel.toggleTranslate(for: comment, toastCenter: toastCenter) }
                    } label: {
                        if viewModel.translatingIDs.contains(comment.rpid) {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label(
                                viewModel.translations[comment.rpid] == nil ? "翻译" : "收起译文",
                                systemImage: "character.bubble"
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(viewModel.translations[comment.rpid] == nil ? Color.primary.opacity(0.68) : Color.accentColor)

                    if currentUserMid > 0 && comment.mid == currentUserMid {
                        Button(role: .destructive) {
                            Task { await viewModel.deleteComment(comment, toastCenter: toastCenter) }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red.opacity(0.85))
                        .disabled(viewModel.deletingCommentIDs.contains(comment.rpid))
                    }
                }
                .font(.system(size: 12.5))

                if !comment.previewReplies.isEmpty || comment.replyCount > 0 {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(comment.previewReplies.prefix(3)) { sub in
                            BiliRichEmoteTextView(
                                message: sub.message,
                                emotes: sub.emotes,
                                font: .system(size: 13.5),
                                textColor: .primary.opacity(0.82),
                                prefixText: Text("\(sub.uname.isEmpty ? "哔哩用户" : sub.uname)：")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.primary),
                                isCompact: true
                            )
                            .lineSpacing(2.5)
                            .lineLimit(3)
                        }

                        if comment.replyCount > comment.previewReplies.count || comment.replyCount > 0 {
                            Button {
                                viewModel.activeSubReplyRoot = comment
                            } label: {
                                Text("查看全部 \(comment.replyCount) 条回复")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                    )
                }
            }
        }
        .contextMenu {
            Button {
                Task {
                    try? await ReplyM24Service(client: viewModel.replyService.client).hateReply(
                        oid: comment.oid, type: viewModel.replyType, rpid: comment.rpid, isHate: true
                    )
                    toastCenter?.show("已点踩该评论", systemImage: "hand.thumbsdown")
                }
            } label: {
                Label("点踩评论", systemImage: "hand.thumbsdown")
            }
            Button {
                Task {
                    try? await ReplyM24Service(client: viewModel.replyService.client).topReply(
                        oid: comment.oid, type: viewModel.replyType, rpid: comment.rpid, isTop: !comment.isPinned
                    )
                    toastCenter?.show(comment.isPinned ? "已请求取消置顶" : "已请求置顶评论", systemImage: "pin")
                }
            } label: {
                Label(comment.isPinned ? "取消置顶（UP主）" : "置顶评论（UP主）", systemImage: "pin")
            }
            Divider()
            Button(role: .destructive) {
                Task {
                    try? await ReplyM24Service(client: viewModel.replyService.client).reportReply(
                        oid: comment.oid, type: viewModel.replyType, rpid: comment.rpid
                    )
                    toastCenter?.show("已举报该评论", systemImage: "flag")
                }
            } label: {
                Label("举报评论", systemImage: "flag")
            }
        }
    }

    private var standardBody: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            HStack(spacing: BiliSpacing.sm) {
                Text("评论区")
                    .font(.headline)

                Picker("评论排序", selection: $viewModel.sortMode) {
                    ForEach(ReplySortMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .onChange(of: viewModel.sortMode) { _, _ in
                    Task { await viewModel.refresh() }
                }

                TextField("筛选评论关键词…", text: $viewModel.filterKeyword)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 180)

                Spacer()

                if let antiFraud = viewModel.lastAntiFraudResult {
                    AntiFraudStatusBadge(result: antiFraud)
                }

                Button {
                    isPresentingMyReplies = true
                } label: {
                    Label("我的评论", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    Label("刷新评论", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.isLoading)
            }

            composerBar(isCompactDock: false)
            if let toastCenter {
                CommentImageAttachmentsBar(
                    client: viewModel.replyService.client,
                    uploadedImages: $viewModel.uploadedImages,
                    toastCenter: toastCenter
                )
            }
            commentsListContent
        }
    }

    private var compactSidebarBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                BiliCapsuleSearchField("搜索评论或用户…", text: $viewModel.filterKeyword)

                Menu {
                    ForEach(ReplySortMode.allCases) { mode in
                        Button {
                            guard viewModel.sortMode != mode else { return }
                            viewModel.sortMode = mode
                            Task { await viewModel.refresh() }
                        } label: {
                            if viewModel.sortMode == mode {
                                Label(mode.displayName, systemImage: "checkmark")
                            } else {
                                Text(mode.displayName)
                            }
                        }
                    }
                } label: {
                    Label(viewModel.sortMode == .hot ? "最热" : "最新", systemImage: "arrow.up.arrow.down")
                        .biliFont(.meta)
                        .foregroundStyle(.primary.opacity(0.82))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(BiliPalette.subtleFill, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(BiliPalette.hairline, lineWidth: 0.7)
                        .allowsHitTesting(false)
                }
                .help("切换评论排序")

                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.78))
                        .frame(width: 26, height: 26)
                        .background(BiliPalette.subtleFill, in: Circle())
                        .overlay {
                            Circle()
                                .strokeBorder(BiliPalette.hairline, lineWidth: 0.7)
                                .allowsHitTesting(false)
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isLoading)
                .help("刷新评论")
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: BiliSpacing.md) {
                    commentsListContent
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }

            Divider()
                .opacity(0.35)

            composerBar(isCompactDock: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var commentsListContent: some View {
        if viewModel.isLoading && viewModel.comments.isEmpty {
            HStack(spacing: BiliSpacing.sm) {
                ProgressView()
                    .controlSize(.small)
                Text("正在加载评论…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, BiliSpacing.lg)
        } else if let error = viewModel.errorMessage, viewModel.comments.isEmpty {
            VStack(spacing: BiliSpacing.sm) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    Task { await viewModel.refresh() }
                }
                .biliGlassButton(prominent: false)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, BiliSpacing.lg)
        } else if viewModel.filteredComments.isEmpty {
            ContentUnavailableView(
                viewModel.filterKeyword.isEmpty ? "暂无评论" : "未找到匹配评论",
                systemImage: viewModel.filterKeyword.isEmpty ? "bubble.left" : "magnifyingglass",
                description: viewModel.filterKeyword.isEmpty ? nil : Text("未找到包含「\(viewModel.filterKeyword)」的评论")
            )
            .padding(.vertical, BiliSpacing.lg)
        } else {
            LazyVStack(alignment: .leading, spacing: BiliSpacing.md) {
                ForEach(viewModel.filteredComments) { comment in
                    commentRow(comment)
                    Divider().opacity(0.45)
                }
            }

            if viewModel.hasMore {
                HStack {
                    Spacer()
                    if viewModel.isLoadingMore {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("加载更多评论") {
                            Task { await viewModel.loadMore() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .padding(.top, BiliSpacing.sm)
            }
        }
    }

    private func commentAvatar(url: String, size: CGFloat) -> some View {
        BiliAvatarView(urlString: url, size: size)
    }
}

@MainActor
@Observable
private final class SubRepliesViewModel {
    private let replyService: ReplyService
    let oid: Int64
    let replyType: Int
    var rootComment: ReplyComment

    var replies: [ReplyComment] = []
    var currentPage = 1
    var totalCount = 0
    var hasMore = false
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    var replyTarget: ReplyComment?
    var composerText = ""
    var searchKeyword = ""
    var isLoadingAllForSearch = false
    var isSubmitting = false
    var likingIDs: Set<Int64> = []
    var deletingIDs: Set<Int64> = []
    var translations: [Int64: CommentTranslationResult] = [:]
    var translatingIDs: Set<Int64> = []
    private let translateService = CommentTranslateService()
    let toastCenter = BiliToastCenter()

    var filteredReplies: [ReplyComment] {
        let kw = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return replies }
        return replies.filter { reply in
            reply.message.localizedCaseInsensitiveContains(kw)
                || reply.uname.localizedCaseInsensitiveContains(kw)
        }
    }

    init(oid: Int64, replyType: Int, rootComment: ReplyComment, replyService: ReplyService) {
        self.oid = oid
        self.replyType = replyType > 0 ? replyType : 1
        self.rootComment = rootComment
        self.replyService = replyService
        self.totalCount = rootComment.replyCount
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let page = try await replyService.fetchSubReplies(
                oid: oid,
                root: rootComment.rpid,
                type: replyType,
                page: 1,
                pageSize: 20
            )
            if let fetchedRoot = page.root {
                rootComment = fetchedRoot
            }
            replies = page.replies
            currentPage = page.page
            totalCount = page.totalCount
            hasMore = page.hasMore
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard hasMore, !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        errorMessage = nil
        defer { isLoadingMore = false }

        do {
            let nextPage = currentPage + 1
            let page = try await replyService.fetchSubReplies(
                oid: oid,
                root: rootComment.rpid,
                type: replyType,
                page: nextPage,
                pageSize: 20
            )
            var existingIDs = Set(replies.map(\.id))
            for reply in page.replies where existingIDs.insert(reply.id).inserted {
                replies.append(reply)
            }
            currentPage = page.page
            totalCount = page.totalCount
            hasMore = page.hasMore && !page.replies.isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadAllPagesForSearch(maxExtraPages: Int = 8) async {
        guard !isLoadingAllForSearch, hasMore else { return }
        isLoadingAllForSearch = true
        defer { isLoadingAllForSearch = false }
        var fetchedPages = 0
        while hasMore && fetchedPages < maxExtraPages {
            await loadMore()
            fetchedPages += 1
        }
    }

    func toggleTranslate(for comment: ReplyComment) async {
        if translations[comment.rpid] != nil {
            translations.removeValue(forKey: comment.rpid)
            return
        }
        guard !translatingIDs.contains(comment.rpid) else { return }
        translatingIDs.insert(comment.rpid)
        defer { translatingIDs.remove(comment.rpid) }
        do {
            let result = try await translateService.translate(text: comment.message, targetLanguage: "zh-CN")
            translations[comment.rpid] = result
        } catch {
            toastCenter.show("翻译失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
        }
    }

    func submitReply(onChanged: (Int, ReplyComment?) -> Void) async {
        let trimmed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }

        let parentID = replyTarget?.rpid ?? rootComment.rpid
        let finalMessage: String
        if let target = replyTarget, target.rpid != rootComment.rpid, !target.uname.isEmpty {
            finalMessage = "回复 @\(target.uname) :\(trimmed)"
        } else {
            finalMessage = trimmed
        }

        do {
            let created = try await replyService.postReply(
                oid: oid,
                message: finalMessage,
                type: replyType,
                root: rootComment.rpid,
                parent: parentID
            )
            composerText = ""
            replyTarget = nil
            replies.append(created)
            totalCount += 1
            onChanged(1, created)
            toastCenter.show("回复已发送", systemImage: "paperplane.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再发表回复", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("发送回复失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleLike(for comment: ReplyComment) async {
        guard !likingIDs.contains(comment.rpid) else { return }
        likingIDs.insert(comment.rpid)
        defer { likingIDs.remove(comment.rpid) }

        let targetLiked = !comment.isLiked
        let targetLikeCount = max(0, comment.like + (targetLiked ? 1 : -1))
        let updated = comment.withLikeState(isLiked: targetLiked, like: targetLikeCount)

        if comment.rpid == rootComment.rpid {
            rootComment = updated
        } else if let idx = replies.firstIndex(where: { $0.rpid == comment.rpid }) {
            replies[idx] = updated
        }

        do {
            try await replyService.setReplyLike(
                oid: comment.oid,
                rpid: comment.rpid,
                liked: targetLiked,
                type: replyType
            )
        } catch BiliAPIError.unauthenticated {
            revertLike(comment)
            toastCenter.show("请先登录后再点赞", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            revertLike(comment)
            toastCenter.show("点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func deleteSubReply(_ comment: ReplyComment, onChanged: (Int, ReplyComment?) -> Void) async {
        guard !deletingIDs.contains(comment.rpid) else { return }
        deletingIDs.insert(comment.rpid)
        defer { deletingIDs.remove(comment.rpid) }

        do {
            try await replyService.deleteReply(oid: comment.oid, rpid: comment.rpid, type: replyType)
            replies.removeAll { $0.rpid == comment.rpid }
            totalCount = max(0, totalCount - 1)
            onChanged(-1, nil)
            toastCenter.show("已删除回复", systemImage: "trash")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再删除", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("删除失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    private func revertLike(_ original: ReplyComment) {
        if original.rpid == rootComment.rpid {
            rootComment = original
        } else if let idx = replies.firstIndex(where: { $0.rpid == original.rpid }) {
            replies[idx] = original
        }
    }
}

private struct SubRepliesSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: SubRepliesViewModel
    @State private var previewImageURL: String?
    @State private var useTreeMode = false
    let currentUserMid: Int64
    let foldDepth: Int
    let onSubReplyChanged: (Int, ReplyComment?) -> Void

    init(
        oid: Int64,
        replyType: Int,
        rootComment: ReplyComment,
        replyService: ReplyService,
        currentUserMid: Int64,
        foldDepth: Int = 3,
        onSubReplyChanged: @escaping (Int, ReplyComment?) -> Void
    ) {
        _viewModel = State(
            initialValue: SubRepliesViewModel(
                oid: oid,
                replyType: replyType,
                rootComment: rootComment,
                replyService: replyService
            )
        )
        self.currentUserMid = currentUserMid
        self.foldDepth = foldDepth
        self.onSubReplyChanged = onSubReplyChanged
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(
                title: "评论详情（共 \(viewModel.totalCount) 条回复）",
                onClose: { dismiss() }
            )

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("楼内搜索回复内容或用户名…", text: $viewModel.searchKeyword)
                    .textFieldStyle(.plain)
                    .biliFont(.body)
                if !viewModel.searchKeyword.isEmpty {
                    Button {
                        viewModel.searchKeyword = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    useTreeMode.toggle()
                } label: {
                    Label(useTreeMode ? "平铺视图" : "树形折叠", systemImage: useTreeMode ? "list.bullet" : "list.bullet.indent")
                        .biliFont(.meta)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if viewModel.hasMore {
                    Button {
                        Task { await viewModel.loadAllPagesForSearch() }
                    } label: {
                        if viewModel.isLoadingAllForSearch {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text("加载更多楼层")
                                .biliFont(.meta)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(viewModel.isLoadingAllForSearch)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.04))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: BiliSpacing.md) {
                    subReplyRow(viewModel.rootComment, isRoot: true)
                    Divider()

                    if viewModel.isLoading && viewModel.replies.isEmpty {
                        HStack(spacing: BiliSpacing.sm) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在加载楼中楼回复…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, BiliSpacing.md)
                    } else if let error = viewModel.errorMessage, viewModel.replies.isEmpty {
                        HStack(spacing: BiliSpacing.sm) {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                            Text(error)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Button("重试") {
                                Task { await viewModel.refresh() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    } else if viewModel.filteredReplies.isEmpty {
                        Text(viewModel.searchKeyword.isEmpty ? "暂无楼中楼回复，来抢沙发吧" : "未在当前已加载楼层中找到包含「\(viewModel.searchKeyword)」的回复")
                            .biliFont(.body)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, BiliSpacing.sm)
                    } else {
                        if useTreeMode {
                            ThreadedSubRepliesTreeView(
                                rootReply: viewModel.rootComment,
                                subReplies: viewModel.filteredReplies,
                                foldDepth: foldDepth
                            )
                        } else {
                            LazyVStack(alignment: .leading, spacing: BiliSpacing.md) {
                                ForEach(viewModel.filteredReplies) { reply in
                                    subReplyRow(reply, isRoot: false)
                                    Divider()
                                }
                            }
                        }

                        if viewModel.hasMore {
                            HStack {
                                Spacer()
                                if viewModel.isLoadingMore {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Button("加载更多回复") {
                                        Task { await viewModel.loadMore() }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                Spacer()
                            }
                        }
                    }
                }
                .padding(BiliSpacing.md)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                if let target = viewModel.replyTarget {
                    HStack(spacing: 6) {
                        Text("回复 @\(target.uname)")
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                        Button {
                            viewModel.replyTarget = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: BiliSpacing.sm) {
                    TextField(
                        viewModel.replyTarget == nil ? "回复楼主…" : "输入回复内容…",
                        text: $viewModel.composerText,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .biliFont(.body)
                    .lineLimit(1...3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
                    )
                    .onSubmit {
                        Task { await viewModel.submitReply(onChanged: onSubReplyChanged) }
                    }

                    Button {
                        Task { await viewModel.submitReply(onChanged: onSubReplyChanged) }
                    } label: {
                        if viewModel.isSubmitting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("发送", systemImage: "paperplane.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSubmitting)
                }
            }
            .padding(BiliSpacing.md)
        }
        .frame(width: 560, height: 620)
        .biliToastHost(center: viewModel.toastCenter)
        .sheet(isPresented: Binding(
            get: { previewImageURL != nil },
            set: { if !$0 { previewImageURL = nil } }
        )) {
            if let imageURL = previewImageURL {
                CommentImagePreviewSheet(imageURL: imageURL) {
                    previewImageURL = nil
                }
            }
        }
        .task {
            await viewModel.refresh()
        }
    }

    private func subReplyRow(_ comment: ReplyComment, isRoot: Bool) -> some View {
        HStack(alignment: .top, spacing: BiliSpacing.sm) {
            BiliAvatarView(urlString: comment.avatar, size: isRoot ? 32 : 26)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: BiliSpacing.sm) {
                    Text(comment.uname.isEmpty ? "哔哩用户" : comment.uname)
                        .font(.subheadline)
                        .fontWeight(isRoot ? .semibold : .medium)
                    if isRoot {
                        Text("楼主")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    if comment.ctime > 0 {
                        Text(CommentsViewModel.formatCommentTime(comment.ctime))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !comment.location.isEmpty {
                        Text(comment.location)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                BiliRichEmoteTextView(
                    message: comment.message,
                    emotes: comment.emotes,
                    font: .body
                )
                .textSelection(.enabled)

                if let translated = viewModel.translations[comment.rpid] {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("译文（\(translated.detectedSourceLanguage) → \(translated.targetLanguage)）")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(translated.translatedText)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: BiliRadius.badge, style: .continuous))
                }

                if !comment.pictures.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(comment.pictures.prefix(4), id: \.self) { imageURL in
                            Button {
                                previewImageURL = imageURL
                            } label: {
                                BiliCachedImage(urlString: imageURL, variant: .thumbnail) {
                                    Rectangle()
                                        .fill(Color.secondary.opacity(0.14))
                                }
                                .frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.badge, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack(spacing: BiliSpacing.md) {
                    Button {
                        Task { await viewModel.toggleLike(for: comment) }
                    } label: {
                        Label(
                            BiliNumberFormatter.formatCount(comment.like),
                            systemImage: comment.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
                        )
                        .foregroundStyle(comment.isLiked ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.likingIDs.contains(comment.rpid))

                    Button {
                        Task { await viewModel.toggleTranslate(for: comment) }
                    } label: {
                        if viewModel.translatingIDs.contains(comment.rpid) {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label(
                                viewModel.translations[comment.rpid] == nil ? "翻译" : "收起译文",
                                systemImage: "character.bubble"
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(viewModel.translations[comment.rpid] == nil ? Color.secondary : Color.accentColor)

                    if !isRoot {
                        Button {
                            viewModel.replyTarget = comment
                        } label: {
                            Label("回复", systemImage: "arrowshape.turn.up.left")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)

                        if currentUserMid > 0 && comment.mid == currentUserMid {
                            Button(role: .destructive) {
                                Task { await viewModel.deleteSubReply(comment, onChanged: onSubReplyChanged) }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.red.opacity(0.85))
                            .disabled(viewModel.deletingIDs.contains(comment.rpid))
                        }
                    }
                }
                .font(.caption)
            }
        }
    }
}

private struct CommentImagePreviewSheet: View {
    let imageURL: String
    let onClose: () -> Void

    @State private var isDownloadingOriginal = false
    @State private var statusMessage: String?

    private var originalURLString: String {
        BiliImageVariant.original.resolvedURLString(from: imageURL)
    }

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            HStack(spacing: BiliSpacing.sm) {
                Text("评论图片预览")
                    .font(.headline)

                Text("压缩预览")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(originalURLString, forType: .string)
                    statusMessage = "已复制原图链接"
                } label: {
                    Label("复制链接", systemImage: "link")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    Task { await downloadOriginalImage() }
                } label: {
                    if isDownloadingOriginal {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("下载中…")
                        }
                    } else {
                        Label("下载原图", systemImage: "arrow.down.circle.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isDownloadingOriginal)

                Button("关闭", action: onClose)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            ZStack {
                BiliCachedImage(urlString: imageURL, contentMode: .fit, variant: .preview) {
                    if let thumb = BiliImageCache.shared.memoryImage(for: imageURL, variant: .thumbnail) {
                        ZStack {
                            Image(nsImage: thumb)
                                .resizable()
                                .scaledToFit()
                                .opacity(0.85)
                            ProgressView()
                                .controlSize(.small)
                                .padding(10)
                                .biliGlass(.clear, in: Circle(), dimming: 0.16)
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
            .frame(maxWidth: 720, maxHeight: 540)
            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(minWidth: 560, minHeight: 460)
    }

    private func downloadOriginalImage() async {
        guard !isDownloadingOriginal else { return }
        isDownloadingOriginal = true
        statusMessage = nil
        defer { isDownloadingOriginal = false }

        do {
            let (data, suggestedFilename) = try await BiliImageCache.shared.downloadOriginalImageData(for: imageURL)
            let panel = NSSavePanel()
            panel.title = "保存原图"
            panel.nameFieldStringValue = suggestedFilename
            panel.canCreateDirectories = true
            if panel.runModal() == .OK, let destURL = panel.url {
                try data.write(to: destURL, options: .atomic)
                let sizeText = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                statusMessage = "原图已保存至 \(destURL.lastPathComponent)（\(sizeText)）"
            } else {
                statusMessage = "已取消保存"
            }
        } catch {
            statusMessage = "下载原图失败：\(error.localizedDescription)"
        }
    }
}

@MainActor
private final class BiliEmoteImageCache {
    static let shared = BiliEmoteImageCache()

    private let resizedCache = NSCache<NSString, NSImage>()

    private init() {
        resizedCache.countLimit = 400
    }

    func cachedResizedImage(url: String, pointHeight: CGFloat) -> NSImage? {
        let key = Self.cacheKey(url: url, pointHeight: pointHeight)
        return resizedCache.object(forKey: key as NSString)
    }

    func loadResizedImage(url: String, pointHeight: CGFloat) async -> NSImage? {
        let key = Self.cacheKey(url: url, pointHeight: pointHeight)
        if let existing = resizedCache.object(forKey: key as NSString) {
            return existing
        }
        guard let raw = await BiliImageCache.shared.loadImage(for: url, variant: .thumbnail) else {
            return nil
        }
        let resized = Self.resize(raw, targetHeight: pointHeight)
        resizedCache.setObject(resized, forKey: key as NSString)
        return resized
    }

    private static func cacheKey(url: String, pointHeight: CGFloat) -> String {
        "\(url)#h\(Int(pointHeight.rounded()))"
    }

    private static func resize(_ source: NSImage, targetHeight: CGFloat) -> NSImage {
        let srcSize = source.size
        let ratio = (srcSize.height > 0 && srcSize.width > 0) ? (srcSize.width / srcSize.height) : 1.0
        let clampedRatio = max(0.5, min(ratio, 3.0))
        let targetSize = NSSize(width: (targetHeight * clampedRatio).rounded(), height: targetHeight.rounded())
        let image = NSImage(size: targetSize, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Renders Bilibili comment text with inline emote images (`[doge]`, `[tv_斜眼笑]`, large stickers, etc.)
/// using native SwiftUI `Text` concatenation so mixed Chinese/Latin text and emotes wrap smoothly.
struct BiliRichEmoteTextView: View {
    private enum Segment: Hashable {
        case text(String)
        case emote(ReplyCommentEmote)
    }

    let message: String
    let emotes: [String: ReplyCommentEmote]
    var font: Font = .body
    var textColor: Color = .primary
    var prefixText: Text? = nil
    var isCompact: Bool = false

    @State private var loadedImages: [String: NSImage] = [:]

    private var segments: [Segment] {
        Self.parseSegments(message: message, emotes: emotes)
    }

    private var uniqueEmotes: [ReplyCommentEmote] {
        var seen = Set<String>()
        var result: [ReplyCommentEmote] = []
        for seg in segments {
            if case let .emote(emote) = seg, seen.insert(emote.url).inserted {
                result.append(emote)
            }
        }
        return result
    }

    private var taskKey: String {
        uniqueEmotes.map(\.url).joined(separator: "|")
    }

    var body: some View {
        let segs = segments
        let hasEmotes = segs.contains { if case .emote = $0 { return true }; return false }

        if !hasEmotes {
            if let prefixText {
                (prefixText + Text(message).font(font).foregroundStyle(textColor))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(message)
                    .font(font)
                    .foregroundStyle(textColor)
            }
        } else {
            buildRichText(from: segs)
                .fixedSize(horizontal: false, vertical: true)
                .task(id: taskKey) { [uniqueEmotes] in
                    await loadMissingEmotes(uniqueEmotes)
                }
        }
    }

    private func targetHeight(for emote: ReplyCommentEmote) -> CGFloat {
        if isCompact {
            return emote.size >= 2 ? 26 : 17
        }
        return emote.size >= 2 ? 44 : 22
    }

    private func baselineOffset(for emote: ReplyCommentEmote) -> CGFloat {
        if isCompact {
            return emote.size >= 2 ? -6 : -3
        }
        return emote.size >= 2 ? -10 : -4.5
    }

    private func buildRichText(from segs: [Segment]) -> Text {
        var combined = prefixText ?? Text("")
        for seg in segs {
            switch seg {
            case let .text(str):
                combined = combined + Text(str).font(font).foregroundStyle(textColor)
            case let .emote(emote):
                let height = targetHeight(for: emote)
                if let img = loadedImages[emote.url] ?? BiliEmoteImageCache.shared.cachedResizedImage(url: emote.url, pointHeight: height) {
                    combined = combined + Text(Image(nsImage: img)).baselineOffset(baselineOffset(for: emote))
                } else {
                    combined = combined + Text(emote.text).font(font).foregroundStyle(.secondary)
                }
            }
        }
        return combined
    }

    private func loadMissingEmotes(_ list: [ReplyCommentEmote]) async {
        guard !list.isEmpty else { return }
        var updates: [String: NSImage] = [:]
        for emote in list {
            let height = targetHeight(for: emote)
            if let cached = BiliEmoteImageCache.shared.cachedResizedImage(url: emote.url, pointHeight: height) {
                if loadedImages[emote.url] == nil {
                    updates[emote.url] = cached
                }
                continue
            }
            if let img = await BiliEmoteImageCache.shared.loadResizedImage(url: emote.url, pointHeight: height) {
                updates[emote.url] = img
            }
        }
        if !Task.isCancelled, !updates.isEmpty {
            for (url, img) in updates {
                loadedImages[url] = img
            }
        }
    }

    private static func parseSegments(message: String, emotes: [String: ReplyCommentEmote]) -> [Segment] {
        guard !message.isEmpty, !emotes.isEmpty, message.contains("[") else {
            return [.text(message)]
        }

        var result: [Segment] = []
        var textStart = message.startIndex
        var cursor = message.startIndex

        while cursor < message.endIndex {
            if message[cursor] == "[" {
                if let closeIdx = message[cursor...].firstIndex(of: "]") {
                    let tokenEnd = message.index(after: closeIdx)
                    let token = String(message[cursor..<tokenEnd])
                    if let emote = emotes[token] {
                        if textStart < cursor {
                            result.append(.text(String(message[textStart..<cursor])))
                        }
                        result.append(.emote(emote))
                        cursor = tokenEnd
                        textStart = tokenEnd
                        continue
                    }
                }
            }
            cursor = message.index(after: cursor)
        }

        if textStart < message.endIndex {
            result.append(.text(String(message[textStart..<message.endIndex])))
        }
        return result.isEmpty ? [.text(message)] : result
    }
}
