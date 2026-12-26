import BiliAPI
import BiliDesign
import SwiftUI

// MARK: - 1. UP 主空间扩展面板（课堂、图文、赞过/投币、舰长、充电榜、动态搜索、资料编辑）

enum SpaceExtendedSubTab: String, CaseIterable, Identifiable {
    case cheese = "课堂"
    case opus = "图文"
    case liked = "赞过"
    case coined = "投币"
    case guardList = "大航海"
    case upower = "充电榜"
    case publicBangumi = "追番"
    case publicFavs = "收藏夹"
    case dynSearch = "搜动态"

    var id: String { rawValue }
}

struct SpaceExtendedTabsSheetView: View {
    let mid: Int64
    let uname: String
    let service: SpaceService
    let onSelectVideo: (VideoCardItem) -> Void
    var onSelectPgc: ((PgcCardItem) -> Void)? = nil
    var onSelectDynamic: ((DynamicFeedItem) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SpaceExtendedSubTab = .opus
    @State private var isLoading = false
    @State private var errorMessage: String?

    @State private var cheeses: [SpaceCheeseItem] = []
    @State private var opuses: [SpaceOpusItem] = []
    @State private var likedVideos: [VideoCardItem] = []
    @State private var coinedVideos: [VideoCardItem] = []
    @State private var guards: [SpaceGuardMember] = []
    @State private var upowers: [SpaceUpowerRankMember] = []
    @State private var publicBangumis: [SpacePublicBangumiItem] = []
    @State private var publicFavs: [SpacePublicFavFolder] = []
    @State private var dynKeyword = ""
    @State private var dynResults: [SpaceDynamicSearchItem] = []
    @State private var openingDynamicId: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(uname) 的更多空间内容")
                        .font(.title3.bold())
                    Text("课堂 · 图文 · 赞过/投币 · 大航海 · 充电榜 · 动态搜索")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)

