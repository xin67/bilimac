import AppKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

// MARK: - 专栏阅读页 (Liquid Glass Editorial Reader)

@MainActor
@Observable
final class ArticleReaderViewModel {
    let client: BiliClient
    let settings: AppSettings?
    let articleService: ArticleService
    let videoService: VideoService
    var seed: ArticleCardItem
    let toastCenter = BiliToastCenter()

    var commentsViewModel: CommentsViewModel
    var detail: ArticleDetail?
    var isLoading = false
    var errorMessage: String?

    var isLiked = false
    var likeCount: Int64 = 0
    var isFavorited = false
    var favoriteCount: Int64 = 0
    var isUpdatingLike = false
    var isUpdatingFavorite = false

    init(seed: ArticleCardItem, client: BiliClient, settings: AppSettings? = nil) {
        self.client = client
        self.settings = settings
        self.seed = seed
        self.articleService = ArticleService(client: client)
        self.videoService = VideoService(client: client)
        self.commentsViewModel = CommentsViewModel(
            replyService: ReplyService(client: client),
            replyType: seed.commentType,
            settings: settings
        )
        self.likeCount = seed.likeCount
    }

    var effectiveCommentOid: Int64 {
        if let oid = detail?.commentOid, oid > 0 { return oid }
        if seed.commentId > 0 { return seed.commentId }
        if seed.cvId > 0 { return seed.cvId }
        return Int64(seed.opusId) ?? 0
    }

    var effectiveWebURL: URL? {
        if let opus = detail?.opusId, !opus.isEmpty {
            return URL(string: "\(BiliHost.web)/opus/\(opus)")
        }
        if !seed.opusId.isEmpty {
            return URL(string: "\(BiliHost.web)/opus/\(seed.opusId)")
        }
        if let cv = detail?.cvId, cv > 0 {
            return URL(string: "\(BiliHost.web)/read/cv\(cv)")
        }
        if seed.cvId > 0 {
            return URL(string: "\(BiliHost.web)/read/cv\(seed.cvId)")
        }
        return nil
    }

