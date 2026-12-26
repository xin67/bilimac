import AppKit
import BiliAPI
import BiliDesign
import SwiftUI
import UniformTypeIdentifiers

// MARK: - P4-16 评论草稿持久化（按 replyType + oid + root 隔离，避免跨视频/关闭楼中楼丢失或串台）

@MainActor
final class CommentDraftStore {
    static let shared = CommentDraftStore()

    private let defaults = UserDefaults.standard
    private let storageKey = "bilimac.commentDrafts.v1"
    private let maxEntries = 100
    private var drafts: [String: String] = [:]

    private init() {
        if let saved = defaults.dictionary(forKey: storageKey) as? [String: String] {
            drafts = saved
        }
    }

    private func makeKey(replyType: Int, oid: Int64, root: Int64) -> String {
        "\(replyType)_\(oid)_\(root)"
    }

    func draft(replyType: Int, oid: Int64, root: Int64 = 0) -> String {
        guard oid > 0 else { return "" }
        return drafts[makeKey(replyType: replyType, oid: oid, root: root)] ?? ""
    }

    func saveDraft(_ text: String, replyType: Int, oid: Int64, root: Int64 = 0) {
        guard oid > 0 else { return }
        let key = makeKey(replyType: replyType, oid: oid, root: root)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drafts.removeValue(forKey: key)
        } else {
            drafts[key] = text
            if drafts.count > maxEntries, let firstKey = drafts.keys.first {
                drafts.removeValue(forKey: firstKey)
            }
        }
        defaults.set(drafts, forKey: storageKey)
    }

    func clearDraft(replyType: Int, oid: Int64, root: Int64 = 0) {
        guard oid > 0 else { return }
        drafts.removeValue(forKey: makeKey(replyType: replyType, oid: oid, root: root))
        defaults.set(drafts, forKey: storageKey)
    }
}

// MARK: - P4-05 评论用户身份徽章（UP / VIP / 等级 / 粉丝勋章）

struct CommentUserBadgesView: View {
    let comment: ReplyComment
    var upMid: Int64 = 0
    var showPinned: Bool = true
    var showUpLiked: Bool = true
    var isCompact: Bool = false

    private var isUp: Bool {
        comment.isUpAuthor || (upMid > 0 && comment.mid == upMid)
    }

