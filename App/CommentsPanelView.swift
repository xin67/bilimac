import AppKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

private struct ImageGalleryPreviewPayload: Identifiable, Equatable {
    let id = UUID()
    let images: [String]
    let initialIndex: Int
}

private enum SubReplySortMode: Int, CaseIterable, Identifiable, Sendable {
    case latest = 0
    case hot = 1

    var id: Int { rawValue }
    var displayName: String {
        switch self {
        case .latest: return "按时间"
        case .hot: return "按热度"
        }
    }
}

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
    var hatingCommentIDs: Set<Int64> = []
    var deletingCommentIDs: Set<Int64> = []

    var emotePackages: [ReplyEmotePackage] = ReplyEmotePackage.builtInDefaultPackages
    var emotes: [ReplyEmoteItem] = ReplyEmoteItem.builtInDefaults
    var hasLoadedEmotes = false

    var activeSubReplyRoot: ReplyComment?
    var activeSubReplyTargetRpid: Int64?
    fileprivate var previewGallery: ImageGalleryPreviewPayload?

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
        if let fetchedPackages = try? await replyService.fetchReplyEmotePackages(), !fetchedPackages.isEmpty {
            emotePackages = fetchedPackages
            emotes = fetchedPackages.flatMap(\.emotes)
        }
    }

    private var loadGeneration: UInt64 = 0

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
        if self.oid > 0 && self.oid != oid {
            CommentDraftStore.shared.saveDraft(composerText, replyType: replyType, oid: self.oid)
            uploadedImages = []
            lastAntiFraudResult = nil
        }
        self.oid = oid
        self.composerText = CommentDraftStore.shared.draft(replyType: replyType, oid: oid)
        await refresh()
    }

    func persistCurrentDraft() {
        guard oid > 0 else { return }
        CommentDraftStore.shared.saveDraft(composerText, replyType: replyType, oid: oid)
    }

    func refresh() async {
        guard oid > 0 else { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        let targetOid = oid
        let targetSort = sortMode.rawValue
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        defer {
            if gen == loadGeneration {
                isLoading = false
            }
        }

        do {
            let fetched = try await replyService.fetchReplies(
                oid: targetOid,
                type: replyType,
                page: 1,
                sort: targetSort
            )
            guard gen == loadGeneration else { return }
            currentPage = 1
            comments = fetched
            hasMore = fetched.count >= 20
        } catch {
            guard gen == loadGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard oid > 0, hasMore, !isLoading, !isLoadingMore else { return }
        let gen = loadGeneration
        let targetOid = oid
        let targetSort = sortMode.rawValue
        let nextPage = currentPage + 1
        isLoadingMore = true
        errorMessage = nil
        defer {
            if gen == loadGeneration {
                isLoadingMore = false
            }
        }

        do {
            let fetched = try await replyService.fetchReplies(
                oid: targetOid,
                type: replyType,
                page: nextPage,
                sort: targetSort
            )
            guard gen == loadGeneration else { return }
            if fetched.isEmpty {
                hasMore = false
                return
            }
            var existingIDs = Set(comments.map(\.id))
            for reply in fetched where existingIDs.insert(reply.id).inserted {
                comments.append(reply)
            }
            currentPage = nextPage
            hasMore = fetched.count >= 20
        } catch {
            guard gen == loadGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func postRootComment(toastCenter: BiliToastCenter?) async {
        let trimmed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard oid > 0, (!trimmed.isEmpty || !uploadedImages.isEmpty), !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let m24 = ReplyM24Service(client: replyService.client)
            let postedRpid: Int64
            let displayMessage = trimmed.isEmpty ? "[图片评论]" : trimmed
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
            CommentDraftStore.shared.clearDraft(replyType: replyType, oid: oid)
            if settings?.recordMyReplies == true {
                recordMyReply(rpid: postedRpid, message: displayMessage)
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

    func recordMyReply(rpid: Int64, message: String) {
        guard settings?.recordMyReplies == true else { return }
        myReplyRecords.insert(
            MyReplyRecord(
                id: rpid > 0 ? rpid : Int64(Date().timeIntervalSince1970 * 1000),
                oid: oid,
                type: replyType,
                message: message,
                ctime: Int64(Date().timeIntervalSince1970)
            ),
            at: 0
        )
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

    func toggleHate(for comment: ReplyComment, toastCenter: BiliToastCenter?) async {
        guard !hatingCommentIDs.contains(comment.rpid) else { return }
        hatingCommentIDs.insert(comment.rpid)
        defer { hatingCommentIDs.remove(comment.rpid) }

        let targetHated = !comment.isHated
        replaceComment(comment.withHateState(isHated: targetHated))

        do {
            try await ReplyM24Service(client: replyService.client).hateReply(
                oid: comment.oid,
                type: replyType,
                rpid: comment.rpid,
                isHate: targetHated
            )
            toastCenter?.show(targetHated ? "已点踩该评论" : "已取消点踩", systemImage: targetHated ? "hand.thumbsdown.fill" : "hand.thumbsdown")
        } catch BiliAPIError.unauthenticated {
            replaceComment(comment)
            toastCenter?.show("请先在侧边栏扫码登录账号后再点踩评论", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            replaceComment(comment)
            toastCenter?.show("点踩操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func togglePin(for comment: ReplyComment, toastCenter: BiliToastCenter?) async {
        let targetPinned = !comment.isPinned
        do {
            try await ReplyM24Service(client: replyService.client).topReply(
                oid: comment.oid,
                type: replyType,
                rpid: comment.rpid,
                isTop: targetPinned
            )
            replaceComment(comment.withPinned(targetPinned))
            toastCenter?.show(targetPinned ? "已置顶该评论" : "已取消置顶", systemImage: targetPinned ? "pin.fill" : "pin.slash")
            await refresh()
        } catch BiliAPIError.unauthenticated {
            toastCenter?.show("请先登录后再操作置顶", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter?.show("置顶操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func reportComment(_ comment: ReplyComment, toastCenter: BiliToastCenter?) async {
        do {
            try await ReplyM24Service(client: replyService.client).reportReply(
                oid: comment.oid,
                type: replyType,
                rpid: comment.rpid
            )
            toastCenter?.show("已提交举报", systemImage: "flag.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter?.show("请先登录后再举报评论", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter?.show("举报失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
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

    func syncRootAfterSubReplyChange(
        rootRpid: Int64,
        replyCountDelta: Int,
        addedPreview: ReplyComment? = nil,
        deletedRpid: Int64? = nil
    ) {
        guard let idx = comments.firstIndex(where: { $0.rpid == rootRpid }) else { return }
        let existing = comments[idx]
        var nextPreviews = existing.previewReplies
        if let deletedRpid {
            nextPreviews.removeAll { $0.rpid == deletedRpid }
        }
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

    func syncRootLikeState(rootRpid: Int64, isLiked: Bool, like: Int64) {
        guard let idx = comments.firstIndex(where: { $0.rpid == rootRpid }) else { return }
        comments[idx] = comments[idx].withLikeState(isLiked: isLiked, like: like)
    }

    func syncRootHateState(rootRpid: Int64, isHated: Bool) {
        guard let idx = comments.firstIndex(where: { $0.rpid == rootRpid }) else { return }
        comments[idx] = comments[idx].withHateState(isHated: isHated)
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
    var upMid: Int64 = 0
    var toastCenter: BiliToastCenter? = nil
    var isCompactSidebar: Bool = false
    var onSeekTimestamp: ((Double) -> Void)? = nil

    @State private var isShowingEmotePopover = false
    @State private var isShowingMentionPopover = false
    @State private var isPresentingMyReplies = false
    @State private var expandedCommentIDs: Set<Int64> = []

    private var canPinAsUp: Bool {
        guard currentUserMid > 0 else { return false }
        if upMid > 0 { return currentUserMid == upMid }
        return viewModel.comments.contains { $0.isUpAuthor && $0.mid == currentUserMid }
    }

    var body: some View {
        Group {
            if isCompactSidebar {
                compactSidebarBody
            } else {
                standardBody
            }
        }
        .sheet(item: $viewModel.activeSubReplyRoot, onDismiss: {
            viewModel.activeSubReplyTargetRpid = nil
        }) { rootComment in
            SubRepliesSheetView(
                oid: oid,
                replyType: viewModel.replyType,
                rootComment: rootComment,
                targetRpid: viewModel.activeSubReplyTargetRpid,
                replyService: viewModel.replyService,
                settings: viewModel.settings,
                currentUserMid: currentUserMid,
                upMid: upMid,
                foldDepth: viewModel.settings?.commentTreeFoldDepth ?? 3,
                emotePackages: viewModel.emotePackages,
                onLoadEmotes: { await viewModel.loadEmotesIfNeeded() },
                onSeekTimestamp: onSeekTimestamp,
                onSubReplyChanged: { delta, added, deletedRpid in
                    viewModel.syncRootAfterSubReplyChange(
                        rootRpid: rootComment.rpid,
                        replyCountDelta: delta,
                        addedPreview: added,
                        deletedRpid: deletedRpid
                    )
                },
                onRootLikeChanged: { isLiked, likeCount in
                    viewModel.syncRootLikeState(rootRpid: rootComment.rpid, isLiked: isLiked, like: likeCount)
                },
                onRootHateChanged: { isHated in
                    viewModel.syncRootHateState(rootRpid: rootComment.rpid, isHated: isHated)
                },
                onRecordMyReply: { rpid, message in
                    viewModel.recordMyReply(rpid: rpid, message: message)
                }
            )
        }
        .sheet(item: $viewModel.previewGallery) { payload in
            CommentImagePreviewSheet(
                images: payload.images,
                initialIndex: payload.initialIndex
            ) {
                viewModel.previewGallery = nil
            }
        }
        .sheet(isPresented: $isPresentingMyReplies) {
            MyRepliesSheetView(records: viewModel.myReplyRecords) { urlString in
                if let url = URL(string: urlString) {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .onChange(of: viewModel.composerText) { _, _ in
            viewModel.persistCurrentDraft()
        }
        .task(id: oid) {
            await viewModel.loadIfNeeded(oid: oid)
        }
    }

    private func composerBar(isCompactDock: Bool = false) -> some View {
        let isDisabled = (viewModel.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && viewModel.uploadedImages.isEmpty) || viewModel.isSubmitting
        let attachmentsBar = CommentImageAttachmentsBar(
            client: viewModel.replyService.client,
            uploadedImages: $viewModel.uploadedImages,
            toastCenter: toastCenter,
            isCompact: isCompactDock
        )

        return VStack(alignment: .leading, spacing: 6) {
            if isCompactDock && !viewModel.uploadedImages.isEmpty {
                attachmentsBar
            }

            HStack(spacing: 6) {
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
                    ReplyEmotePopoverView(packages: viewModel.emotePackages) { token in
                        viewModel.composerText += token
                        isShowingEmotePopover = false
                    }
                }

                Button {
                    isShowingMentionPopover.toggle()
                } label: {
                    Image(systemName: "at")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.76))
                        .frame(width: 26, height: 26)
                        .background(BiliPalette.subtleFill, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("搜索并提及用户 (@)")
                .popover(isPresented: $isShowingMentionPopover) {
                    ReplyMentionPopoverView(
                        replyService: viewModel.replyService,
                        recentUsers: Array(Set(viewModel.comments.prefix(15).map(\.uname).filter { !$0.isEmpty })).sorted()
                    ) { uname in
                        viewModel.composerText += "@\(uname) "
                        isShowingMentionPopover = false
                    } onInsertRawAt: {
                        viewModel.composerText += "@"
                        isShowingMentionPopover = false
                    }
                }

                if isCompactDock {
                    attachmentsBar.pickButton
                }

                HStack(spacing: 6) {
                    TextField(
                        viewModel.uploadedImages.isEmpty ? "发一条友善的评论…" : "配一句说明或直接发图…",
                        text: $viewModel.composerText,
                        axis: .vertical
                    )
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
                                .background(isDisabled ? BiliPalette.subtleFill : Color.biliThemeAccent, in: Circle())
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
                VStack(alignment: .leading, spacing: 3) {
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
                                    .foregroundStyle(comment.isVip ? BiliPalette.biliPink : .primary)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(comment.uname.isEmpty ? "哔哩用户" : comment.uname)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(comment.isVip ? BiliPalette.biliPink : .primary)
                                .lineLimit(1)
                        }

                        CommentUserBadgesView(
                            comment: comment,
                            upMid: upMid,
                            showPinned: true,
                            showUpLiked: true
                        )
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
                let charsPerLine = isCompactSidebar ? 14 : 26
                let isLongComment = foldLines > 0 && (
                    comment.message.count > foldLines * charsPerLine
                    || comment.message.filter { $0 == "\n" }.count >= foldLines
                )
                let isExpanded = expandedCommentIDs.contains(comment.rpid)
                VStack(alignment: .leading, spacing: 4) {
                    BiliRichEmoteTextView(
                        message: comment.message,
                        emotes: comment.emotes,
                        font: .system(size: 15),
                        textColor: .primary,
                        onSeekTimestamp: onSeekTimestamp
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
                        .foregroundStyle(Color.biliThemeAccent)
                    }
                }

                if let note = comment.note {
                    commentNoteCard(note)
                }

                if !comment.pictures.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: BiliSpacing.sm) {
                            ForEach(Array(comment.pictures.prefix(9).enumerated()), id: \.offset) { idx, imageURL in
                                Button {
                                    viewModel.previewGallery = ImageGalleryPreviewPayload(
                                        images: comment.pictures,
                                        initialIndex: idx
                                    )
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
                        .foregroundStyle(comment.isLiked ? Color.biliThemeAccent : Color.primary.opacity(0.68))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.likingCommentIDs.contains(comment.rpid))

                    Button {
                        Task { await viewModel.toggleHate(for: comment, toastCenter: toastCenter) }
                    } label: {
                        Image(systemName: comment.isHated ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                            .foregroundStyle(comment.isHated ? BiliPalette.biliPink : Color.primary.opacity(0.58))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.hatingCommentIDs.contains(comment.rpid))
                    .help(comment.isHated ? "取消点踩" : "点踩")

                    Button {
                        viewModel.activeSubReplyTargetRpid = nil
                        viewModel.activeSubReplyRoot = comment
                    } label: {
                        Label(
                            comment.replyCount > 0 ? "\(comment.replyCount) 条回复" : "回复",
                            systemImage: "bubble.right"
                        )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.primary.opacity(0.68))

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
                            Button {
                                viewModel.activeSubReplyTargetRpid = sub.rpid
                                viewModel.activeSubReplyRoot = comment
                            } label: {
                                BiliRichEmoteTextView(
                                    message: sub.message,
                                    emotes: sub.emotes,
                                    font: .system(size: 13.5),
                                    textColor: .primary.opacity(0.82),
                                    prefixText: Text("\(sub.uname.isEmpty ? "哔哩用户" : sub.uname)：")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(sub.isVip ? BiliPalette.biliPink : .primary),
                                    isCompact: true,
                                    onSeekTimestamp: onSeekTimestamp
                                )
                                .lineSpacing(2.5)
                                .lineLimit(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        if comment.replyCount > comment.previewReplies.count || comment.replyCount > 0 {
                            Button {
                                viewModel.activeSubReplyTargetRpid = nil
                                viewModel.activeSubReplyRoot = comment
                            } label: {
                                Text("查看全部 \(comment.replyCount) 条回复")
                                    .font(.system(size: 13, weight: .medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.biliThemeAccent)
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
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(comment.message, forType: .string)
                toastCenter?.show("已复制评论内容", systemImage: "doc.on.doc")
            } label: {
                Label("复制评论文本", systemImage: "doc.on.doc")
            }
            Button {
                CommentCardImageExporter.exportPNG(comment: comment, upMid: upMid, toastCenter: toastCenter)
            } label: {
                Label("保存评论卡片为图片…", systemImage: "photo")
            }
            Divider()
            Button {
                Task { await viewModel.toggleHate(for: comment, toastCenter: toastCenter) }
            } label: {
                Label(comment.isHated ? "取消点踩" : "点踩评论", systemImage: comment.isHated ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
            if canPinAsUp {
                Button {
                    Task { await viewModel.togglePin(for: comment, toastCenter: toastCenter) }
                } label: {
                    Label(comment.isPinned ? "取消置顶（UP主）" : "置顶评论（UP主）", systemImage: "pin")
                }
            }
            Divider()
            Button(role: .destructive) {
                Task { await viewModel.reportComment(comment, toastCenter: toastCenter) }
            } label: {
                Label("举报评论", systemImage: "flag")
            }
        }
    }

    private func commentNoteCard(_ note: ReplyCommentNote) -> some View {
        let resolvedURL: URL? = {
            if !note.clickURL.isEmpty, let url = URL(string: note.clickURL) {
                return url
            }
            if note.cvid > 0 {
                return URL(string: "\(BiliHost.web)/read/cv\(note.cvid)")
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label("视频笔记", systemImage: "note.text")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.biliThemeAccent)
                if note.cvid > 0 {
                    Text("cv\(note.cvid)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let resolvedURL {
                    Button {
                        NSWorkspace.shared.open(resolvedURL)
                    } label: {
                        Label("查看笔记", systemImage: "arrow.up.right.square")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.biliThemeAccent)
                }
            }

            if !note.summary.isEmpty {
                Text(note.summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            if !note.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(note.images.prefix(6).enumerated()), id: \.offset) { idx, imgURL in
                            Button {
                                viewModel.previewGallery = ImageGalleryPreviewPayload(
                                    images: note.images,
                                    initialIndex: idx
                                )
                            } label: {
                                BiliCachedImage(urlString: imgURL, variant: .thumbnail) {
                                    Rectangle().fill(Color.secondary.opacity(0.14))
                                }
                                .frame(width: 78, height: 78)
                                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.badge, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .biliCardSurface(cornerRadius: BiliRadius.cardInner)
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
                .labelsHidden()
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
            CommentImageAttachmentsBar(
                client: viewModel.replyService.client,
                uploadedImages: $viewModel.uploadedImages,
                toastCenter: toastCenter,
                isCompact: false
            )
            commentsListContent
        }
    }

    private var compactSidebarBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: BiliSpacing.md) {
                commentsListContent
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .biliHideEnclosingScrollbars()
        }
        .scrollIndicators(.hidden)
        .biliScrollEdgeEffect(.soft, for: .all)
        .biliSafeAreaBar(edge: .top, spacing: 0) {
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
                    .biliGlass(.regular, in: Capsule(), interactive: true)
                    .help("切换评论排序")

                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.78))
                            .frame(width: 26, height: 26)
                            .biliGlass(.regular, in: Circle(), interactive: true)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isLoading)
                    .help("刷新评论")
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 6)

                if let antiFraud = viewModel.lastAntiFraudResult {
                    HStack {
                        AntiFraudStatusBadge(result: antiFraud)
                        Spacer()
                        Button {
                            viewModel.lastAntiFraudResult = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
            }
        }
        .biliSafeAreaBar(edge: .bottom, spacing: 0) {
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

// MARK: - P4-12 表情包多标签 Popover 与 @ 用户实时搜索 Popover

struct ReplyEmotePopoverView: View {
    let packages: [ReplyEmotePackage]
    let onSelect: (String) -> Void

    @State private var selectedPackageID: Int64?

    private var activePackage: ReplyEmotePackage {
        if let id = selectedPackageID, let found = packages.first(where: { $0.id == id }) {
            return found
        }
        return packages.first ?? ReplyEmotePackage.builtInDefaultPackages[0]
    }

    var body: some View {
        VStack(spacing: 0) {
            if packages.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    BiliGlassGroup(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(packages) { pkg in
                                let isSelected = pkg.id == activePackage.id
                                Button {
                                    selectedPackageID = pkg.id
                                } label: {
                                    HStack(spacing: 4) {
                                        if !pkg.iconURL.isEmpty {
                                            BiliCachedImage(urlString: pkg.iconURL, contentMode: .fit) {
                                                Color.clear
                                            }
                                            .frame(width: 16, height: 16)
                                        }
                                        Text(pkg.name)
                                            .biliFont(.meta)
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(isSelected ? Color.biliThemeAccent : Color.primary.opacity(0.8))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .biliGlass(
                                        .regular,
                                        in: Capsule(),
                                        interactive: true,
                                        tint: isSelected ? Color.biliThemeAccent.opacity(0.28) : nil
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, BiliSpacing.sm)
                    .padding(.vertical, 7)
                }
                Divider().opacity(0.4)
            }

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], spacing: 6) {
                    ForEach(activePackage.emotes) { emote in
                        Button {
                            onSelect(emote.text)
                        } label: {
                            HStack(spacing: 4) {
                                if !emote.url.isEmpty {
                                    BiliCachedImage(urlString: emote.url, contentMode: .fit) {
                                        Color.clear
                                    }
                                    .frame(width: 20, height: 20)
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
        }
        .frame(width: 360, height: 280)
    }
}

private struct ReplyMentionPopoverView: View {
    let replyService: ReplyService
    let recentUsers: [String]
    let onSelectUser: (String) -> Void
    let onInsertRawAt: () -> Void

    @State private var keyword = ""
    @State private var results: [ReplyMentionUser] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("搜索 B 站用户昵称…", text: $keyword)
                    .textFieldStyle(.plain)
                    .biliFont(.body)
                if isSearching {
                    ProgressView().controlSize(.mini)
                } else if !keyword.isEmpty {
                    Button {
                        keyword = ""
                        results = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().opacity(0.4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    Button {
                        onInsertRawAt()
                    } label: {
                        Label("仅插入 @ 符号", systemImage: "at")
                            .biliFont(.meta)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)

                    if !keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if results.isEmpty && !isSearching {
                            Text("未找到匹配用户")
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 10)
                        } else {
                            ForEach(results) { user in
                                Button {
                                    onSelectUser(user.uname)
                                } label: {
                                    HStack(spacing: 8) {
                                        BiliAvatarView(urlString: user.avatar, size: 22)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(user.uname)
                                                .biliFont(.controlLabel)
                                                .lineLimit(1)
                                            if !user.sign.isEmpty {
                                                Text(user.sign)
                                                    .biliFont(.badge)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if !recentUsers.isEmpty {
                        Text("本评论区用户")
                            .biliFont(.badge)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.top, 4)
                        ForEach(recentUsers, id: \.self) { uname in
                            Button {
                                onSelectUser(uname)
                            } label: {
                                Text("@\(uname)")
                                    .biliFont(.controlLabel)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 280, height: 260)
        .onChange(of: keyword) { _, newValue in
            searchTask?.cancel()
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                results = []
                isSearching = false
                return
            }
            searchTask = Task {
                try? await Task.sleep(for: .milliseconds(280))
                guard !Task.isCancelled else { return }
                isSearching = true
                defer { isSearching = false }
                if let fetched = try? await replyService.searchMentionUsers(keyword: trimmed) {
                    if !Task.isCancelled {
                        results = fetched
                    }
                }
            }
        }
    }
}

// MARK: - 楼中楼 ViewModel & Sheet

@MainActor
@Observable
private final class SubRepliesViewModel {
    let replyService: ReplyService
    let settings: AppSettings?
    let oid: Int64
    let replyType: Int
    var rootComment: ReplyComment

    var sortMode: SubReplySortMode = .latest
    var replies: [ReplyComment] = []
    var currentPage = 1
    var totalCount = 0
    var hasMore = false
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    var replyTarget: ReplyComment?
    var composerText = ""
    var uploadedImages: [UploadedBfsImage] = []
    var lastAntiFraudResult: AntiFraudCheckResult? = nil
    var searchKeyword = ""
    var isLoadingAllForSearch = false
    var isSubmitting = false
    var likingIDs: Set<Int64> = []
    var hatingIDs: Set<Int64> = []
    var deletingIDs: Set<Int64> = []
    let toastCenter = BiliToastCenter()

    var filteredReplies: [ReplyComment] {
        let kw = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return replies }
        return replies.filter { reply in
            reply.message.localizedCaseInsensitiveContains(kw)
                || reply.uname.localizedCaseInsensitiveContains(kw)
        }
    }

    init(
        oid: Int64,
        replyType: Int,
        rootComment: ReplyComment,
        replyService: ReplyService,
        settings: AppSettings?
    ) {
        self.oid = oid
        self.replyType = replyType > 0 ? replyType : 1
        self.rootComment = rootComment
        self.replyService = replyService
        self.settings = settings
        self.totalCount = rootComment.replyCount
        self.composerText = CommentDraftStore.shared.draft(
            replyType: self.replyType,
            oid: oid,
            root: rootComment.rpid
        )
    }

    private var loadGeneration: UInt64 = 0

    func persistDraft() {
        CommentDraftStore.shared.saveDraft(
            composerText,
            replyType: replyType,
            oid: oid,
            root: rootComment.rpid
        )
    }

    func refresh() async {
        loadGeneration &+= 1
        let gen = loadGeneration
        let targetSort = sortMode.rawValue
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        defer {
            if gen == loadGeneration {
                isLoading = false
            }
        }

        do {
            let page = try await replyService.fetchSubReplies(
                oid: oid,
                root: rootComment.rpid,
                type: replyType,
                page: 1,
                pageSize: 20,
                sort: targetSort
            )
            guard gen == loadGeneration else { return }
            if let fetchedRoot = page.root {
                rootComment = fetchedRoot
            }
            replies = page.replies
            currentPage = page.page
            totalCount = page.totalCount
            hasMore = page.hasMore
        } catch {
            guard gen == loadGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard hasMore, !isLoading, !isLoadingMore else { return }
        let gen = loadGeneration
        let targetSort = sortMode.rawValue
        let nextPage = currentPage + 1
        isLoadingMore = true
        errorMessage = nil
        defer {
            if gen == loadGeneration {
                isLoadingMore = false
            }
        }

        do {
            let page = try await replyService.fetchSubReplies(
                oid: oid,
                root: rootComment.rpid,
                type: replyType,
                page: nextPage,
                pageSize: 20,
                sort: targetSort
            )
            guard gen == loadGeneration else { return }
            var existingIDs = Set(replies.map(\.id))
            for reply in page.replies where existingIDs.insert(reply.id).inserted {
                replies.append(reply)
            }
            currentPage = page.page
            totalCount = page.totalCount
            hasMore = page.hasMore && !page.replies.isEmpty
        } catch {
            guard gen == loadGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func ensureTargetLoaded(_ targetRpid: Int64, maxExtraPages: Int = 3) async {
        var extra = 0
        while !replies.contains(where: { $0.rpid == targetRpid }) && hasMore && extra < maxExtraPages {
            await loadMore()
            extra += 1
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

    func submitReply(
        onChanged: (Int, ReplyComment?, Int64?) -> Void,
        onRecordMyReply: (Int64, String) -> Void
    ) async {
        let trimmed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!trimmed.isEmpty || !uploadedImages.isEmpty), !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }

        let parentID = replyTarget?.rpid ?? rootComment.rpid
        let finalMessage: String
        if let target = replyTarget, target.rpid != rootComment.rpid, !target.uname.isEmpty {
            finalMessage = trimmed.isEmpty ? "回复 @\(target.uname) :" : "回复 @\(target.uname) :\(trimmed)"
        } else {
            finalMessage = trimmed
        }

        do {
            let m24 = ReplyM24Service(client: replyService.client)
            let postedRpid: Int64
            let createdModel: ReplyComment?
            if !uploadedImages.isEmpty {
                postedRpid = try await m24.postReplyWithImages(
                    oid: oid,
                    type: replyType,
                    message: finalMessage,
                    root: rootComment.rpid,
                    parent: parentID,
                    pictures: uploadedImages
                )
                uploadedImages = []
                createdModel = nil
                await refresh()
            } else {
                let created = try await replyService.postReply(
                    oid: oid,
                    message: finalMessage,
                    type: replyType,
                    root: rootComment.rpid,
                    parent: parentID
                )
                postedRpid = created.rpid
                createdModel = created
                replies.append(created)
                totalCount += 1
            }

            composerText = ""
            replyTarget = nil
            CommentDraftStore.shared.clearDraft(replyType: replyType, oid: oid, root: rootComment.rpid)
            onChanged(1, createdModel, nil)
            onRecordMyReply(postedRpid, finalMessage.isEmpty ? "[图片回复]" : finalMessage)
            toastCenter.show("回复已发送", systemImage: "paperplane.fill")

            if settings?.commentAntiFraudEnabled == true, postedRpid > 0 {
                let res = await m24.checkCommentVisibility(
                    oid: oid,
                    type: replyType,
                    rpid: postedRpid,
                    root: rootComment.rpid
                )
                lastAntiFraudResult = res
                if res != .visible {
                    toastCenter.show("发评反诈提示：\(res.displayLabel)", systemImage: "exclamationmark.shield")
                }
            }
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再发表回复", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("发送回复失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleLike(
        for comment: ReplyComment,
        onRootLikeChanged: (Bool, Int64) -> Void
    ) async {
        guard !likingIDs.contains(comment.rpid) else { return }
        likingIDs.insert(comment.rpid)
        defer { likingIDs.remove(comment.rpid) }

        let targetLiked = !comment.isLiked
        let targetLikeCount = max(0, comment.like + (targetLiked ? 1 : -1))
        let updated = comment.withLikeState(isLiked: targetLiked, like: targetLikeCount)

        if comment.rpid == rootComment.rpid {
            rootComment = updated
            onRootLikeChanged(targetLiked, targetLikeCount)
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
            revertComment(comment, onRootLikeChanged: onRootLikeChanged)
            toastCenter.show("请先登录后再点赞", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            revertComment(comment, onRootLikeChanged: onRootLikeChanged)
            toastCenter.show("点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleHate(
        for comment: ReplyComment,
        onRootHateChanged: (Bool) -> Void
    ) async {
        guard !hatingIDs.contains(comment.rpid) else { return }
        hatingIDs.insert(comment.rpid)
        defer { hatingIDs.remove(comment.rpid) }

        let targetHated = !comment.isHated
        let updated = comment.withHateState(isHated: targetHated)

        if comment.rpid == rootComment.rpid {
            rootComment = updated
            onRootHateChanged(targetHated)
        } else if let idx = replies.firstIndex(where: { $0.rpid == comment.rpid }) {
            replies[idx] = updated
        }

        do {
            try await ReplyM24Service(client: replyService.client).hateReply(
                oid: comment.oid,
                type: replyType,
                rpid: comment.rpid,
                isHate: targetHated
            )
            toastCenter.show(targetHated ? "已点踩" : "已取消点踩", systemImage: targetHated ? "hand.thumbsdown.fill" : "hand.thumbsdown")
        } catch BiliAPIError.unauthenticated {
            if comment.rpid == rootComment.rpid {
                rootComment = comment
                onRootHateChanged(comment.isHated)
            } else if let idx = replies.firstIndex(where: { $0.rpid == comment.rpid }) {
                replies[idx] = comment
            }
            toastCenter.show("请先登录后再点踩", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            if comment.rpid == rootComment.rpid {
                rootComment = comment
                onRootHateChanged(comment.isHated)
            } else if let idx = replies.firstIndex(where: { $0.rpid == comment.rpid }) {
                replies[idx] = comment
            }
            toastCenter.show("点踩失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func deleteSubReply(
        _ comment: ReplyComment,
        onChanged: (Int, ReplyComment?, Int64?) -> Void
    ) async {
        guard !deletingIDs.contains(comment.rpid) else { return }
        deletingIDs.insert(comment.rpid)
        defer { deletingIDs.remove(comment.rpid) }

        do {
            try await replyService.deleteReply(oid: comment.oid, rpid: comment.rpid, type: replyType)
            replies.removeAll { $0.rpid == comment.rpid }
            totalCount = max(0, totalCount - 1)
            onChanged(-1, nil, comment.rpid)
            toastCenter.show("已删除回复", systemImage: "trash")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再删除", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("删除失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    private func revertComment(_ original: ReplyComment, onRootLikeChanged: (Bool, Int64) -> Void) {
        if original.rpid == rootComment.rpid {
            rootComment = original
            onRootLikeChanged(original.isLiked, original.like)
        } else if let idx = replies.firstIndex(where: { $0.rpid == original.rpid }) {
            replies[idx] = original
        }
    }
}

private struct DialogSheetTarget: Identifiable {
    let id: Int64
    let dialogId: Int64
}

private struct SubRepliesSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: SubRepliesViewModel
    @State private var previewGallery: ImageGalleryPreviewPayload?
    @State private var activeDialogTarget: DialogSheetTarget?
    @State private var useTreeMode = false
    @State private var highlightedRpid: Int64?
    @State private var isShowingEmotePopover = false
    @State private var isShowingMentionPopover = false

    let targetRpid: Int64?
    let currentUserMid: Int64
    let upMid: Int64
    let foldDepth: Int
    let emotePackages: [ReplyEmotePackage]
    let onLoadEmotes: () async -> Void
    let onSeekTimestamp: ((Double) -> Void)?
    let onSubReplyChanged: (Int, ReplyComment?, Int64?) -> Void
    let onRootLikeChanged: (Bool, Int64) -> Void
    let onRootHateChanged: (Bool) -> Void
    let onRecordMyReply: (Int64, String) -> Void

    init(
        oid: Int64,
        replyType: Int,
        rootComment: ReplyComment,
        targetRpid: Int64? = nil,
        replyService: ReplyService,
        settings: AppSettings?,
        currentUserMid: Int64,
        upMid: Int64 = 0,
        foldDepth: Int = 3,
        emotePackages: [ReplyEmotePackage],
        onLoadEmotes: @escaping () async -> Void,
        onSeekTimestamp: ((Double) -> Void)?,
        onSubReplyChanged: @escaping (Int, ReplyComment?, Int64?) -> Void,
        onRootLikeChanged: @escaping (Bool, Int64) -> Void,
        onRootHateChanged: @escaping (Bool) -> Void,
        onRecordMyReply: @escaping (Int64, String) -> Void
    ) {
        _viewModel = State(
            initialValue: SubRepliesViewModel(
                oid: oid,
                replyType: replyType,
                rootComment: rootComment,
                replyService: replyService,
                settings: settings
            )
        )
        self.targetRpid = targetRpid
        self.currentUserMid = currentUserMid
        self.upMid = upMid
        self.foldDepth = foldDepth
        self.emotePackages = emotePackages
        self.onLoadEmotes = onLoadEmotes
        self.onSeekTimestamp = onSeekTimestamp
        self.onSubReplyChanged = onSubReplyChanged
        self.onRootLikeChanged = onRootLikeChanged
        self.onRootHateChanged = onRootHateChanged
        self.onRecordMyReply = onRecordMyReply
    }

    var body: some View {
        Group {
            if let dialogTarget = activeDialogTarget {
                CommentDialogSheetView(
                    oid: viewModel.oid,
                    replyType: viewModel.replyType,
                    rootRpid: viewModel.rootComment.rpid,
                    dialogId: dialogTarget.dialogId,
                    replyService: viewModel.replyService,
                    upMid: upMid,
                    onSeekTimestamp: onSeekTimestamp,
                    onBack: {
                        withAnimation(.easeOut(duration: 0.18)) {
                            activeDialogTarget = nil
                        }
                    }
                )
            } else {
                subRepliesMainContent
            }
        }
        .frame(width: 600, height: 640)
        .biliToastHost(center: viewModel.toastCenter)
        .onChange(of: viewModel.composerText) { _, _ in
            viewModel.persistDraft()
        }
        .sheet(item: $previewGallery) { payload in
            CommentImagePreviewSheet(images: payload.images, initialIndex: payload.initialIndex) {
                previewGallery = nil
            }
        }
    }

    private var subRepliesMainContent: some View {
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

                Picker("子评论排序", selection: $viewModel.sortMode) {
                    ForEach(SubReplySortMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 118)
                .onChange(of: viewModel.sortMode) { _, _ in
                    Task { await viewModel.refresh() }
                }

                Button {
                    useTreeMode.toggle()
                } label: {
                    Label(useTreeMode ? "平铺" : "线程", systemImage: useTreeMode ? "list.bullet" : "list.bullet.indent")
                        .biliFont(.meta)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Menu {
                    Button {
                        copyCommentChain()
                    } label: {
                        Label("复制评论链文本", systemImage: "doc.on.doc")
                    }
                    Button {
                        saveCommentChainToFile()
                    } label: {
                        Label("保存评论链为 Markdown…", systemImage: "square.and.arrow.down")
                    }
                    Divider()
                    Button {
                        CommentCardImageExporter.exportPNG(
                            comment: viewModel.rootComment,
                            upMid: upMid,
                            toastCenter: viewModel.toastCenter
                        )
                    } label: {
                        Label("保存楼主评论卡片为图片…", systemImage: "photo")
                    }
                } label: {
                    Label("保存", systemImage: "square.and.arrow.down")
                        .biliFont(.meta)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                if viewModel.hasMore {
                    Button {
                        Task { await viewModel.loadAllPagesForSearch() }
                    } label: {
                        if viewModel.isLoadingAllForSearch {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text("加载更多")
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

            if let antiFraud = viewModel.lastAntiFraudResult {
                HStack {
                    AntiFraudStatusBadge(result: antiFraud)
                    Spacer()
                    Button {
                        viewModel.lastAntiFraudResult = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }

            Divider()

            ScrollViewReader { proxy in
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
                                    foldDepth: foldDepth,
                                    upMid: upMid,
                                    currentUserMid: currentUserMid,
                                    likingIDs: viewModel.likingIDs,
                                    hatingIDs: viewModel.hatingIDs,
                                    deletingIDs: viewModel.deletingIDs,
                                    highlightedRpid: highlightedRpid,
                                    onLike: { item in
                                        Task { await viewModel.toggleLike(for: item, onRootLikeChanged: onRootLikeChanged) }
                                    },
                                    onHate: { item in
                                        Task { await viewModel.toggleHate(for: item, onRootHateChanged: onRootHateChanged) }
                                    },
                                    onReply: { item in
                                        viewModel.replyTarget = item
                                    },
                                    onDelete: { item in
                                        Task { await viewModel.deleteSubReply(item, onChanged: onSubReplyChanged) }
                                    },
                                    onOpenDialog: { item in
                                        if item.dialog > 0 {
                                            activeDialogTarget = DialogSheetTarget(id: item.rpid, dialogId: item.dialog)
                                        }
                                    },
                                    onPreviewImages: { images, idx in
                                        previewGallery = ImageGalleryPreviewPayload(images: images, initialIndex: idx)
                                    },
                                    onSeekTimestamp: onSeekTimestamp
                                )
                            } else {
                                LazyVStack(alignment: .leading, spacing: BiliSpacing.md) {
                                    ForEach(viewModel.filteredReplies) { reply in
                                        subReplyRow(reply, isRoot: false)
                                            .id(reply.rpid)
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
                .task {
                    await viewModel.refresh()
                    if let targetRpid {
                        await viewModel.ensureTargetLoaded(targetRpid)
                        if viewModel.replies.contains(where: { $0.rpid == targetRpid }) {
                            highlightedRpid = targetRpid
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(targetRpid, anchor: .center)
                            }
                            try? await Task.sleep(for: .seconds(2.2))
                            withAnimation(.easeOut(duration: 0.35)) {
                                highlightedRpid = nil
                            }
                        }
                    }
                }
            }

            Divider()

            subReplyComposerBar
        }
    }

    private var subReplyComposerBar: some View {
        let isDisabled = (viewModel.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && viewModel.uploadedImages.isEmpty) || viewModel.isSubmitting
        let attachmentsBar = CommentImageAttachmentsBar(
            client: viewModel.replyService.client,
            uploadedImages: $viewModel.uploadedImages,
            toastCenter: viewModel.toastCenter,
            isCompact: true
        )

        return VStack(alignment: .leading, spacing: 6) {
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

            if !viewModel.uploadedImages.isEmpty {
                attachmentsBar
            }

            HStack(spacing: 6) {
                Button {
                    isShowingEmotePopover.toggle()
                    if isShowingEmotePopover {
                        Task { await onLoadEmotes() }
                    }
                } label: {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 14))
                        .foregroundStyle(.primary.opacity(0.76))
                        .frame(width: 26, height: 26)
                        .background(BiliPalette.subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
                .help("插入表情")
                .popover(isPresented: $isShowingEmotePopover) {
                    ReplyEmotePopoverView(packages: emotePackages) { token in
                        viewModel.composerText += token
                        isShowingEmotePopover = false
                    }
                }

                Button {
                    isShowingMentionPopover.toggle()
                } label: {
                    Image(systemName: "at")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.76))
                        .frame(width: 26, height: 26)
                        .background(BiliPalette.subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
                .help("搜索并提及用户 (@)")
                .popover(isPresented: $isShowingMentionPopover) {
                    ReplyMentionPopoverView(
                        replyService: viewModel.replyService,
                        recentUsers: Array(Set(([viewModel.rootComment] + viewModel.replies.prefix(15)).map(\.uname).filter { !$0.isEmpty })).sorted()
                    ) { uname in
                        viewModel.composerText += "@\(uname) "
                        isShowingMentionPopover = false
                    } onInsertRawAt: {
                        viewModel.composerText += "@"
                        isShowingMentionPopover = false
                    }
                }

                attachmentsBar.pickButton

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
                    Task {
                        await viewModel.submitReply(
                            onChanged: onSubReplyChanged,
                            onRecordMyReply: onRecordMyReply
                        )
                    }
                }

                Button {
                    Task {
                        await viewModel.submitReply(
                            onChanged: onSubReplyChanged,
                            onRecordMyReply: onRecordMyReply
                        )
                    }
                } label: {
                    if viewModel.isSubmitting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("发送", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isDisabled)
            }
        }
        .padding(BiliSpacing.md)
    }

    private func subReplyRow(_ comment: ReplyComment, isRoot: Bool) -> some View {
        let isHighlighted = !isRoot && highlightedRpid == comment.rpid
        return HStack(alignment: .top, spacing: BiliSpacing.sm) {
            BiliAvatarView(urlString: comment.avatar, size: isRoot ? 32 : 26)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(comment.uname.isEmpty ? "哔哩用户" : comment.uname)
                        .font(.subheadline)
                        .fontWeight(isRoot ? .semibold : .medium)
                        .foregroundStyle(comment.isVip ? BiliPalette.biliPink : .primary)
                    if isRoot {
                        Text("楼主")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    CommentUserBadgesView(
                        comment: comment,
                        upMid: upMid,
                        showPinned: isRoot,
                        showUpLiked: true,
                        isCompact: !isRoot
                    )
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
                    font: .body,
                    onSeekTimestamp: onSeekTimestamp
                )
                .textSelection(.enabled)

                if !comment.pictures.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(comment.pictures.prefix(9).enumerated()), id: \.offset) { idx, imageURL in
                            Button {
                                previewGallery = ImageGalleryPreviewPayload(
                                    images: comment.pictures,
                                    initialIndex: idx
                                )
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
                        Task { await viewModel.toggleLike(for: comment, onRootLikeChanged: onRootLikeChanged) }
                    } label: {
                        Label(
                            BiliNumberFormatter.formatCount(comment.like),
                            systemImage: comment.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
                        )
                        .foregroundStyle(comment.isLiked ? Color.biliThemeAccent : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.likingIDs.contains(comment.rpid))

                    Button {
                        Task { await viewModel.toggleHate(for: comment, onRootHateChanged: onRootHateChanged) }
                    } label: {
                        Image(systemName: comment.isHated ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                            .foregroundStyle(comment.isHated ? BiliPalette.biliPink : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.hatingIDs.contains(comment.rpid))

                    if !isRoot {
                        Button {
                            viewModel.replyTarget = comment
                        } label: {
                            Label("回复", systemImage: "arrowshape.turn.up.left")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)

                        if comment.dialog > 0 {
                            Button {
                                activeDialogTarget = DialogSheetTarget(id: comment.rpid, dialogId: comment.dialog)
                            } label: {
                                Label("查看对话", systemImage: "bubble.left.and.bubble.right")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.biliThemeAccent)
                        }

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
        .padding(isHighlighted ? 8 : 0)
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: BiliRadius.cardInner, style: .continuous)
                    .fill(Color.biliThemeAccent.opacity(0.10))
            }
        }
        .overlay {
            if isHighlighted {
                RoundedRectangle(cornerRadius: BiliRadius.cardInner, style: .continuous)
                    .strokeBorder(Color.biliThemeAccent.opacity(0.55), lineWidth: 1.2)
            }
        }
    }

    private func formattedCommentChainMarkdown() -> String {
        var lines: [String] = []
        let root = viewModel.rootComment
        let rootAuthor = root.uname.isEmpty ? "哔哩用户" : root.uname
        let rootTime = root.ctime > 0 ? CommentsViewModel.formatCommentTime(root.ctime) : ""
        lines.append("# 评论链（共 \(viewModel.totalCount) 条回复）")
        lines.append("")
        lines.append("**\(rootAuthor)**（楼主）\(rootTime.isEmpty ? "" : " · \(rootTime)")")
        lines.append(root.message)
        lines.append("")
        for (index, item) in viewModel.filteredReplies.enumerated() {
            let author = item.uname.isEmpty ? "哔哩用户" : item.uname
            let time = item.ctime > 0 ? CommentsViewModel.formatCommentTime(item.ctime) : ""
            lines.append("\(index + 1). **\(author)**\(time.isEmpty ? "" : " · \(time)")")
            lines.append("   \(item.message)")
        }
        return lines.joined(separator: "\n")
    }

    private func copyCommentChain() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formattedCommentChainMarkdown(), forType: .string)
        viewModel.toastCenter.show("已复制评论链到剪贴板", systemImage: "doc.on.doc")
    }

    private func saveCommentChainToFile() {
        let panel = NSSavePanel()
        panel.title = "保存评论链"
        panel.nameFieldStringValue = "comment_chain_\(viewModel.rootComment.rpid).md"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try formattedCommentChainMarkdown().write(to: url, atomically: true, encoding: .utf8)
                viewModel.toastCenter.show("评论链已保存至 \(url.lastPathComponent)", systemImage: "checkmark.circle.fill")
            } catch {
                viewModel.toastCenter.show("保存失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
            }
        }
    }
}

// MARK: - P4-10 多图画廊预览弹窗（支持左右切换与原图下载）

private struct CommentImagePreviewSheet: View {
    let images: [String]
    let onClose: () -> Void

    @State private var currentIndex: Int
    @State private var isDownloadingOriginal = false
    @State private var statusMessage: String?

    init(images: [String], initialIndex: Int = 0, onClose: @escaping () -> Void) {
        self.images = images
        self.onClose = onClose
        let clamped = images.isEmpty ? 0 : min(max(0, initialIndex), images.count - 1)
        _currentIndex = State(initialValue: clamped)
    }

    private var currentImageURL: String {
        guard images.indices.contains(currentIndex) else { return "" }
        return images[currentIndex]
    }

    private var originalURLString: String {
        BiliImageVariant.original.resolvedURLString(from: currentImageURL)
    }

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            HStack(spacing: BiliSpacing.sm) {
                Text("评论图片预览")
                    .font(.headline)

                if images.count > 1 {
                    Text("\(currentIndex + 1) / \(images.count)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }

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
                .disabled(isDownloadingOriginal || currentImageURL.isEmpty)

                Button("关闭", action: onClose)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            ZStack {
                BiliCachedImage(urlString: currentImageURL, contentMode: .fit, variant: .preview) {
                    if let thumb = BiliImageCache.shared.memoryImage(for: currentImageURL, variant: .thumbnail) {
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
                .id(currentImageURL)

                if images.count > 1 {
                    HStack {
                        Button {
                            stepImage(-1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                        .biliGlass(.regular, in: Circle(), interactive: true)
                        .disabled(currentIndex <= 0)
                        .opacity(currentIndex <= 0 ? 0.35 : 1)

                        Spacer()

                        Button {
                            stepImage(1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                        .biliGlass(.regular, in: Circle(), interactive: true)
                        .disabled(currentIndex >= images.count - 1)
                        .opacity(currentIndex >= images.count - 1 ? 0.35 : 1)
                    }
                    .padding(.horizontal, 12)
                }
            }
            .frame(maxWidth: 740, maxHeight: 540)
            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))

            if images.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(images.enumerated()), id: \.offset) { idx, imgURL in
                            Button {
                                currentIndex = idx
                                statusMessage = nil
                            } label: {
                                BiliCachedImage(urlString: imgURL, contentMode: .fill, variant: .thumbnail) {
                                    Color.secondary.opacity(0.15)
                                }
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay {
                                    if idx == currentIndex {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(Color.biliThemeAccent, lineWidth: 2)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 52)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(minWidth: 580, minHeight: 500)
        .onKeyPress(.leftArrow) {
            stepImage(-1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            stepImage(1)
            return .handled
        }
    }

    private func stepImage(_ delta: Int) {
        let next = currentIndex + delta
        guard images.indices.contains(next) else { return }
        currentIndex = next
        statusMessage = nil
    }

    private func downloadOriginalImage() async {
        guard !isDownloadingOriginal, !currentImageURL.isEmpty else { return }
        isDownloadingOriginal = true
        statusMessage = nil
        defer { isDownloadingOriginal = false }

        do {
            let (data, suggestedFilename) = try await BiliImageCache.shared.downloadOriginalImageData(for: currentImageURL)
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
    private var inFlightTasks: [String: Task<NSImage?, Never>] = [:]

    private init() {
        resizedCache.countLimit = 480
        resizedCache.totalCostLimit = 16 * 1024 * 1024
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
        if let existingTask = inFlightTasks[key] {
            return await existingTask.value
        }
        let task = Task<NSImage?, Never> {
            guard let raw = await BiliImageCache.shared.loadImage(for: url, variant: .thumbnail) else {
                return nil
            }
            let cgImage = raw.cgImage(forProposedRect: nil, context: nil, hints: nil)
            let srcSize = raw.size
            let resized: NSImage? = await Task.detached(priority: .userInitiated) {
                if let cgImage {
                    return Self.rasterize2x(cgImage: cgImage, targetHeight: pointHeight)
                }
                return nil
            }.value
            let finalImage = resized ?? Self.fallbackResize(raw, srcSize: srcSize, targetHeight: pointHeight)
            let pixelCost = max(256, Int(finalImage.size.width * 2 * finalImage.size.height * 2 * 4))
            self.resizedCache.setObject(finalImage, forKey: key as NSString, cost: pixelCost)
            return finalImage
        }
        inFlightTasks[key] = task
        let result = await task.value
        inFlightTasks[key] = nil
        return result
    }

    private static func cacheKey(url: String, pointHeight: CGFloat) -> String {
        "\(url)#h\(Int(pointHeight.rounded()))"
    }

    private nonisolated static func rasterize2x(cgImage: CGImage, targetHeight: CGFloat) -> NSImage? {
        let ratio = cgImage.height > 0 ? (CGFloat(cgImage.width) / CGFloat(cgImage.height)) : 1.0
        let clampedRatio = max(0.5, min(ratio, 3.0))
        let logicalW = max(1, (targetHeight * clampedRatio).rounded())
        let logicalH = max(1, targetHeight.rounded())
        let scale: CGFloat = 2.0
        let pxW = max(1, Int(logicalW * scale))
        let pxH = max(1, Int(logicalH * scale))
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))
        guard let outCG = ctx.makeImage() else { return nil }
        let img = NSImage(cgImage: outCG, size: NSSize(width: logicalW, height: logicalH))
        img.isTemplate = false
        return img
    }

    private static func fallbackResize(_ source: NSImage, srcSize: NSSize, targetHeight: CGFloat) -> NSImage {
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

/// Renders Bilibili comment text with inline emote images, clickable timestamps (`MM:SS` / `HH:MM:SS`),
/// `BV...` video links, web URLs, and `@username` highlights using native SwiftUI `AttributedString` + `Text`.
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
    var onSeekTimestamp: ((Double) -> Void)? = nil

    @State private var loadedImages: [String: NSImage] = [:]

    private static let timestampRegex = try? NSRegularExpression(
        pattern: #"(?<![0-9:])(?:(\d{1,2})[:：])?(\d{1,2})[:：]([0-5]\d)(?![0-9:])"#
    )
    private static let bvidRegex = try? NSRegularExpression(
        pattern: #"\bBV[1-9A-HJ-NP-Za-km-z]{10}\b"#
    )
    private static let urlRegex = try? NSRegularExpression(
        pattern: #"https?://[^\s\u{3000}（）()【】\[\]<>]+"#
    )
    private static let mentionRegex = try? NSRegularExpression(
        pattern: #"@[^\s@:：,，。!！?？]+"#
    )

    private final class CachedAttributedBox: NSObject {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    @MainActor
    private static let decoratedCache: NSCache<NSString, CachedAttributedBox> = {
        let c = NSCache<NSString, CachedAttributedBox>()
        c.countLimit = 600
        c.totalCostLimit = 4 * 1024 * 1024
        return c
    }()

    var body: some View {
        let segs: [Segment] = (emotes.isEmpty || !message.contains("[")) ? [] : Self.parseSegments(message: message, emotes: emotes)
        let emotesToLoad = Self.extractUniqueEmotes(from: segs)
        let hasEmotes = !emotesToLoad.isEmpty

        Group {
            if !hasEmotes {
                let textView = buildTextSegment(message)
                if let prefixText {
                    (prefixText + textView)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    textView
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                let key = emotesToLoad.map(\.url).joined(separator: "|")
                buildRichText(from: segs)
                    .fixedSize(horizontal: false, vertical: true)
                    .task(id: key) { [emotesToLoad] in
                        await loadMissingEmotes(emotesToLoad)
                    }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "bilimac-seek", let secStr = url.host, let seconds = Double(secStr) {
                onSeekTimestamp?(seconds)
                return .handled
            }
            NSWorkspace.shared.open(url)
            return .handled
        })
    }

    private static func extractUniqueEmotes(from segs: [Segment]) -> [ReplyCommentEmote] {
        guard !segs.isEmpty else { return [] }
        var seen = Set<String>()
        var list: [ReplyCommentEmote] = []
        for seg in segs {
            if case let .emote(emote) = seg, seen.insert(emote.url).inserted {
                list.append(emote)
            }
        }
        return list
    }

    private func buildTextSegment(_ str: String) -> Text {
        let attributed = Self.decorateAttributedString(
            str,
            allowTimestampLinks: onSeekTimestamp != nil
        )
        return Text(attributed)
            .font(font)
            .foregroundStyle(textColor)
    }

    @MainActor
    private static func decorateAttributedString(_ str: String, allowTimestampLinks: Bool) -> AttributedString {
        guard !str.isEmpty else { return AttributedString() }
        let hasSpecial = str.contains("@")
            || str.contains(":")
            || str.contains("：")
            || str.contains("BV")
            || str.contains("http")
        if !hasSpecial {
            return AttributedString(str)
        }
        let cacheKey = "\(allowTimestampLinks ? 1 : 0)|\(str)" as NSString
        if let cached = decoratedCache.object(forKey: cacheKey) {
            return cached.value
        }
        var attr = AttributedString(str)
        let nsStr = str as NSString
        let fullRange = NSRange(location: 0, length: nsStr.length)

        // 1. Highlight @mentions
        if let mentionRegex {
            for match in mentionRegex.matches(in: str, range: fullRange) {
                if let swiftRange = Range(match.range, in: str),
                   let attrRange = Range(swiftRange, in: attr) {
                    attr[attrRange].foregroundColor = .biliThemeAccent
                }
            }
        }

        // 2. Link web URLs
        if let urlRegex {
            for match in urlRegex.matches(in: str, range: fullRange) {
                let raw = nsStr.substring(with: match.range)
                if let url = URL(string: raw),
                   let swiftRange = Range(match.range, in: str),
                   let attrRange = Range(swiftRange, in: attr) {
                    attr[attrRange].link = url
                    attr[attrRange].foregroundColor = .biliThemeAccent
                }
            }
        }

        // 3. Link BV numbers
        if let bvidRegex {
            for match in bvidRegex.matches(in: str, range: fullRange) {
                let bvid = nsStr.substring(with: match.range)
                if let url = URL(string: "\(BiliHost.web)/video/\(bvid)/"),
                   let swiftRange = Range(match.range, in: str),
                   let attrRange = Range(swiftRange, in: attr) {
                    attr[attrRange].link = url
                    attr[attrRange].foregroundColor = .biliThemeAccent
                }
            }
        }

        // 4. Link timestamps (MM:SS or HH:MM:SS) to seek callback
        if allowTimestampLinks, let timestampRegex {
            for match in timestampRegex.matches(in: str, range: fullRange) {
                let hours = match.range(at: 1).location != NSNotFound
                    ? (Int(nsStr.substring(with: match.range(at: 1))) ?? 0)
                    : 0
                let minutes = Int(nsStr.substring(with: match.range(at: 2))) ?? 0
                let seconds = Int(nsStr.substring(with: match.range(at: 3))) ?? 0
                let totalSeconds = hours * 3600 + minutes * 60 + seconds
                guard minutes < 60 || hours == 0 else { continue }
                if let url = URL(string: "bilimac-seek://\(totalSeconds)"),
                   let swiftRange = Range(match.range, in: str),
                   let attrRange = Range(swiftRange, in: attr) {
                    attr[attrRange].link = url
                    attr[attrRange].foregroundColor = .biliThemeAccent
                }
            }
        }

        decoratedCache.setObject(CachedAttributedBox(attr), forKey: cacheKey, cost: max(64, str.utf8.count * 4))
        return attr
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
                combined = combined + buildTextSegment(str)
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
