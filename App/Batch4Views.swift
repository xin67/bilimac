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
                        .foregroundStyle(Color.accentColor)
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
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.authorName).font(.caption.bold())
                            Spacer()
                            Text(item.pubTime).font(.caption2).foregroundStyle(.secondary)
                        }
                        Text(item.text).font(.subheadline)
                    }
                    .padding(.vertical, 4)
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
}

struct EditProfileSheetView: View {
    let service: SpaceService
    @State var uname: String
    @State var sign: String
    @State var sex: String = "保密"
    @State var birthday: String = "2000-01-01"
    var onSaved: (() -> Void)? = nil
    @State private var isSaving = false
    @State private var feedback: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("编辑个人资料").font(.title3.bold())
            Form {
                TextField("昵称", text: $uname)
                TextField("个性签名", text: $sign)
                Picker("性别", selection: $sex) {
                    Text("男").tag("男")
                    Text("女").tag("女")
                    Text("保密").tag("保密")
                }
                TextField("生日 (YYYY-MM-DD)", text: $birthday)
            }
            .formStyle(.grouped)

            if let feedback {
                Text(feedback).font(.caption).foregroundStyle(BiliPalette.biliPink)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button(isSaving ? "保存中…" : "保存资料") {
                    Task { await save() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving || uname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func save() async {
        isSaving = true
        feedback = nil
        do {
            try await service.updateUserProfile(uname: uname, sign: sign, sex: sex, birthday: birthday)
            feedback = "资料已更新"
            onSaved?()
            try? await Task.sleep(for: .milliseconds(500))
            dismiss()
        } catch {
            feedback = error.localizedDescription
        }
        isSaving = false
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
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Tab
    @State private var packages: [LiveEmoticonPackage] = []
    @State private var selectedPkgId: Int?
    @State private var roomConfig = LiveUserRoomConfig()
    @State private var newKeyword = ""
    @State private var statusText: String?
    @State private var isLoading = false

    init(roomId: Int64, service: LiveService, initialTab: Tab = .emoticons) {
        self.roomId = roomId
        self.service = service
        self.initialTab = initialTab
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
                        Button {
                            Task { await sendEmote(emote) }
                        } label: {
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
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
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
    @Environment(\.dismiss) private var dismiss

    @State private var privacy = WhisperSessionPrivacy()
    @State private var isTop = false
    @State private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("私信会话设置 · \(talkerName)")
                .font(.title3.bold())

            Form {
                Toggle("消息免打扰（DND）", isOn: $privacy.dndEnabled)
                    .onChange(of: privacy.dndEnabled) { _, newValue in
                        Task {
                            try? await service.setSessionDnd(talkerUid: talkerUid, enabled: newValue)
                            statusMessage = newValue ? "已开启免打扰" : "已关闭免打扰"
                        }
                    }

                Toggle("置顶该会话", isOn: $isTop)
                    .onChange(of: isTop) { _, newValue in
                        Task {
                            try? await service.setSessionTop(talkerId: talkerUid, isTop: newValue)
                            statusMessage = newValue ? "已置顶会话" : "已取消置顶"
                        }
                    }

                Toggle("屏蔽对方消息推送", isOn: Binding(
                    get: { privacy.pushSetting == 1 },
                    set: { blocked in
                        privacy.pushSetting = blocked ? 1 : 0
                        Task {
                            try? await service.setSessionPushSetting(talkerUid: talkerUid, setting: privacy.pushSetting)
                            statusMessage = blocked ? "已屏蔽对方消息" : "已恢复接收消息"
                        }
                    }
                ))
            }
            .formStyle(.grouped)

            if let statusMessage {
                Text(statusMessage).font(.caption).foregroundStyle(BiliPalette.biliPink)
            }

            HStack {
                Button("删除会话", role: .destructive) {
                    Task {
                        try? await service.removeSession(talkerId: talkerUid)
                        dismiss()
                    }
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 420)
        .task {
            privacy = (try? await service.fetchSessionPrivacy(talkerUid: talkerUid)) ?? WhisperSessionPrivacy()
        }
    }
}