            Picker("扩展分类", selection: $selectedTab) {
                ForEach(SpaceExtendedSubTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            Divider()

            if isLoading {
                ProgressView("正在加载 \(selectedTab.rawValue)…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: 10) {
                    Text(errorMessage).foregroundStyle(.secondary)
                    Button("重试") { Task { await loadCurrentTab() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                contentBody
            }
        }
        .frame(minWidth: 740, minHeight: 540)
        .task(id: selectedTab) {
            if selectedTab != .dynSearch {
                await loadCurrentTab()
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch selectedTab {
        case .cheese:
            List(cheeses) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !item.statusInfo.isEmpty {
                        Text(item.statusInfo).font(.caption).foregroundStyle(BiliPalette.biliPink)
                    }
                }
                .padding(.vertical, 4)
            }
        case .opus:
            List(opuses) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).lineLimit(2)
                        if !item.statText.isEmpty {
                            Text("点赞 \(item.statText)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let url = URL(string: item.jumpURL) {
                        Link("原文", destination: url).font(.caption)
                    }
                }
            }
        case .liked:
            videoList(likedVideos)
        case .coined:
            videoList(coinedVideos)
        case .guardList:
            List(guards) { member in
                HStack(spacing: 10) {
                    BiliAvatarView(urlString: member.face, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.username).font(.subheadline.weight(.medium))
                        if !member.medalName.isEmpty {
                            Text("\(member.medalName) Lv.\(member.medalLevel)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(member.guardLabel)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(BiliPalette.biliPink.opacity(0.15), in: Capsule())
                        .foregroundStyle(BiliPalette.biliPink)
                }
            }
        case .upower:
            List(upowers) { member in
                HStack(spacing: 10) {
                    Text("#\(member.rank)")
                        .font(.caption.monospacedDigit().bold())
                        .frame(width: 28, alignment: .leading)
                    BiliAvatarView(urlString: member.avatar, size: 28)
                    Text(member.nickname)
                    Spacer()
                    if member.day > 0 {
                        Text("已充电 \(member.day) 天")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        case .publicBangumi:
            List(publicBangumis) { item in
                Button {
                    onSelectPgc?(PgcCardItem(
                        seasonId: item.seasonId,
                        title: item.title,
                        cover: item.cover,
                        badge: item.badge,
                        indexShow: item.progress
                    ))
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        BiliCachedImage(urlString: item.cover)
                            .frame(width: 48, height: 64)
                            .biliConcentricClip(fallbackRadius: 6)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            if !item.progress.isEmpty {
                                Text(item.progress).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if !item.badge.isEmpty {
                            Text(item.badge)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(BiliPalette.biliPink.opacity(0.15), in: Capsule())
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        case .publicFavs:
            List(publicFavs) { folder in
                HStack {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(Color.biliThemeAccent)
                    Text(folder.title)
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text("\(folder.mediaCount) 个内容")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .dynSearch:
            VStack(spacing: 10) {
                HStack {
                    TextField("搜索该 UP 主的历史动态…", text: $dynKeyword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await loadCurrentTab() } }
                    Button("搜索") { Task { await loadCurrentTab() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(dynKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding([.horizontal, .top], 16)

                List(dynResults) { item in
                    Button {
                        Task { await openSearchedDynamic(item) }
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.authorName.isEmpty ? uname : item.authorName)
                                        .font(.caption.bold())
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text(item.pubTime)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(item.text)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                            }
                            if openingDynamicId == item.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(openingDynamicId != nil)
                }
            }
        }
    }

    private func videoList(_ videos: [VideoCardItem]) -> some View {
        List(videos) { video in
            Button {
                onSelectVideo(video)
                dismiss()
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title).lineLimit(2).foregroundStyle(.primary)
                        Text("\(video.bvid) · 播放 \(video.stat.view)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func loadCurrentTab() async {
        isLoading = true
        errorMessage = nil
        do {
            switch selectedTab {
            case .cheese:
                cheeses = try await service.fetchSpaceCheese(mid: mid)
            case .opus:
                opuses = try await service.fetchSpaceOpus(hostMid: mid).items
            case .liked:
                likedVideos = try await service.fetchSpaceLikeVideos(mid: mid)
            case .coined:
                coinedVideos = try await service.fetchSpaceCoinVideos(mid: mid)
            case .guardList:
                guards = try await service.fetchMemberGuard(ruid: mid)
            case .upower:
                upowers = try await service.fetchUpowerRank(upMid: mid)
            case .publicBangumi:
                let moreService = SpaceMoreTabsService(client: service.client)
                publicBangumis = try await moreService.fetchPublicBangumi(vmid: mid)
            case .publicFavs:
                let moreService = SpaceMoreTabsService(client: service.client)
                publicFavs = try await moreService.fetchPublicFavFolders(upMid: mid)
            case .dynSearch:
                let kw = dynKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                if !kw.isEmpty {
                    dynResults = try await service.searchSpaceDynamics(mid: mid, keyword: kw)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func openSearchedDynamic(_ item: SpaceDynamicSearchItem) async {
        guard openingDynamicId == nil else { return }
        openingDynamicId = item.id
        defer { openingDynamicId = nil }

        let fallback = DynamicFeedItem(
            idStr: item.id,
            type: "DYNAMIC_TYPE_WORD",
            author: DynamicAuthor(
                mid: mid,
                name: item.authorName.isEmpty ? uname : item.authorName,
                pubTime: item.pubTime
            ),
            text: item.text
        )
        let resolved = (try? await DynamicService(client: service.client).fetchDynamicDetail(id: item.id)) ?? fallback
        onSelectDynamic?(resolved)
        dismiss()
    }
}

struct EditProfileSheetView: View {
    let service: SpaceService
    @State var uname: String
    @State var sign: String
    @State var sex: String = "保密"
    @State var birthday: String = ""
    var currentFaceURL: String = ""
    var onSaved: (() -> Void)? = nil
    @State private var isLoadingProfile = true
    @State private var isSaving = false
    @State private var isUploadingAvatar = false
    @State private var avatarPreviewImage: NSImage?
    @State private var feedback: String?
    @State private var isErrorFeedback = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "编辑个人资料", subtitle: "头像、昵称、签名、性别与生日") {
                dismiss()
            }
            Divider().opacity(0.4)

            if isLoadingProfile {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在从 B 站同步当前资料…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                Form {
                    Section("头像") {
                        HStack(spacing: 14) {
                            if let avatarPreviewImage {
                                Image(nsImage: avatarPreviewImage)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 56, height: 56)
                                    .clipShape(Circle())
                            } else {
                                BiliAvatarView(urlString: currentFaceURL, size: 56)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("支持 JPG / PNG 头像图片")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button {
                                    pickAndUploadAvatar()
                                } label: {
                                    if isUploadingAvatar {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label("更换头像", systemImage: "photo.badge.plus")
                                    }
                                }
                                .biliGlassButton()
                                .disabled(isUploadingAvatar)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }

                    Section("基本资料") {
                        TextField("昵称", text: $uname)
                        TextField("个性签名", text: $sign)
                        Picker("性别", selection: $sex) {
                            Text("男").tag("男")
                            Text("女").tag("女")
                            Text("保密").tag("保密")
                        }
                        TextField("生日 (YYYY-MM-DD)", text: $birthday)
                    }
                }
                .formStyle(.grouped)
            }

            if let feedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(isErrorFeedback ? .red : BiliPalette.biliPink)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
            }

            Divider().opacity(0.4)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .biliGlassButton()
                Button(isSaving ? "保存中…" : "保存资料") {
                    Task { await save() }
                }
                .biliGlassButton(prominent: true)
                .disabled(
                    isLoadingProfile
                        || isSaving
                        || uname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
            .padding(14)
        }
        .frame(width: 460, height: 470)
        .task {
            await loadServerProfile()
        }
    }

    private func loadServerProfile() async {
        isLoadingProfile = true
        defer { isLoadingProfile = false }
        do {
            let remote = try await service.fetchAccountProfile()
            if !remote.uname.isEmpty { uname = remote.uname }
            sign = remote.sign
            if !remote.sex.isEmpty { sex = remote.sex }
            if !remote.birthday.isEmpty { birthday = remote.birthday }
        } catch {
            feedback = "拉取当前资料失败（保存前请确认性别与生日）：\(error.localizedDescription)"
            isErrorFeedback = true
        }
    }

    private func pickAndUploadAvatar() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "上传头像"
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url) else {
            return
        }
        if let nsImage = NSImage(data: data) {
            avatarPreviewImage = nsImage
        }
        Task {
            isUploadingAvatar = true
            feedback = nil
            isErrorFeedback = false
            defer { isUploadingAvatar = false }
            do {
                try await service.updateUserAvatar(imageData: data, filename: url.lastPathComponent)
                feedback = "头像已更新"
                onSaved?()
            } catch {
                feedback = "头像上传失败：\(error.localizedDescription)"
                isErrorFeedback = true
            }
        }
    }

    private func save() async {
        isSaving = true
        feedback = nil
        isErrorFeedback = false
        do {
            try await service.updateUserProfile(uname: uname, sign: sign, sex: sex, birthday: birthday)
            feedback = "资料已更新"
            onSaved?()
            try? await Task.sleep(for: .milliseconds(500))
            dismiss()
        } catch {
            feedback = error.localizedDescription
            isErrorFeedback = true
        }
        isSaving = false
    }
}

// MARK: - 1.5 原生内容举报弹窗（用户 / 动态 / 视频，macOS 26+ Liquid Glass）

enum BiliReportTarget: Identifiable, Sendable {
    case user(mid: Int64, name: String)
    case dynamic(mid: Int64, dynamicId: String, title: String)
    case video(aid: Int64, title: String)

    var id: String {
        switch self {
        case let .user(mid, _): return "user-\(mid)"
        case let .dynamic(_, dynId, _): return "dyn-\(dynId)"
        case let .video(aid, _): return "video-\(aid)"
        }
    }

    var sheetTitle: String {
        switch self {
        case .user: return "举报用户"
        case .dynamic: return "举报动态"
        case .video: return "举报视频"
        }
    }

    var subtitle: String {
        switch self {
        case let .user(mid, name): return "\(name) (UID \(mid))"
        case let .dynamic(_, dynId, title): return title.isEmpty ? "动态 #\(dynId)" : title
        case let .video(aid, title): return title.isEmpty ? "av\(aid)" : title
        }
    }

    var reasons: [(code: Int, label: String)] {
        switch self {
        case .user:
            return [
                (1, "头像/昵称/签名违规"),
                (2, "发布违法违规信息"),
                (3, "垃圾广告/营销号"),
                (4, "人身攻击/骚扰"),
                (5, "冒充他人/虚假认证"),
            ]
        case .dynamic:
            return [
                (1, "垃圾广告"),
                (2, "色情低俗"),
                (4, "违法违禁"),
                (5, "人身攻击/引战"),
                (7, "虚假信息/谣言"),
                (8, "抄袭/侵权"),
                (9, "其他违规内容"),
            ]
        case .video:
            return [
                (1, "违法违禁"),
                (2, "色情低俗"),
                (3, "赌博诈骗"),
                (4, "人身攻击"),
                (5, "侵犯隐私/版权"),
                (6, "垃圾广告/引流"),
                (7, "标题党/封面党"),
                (8, "引人不适/血腥暴力"),
            ]
        }
    }
}

struct BiliContentReportSheetView: View {
    let client: BiliClient
    let target: BiliReportTarget
    var onOpenWebFallback: (() -> Void)? = nil
    var onSubmitted: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var selectedReasonCode: Int = 1
    @State private var detailText: String = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: target.sheetTitle, subtitle: target.subtitle) {
                dismiss()
            }
            Divider().opacity(0.4)

            Form {
                Section("举报理由") {
                    Picker("违规类型", selection: $selectedReasonCode) {
                        ForEach(target.reasons, id: \.code) { item in
                            Text(item.label).tag(item.code)
                        }
                    }
                    .pickerStyle(.radioGroup)
                }

                Section("补充说明（可选）") {
                    TextEditor(text: $detailText)
                        .frame(height: 76)
                        .font(.subheadline)
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            Divider().opacity(0.4)
            HStack {
                if let onOpenWebFallback {
                    Button("打开网页举报") {
                        dismiss()
                        onOpenWebFallback()
                    }
                    .biliGlassButton()
                }
                Spacer()
                Button("取消") { dismiss() }
                    .biliGlassButton()
                Button(isSubmitting ? "提交中…" : "提交举报") {
                    Task { await submit() }
                }
                .biliGlassButton(prominent: true)
                .disabled(isSubmitting)
            }
            .padding(14)
        }
        .frame(width: 460, height: 470)
        .onAppear {
            selectedReasonCode = target.reasons.first?.code ?? 1
        }
    }

    private func submit() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        let service = SpaceService(client: client)
        let selectedLabel = target.reasons.first(where: { $0.code == selectedReasonCode })?.label ?? "其他违规"
        let trimmedDesc = detailText.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch target {
            case let .user(mid, _):
                let reasonStr = trimmedDesc.isEmpty ? selectedLabel : "\(selectedLabel)：\(trimmedDesc)"
                try await service.reportUser(mid: mid, reason: reasonStr, reasonV2: selectedReasonCode)
            case let .dynamic(mid, dynamicId, _):
                try await service.reportDynamic(
                    mid: mid,
                    dynamicId: dynamicId,
                    reasonType: selectedReasonCode,
                    reasonDesc: trimmedDesc.isEmpty ? selectedLabel : trimmedDesc
                )
            case let .video(aid, _):
                try await service.reportVideo(
                    aid: aid,
                    reason: selectedReasonCode,
                    desc: trimmedDesc.isEmpty ? selectedLabel : trimmedDesc
                )
            }
            onSubmitted?("已提交\(target.sheetTitle)")
            dismiss()
        } catch {
            errorMessage = "提交失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 2. 订阅中心与非视频收藏（订阅合集/收藏夹、收藏专栏、收藏课堂、收藏话题）

enum NonVideoFavTab: String, CaseIterable, Identifiable {
    case subscriptions = "订阅合集"
    case articles = "收藏专栏"
    case pugv = "收藏课堂"
    case topics = "收藏话题"

    var id: String { rawValue }
}

struct SubscriptionAndExtraFavsSheetView: View {
    let mid: Int64
    let service: LibraryService
    let onSelectVideo: (VideoCardItem) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: NonVideoFavTab = .subscriptions
    @State private var isLoading = false
    @State private var errorMessage: String?

    @State private var subs: [SubFolderItem] = []
    @State private var selectedSub: SubFolderItem?
    @State private var subVideos: [VideoCardItem] = []
    @State private var favArticles: [SpaceOpusItem] = []
    @State private var favPugvs: [SpaceCheeseItem] = []
    @State private var favTopics: [FavTopicItem] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("订阅中心与多元收藏")
                        .font(.title3.bold())
                    Text("订阅的合集/收藏夹、收藏的专栏、课堂与话题")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)

            Picker("类别", selection: $selectedTab) {
                ForEach(NonVideoFavTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            Divider()

            if isLoading {
                ProgressView("加载中…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: 8) {
                    Text(errorMessage).foregroundStyle(.secondary)
                    Button("重试") { Task { await loadTab() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                bodyContent
            }
        }
        .frame(minWidth: 740, minHeight: 520)
        .task(id: selectedTab) { await loadTab() }
    }

    @ViewBuilder
    private var bodyContent: some View {
        switch selectedTab {
        case .subscriptions:
            HSplitView {
                List(subs, selection: $selectedSub) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.subheadline.weight(.medium))
                            Text("\(item.kindLabel) · \(item.upperName) · \(item.mediaCount) 个内容")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("退订") {
                            Task {
                                try? await service.cancelSubscription(id: item.id, type: item.type)
                                subs.removeAll { $0.id == item.id }
                            }
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.red)
                    }
                    .tag(item)
                }
                .frame(minWidth: 260)
                .onChange(of: selectedSub) { _, newValue in
                    guard let newValue else { return }
                    Task {
                        subVideos = (try? await service.fetchFavSeasonVideos(seasonId: newValue.id)) ?? []
                    }
                }

                List(subVideos) { video in
                    Button {
                        onSelectVideo(video)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(video.title).lineLimit(2).foregroundStyle(.primary)
                            Text("\(video.owner.name) · \(video.bvid)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        case .articles:
            List(favArticles) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).lineLimit(2)
                        if !item.statText.isEmpty {
                            Text(item.statText).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let url = URL(string: item.jumpURL) {
                        Link("打开", destination: url).font(.caption)
                    }
                }
            }
        case .pugv:
            List(favPugvs) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        case .topics:
            List(favTopics) { topic in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("#\(topic.name)#").font(.subheadline.weight(.medium))
                        Text("浏览 \(topic.viewCount) · 讨论 \(topic.discussCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("取消收藏") {
                        Task {
                            try? await service.toggleFavTopic(topicId: topic.id, add: false)
                            favTopics.removeAll { $0.id == topic.id }
                        }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                }
            }
        }
    }

    private func loadTab() async {
        isLoading = true
        errorMessage = nil
        do {
            switch selectedTab {
            case .subscriptions:
                subs = try await service.fetchCollectedSubFolders(mid: mid)
            case .articles:
                favArticles = try await service.fetchFavArticles()
            case .pugv:
                favPugvs = try await service.fetchFavPugv(mid: mid)
            case .topics:
                favTopics = try await service.fetchFavTopics()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - 3. 直播间进阶面板（表情包发送、屏蔽词/用户管理、弹幕颜色与气泡）

struct LiveAdvancedToolsSheetView: View {
    enum Tab: Hashable {
        case emoticons
        case shield
    }

    let roomId: Int64
    let service: LiveService
    var initialTab: Tab = .emoticons
    var onShieldRulesChanged: (([String], Set<Int64>) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Tab
    @State private var packages: [LiveEmoticonPackage] = []
    @State private var selectedPkgId: Int?
    @State private var roomConfig = LiveUserRoomConfig()
    @State private var newKeyword = ""
    @State private var statusText: String?
    @State private var isLoading = false

    init(
        roomId: Int64,
        service: LiveService,
        initialTab: Tab = .emoticons,
        onShieldRulesChanged: (([String], Set<Int64>) -> Void)? = nil
    ) {
        self.roomId = roomId
        self.service = service
        self.initialTab = initialTab
        self.onShieldRulesChanged = onShieldRulesChanged
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("直播间表情与屏蔽管理")
                    .font(.title3.bold())
                Spacer()
                if let statusText {
                    Text(statusText).font(.caption).foregroundStyle(BiliPalette.biliPink)
                }
                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)

            Divider()

            TabView(selection: $selectedTab) {
                emoticonTab
                    .tabItem { Label("直播表情", systemImage: "face.smiling") }
                    .tag(Tab.emoticons)

                shieldTab
                    .tabItem { Label("屏蔽管理", systemImage: "hand.raised") }
                    .tag(Tab.shield)
            }
            .padding(12)
        }
        .frame(minWidth: 620, minHeight: 460)
        .task { await loadAll() }
    }

    private var emoticonTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(packages) { pkg in
                        Button(pkg.pkgName) {
                            selectedPkgId = pkg.id
                        }
                        .buttonStyle(.bordered)
                        .tint(selectedPkgId == pkg.id ? BiliPalette.biliPink : .secondary)
                    }
                }
            }

            let activeEmotes = packages.first(where: { $0.id == selectedPkgId })?.emoticons ?? packages.first?.emoticons ?? []
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84))], spacing: 10) {
                    ForEach(activeEmotes) { emote in
                        let unlocked = emote.isOfficial
                        Button {
                            Task { await sendEmote(emote) }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                VStack(spacing: 4) {
                                    if !emote.url.isEmpty {
                                        BiliCachedImage(urlString: emote.url, contentMode: .fit, variant: .thumbnail)
                                            .frame(width: 44, height: 44)
                                    }
                                    Text(emote.emoji)
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(6)
                                .opacity(unlocked ? 1.0 : 0.42)

                                if !unlocked {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(4)
                                }
                            }
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .disabled(!unlocked)
                        .help(unlocked ? emote.emoji : "\(emote.emoji)（粉丝/舰长专属未解锁）")
                    }
                }
            }
        }
    }

    private var shieldTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("添加直播屏蔽关键词…", text: $newKeyword)
                    .textFieldStyle(.roundedBorder)
                Button("添加") {
                    let kw = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !kw.isEmpty else { return }
                    Task {
                        do {
                            try await service.addLiveShieldKeyword(kw)
                            newKeyword = ""
                            statusText = "已添加屏蔽词「\(kw)」"
                            await loadAll()
                        } catch {
                            statusText = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
            }

            Text("已屏蔽关键词（\(roomConfig.shieldKeywords.count)）")
                .font(.caption.bold())
                .foregroundStyle(.secondary)

            List {
                ForEach(roomConfig.shieldKeywords, id: \.self) { kw in
                    HStack {
                        Text(kw)
                        Spacer()
                        Button("移除") {
                            Task {
                                try? await service.deleteLiveShieldKeyword(kw)
                                await loadAll()
                            }
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.red)
                    }
                }

                if !roomConfig.shieldUsers.isEmpty {
                    Section("已屏蔽用户（\(roomConfig.shieldUsers.count)）") {
                        ForEach(roomConfig.shieldUsers) { user in
                            HStack {
                                Text("\(user.uname) (UID \(String(user.uid)))")
                                Spacer()
                                Button("取消屏蔽") {
                                    Task {
                                        try? await service.setLiveShieldUser(uid: user.uid, roomId: roomId, shield: false)
                                        await loadAll()
                                    }
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
        }
    }

    private func loadAll() async {
        isLoading = true
        packages = (try? await service.fetchLiveEmoticons(roomId: roomId)) ?? []
        if selectedPkgId == nil {
            selectedPkgId = packages.first?.id
        }
        roomConfig = (try? await service.fetchLiveUserRoomConfig(roomId: roomId)) ?? LiveUserRoomConfig()
        onShieldRulesChanged?(roomConfig.shieldKeywords, Set(roomConfig.shieldUsers.map(\.uid)))
        isLoading = false
    }

    private func sendEmote(_ emote: LiveEmoticonItem) async {
        do {
            try await service.sendStyledLiveDanmaku(
                roomId: roomId,
                message: emote.uniqueId,
                dmType: 1
            )
            statusText = "已发送表情 \(emote.emoji)"
        } catch {
            statusText = error.localizedDescription
        }
    }
}

// MARK: - 4. 私信会话高级设置与未关注人折叠会话

struct WhisperSessionSettingsSheetView: View {
    let talkerUid: Int64
    let talkerName: String
    let service: MessageService
    var initialIsTop: Bool = false
    var onTopChanged: ((Bool) -> Void)? = nil
    var onSessionDeleted: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var privacy = WhisperSessionPrivacy()
    @State private var isTop = false
    @State private var isLoading = true
    @State private var isDeleting = false
    @State private var statusMessage: String?
    @State private var isErrorStatus = false

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "私信会话设置", subtitle: talkerName) {
                dismiss()
            }
            Divider().opacity(0.4)

            if isLoading {
                ProgressView("正在同步会话设置…")
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Form {
                    Toggle("消息免打扰（DND）", isOn: Binding(
                        get: { privacy.dndEnabled },
                        set: { newValue in
                            let prev = privacy.dndEnabled
                            privacy.dndEnabled = newValue
                            Task {
                                do {
                                    try await service.setSessionDnd(talkerUid: talkerUid, enabled: newValue)
                                    isErrorStatus = false
                                    statusMessage = newValue ? "已开启免打扰" : "已关闭免打扰"
                                } catch {
                                    privacy.dndEnabled = prev
                                    isErrorStatus = true
                                    statusMessage = "设置免打扰失败：\(error.localizedDescription)"
                                }
                            }
                        }
                    ))

                    Toggle("置顶该会话", isOn: Binding(
                        get: { isTop },
                        set: { newValue in
                            let prev = isTop
                            isTop = newValue
                            Task {
                                do {
                                    try await service.setSessionTop(talkerId: talkerUid, isTop: newValue)
                                    onTopChanged?(newValue)
                                    isErrorStatus = false
                                    statusMessage = newValue ? "已置顶会话" : "已取消置顶"
                                } catch {
                                    isTop = prev
                                    isErrorStatus = true
                                    statusMessage = "设置置顶失败：\(error.localizedDescription)"
                                }
                            }
                        }
                    ))

                    Toggle("屏蔽对方消息推送", isOn: Binding(
                        get: { privacy.pushSetting == 1 },
                        set: { blocked in
                            let prev = privacy.pushSetting
                            let next = blocked ? 1 : 0
                            privacy.pushSetting = next
                            Task {
                                do {
                                    try await service.setSessionPushSetting(talkerUid: talkerUid, setting: next)
                                    isErrorStatus = false
                                    statusMessage = blocked ? "已屏蔽对方消息" : "已恢复接收消息"
                                } catch {
                                    privacy.pushSetting = prev
                                    isErrorStatus = true
                                    statusMessage = "设置推送失败：\(error.localizedDescription)"
                                }
                            }
                        }
                    ))
                }
                .formStyle(.grouped)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(isErrorStatus ? .red : BiliPalette.biliPink)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            Divider().opacity(0.4)
            HStack {
                Button(isDeleting ? "删除中…" : "删除会话", role: .destructive) {
                    Task {
                        isDeleting = true
                        defer { isDeleting = false }
                        do {
                            try await service.removeSession(talkerId: talkerUid)
                            onSessionDeleted?()
                            dismiss()
                        } catch {
                            isErrorStatus = true
                            statusMessage = "删除会话失败：\(error.localizedDescription)"
                        }
                    }
                }
                .biliGlassButton()
                .disabled(isDeleting)

                Spacer()

                Button("完成") { dismiss() }
                    .biliGlassButton(prominent: true)
            }
            .padding(14)
        }
        .frame(width: 440)
        .task {
            isTop = initialIsTop
            isLoading = true
            defer { isLoading = false }
            do {
                privacy = try await service.fetchSessionPrivacy(talkerUid: talkerUid)
            } catch {
                isErrorStatus = true
                statusMessage = "读取会话隐私设置失败：\(error.localizedDescription)"
            }
        }
    }
}
