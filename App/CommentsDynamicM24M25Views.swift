import AppKit
import BiliAPI
import BiliDesign
import SwiftUI
import UniformTypeIdentifiers

// MARK: - M24 评论发图附件栏（支持 NSOpenPanel 选图与拖拽上传，最多 9 张）

struct CommentImageAttachmentsBar: View {
    let client: BiliClient
    @Binding var uploadedImages: [UploadedBfsImage]
    let toastCenter: BiliToastCenter

    @State private var isUploading = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                pickImages()
            } label: {
                if isUploading {
                    ProgressView().controlSize(.small)
                } else {
                    Label("插图 (\(uploadedImages.count)/9)", systemImage: "photo.badge.plus")
                        .biliFont(.meta)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isUploading || uploadedImages.count >= 9)

            if !uploadedImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(uploadedImages, id: \.url) { img in
                            ZStack(alignment: .topTrailing) {
                                BiliCachedImage(urlString: img.url, contentMode: .fill, variant: .thumbnail) {
                                    Color.secondary.opacity(0.15)
                                }
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                Button {
                                    uploadedImages.removeAll { $0.url == img.url }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white, .black.opacity(0.65))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 3, y: -3)
                            }
                        }
                    }
                }
                .frame(height: 44)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let imageURLs = urls.prefix(max(0, 9 - uploadedImages.count))
            guard !imageURLs.isEmpty else { return false }
            Task { await uploadFiles(Array(imageURLs)) }
            return true
        }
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
                toastCenter.show("图片上传失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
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

// MARK: - M24 树形线程式楼中楼视图（原生 DisclosureGroup）

struct ThreadedSubRepliesTreeView: View {
    let rootReply: ReplyComment
    let subReplies: [ReplyComment]
    let foldDepth: Int

    @State private var isExpanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(subReplies) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            BiliAvatarView(urlString: item.avatar, size: 20)
                            Text(item.uname)
                                .biliFont(.controlLabel)
                                .fontWeight(.semibold)
                            Spacer()
                            if item.like > 0 {
                                Label("\(item.like)", systemImage: "hand.thumbsup")
                                    .biliFont(.badge)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(item.message)
                            .biliFont(.body)
                            .textSelection(.enabled)
                            .padding(.leading, 26)
                    }
                    .padding(8)
                    .biliCardSurface(cornerRadius: BiliRadius.cardInner)
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("线程回复（\(subReplies.count) 条 · 折叠阈值 \(foldDepth)）")
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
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

// MARK: - M25 动态页顶部「正在直播的关注 UP 主」可折叠横条

struct DynamicLiveUpsStripView: View {
    let liveUps: [LiveFollowedUpItem]
    let onOpenRoom: (LiveFollowedUpItem) -> Void

    @State private var isExpanded = true

    var body: some View {
        if !liveUps.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(liveUps) { up in
                            Button {
                                onOpenRoom(up)
                            } label: {
                                VStack(spacing: 5) {
                                    ZStack(alignment: .bottomTrailing) {
                                        BiliAvatarView(urlString: up.face, size: 42)
                                            .overlay {
                                                Circle()
                                                    .strokeBorder(BiliPalette.biliPink, lineWidth: 1.8)
                                            }
                                        Text("LIVE")
                                            .font(.system(size: 8, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(BiliPalette.biliPink, in: Capsule())
                                            .offset(x: 4, y: 2)
                                    }
                                    Text(up.name)
                                        .biliFont(.meta)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .frame(width: 64)
                                }
                            }
                            .buttonStyle(.plain)
                            .help("\(up.name)：\(up.title)")
                        }
                    }
                    .padding(.vertical, 6)
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(BiliPalette.biliPink)
                        .frame(width: 7, height: 7)
                    Text("正在直播的关注 UP 主（\(liveUps.count)）")
                        .biliFont(.controlLabel)
                        .fontWeight(.semibold)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .biliCardSurface(cornerRadius: BiliRadius.card)
        }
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
