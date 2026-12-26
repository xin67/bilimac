import AppKit
import SwiftUI
import WebKit
import BiliAPI
import BiliDesign

// MARK: - 1. 番剧 / 国创放送时间表视图

struct PgcTimelineView: View {
    let client: BiliClient

    @State private var timelineType: PgcTimelineType = .anime
    @State private var days: [PgcTimelineDay] = []
    @State private var selectedDayID: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var selectedDay: PgcTimelineDay? {
        if let id = selectedDayID, let match = days.first(where: { $0.id == id }) {
            return match
        }
        return days.first(where: \.isToday) ?? days.first
    }

    private let columns = [
        GridItem(.adaptive(minimum: 220, maximum: 320), spacing: BiliSpacing.md),
    ]

    var body: some View {
        Group {
            if isLoading && days.isEmpty {
                VStack(spacing: 0) {
                    timelineHeaderBar
                    ProgressView("正在加载放送时间表…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, days.isEmpty {
                VStack(spacing: 0) {
                    timelineHeaderBar
                    VStack(spacing: BiliSpacing.md) {
                        Text(errorMessage)
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                        Button("重试") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let day = selectedDay, !day.episodes.isEmpty {
                ScrollView {
                    timelineHeaderBar
                    LazyVGrid(columns: columns, spacing: BiliSpacing.md) {
                        ForEach(day.episodes) { ep in
                            NavigationLink(
                                value: PgcCardItem(
                                    seasonId: ep.seasonId,
                                    epId: ep.episodeId,
                                    title: ep.title,
                                    cover: ep.cover,
                                    badge: ep.isFollowed ? "已追" : "",
                                    indexShow: ep.pubIndex
                                )
                            ) {
                                timelineEpisodeCard(ep)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(BiliSpacing.md)
                }
                .biliScrollEdgeEffect(.soft, for: .top)
            } else {
                VStack(spacing: 0) {
                    timelineHeaderBar
                    ContentUnavailableView("当日暂无更新剧集", systemImage: "calendar.badge.clock")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            await load()
        }
    }

    private var timelineHeaderBar: some View {
        HStack(spacing: BiliSpacing.sm) {
            Picker("时间表类型", selection: $timelineType) {
                ForEach(PgcTimelineType.allCases) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            .onChange(of: timelineType) { _, _ in
                Task { await load() }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(days) { day in
                        let isSelected = selectedDay?.id == day.id
                        Button {
                            selectedDayID = day.id
                        } label: {
                            HStack(spacing: 4) {
                                Text(day.isToday ? "今天" : day.weekdayLabel)
                                    .fontWeight(isSelected ? .semibold : .regular)
                                Text(day.date)
                                    .foregroundStyle(isSelected ? Color.biliThemeAccent : Color.secondary)
                            }
                            .biliFont(.controlLabel)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? Color.biliThemeAccent.opacity(0.18) : Color.primary.opacity(0.05),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, BiliSpacing.md)
        .padding(.top, BiliSpacing.sm)
        .padding(.bottom, BiliSpacing.xs)
    }

    private func timelineEpisodeCard(_ ep: PgcTimelineEpisode) -> some View {
        HStack(spacing: 10) {
            BiliCachedImage(urlString: ep.cover)
                .frame(width: 68, height: 90)
                .biliConcentricClip(fallbackRadius: BiliRadius.cardInner)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if !ep.pubTime.isEmpty {
                        Text(ep.pubTime)
                            .biliFont(.metric)
                            .foregroundStyle(Color.biliThemeAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.biliThemeAccent.opacity(0.14), in: Capsule())
                    }
                    if ep.isFollowed {
                        Text("已追")
                            .biliFont(.badge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(BiliPalette.biliPink, in: Capsule())
                    }
                }

                Text(ep.title)
                    .biliFont(.cardTitle)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !ep.pubIndex.isEmpty {
                    Text(ep.pubIndex)
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let service = PgcTimelineService(client: client)
            let fetched = try await service.fetchTimeline(type: timelineType)
            days = fetched
            selectedDayID = fetched.first(where: \.isToday)?.id ?? fetched.first?.id
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 2. 直播间高能榜 & 粉丝牌切换面板

struct LiveExtrasSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let roomId: Int64
    let anchorUid: Int64
    let client: BiliClient

    enum Tab: String, CaseIterable, Identifiable {
        case rank = "高能榜 / 贡献榜"
        case medals = "粉丝勋章佩戴"
        var id: String { rawValue }
    }

    @State private var selectedTab: Tab
    @State private var rankKind: LiveContributionRankKind = .onlineRank
    @State private var rankCount = 0
    @State private var rankMembers: [LiveContributionRankMember] = []
    @State private var medals: [LiveFansMedalItem] = []
    @State private var isLoading = false
    @State private var statusMessage: String?

    init(roomId: Int64, anchorUid: Int64, client: BiliClient, initialTab: Tab = .rank) {
        self.roomId = roomId
        self.anchorUid = anchorUid
        self.client = client
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("直播间榜单与勋章")
                    .biliFont(.sectionTitle)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            Picker("功能", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 10)
            .onChange(of: selectedTab) { _, _ in
                Task { await loadActiveTab() }
            }

            Divider()

            if isLoading {
                ProgressView("正在加载…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch selectedTab {
                case .rank:
                    rankContent
                case .medals:
                    medalsContent
                }
            }

            if let statusMessage {
                Divider()
                Text(statusMessage)
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
        }
        .frame(width: 520, height: 500)
        .task {
            await loadActiveTab()
        }
    }

    private var rankContent: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("榜单类型", selection: $rankKind) {
                    ForEach(LiveContributionRankKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                .onChange(of: rankKind) { _, _ in
                    Task { await loadRank() }
                }

                Spacer()
                if rankCount > 0 {
                    Text("共 \(rankCount) 人")
                        .biliFont(.metric)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            if rankMembers.isEmpty {
                ContentUnavailableView("暂无榜单数据", systemImage: "trophy")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(rankMembers) { member in
                    HStack(spacing: 10) {
                        Text("#\(member.rank)")
                            .biliFont(.metric)
                            .foregroundStyle(member.rank <= 3 ? BiliPalette.biliPink : .secondary)
                            .frame(width: 32, alignment: .leading)

                        BiliAvatarView(urlString: member.face, size: 30)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.name)
                                .biliFont(.rowTitle)
                                .lineLimit(1)
                            if !member.medalName.isEmpty {
                                Text("\(member.medalName) Lv.\(member.medalLevel)")
                                    .biliFont(.badge)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()
                        if member.score > 0 {
                            Text("贡献 \(member.score)")
                                .biliFont(.metric)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var medalsContent: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择要在直播间展示的粉丝勋章")
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消佩戴当前勋章") {
                    Task { await takeOffMedal() }
                }
                .controlSize(.small)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            if medals.isEmpty {
                ContentUnavailableView("暂无粉丝勋章（或尚未登录）", systemImage: "rosette")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(medals) { medal in
                    HStack(spacing: 10) {
                        Text("\(medal.medalName) \(medal.level)")
                            .biliFont(.badge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                medal.isLighted ? BiliPalette.biliPink : Color.secondary,
                                in: Capsule()
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(medal.targetName)
                                .biliFont(.rowTitle)
                            Text(medal.isLighted ? "已点亮" : "未点亮")
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                        if medal.isWearing {
                            Text("佩戴中")
                                .biliFont(.badge)
                                .foregroundStyle(.green)
                        } else {
                            Button("佩戴") {
                                Task { await wearMedal(medal) }
                            }
                            .controlSize(.small)
                        }
                        Button(role: .destructive) {
                            Task { await deleteMedal(medal) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("删除该粉丝勋章")
                    }
                }
            }
        }
    }

    private func loadActiveTab() async {
        switch selectedTab {
        case .rank:
            await loadRank()
        case .medals:
            await loadMedals()
        }
    }

    private func loadRank() async {
        isLoading = true
        statusMessage = nil
        defer { isLoading = false }
        do {
            let service = LiveRoomExtrasService(client: client)
            let page = try await service.fetchContributionRank(
                ruid: anchorUid,
                roomId: roomId,
                type: rankKind
            )
            rankCount = page.count
            rankMembers = page.items
        } catch {
            statusMessage = "加载榜单失败：\(error.localizedDescription)"
        }
    }

    private func loadMedals() async {
        isLoading = true
        statusMessage = nil
        defer { isLoading = false }
        do {
            let service = LiveRoomExtrasService(client: client)
            medals = try await service.fetchFansMedalPanel()
        } catch {
            statusMessage = "加载勋章失败：\(error.localizedDescription)"
        }
    }

    private func wearMedal(_ medal: LiveFansMedalItem) async {
        do {
            let service = LiveRoomExtrasService(client: client)
            try await service.wearMedal(medalId: medal.medalId)
            statusMessage = "已佩戴「\(medal.medalName)」"
            await loadMedals()
        } catch {
            statusMessage = "佩戴失败：\(error.localizedDescription)"
        }
    }

    private func takeOffMedal() async {
        do {
            let service = LiveRoomExtrasService(client: client)
            try await service.takeOffMedal()
            statusMessage = "已取消佩戴粉丝勋章"
            await loadMedals()
        } catch {
            statusMessage = "取消佩戴失败：\(error.localizedDescription)"
        }
    }

    private func deleteMedal(_ medal: LiveFansMedalItem) async {
        do {
            let service = LiveRoomExtrasService(client: client)
            try await service.deleteMedal(medalId: medal.medalId)
            statusMessage = "已删除「\(medal.medalName)」"
            await loadMedals()
        } catch {
            statusMessage = "删除失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 3. 私信关键词屏蔽管理面板 (gRPC)

struct WhisperKeywordBlockSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let client: BiliClient

    @State private var blockList = WhisperKeywordBlockList(keywords: [])
    @State private var newKeyword = ""
    @State private var isLoading = false
    @State private var isMutating = false
    @State private var statusMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("私信关键词屏蔽")
                        .biliFont(.sectionTitle)
                    Text("包含以下关键词的陌生人私信将被自动过滤（上限 \(blockList.listLimit) 条，单条 \(blockList.charLimit) 字）")
                        .biliFont(.meta)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            HStack(spacing: BiliSpacing.sm) {
                TextField("输入要屏蔽的私信关键词…", text: $newKeyword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await addKeyword() } }

                Button("添加") {
                    Task { await addKeyword() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(newKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isMutating)
            }
            .padding(.horizontal)
            .padding(.bottom, 10)

            Divider()

            if isLoading {
                ProgressView("正在同步云端屏蔽词…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if blockList.keywords.isEmpty {
                ContentUnavailableView("暂无私信屏蔽关键词", systemImage: "text.badge.xmark")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(blockList.keywords, id: \.self) { kw in
                        HStack {
                            Text(kw)
                                .biliFont(.body)
                            Spacer()
                            Button(role: .destructive) {
                                Task { await deleteKeyword(kw) }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .disabled(isMutating)
                        }
                    }
                }
            }

            if let statusMessage {
                Divider()
                Text(statusMessage)
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
        }
        .frame(width: 480, height: 440)
        .task {
            await loadKeywords()
        }
    }

    private func loadKeywords() async {
        isLoading = true
        statusMessage = nil
        defer { isLoading = false }
        do {
            let service = WhisperKeywordBlockService(client: client)
            blockList = try await service.fetchKeywords()
        } catch {
            statusMessage = "加载失败：\(error.localizedDescription)"
        }
    }

    private func addKeyword() async {
        let trimmed = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isMutating else { return }
        isMutating = true
        defer { isMutating = false }
        do {
            let service = WhisperKeywordBlockService(client: client)
            let toast = try await service.addKeyword(trimmed)
            newKeyword = ""
            statusMessage = toast.isEmpty ? "已添加关键词「\(trimmed)」" : toast
            await loadKeywords()
        } catch {
            statusMessage = "添加失败：\(error.localizedDescription)"
        }
    }

    private func deleteKeyword(_ kw: String) async {
        guard !isMutating else { return }
        isMutating = true
        defer { isMutating = false }
        do {
            let service = WhisperKeywordBlockService(client: client)
            let toast = try await service.deleteKeyword(kw)
            statusMessage = toast.isEmpty ? "已移除关键词「\(kw)」" : toast
            await loadKeywords()
        } catch {
            statusMessage = "删除失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 4. Gaia 风控验证码弹窗 (WKWebView Geetest 闭环)

struct GaiaValidateSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let vVoucher: String
    let client: BiliClient
    let onValidated: (String) -> Void

    @State private var challenge: GaiaVgateChallenge?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("安全验证（Gaia 风控校验）", systemImage: "checkmark.shield")
                    .biliFont(.sectionTitle)
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            Divider()

            if isLoading {
                ProgressView("正在初始化安全验证…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: BiliSpacing.md) {
                    Text(errorMessage)
                        .biliFont(.body)
                        .foregroundStyle(.secondary)
                    Button("重试") { Task { await registerChallenge() } }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let challenge {
                GaiaGeetestWebView(challenge: challenge) { geeChallenge, validate, seccode in
                    Task {
                        await submitValidation(
                            challenge: geeChallenge,
                            validate: validate,
                            seccode: seccode,
                            token: challenge.token
                        )
                    }
                }
            }
        }
        .frame(width: 420, height: 420)
        .task {
            await registerChallenge()
        }
    }

    private func registerChallenge() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let service = GaiaValidateService(client: client)
            challenge = try await service.register(vVoucher: vVoucher)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func submitValidation(
        challenge: String,
        validate: String,
        seccode: String,
        token: String
    ) async {
        do {
            let service = GaiaValidateService(client: client)
            let griskId = try await service.validate(
                challenge: challenge,
                seccode: seccode,
                token: token,
                validate: validate
            )
            onValidated(griskId)
            dismiss()
        } catch {
            errorMessage = "校验提交失败：\(error.localizedDescription)"
        }
    }
}

private struct GaiaGeetestWebView: NSViewRepresentable {
    let challenge: GaiaVgateChallenge
    let onSuccess: (String, String, String) -> Void

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onSuccess: (String, String, String) -> Void

        init(onSuccess: @escaping (String, String, String) -> Void) {
            self.onSuccess = onSuccess
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "biliGaiaResult",
                  let dict = message.body as? [String: String],
                  let challenge = dict["challenge"],
                  let validate = dict["validate"],
                  let seccode = dict["seccode"] else {
                return
            }
            onSuccess(challenge, validate, seccode)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onSuccess: onSuccess)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "biliGaiaResult")
        let webView = WKWebView(frame: .zero, configuration: config)
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <script src="https://static.geetest.com/static/tools/gt.js"></script>
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; display: flex; flex-direction: column; align-items: center; justify-content: center; height: 100vh; margin: 0; background: transparent; color: #888; }
          #captcha { margin-top: 16px; }
        </style>
        </head>
        <body>
          <div id="status">正在加载人机验证…</div>
          <div id="captcha"></div>
          <script>
            initGeetest({
              gt: "\(challenge.gt)",
              challenge: "\(challenge.challenge)",
              offline: false,
              new_captcha: true,
              product: "embed",
              width: "300px"
            }, function(captchaObj) {
              document.getElementById("status").innerText = "请完成下方验证以继续";
              captchaObj.appendTo("#captcha");
              captchaObj.onSuccess(function() {
                var result = captchaObj.getValidate();
                if (result && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.biliGaiaResult) {
                  window.webkit.messageHandlers.biliGaiaResult.postMessage({
                    challenge: result.geetest_challenge || "",
                    validate: result.geetest_validate || "",
                    seccode: result.geetest_seccode || ""
                  });
                }
              });
            });
          </script>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.bilibili.com"))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "biliGaiaResult")
    }
}