    private func levelColor(for level: Int) -> Color {
        switch level {
        case 6: return Color(red: 0.96, green: 0.25, blue: 0.20)
        case 5: return Color(red: 0.96, green: 0.45, blue: 0.14)
        case 4: return Color(red: 0.95, green: 0.64, blue: 0.12)
        case 3: return Color(red: 0.22, green: 0.65, blue: 0.92)
        case 2: return Color(red: 0.30, green: 0.74, blue: 0.62)
        default: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if isUp {
                Text("UP")
                    .font(.system(size: isCompact ? 9.5 : 10, weight: .bold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(BiliPalette.biliPink, in: Capsule())
            }

            if comment.memberLevel > 0 {
                let lvColor = levelColor(for: comment.memberLevel)
                Text("LV\(comment.memberLevel)")
                    .font(.system(size: isCompact ? 9 : 9.5, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(lvColor)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(lvColor.opacity(0.14), in: Capsule())
            }

            if comment.isVip && !isCompact {
                Text(comment.vipLabel.isEmpty ? "大会员" : comment.vipLabel)
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(BiliPalette.biliPink)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(BiliPalette.biliPink.opacity(0.12), in: Capsule())
            }

            if !comment.fansMedalName.isEmpty && !isCompact {
                HStack(spacing: 2) {
                    Text(comment.fansMedalName)
                        .lineLimit(1)
                    if comment.fansMedalLevel > 0 {
                        Text("\(comment.fansMedalLevel)")
                            .fontWeight(.bold)
                    }
                }
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(Color.biliThemeAccent)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.biliThemeAccent.opacity(0.12), in: Capsule())
            }

            if showPinned && comment.isPinned {
                Text("置顶")
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(BiliPalette.biliPink, in: Capsule())
            }

            if showUpLiked && comment.isUpLiked {
                Text("UP主觉得很赞")
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(BiliPalette.subtleFill, in: Capsule())
            }
        }
    }
}

// MARK: - M24 / P4-10 评论发图附件栏（支持 NSOpenPanel 选图与拖拽上传，最多 9 张，适配紧凑侧栏与楼中楼）

struct CommentImageAttachmentsBar: View {
    let client: BiliClient
    @Binding var uploadedImages: [UploadedBfsImage]
    var toastCenter: BiliToastCenter? = nil
    var isCompact: Bool = false

    @State private var isUploading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !uploadedImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(uploadedImages, id: \.url) { img in
                            ZStack(alignment: .topTrailing) {
                                BiliCachedImage(urlString: img.url, contentMode: .fill, variant: .thumbnail) {
                                    Color.secondary.opacity(0.15)
                                }
                                .frame(width: isCompact ? 38 : 44, height: isCompact ? 38 : 44)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                                Button {
                                    uploadedImages.removeAll { $0.url == img.url }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white, .black.opacity(0.7))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 3, y: -3)
                            }
                        }
                    }
                    .padding(.top, 3)
                }
                .frame(height: isCompact ? 42 : 48)
            }

            if !isCompact {
                HStack(spacing: 8) {
                    pickButton
                    if uploadedImages.isEmpty {
                        Text("支持拖拽图片到此处上传（最多 9 张）")
                            .biliFont(.badge)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let imageURLs = urls.prefix(max(0, 9 - uploadedImages.count))
            guard !imageURLs.isEmpty else { return false }
            Task { await uploadFiles(Array(imageURLs)) }
            return true
        }
    }

    var pickButton: some View {
        Button {
            pickImages()
        } label: {
            if isUploading {
                ProgressView().controlSize(.mini)
                    .frame(width: isCompact ? 26 : nil, height: isCompact ? 26 : nil)
            } else if isCompact {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(uploadedImages.isEmpty ? .primary.opacity(0.76) : Color.biliThemeAccent)
                        .frame(width: 26, height: 26)
                        .background(BiliPalette.subtleFill, in: Circle())
                    if !uploadedImages.isEmpty {
                        Text("\(uploadedImages.count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.biliThemeAccent, in: Capsule())
                            .offset(x: 4, y: -3)
                    }
                }
            } else {
                Label("插图 (\(uploadedImages.count)/9)", systemImage: "photo.badge.plus")
                    .biliFont(.meta)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, isCompact ? 0 : 9)
        .padding(.vertical, isCompact ? 0 : 4.5)
        .background {
            if !isCompact {
                Capsule().fill(BiliPalette.subtleFill)
            }
        }
        .disabled(isUploading || uploadedImages.count >= 9)
        .help("插入图片（最多 9 张，支持纯图评论）")
    }

    private func pickImages() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.jpeg, .png, .webP, .gif]
        if panel.runModal() == .OK {
            let selected = Array(panel.urls.prefix(max(0, 9 - uploadedImages.count)))
            Task { await uploadFiles(selected) }
        }
    }

    private func uploadFiles(_ urls: [URL]) async {
        isUploading = true
        defer { isUploading = false }
        let uploader = DynamicAdvancedService(client: client)
        for url in urls {
            guard uploadedImages.count < 9 else { break }
            do {
                let data = try Data(contentsOf: url)
                let uploaded = try await uploader.uploadBfsImage(data: data, filename: url.lastPathComponent)
                uploadedImages.append(uploaded)
            } catch {
                toastCenter?.show("图片上传失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
            }
        }
    }
}

// MARK: - M24 发评 / 动态反诈状态胶囊

struct AntiFraudStatusBadge: View {
    let result: AntiFraudCheckResult

