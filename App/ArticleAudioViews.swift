import AppKit
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

// MARK: - 专栏阅读页

@MainActor
@Observable
final class ArticleReaderViewModel {
    let articleService: ArticleService
    let seed: ArticleCardItem
    let commentsViewModel: CommentsViewModel
    let toastCenter = BiliToastCenter()

    var detail: ArticleDetail?
    var isLoading = false
    var errorMessage: String?

    init(seed: ArticleCardItem, client: BiliClient) {
        self.seed = seed
        self.articleService = ArticleService(client: client)
        self.commentsViewModel = CommentsViewModel(replyService: ReplyService(client: client), replyType: 12)
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            detail = try await articleService.fetchArticleDetail(cvId: seed.cvId)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ArticleReaderView: View {
    @State private var viewModel: ArticleReaderViewModel
    let currentUserMid: Int64
    @State private var isPresentingArticleList = false

    init(article: ArticleCardItem, client: BiliClient, currentUserMid: Int64 = 0) {
        _viewModel = State(initialValue: ArticleReaderViewModel(seed: article, client: client))
        self.currentUserMid = currentUserMid
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let banner = viewModel.detail?.bannerURL.isEmpty == false
                    ? viewModel.detail!.bannerURL
                    : viewModel.seed.cover
                if !banner.isEmpty {
                    BiliCachedImage(urlString: banner)
                        .frame(height: 260)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .biliBackgroundExtension()
                }

                VStack(alignment: .leading, spacing: BiliSpacing.lg) {
                    VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                        Text(viewModel.detail?.title ?? viewModel.seed.title)
                            .biliFont(.editorialTitle)
                            .textSelection(.enabled)

                        HStack(spacing: BiliSpacing.md) {
                            let authorName = viewModel.detail?.authorName.isEmpty == false
                                ? viewModel.detail!.authorName
                                : viewModel.seed.authorName
                            let authorMid = viewModel.detail?.authorMid ?? viewModel.seed.authorMid
                            if authorMid > 0 {
                                NavigationLink(
                                    value: UserSpaceRoute(
                                        mid: authorMid,
                                        name: authorName,
                                        face: viewModel.seed.authorFace
                                    )
                                ) {
                                    Label(authorName.isEmpty ? "UID \(authorMid)" : authorName, systemImage: "person.circle")
                                        .biliFont(.rowTitle)
                                }
                                .buttonStyle(.plain)
                            }
                            Text("cv\(viewModel.seed.cvId)")
                                .biliFont(.technicalCode)
                                .foregroundStyle(.secondary)
                            if let d = viewModel.detail {
                                Label(BiliNumberFormatter.formatCount(d.viewCount), systemImage: "eye")
                                    .biliFont(.metric)
                                Label(BiliNumberFormatter.formatCount(d.likeCount), systemImage: "hand.thumbsup")
                                    .biliFont(.metric)
                            }
                        }
                        .foregroundStyle(.secondary)
                    }

                    Divider()

                    if viewModel.isLoading && viewModel.detail == nil {
                        HStack(spacing: BiliSpacing.sm) {
                            ProgressView().controlSize(.small)
                            Text("正在加载专栏正文…")
                                .biliFont(.body)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, BiliSpacing.lg)
                    } else if let error = viewModel.errorMessage, viewModel.detail == nil {
                        VStack(spacing: BiliSpacing.sm) {
                            Text(error)
                                .biliFont(.body)
                                .foregroundStyle(.secondary)
                            Button("重试") { Task { await viewModel.load() } }
                                .buttonStyle(.bordered)
                        }
                    } else if let detail = viewModel.detail {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(Array(detail.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                                Text(paragraph)
                                    .biliFont(.editorialBody)
                                    .lineSpacing(7)
                                    .textSelection(.enabled)
                            }
                        }

                        if !detail.imageURLs.isEmpty {
                            VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                                Text("文内配图")
                                    .biliFont(.sectionTitle)
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 200, maximum: 340), spacing: BiliSpacing.sm)],
                                    spacing: BiliSpacing.sm
                                ) {
                                    ForEach(detail.imageURLs, id: \.self) { imgURL in
                                        BiliCachedImage(urlString: imgURL, contentMode: .fit)
                                            .frame(minHeight: 140)
                                            .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))
                                    }
                                }
                            }
                        }
                    }

                    Divider()

                    CommentsPanelView(
                        oid: viewModel.seed.cvId,
                        viewModel: viewModel.commentsViewModel,
                        currentUserMid: currentUserMid,
                        toastCenter: viewModel.toastCenter
                    )
                }
                .padding(BiliSpacing.lg)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .biliScrollEdgeEffect(.soft, for: .top)
        .biliToastHost(center: viewModel.toastCenter)
        .navigationTitle("专栏阅读")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isPresentingArticleList = true
                } label: {
                    Label("文集目录", systemImage: "books.vertical")
                }
                .help("查看当前专栏所属文集目录")

                Button {
                    if let url = URL(string: "\(BiliHost.web)/read/cv\(viewModel.seed.cvId)") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("在浏览器打开", systemImage: "safari")
                }
            }
        }
        .sheet(isPresented: $isPresentingArticleList) {
            ArticleListSheetView(
                service: viewModel.articleService,
                listId: viewModel.seed.cvId,
                onSelectArticle: { _ in }
            )
        }
        .task(id: viewModel.seed.cvId) {
            await viewModel.load()
        }
    }
}