    var effectiveCollectionId: Int64 {
        detail?.collection?.id ?? 0
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let loaded = try await articleService.fetchDetail(for: seed)
            detail = loaded
            isLiked = loaded.isLiked
            likeCount = loaded.likeCount
            isFavorited = loaded.isFavorited
            favoriteCount = loaded.favoriteCount

            if settings?.reportPlaybackHistory ?? true {
                let historyAid = loaded.cvId > 0 ? loaded.cvId : effectiveCommentOid
                if historyAid > 0 {
                    Task { [videoService] in
                        try? await videoService.reportHistory(aid: historyAid, type: 5)
                    }
                }
            }

            if loaded.commentType != commentsViewModel.replyType {
                commentsViewModel = CommentsViewModel(
                    replyService: ReplyService(client: client),
                    replyType: loaded.commentType,
                    settings: settings
                )
            }
            if loaded.commentOid > 0 {
                await commentsViewModel.loadIfNeeded(oid: loaded.commentOid)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func switchToArticle(cvId: Int64) async {
        guard cvId > 0 else { return }
        seed = ArticleCardItem(cvId: cvId, opusId: "", title: "", cover: "")
        detail = nil
        errorMessage = nil
        isLiked = false
        likeCount = 0
        isFavorited = false
        favoriteCount = 0
        await load()
    }

    func toggleLike() async {
        let targetId = (detail?.opusId.isEmpty == false ? detail?.opusId : nil) ?? seed.opusId
        guard !targetId.isEmpty, !isUpdatingLike else {
            if targetId.isEmpty {
                toastCenter.show("当前旧版专栏暂不支持直接点赞", systemImage: "info.circle")
            }
            return
        }
        isUpdatingLike = true
        defer { isUpdatingLike = false }

        let nextLiked = !isLiked
        let prevCount = likeCount
        isLiked = nextLiked
        likeCount = max(0, prevCount + (nextLiked ? 1 : -1))

        do {
            try await articleService.setOpusLike(dynamicId: targetId, liked: nextLiked)
            toastCenter.show(nextLiked ? "已点赞专栏" : "已取消点赞", systemImage: nextLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
        } catch BiliAPIError.unauthenticated {
            isLiked = !nextLiked
            likeCount = prevCount
            toastCenter.show("请先登录后再点赞", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            isLiked = !nextLiked
            likeCount = prevCount
            toastCenter.show("点赞失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func toggleFavorite() async {
        guard !isUpdatingFavorite else { return }
        let targetOpusId = (detail?.opusId.isEmpty == false ? detail?.opusId : nil) ?? seed.opusId
        let targetCvId = (detail?.cvId ?? 0) > 0 ? (detail?.cvId ?? 0) : seed.cvId
        guard !targetOpusId.isEmpty || targetCvId > 0 else { return }

        isUpdatingFavorite = true
        defer { isUpdatingFavorite = false }

        let nextFav = !isFavorited
        let prevCount = favoriteCount
        isFavorited = nextFav
        favoriteCount = max(0, prevCount + (nextFav ? 1 : -1))

        do {
            try await articleService.setArticleFavorite(opusId: targetOpusId, cvId: targetCvId, favorited: nextFav)
            toastCenter.show(nextFav ? "已收藏专栏" : "已取消收藏", systemImage: nextFav ? "star.fill" : "star")
        } catch BiliAPIError.unauthenticated {
            isFavorited = !nextFav
            favoriteCount = prevCount
            toastCenter.show("请先登录后再收藏", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            isFavorited = !nextFav
            favoriteCount = prevCount
            toastCenter.show("收藏失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

struct ArticleReaderView: View {
    @State private var viewModel: ArticleReaderViewModel
    let currentUserMid: Int64

    @State private var isPresentingArticleList = false
    @State private var isPresentingShareToWhisper = false
    @State private var readingFontSize: CGFloat = 16
    @State private var previewImageURL: String? = nil

    init(article: ArticleCardItem, client: BiliClient, settings: AppSettings? = nil, currentUserMid: Int64 = 0) {
        _viewModel = State(initialValue: ArticleReaderViewModel(seed: article, client: client, settings: settings))
        self.currentUserMid = currentUserMid
    }

    private var displayTitle: String {
        let detailTitle = viewModel.detail?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !detailTitle.isEmpty { return detailTitle }
        return viewModel.seed.title
    }

    private var displayAuthorName: String {
        let name = viewModel.detail?.authorName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? viewModel.seed.authorName : name
    }

    private var displayAuthorMid: Int64 {
        let mid = viewModel.detail?.authorMid ?? 0
        return mid > 0 ? mid : viewModel.seed.authorMid
    }

    private var displayAuthorFace: String {
        let face = viewModel.detail?.authorFace ?? ""
        return face.isEmpty ? viewModel.seed.authorFace : face
    }

    private var displayPubTime: String {
        let t = viewModel.detail?.pubTimeText ?? ""
        return t.isEmpty ? viewModel.seed.pubTimeText : t
    }

    private var heroBannerURL: String {
        if let banner = viewModel.detail?.bannerURL, !banner.isEmpty {
            return banner
        }
        return viewModel.seed.cover
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heroHeaderSection

                    VStack(alignment: .leading, spacing: BiliSpacing.lg) {
                        articleMetadataHeader

                        if let collection = viewModel.detail?.collection {
                            collectionBanner(collection)
                        }

                        if let topPics = viewModel.detail?.topPics, topPics.count > 1 {
                            OpusImagesBlockView(pics: topPics) { url in
                                previewImageURL = url
                            }
                        }

                        Divider().opacity(0.45)

                        articleBodySection

                        if let tags = viewModel.detail?.tags, !tags.isEmpty {
                            tagsStrip(tags)
                        }

                        Divider().opacity(0.45)

                        if viewModel.effectiveCommentOid > 0 {
                            CommentsPanelView(
                                oid: viewModel.effectiveCommentOid,
                                viewModel: viewModel.commentsViewModel,
                                currentUserMid: currentUserMid,
                                toastCenter: viewModel.toastCenter
                            )
                            .id("article-comments")
                        }
                    }
                    .padding(.horizontal, BiliSpacing.xl)
                    .padding(.top, BiliSpacing.lg)
                    .padding(.bottom, 92)
                    .frame(maxWidth: 780, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .biliScrollEdgeEffect(.soft, for: .all)
            .biliSafeAreaBar(edge: .bottom) {
                floatingGlassReadingDock(scrollProxy: scrollProxy)
            }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .navigationTitle(displayTitle.isEmpty ? "专栏阅读" : displayTitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if viewModel.effectiveCollectionId > 0 {
                    Button {
                        isPresentingArticleList = true
                    } label: {
                        Label("文集目录", systemImage: "books.vertical")
                    }
                    .help("查看当前专栏所属文集目录")
                }

                Button {
                    if let url = viewModel.effectiveWebURL {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("在浏览器打开", systemImage: "safari")
                }
                .disabled(viewModel.effectiveWebURL == nil)
            }
        }
        .sheet(isPresented: $isPresentingArticleList) {
            ArticleListSheetView(
                service: viewModel.articleService,
                listId: viewModel.effectiveCollectionId,
                onSelectArticle: { cvId in
                    Task { await viewModel.switchToArticle(cvId: cvId) }
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { previewImageURL != nil },
            set: { if !$0 { previewImageURL = nil } }
        )) {
            if let imageURL = previewImageURL {
                ArticleImageLightboxSheet(imageURL: imageURL) {
                    previewImageURL = nil
                }
            }
        }
        .sheet(isPresented: $isPresentingShareToWhisper) {
            ShareToWhisperSheetView(
                client: viewModel.client,
                payload: ShareToWhisperPayload(
                    shareType: .article,
                    title: displayTitle.isEmpty ? "专栏文章" : displayTitle,
                    cover: heroBannerURL,
                    author: displayAuthorName,
                    shareURL: viewModel.effectiveWebURL?.absoluteString ?? ""
                ),
                onSent: { msg in
                    viewModel.toastCenter.show(msg, systemImage: "paperplane.fill")
                }
            )
        }
        .task(id: viewModel.seed.id) {
            await viewModel.load()
        }
    }

    // MARK: - Hero Banner

    @ViewBuilder
    private var heroHeaderSection: some View {
        let banner = heroBannerURL
        if !banner.isEmpty {
            ZStack(alignment: .bottom) {
                Color.clear
                    .frame(height: 280)
                    .frame(maxWidth: .infinity)
                    .overlay {
                        BiliCachedImage(urlString: banner, contentMode: .fill, variant: .preview)
                    }
                    .clipped()
                    .biliBackgroundExtension()

                LinearGradient(
                    colors: [
                        .clear,
                        Color(nsColor: .windowBackgroundColor).opacity(0.65),
                        Color(nsColor: .windowBackgroundColor),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 110)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                previewImageURL = banner
            }
        }
    }

    // MARK: - Metadata Header

    private var articleMetadataHeader: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            HStack(spacing: 8) {
                Label("专栏图文", systemImage: "doc.richtext")
                    .biliFont(.badge)
                    .foregroundStyle(Color.biliThemeAccent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Color.biliThemeAccent.opacity(0.12), in: Capsule())

                if let cv = viewModel.detail?.cvId, cv > 0 {
                    Text("cv\(cv)")
                        .biliFont(.technicalCode)
                        .foregroundStyle(.secondary)
                } else if !viewModel.seed.opusId.isEmpty {
                    Text("opus/\(viewModel.seed.opusId)")
                        .biliFont(.technicalCode)
                        .foregroundStyle(.secondary)
                }

                if !displayPubTime.isEmpty {
                    Text("· \(displayPubTime)")
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                }
            }

            if !displayTitle.isEmpty {
                Text(displayTitle)
                    .font(.system(size: 26, weight: .bold))
                    .lineSpacing(4)
                    .textSelection(.enabled)
            }

            HStack(spacing: BiliSpacing.md) {
                if displayAuthorMid > 0 {
                    NavigationLink(
                        value: UserSpaceRoute(
                            mid: displayAuthorMid,
                            name: displayAuthorName,
                            face: displayAuthorFace
                        )
                    ) {
                        authorBadge
                    }
                    .buttonStyle(.plain)
                } else {
                    authorBadge
                }

                Spacer(minLength: 8)

                if let d = viewModel.detail {
                    HStack(spacing: 12) {
                        if d.viewCount > 0 {
                            Label(BiliNumberFormatter.formatCount(d.viewCount), systemImage: "eye")
                        }
                        if viewModel.likeCount > 0 {
                            Label(BiliNumberFormatter.formatCount(viewModel.likeCount), systemImage: "hand.thumbsup")
                        }
                        if d.replyCount > 0 {
                            Label(BiliNumberFormatter.formatCount(d.replyCount), systemImage: "bubble.right")
                        }
                    }
                    .biliFont(.metric)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var authorBadge: some View {
        HStack(spacing: 10) {
            BiliAvatarView(urlString: displayAuthorFace, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayAuthorName.isEmpty ? "UP 主" : displayAuthorName)
                    .biliFont(.rowTitle)
                    .fontWeight(.semibold)
                if displayAuthorMid > 0 {
                    Text("UID \(displayAuthorMid)")
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func collectionBanner(_ collection: OpusCollectionInfo) -> some View {
        Button {
            isPresentingArticleList = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "books.vertical.fill")
                    .foregroundStyle(Color.biliThemeAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(collection.title.isEmpty ? collection.name : collection.title)
                        .biliFont(.rowTitle)
                        .lineLimit(1)
                    Text([collection.name, collection.countText].filter { !$0.isEmpty }.joined(separator: " · "))
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .biliCardSurface(cornerRadius: BiliRadius.card)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Body Section

    @ViewBuilder
    private var articleBodySection: some View {
        if viewModel.isLoading && viewModel.detail == nil {
            VStack(spacing: BiliSpacing.sm) {
                ProgressView()
                Text("正在加载专栏正文…")
                    .biliFont(.body)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        } else if let error = viewModel.errorMessage, viewModel.detail == nil {
            VStack(spacing: BiliSpacing.md) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 30))
                    .foregroundStyle(.orange)
                Text(error)
                    .biliFont(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: BiliSpacing.sm) {
                    Button("重试") {
                        Task { await viewModel.load() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)

                    if let url = viewModel.effectiveWebURL {
                        Button("在浏览器查看") {
                            NSWorkspace.shared.open(url)
                        }
                        .biliGlassButton()
                        .buttonBorderShape(.capsule)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        } else if let detail = viewModel.detail {
            if !detail.blocks.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(detail.blocks.enumerated()), id: \.offset) { _, block in
                        OpusContentBlockView(
                            block: block,
                            baseFontSize: readingFontSize,
                            onTapImage: { url in
                                previewImageURL = url
                            },
                            onCopyCode: { code in
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(code, forType: .string)
                                viewModel.toastCenter.show("代码已复制到剪贴板", systemImage: "doc.on.doc")
                            }
                        )
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(detail.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.system(size: readingFontSize))
                            .lineSpacing(8)
                            .textSelection(.enabled)
                    }
                }

                if !detail.imageURLs.isEmpty {
                    OpusImagesBlockView(pics: detail.imageURLs.map { OpusPicItem(url: $0) }) { url in
                        previewImageURL = url
                    }
                }
            }
        }
    }

    private func tagsStrip(_ tags: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    Text("# \(tag)")
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(BiliPalette.subtleFill, in: Capsule())
                }
            }
        }
    }

    // MARK: - Floating Liquid Glass Bottom Reading Dock

    private func floatingGlassReadingDock(scrollProxy: ScrollViewProxy) -> some View {
        HStack(spacing: 4) {
            // Interaction cluster: Like / Favorite / Comments
            HStack(spacing: 2) {
                ArticleDockPillButton(
                    systemImage: viewModel.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                    title: viewModel.likeCount > 0 ? BiliNumberFormatter.formatCount(viewModel.likeCount) : "点赞",
                    tintColor: viewModel.isLiked ? BiliPalette.biliPink : .primary,
                    isActive: viewModel.isLiked,
                    isDisabled: viewModel.isUpdatingLike,
                    helpText: viewModel.isLiked ? "取消点赞" : "点赞专栏"
                ) {
                    Task { await viewModel.toggleLike() }
                }

                ArticleDockPillButton(
                    systemImage: viewModel.isFavorited ? "star.fill" : "star",
                    title: viewModel.favoriteCount > 0 ? BiliNumberFormatter.formatCount(viewModel.favoriteCount) : "收藏",
                    tintColor: viewModel.isFavorited ? Color.orange : .primary,
                    isActive: viewModel.isFavorited,
                    isDisabled: viewModel.isUpdatingFavorite,
                    helpText: viewModel.isFavorited ? "取消收藏" : "收藏专栏"
                ) {
                    Task { await viewModel.toggleFavorite() }
                }

                if viewModel.effectiveCommentOid > 0 {
                    ArticleDockPillButton(
                        systemImage: "bubble.right",
                        title: (viewModel.detail?.replyCount ?? 0) > 0
                            ? BiliNumberFormatter.formatCount(viewModel.detail?.replyCount ?? 0)
                            : "评论",
                        tintColor: .primary,
                        isActive: false,
                        isDisabled: false,
                        helpText: "跳转到评论区"
                    ) {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            scrollProxy.scrollTo("article-comments", anchor: .top)
                        }
                    }
                }
            }

            articleDockDivider

            // Typography cluster: A- / size / A+
            HStack(spacing: 2) {
                ArticleDockCircleButton(
                    label: "A-",
                    fontSize: 13,
                    isDisabled: readingFontSize <= 13,
                    helpText: "减小正文字号"
                ) {
                    withAnimation(.snappy(duration: 0.16)) {
                        readingFontSize = max(13, readingFontSize - 1)
                    }
                }

                Text("\(Int(readingFontSize))")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 28)
                    .accessibilityLabel("当前字号 \(Int(readingFontSize))")

                ArticleDockCircleButton(
                    label: "A+",
                    fontSize: 14,
                    isDisabled: readingFontSize >= 22,
                    helpText: "增大正文字号"
                ) {
                    withAnimation(.snappy(duration: 0.16)) {
                        readingFontSize = min(22, readingFontSize + 1)
                    }
                }
            }

            if let url = viewModel.effectiveWebURL {
                articleDockDivider

                ArticleDockIconCircleButton(
                    systemImage: "link",
                    helpText: "复制专栏链接"
                ) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    viewModel.toastCenter.show("已复制专栏链接", systemImage: "link")
                }

                ArticleDockIconCircleButton(
                    systemImage: "paperplane",
                    helpText: "私信分享给好友"
                ) {
                    isPresentingShareToWhisper = true
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .biliGlass(.regular, in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
        .padding(.bottom, 14)
    }

    private var articleDockDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.14))
            .frame(width: 1, height: 20)
            .padding(.horizontal, 4)
    }
}

private struct ArticleDockPillButton: View {
    let systemImage: String
    let title: String
    let tintColor: Color
    let isActive: Bool
    let isDisabled: Bool
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .medium))
                Text(title)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
            }
            .foregroundStyle(tintColor)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background {
                if isActive {
                    Capsule().fill(tintColor.opacity(isHovered ? 0.18 : 0.12))
                } else if isHovered {
                    Capsule().fill(Color.primary.opacity(0.08))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct ArticleDockCircleButton: View {
    let label: String
    let fontSize: CGFloat
    let isDisabled: Bool
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(isDisabled ? .tertiary : .primary)
                .frame(width: 34, height: 34)
                .background {
                    if isHovered && !isDisabled {
                        Circle().fill(Color.primary.opacity(0.08))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct ArticleDockIconCircleButton: View {
    let systemImage: String
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .background {
                    if isHovered {
                        Circle().fill(Color.primary.opacity(0.08))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

// MARK: - Opus Content Block Renderer

private struct OpusContentBlockView: View {
    let block: OpusContentBlock
    let baseFontSize: CGFloat
    let onTapImage: (String) -> Void
    let onCopyCode: (String) -> Void

    var body: some View {
        switch block {
        case let .heading(nodes, align):
            OpusRichTextNodesView(
                nodes: nodes,
                baseFontSize: baseFontSize + 4,
                defaultBold: true,
                alignment: textAlignment(for: align)
            )
            .padding(.top, 8)

        case let .paragraph(nodes, align):
            OpusRichTextNodesView(
                nodes: nodes,
                baseFontSize: baseFontSize,
                defaultBold: false,
                alignment: textAlignment(for: align)
            )

        case let .blockquote(nodes):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.biliThemeAccent.opacity(0.75))
                    .frame(width: 3.5)

                OpusRichTextNodesView(
                    nodes: nodes,
                    baseFontSize: max(13.5, baseFontSize - 0.5),
                    defaultBold: false,
                    alignment: .leading,
                    defaultColor: .secondary
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                BiliPalette.subtleFill,
                in: RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous)
            )

        case let .images(pics):
            OpusImagesBlockView(pics: pics, onTapImage: onTapImage)

        case let .divider(imageURL):
            if let imageURL, !imageURL.isEmpty {
                BiliCachedImage(urlString: imageURL, contentMode: .fit, variant: .card) {
                    Divider().opacity(0.45)
                }
                .frame(maxWidth: .infinity, maxHeight: 36)
                .padding(.vertical, 4)
            } else {
                Divider().opacity(0.45).padding(.vertical, 6)
            }

        case let .list(ordered, items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, itemNodes in
                    HStack(alignment: .top, spacing: 8) {
                        Text(ordered ? "\(idx + 1)." : "•")
                            .font(.system(size: baseFontSize, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: ordered ? 20 : 12, alignment: .trailing)

                        OpusRichTextNodesView(
                            nodes: itemNodes,
                            baseFontSize: baseFontSize,
                            defaultBold: false,
                            alignment: .leading
                        )
                    }
                }
            }
            .padding(.leading, 4)

        case let .code(content, language):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(language.isEmpty ? "CODE" : language.uppercased())
                        .biliFont(.badge)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        onCopyCode(content)
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .biliFont(.meta)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(content)
                        .font(.system(size: max(12.5, baseFontSize - 2), design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .biliCardSurface(cornerRadius: BiliRadius.card)

        case let .linkCard(card):
            OpusLinkCardView(card: card)
        }
    }

    private func textAlignment(for align: Int) -> TextAlignment {
        switch align {
        case 1: return .center
        case 2: return .trailing
        default: return .leading
        }
    }
}

private struct OpusRichTextNodesView: View {
    let nodes: [OpusTextNode]
    let baseFontSize: CGFloat
    let defaultBold: Bool
    let alignment: TextAlignment
    var defaultColor: Color = .primary

    private var emotesMap: [String: ReplyCommentEmote] {
        var map: [String: ReplyCommentEmote] = [:]
        for node in nodes {
            if let url = node.emoteURL, !url.isEmpty, !node.text.isEmpty {
                map[node.text] = ReplyCommentEmote(text: node.text, url: url, size: node.emoteSize)
            }
        }
        return map
    }

    private var hasEmotes: Bool {
        nodes.contains { ($0.emoteURL ?? "").isEmpty == false }
    }

    var body: some View {
        Group {
            if hasEmotes {
                let joined = nodes.map { node -> String in
                    if let latex = node.latex, !latex.isEmpty {
                        return LatexToUnicodeConverter.convertExpression(latex)
                    }
                    return node.text
                }.joined()
                BiliRichEmoteTextView(
                    message: joined,
                    emotes: emotesMap,
                    font: .system(size: baseFontSize, weight: defaultBold ? .semibold : .regular),
                    textColor: defaultColor
                )
                .lineSpacing(7.5)
                .multilineTextAlignment(alignment)
                .textSelection(.enabled)
            } else {
                buildAttributedText()
                    .lineSpacing(7.5)
                    .multilineTextAlignment(alignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
                    .textSelection(.enabled)
            }
        }
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .center: return .center
        case .trailing: return .trailing
        default: return .leading
        }
    }

    private func buildAttributedText() -> Text {
        var combined = Text("")
        for node in nodes {
            let display = (node.latex?.isEmpty == false)
                ? LatexToUnicodeConverter.convertExpression(node.latex!)
                : node.text
            guard !display.isEmpty else { continue }

            let scale = max(0.82, min(1.5, CGFloat(node.fontSize) / 16.0))
            let size = baseFontSize * scale
            let isLink = (node.jumpURL?.isEmpty == false) || (node.richType != nil && node.richType != "RICH_TEXT_NODE_TYPE_TEXT")

            var piece = Text(display)
                .font(.system(size: size, weight: (defaultBold || node.isBold) ? .semibold : .regular))
                .foregroundStyle(isLink ? Color.biliThemeAccent : defaultColor)

            if node.isItalic {
                piece = piece.italic()
            }
            if node.isStrikethrough {
                piece = piece.strikethrough()
            }
            combined = combined + piece
        }
        return combined
    }
}

private struct OpusImagesBlockView: View {
    let pics: [OpusPicItem]
    let onTapImage: (String) -> Void

    var body: some View {
        if pics.count == 1, let pic = pics.first {
            Button {
                onTapImage(pic.url)
            } label: {
                singleImageView(pic)
            }
            .buttonStyle(.plain)
            .help("点击查看大图")
        } else {
            let cols = pics.count == 2 || pics.count == 4 ? 2 : 3
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: BiliSpacing.sm), count: cols),
                spacing: BiliSpacing.sm
            ) {
                ForEach(pics) { pic in
                    Button {
                        onTapImage(pic.url)
                    } label: {
                        Color.clear
                            .aspectRatio(1.0, contentMode: .fit)
                            .overlay {
                                BiliCachedImage(urlString: pic.url, contentMode: .fill, variant: .card)
                            }
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("点击查看大图")
                }
            }
        }
    }

    @ViewBuilder
    private func singleImageView(_ pic: OpusPicItem) -> some View {
        if let ratio = pic.aspectRatio {
            let clampedRatio = max(0.35, min(ratio, 3.2))
            let maxHeight: CGFloat = ratio < 0.7 ? 620 : 520
            Color.clear
                .aspectRatio(clampedRatio, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
                .overlay {
                    BiliCachedImage(urlString: pic.url, contentMode: .fit, variant: .preview)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        } else {
            BiliCachedImage(urlString: pic.url, contentMode: .fit, variant: .preview)
                .frame(maxWidth: .infinity, maxHeight: 520)
                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))
        }
    }
}

private struct OpusLinkCardView: View {
    let card: OpusLinkCard

    var body: some View {
        if !card.bvid.isEmpty {
            NavigationLink(
                value: VideoCardItem(
                    bvid: card.bvid,
                    aid: 0,
                    title: card.title,
                    pic: card.cover,
                    duration: 0,
                    owner: VideoOwner()
                )
            ) {
                cardBody
            }
            .buttonStyle(.plain)
        } else if !card.opusId.isEmpty {
            NavigationLink(
                value: ArticleCardItem(
                    cvId: 0,
                    opusId: card.opusId,
                    title: card.title,
                    cover: card.cover
                )
            ) {
                cardBody
            }
            .buttonStyle(.plain)
        } else {
            Button {
                let normalized = card.jumpURL.hasPrefix("//") ? "https:\(card.jumpURL)" : card.jumpURL
                if let url = URL(string: normalized) {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                cardBody
            }
            .buttonStyle(.plain)
        }
    }

    private var cardBody: some View {
        HStack(spacing: 12) {
            if !card.cover.isEmpty {
                Color.clear
                    .frame(width: 112, height: 68)
                    .overlay {
                        BiliCachedImage(urlString: card.cover, contentMode: .fill, variant: .thumbnail)
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if !card.badge.isEmpty {
                        Text(card.badge)
                            .biliFont(.badge)
                            .foregroundStyle(Color.biliThemeAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.biliThemeAccent.opacity(0.12), in: Capsule())
                    }
                    Text(card.title)
                        .biliFont(.rowTitle)
                        .lineLimit(2)
                }
                if !card.subtitle.isEmpty {
                    Text(card.subtitle)
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }
}

private struct ArticleImageLightboxSheet: View {
    let imageURL: String
    let onClose: () -> Void

    @State private var isDownloading = false
    @State private var statusText: String?

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            HStack(spacing: BiliSpacing.sm) {
                Text("专栏图片预览")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await saveOriginal() }
                } label: {
                    if isDownloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("下载原图", systemImage: "arrow.down.circle.fill")
                    }
                }
                .biliGlassButton(prominent: true)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(isDownloading)

                Button("关闭", action: onClose)
                    .biliGlassButton()
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }

            BiliCachedImage(urlString: imageURL, contentMode: .fit, variant: .preview)
                .frame(maxWidth: 860, maxHeight: 620)
                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous))

            if let statusText {
                Text(statusText)
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(minWidth: 580, minHeight: 460)
    }

    private func saveOriginal() async {
        guard !isDownloading else { return }
        isDownloading = true
        defer { isDownloading = false }

        do {
            let (data, filename) = try await BiliImageCache.shared.downloadOriginalImageData(for: imageURL)
            let panel = NSSavePanel()
            panel.title = "保存原图"
            panel.nameFieldStringValue = filename
            panel.canCreateDirectories = true
            if panel.runModal() == .OK, let dest = panel.url {
                try data.write(to: dest, options: .atomic)
                statusText = "原图已保存至 \(dest.lastPathComponent)"
            }
        } catch {
            statusText = "下载失败：\(error.localizedDescription)"
        }
    }
}