    private var tint: Color {
        switch result {
        case .visible: return .green
        case .shadowBanned: return .orange
        case .deleted: return .red
        case .failed: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text("反诈：\(result.displayLabel)")
                .biliFont(.badge)
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

// MARK: - M24 / P4-06 树形线程式楼中楼视图（支持真实父子嵌套缩进线、身份徽章与完整交互）

struct ThreadedSubRepliesTreeView: View {
    let rootReply: ReplyComment
    let subReplies: [ReplyComment]
    let foldDepth: Int
    var upMid: Int64 = 0
    var currentUserMid: Int64 = 0
    var likingIDs: Set<Int64> = []
    var hatingIDs: Set<Int64> = []
    var deletingIDs: Set<Int64> = []
    var highlightedRpid: Int64? = nil
    var onLike: ((ReplyComment) -> Void)? = nil
    var onHate: ((ReplyComment) -> Void)? = nil
    var onReply: ((ReplyComment) -> Void)? = nil
    var onDelete: ((ReplyComment) -> Void)? = nil
    var onOpenDialog: ((ReplyComment) -> Void)? = nil
    var onPreviewImages: (([String], Int) -> Void)? = nil
    var onSeekTimestamp: ((Double) -> Void)? = nil

    private struct ThreadNode: Identifiable {
        let reply: ReplyComment
        let depth: Int
        var id: Int64 { reply.rpid }
    }

    @State private var isExpanded = true

    private var orderedNodes: [ThreadNode] {
        var childrenByParent: [Int64: [ReplyComment]] = [:]
        let knownIDs = Set(subReplies.map(\.rpid))
        for item in subReplies {
            let parentKey = (item.parent > 0 && item.parent != rootReply.rpid && knownIDs.contains(item.parent))
                ? item.parent
                : rootReply.rpid
            childrenByParent[parentKey, default: []].append(item)
        }

        var result: [ThreadNode] = []
        var visited = Set<Int64>()
        func visit(parentId: Int64, depth: Int) {
            for child in childrenByParent[parentId] ?? [] {
                guard visited.insert(child.rpid).inserted else { continue }
                result.append(ThreadNode(reply: child, depth: min(depth, max(1, foldDepth))))
                visit(parentId: child.rpid, depth: depth + 1)
            }
        }
        visit(parentId: rootReply.rpid, depth: 0)
        for item in subReplies where !visited.contains(item.rpid) {
            result.append(ThreadNode(reply: item, depth: 0))
        }
        return result
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(orderedNodes) { node in
                    let isHighlighted = highlightedRpid == node.reply.rpid
                    HStack(alignment: .top, spacing: 0) {
                        if node.depth > 0 {
                            HStack(spacing: 12) {
                                ForEach(0..<node.depth, id: \.self) { _ in
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.14))
                                        .frame(width: 1.5)
                                        .padding(.vertical, 2)
                                }
                            }
                            .padding(.leading, 8)
                            .padding(.trailing, 8)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                BiliAvatarView(urlString: node.reply.avatar, size: 22)
                                Text(node.reply.uname.isEmpty ? "哔哩用户" : node.reply.uname)
                                    .biliFont(.controlLabel)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(node.reply.isVip ? BiliPalette.biliPink : .primary)
                                    .lineLimit(1)
                                CommentUserBadgesView(
                                    comment: node.reply,
                                    upMid: upMid,
                                    showPinned: false,
                                    showUpLiked: true,
                                    isCompact: true
                                )
                                Spacer()
                                if node.reply.ctime > 0 {
                                    Text(CommentsViewModel.formatCommentTime(node.reply.ctime))
                                        .biliFont(.badge)
                                        .foregroundStyle(.tertiary)
                                }
                            }

                            BiliRichEmoteTextView(
                                message: node.reply.message,
                                emotes: node.reply.emotes,
                                font: .body,
                                onSeekTimestamp: onSeekTimestamp
                            )
                            .textSelection(.enabled)
                            .padding(.leading, 28)

                            if !node.reply.pictures.isEmpty {
                                HStack(spacing: 6) {
                                    ForEach(Array(node.reply.pictures.prefix(4).enumerated()), id: \.offset) { idx, imageURL in
                                        Button {
                                            onPreviewImages?(node.reply.pictures, idx)
                                        } label: {
                                            BiliCachedImage(urlString: imageURL, variant: .thumbnail) {
                                                Rectangle().fill(Color.secondary.opacity(0.14))
                                            }
                                            .frame(width: 64, height: 64)
                                            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.badge, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.leading, 28)
                            }

                            HStack(spacing: 12) {
                                if let onLike {
                                    Button {
                                        onLike(node.reply)
                                    } label: {
                                        Label(
                                            BiliNumberFormatter.formatCount(node.reply.like),
                                            systemImage: node.reply.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
                                        )
                                        .foregroundStyle(node.reply.isLiked ? Color.biliThemeAccent : Color.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(likingIDs.contains(node.reply.rpid))
                                }

                                if let onHate {
                                    Button {
                                        onHate(node.reply)
                                    } label: {
                                        Image(systemName: node.reply.isHated ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                            .foregroundStyle(node.reply.isHated ? BiliPalette.biliPink : Color.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(hatingIDs.contains(node.reply.rpid))
                                }

                                if let onReply {
                                    Button {
                                        onReply(node.reply)
                                    } label: {
                                        Label("回复", systemImage: "arrowshape.turn.up.left")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                }

                                if node.reply.dialog > 0, let onOpenDialog {
                                    Button {
                                        onOpenDialog(node.reply)
                                    } label: {
                                        Label("查看对话", systemImage: "bubble.left.and.bubble.right")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.biliThemeAccent)
                                }

                                if currentUserMid > 0 && node.reply.mid == currentUserMid, let onDelete {
                                    Button(role: .destructive) {
                                        onDelete(node.reply)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.red.opacity(0.85))
                                    .disabled(deletingIDs.contains(node.reply.rpid))
                                }
                            }
                            .font(.caption)
                            .padding(.leading, 28)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .biliCardSurface(cornerRadius: BiliRadius.cardInner)
                        .overlay {
                            if isHighlighted {
                                RoundedRectangle(cornerRadius: BiliRadius.cardInner, style: .continuous)
                                    .strokeBorder(Color.biliThemeAccent, lineWidth: 1.5)
                            }
                        }
                    }
                    .id(node.reply.rpid)
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("线程式回复（\(subReplies.count) 条 · 最大缩进 \(foldDepth) 层）")
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - P4-06 对话链弹窗（/x/v2/reply/dialog/cursor）

struct CommentDialogSheetView: View {
    let oid: Int64
    let replyType: Int
    let rootRpid: Int64
    let dialogId: Int64
    let replyService: ReplyService
    var upMid: Int64 = 0
    var onSeekTimestamp: ((Double) -> Void)? = nil
    var onBack: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var dialogReplies: [ReplyComment] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            if let onBack {
                HStack(spacing: BiliSpacing.sm) {
                    Button(action: onBack) {
                        Label("返回", systemImage: "chevron.left")
                            .biliFont(.controlLabel)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.plain)
                    .biliGlass(.regular, in: Capsule(), interactive: true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("对话详情")
                            .font(.headline)
                        if !dialogReplies.isEmpty {
                            Text("共 \(dialogReplies.count) 条对话")
                                .biliFont(.badge)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .biliGlass(.regular, in: Circle(), interactive: true)
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.vertical, 10)
            } else {
                BiliSheetHeader(title: "对话详情", subtitle: dialogReplies.isEmpty ? nil : "共 \(dialogReplies.count) 条对话") {
                    dismiss()
                }
            }
            Divider()
            if isLoading && dialogReplies.isEmpty {
                VStack(spacing: BiliSpacing.sm) {
                    ProgressView()
                    Text("正在加载完整对话链…")
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, dialogReplies.isEmpty {
                VStack(spacing: BiliSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .biliFont(.body)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await loadDialog() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if dialogReplies.isEmpty {
                ContentUnavailableView("暂无对话内容", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(dialogReplies) { item in
                            HStack(alignment: .top, spacing: 10) {
                                BiliAvatarView(urlString: item.avatar, size: 28)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Text(item.uname.isEmpty ? "哔哩用户" : item.uname)
                                            .biliFont(.controlLabel)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(item.isVip ? BiliPalette.biliPink : .primary)
                                        CommentUserBadgesView(
                                            comment: item,
                                            upMid: upMid,
                                            showPinned: false,
                                            showUpLiked: true,
                                            isCompact: true
                                        )
                                        Spacer()
                                        if item.ctime > 0 {
                                            Text(CommentsViewModel.formatCommentTime(item.ctime))
                                                .biliFont(.badge)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    BiliRichEmoteTextView(
                                        message: item.message,
                                        emotes: item.emotes,
                                        font: .body,
                                        onSeekTimestamp: onSeekTimestamp
                                    )
                                    .textSelection(.enabled)
                                }
                            }
                            .padding(10)
                            .biliCardSurface(cornerRadius: BiliRadius.cardInner)
                        }
                    }
                    .padding(BiliSpacing.md)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: dialogId) {
            await loadDialog()
        }
    }

    private func loadDialog() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            dialogReplies = try await replyService.fetchDialogReplies(
                oid: oid,
                root: rootRpid,
                dialog: dialogId,
                type: replyType
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - P4-13 评论卡片保存为图片（ImageRenderer PNG 导出）

@MainActor
enum CommentCardImageExporter {
    private struct CommentCardSnapshotView: View {
        let comment: ReplyComment
        let upMid: Int64

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(BiliPalette.biliPink.opacity(0.18))
                        .frame(width: 38, height: 38)
                        .overlay {
                            Text(String((comment.uname.isEmpty ? "B" : comment.uname).prefix(1)))
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(BiliPalette.biliPink)
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(comment.uname.isEmpty ? "哔哩用户" : comment.uname)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(comment.isVip ? BiliPalette.biliPink : .primary)
                            CommentUserBadgesView(comment: comment, upMid: upMid)
                        }
                        HStack(spacing: 8) {
                            if comment.ctime > 0 {
                                Text(CommentsViewModel.formatCommentTime(comment.ctime))
                            }
                            if !comment.location.isEmpty {
                                Text(comment.location)
                            }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Text(comment.message)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                    .opacity(0.5)

                HStack {
                    Label(BiliNumberFormatter.formatCount(comment.like), systemImage: "hand.thumbsup")
                    if comment.replyCount > 0 {
                        Label("\(comment.replyCount) 条回复", systemImage: "bubble.right")
                    }
                    Spacer()
                    Text("BiliMac · 评论卡片")
                        .foregroundStyle(.tertiary)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(width: 520, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            }
            .padding(16)
            .background(Color(nsColor: .underPageBackgroundColor))
        }
    }

    static func exportPNG(comment: ReplyComment, upMid: Int64, toastCenter: BiliToastCenter?) {
        let renderer = ImageRenderer(content: CommentCardSnapshotView(comment: comment, upMid: upMid))
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiffData = nsImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            toastCenter?.show("生成评论卡片图片失败", systemImage: "exclamationmark.triangle")
            return
        }

        let panel = NSSavePanel()
        panel.title = "保存评论卡片为图片"
        panel.nameFieldStringValue = "comment_\(comment.rpid).png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try pngData.write(to: url, options: .atomic)
                toastCenter?.show("评论卡片已保存至 \(url.lastPathComponent)", systemImage: "photo")
            } catch {
                toastCenter?.show("保存失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
            }
        }
    }
}

// MARK: - M24 我的评论历史弹窗

struct MyRepliesSheetView: View {
    let records: [MyReplyRecord]
    let onOpenTarget: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "我的评论记录", subtitle: "本地已记录 \(records.count) 条") {
                dismiss()
            }
            Divider()
            if records.isEmpty {
                ContentUnavailableView(
                    "暂无评论记录",
                    systemImage: "text.bubble",
                    description: Text("开启「记录评论」后，你在 BiliMac 发送的评论将归档在此处。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(records) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        if !item.targetTitle.isEmpty {
                            Text(item.targetTitle)
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(item.message)
                            .biliFont(.body)
                            .textSelection(.enabled)
                        if !item.targetURL.isEmpty {
                            Button("查看原内容") {
                                onOpenTarget(item.targetURL)
                                dismiss()
                            }
                            .buttonStyle(.link)
                            .biliFont(.meta)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .frame(width: 520, height: 460)
    }
}

// MARK: - M25 动态详情底部悬浮液态玻璃操作栏

struct DynamicDetailBottomBar: View {
    let likeCount: Int
    let isLiked: Bool
    let onLike: () -> Void
    let onRepost: () -> Void
    let onAntiFraudCheck: () -> Void

    var body: some View {
        BiliGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onLike) {
                    Label(likeCount > 0 ? "\(likeCount)" : "点赞", systemImage: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .biliFont(.controlLabel)
                        .foregroundStyle(isLiked ? BiliPalette.biliPink : .primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .biliGlass(.regular, in: Capsule(), interactive: true)

                Button(action: onRepost) {
                    Label("转发", systemImage: "arrow.2.squarepath")
                        .biliFont(.controlLabel)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .biliGlass(.regular, in: Capsule(), interactive: true)

                Button(action: onAntiFraudCheck) {
                    Label("反诈检测", systemImage: "checkmark.shield")
                        .biliFont(.controlLabel)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .biliGlass(.regular, in: Capsule(), interactive: true)
            }
        }
        .padding(.vertical, 8)
    }
}
