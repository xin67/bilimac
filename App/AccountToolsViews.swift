import AppKit
import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI
import BiliAPI
import BiliDesign

// MARK: - 账号中心（关注/粉丝/勋章墙/硬币经验登录日志）

enum AccountCenterTab: String, CaseIterable, Identifiable, Sendable {
    case followings = "关注"
    case followers = "粉丝"
    case medals = "粉丝勋章"
    case coinExp = "硬币与经验"
    case loginLogs = "登录日志"
    case loginDevices = "登录设备"
    case blacklist = "黑名单"
    case spacePrivacy = "空间隐私"
    case multiAccount = "多账号"

    var id: String { rawValue }
}

@MainActor
@Observable
final class AccountCenterViewModel {
    let service: AccountToolsService

    var activeTab: AccountCenterTab = .followings
    var searchKeyword = ""
    var followOrder: FollowRelationOrder = .recent
    var isServerSearching = false

    var followings: [RelationUserItem] = []
    var followers: [RelationUserItem] = []
    var medals: [FansMedalItem] = []
    var coinLogs: [AccountLogEntry] = []
    var expLogs: [AccountLogEntry] = []
    var loginLogs: [LoginLogEntry] = []

    var logSubMode = 0 // 0: coin, 1: exp
    var isLoading = false
    var errorMessage: String?
    var subviewRefreshToken = UUID()
    private var requestGeneration = 0
    private var loadedTabs: Set<AccountCenterTab> = []
    private var loadedMid: Int64 = 0

    init(service: AccountToolsService) {
        self.service = service
    }

    var filteredFollowings: [RelationUserItem] {
        filterUsers(followings)
    }

    var filteredFollowers: [RelationUserItem] {
        filterUsers(followers)
    }

    private func filterUsers(_ list: [RelationUserItem]) -> [RelationUserItem] {
        let kw = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return list }
        return list.filter {
            $0.uname.localizedCaseInsensitiveContains(kw) || $0.sign.localizedCaseInsensitiveContains(kw)
        }
    }

    func performServerFollowSearch(mid: Int64) async {
        let kw = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mid > 0 else { return }
        if kw.isEmpty {
            await loadActiveTab(mid: mid)
            return
        }
        isServerSearching = true
        defer { isServerSearching = false }
        do {
            let page = try await service.searchFollowings(mid: mid, keyword: kw, page: 1, pageSize: 50)
            followings = page.items
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadActiveTabIfNeeded(mid: Int64) async {
        guard mid > 0 else { return }
        if loadedMid != mid {
            loadedMid = mid
            loadedTabs.removeAll()
        }
        guard !loadedTabs.contains(activeTab), !isLoading else { return }
        await loadActiveTab(mid: mid)
    }

    func loadActiveTab(mid: Int64) async {
        guard mid > 0 else { return }
        loadedMid = mid
        requestGeneration += 1
        let gen = requestGeneration
        let targetTab = activeTab
        switch targetTab {
        case .loginDevices, .blacklist, .spacePrivacy, .multiAccount:
            subviewRefreshToken = UUID()
            loadedTabs.insert(targetTab)
            return
        default:
            break
        }
        isLoading = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoading = false
            }
        }

        do {
            switch targetTab {
            case .followings:
                let page = try await service.fetchFollowings(mid: mid, page: 1, pageSize: 50, order: followOrder)
                guard gen == requestGeneration else { return }
                followings = page.items
            case .followers:
                let page = try await service.fetchFollowers(mid: mid, page: 1, pageSize: 50)
                guard gen == requestGeneration else { return }
                followers = page.items
            case .medals:
                let fetched = try await service.fetchFansMedals(page: 1, pageSize: 50)
                guard gen == requestGeneration else { return }
                medals = fetched
            case .coinExp:
                async let coins = service.fetchCoinLogs()
                async let exps = service.fetchExpLogs()
                let fetchedCoins = (try? await coins) ?? []
                let fetchedExps = (try? await exps) ?? []
                guard gen == requestGeneration else { return }
                coinLogs = fetchedCoins
                expLogs = fetchedExps
            case .loginLogs:
                let fetched = try await service.fetchLoginLogs()
                guard gen == requestGeneration else { return }
                loginLogs = fetched
            case .loginDevices, .blacklist, .spacePrivacy, .multiAccount:
                break
            }
            loadedTabs.insert(targetTab)
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }
}

struct AccountCenterScreen: View {
    @Bindable var viewModel: AccountCenterViewModel
    let userMid: Int64?
    var currentUser: NavUserInfo? = nil
    let onRequestLogin: () -> Void
    var onRequestLoginForRole: ((AccountRole?, @escaping () -> Void) -> Void)? = nil
    var onAccountRoleChanged: ((AccountRole?) -> Void)? = nil
    var isActiveTab: Bool = true
    @State private var isShowingFollowTagManager = false
    @State private var didCopyUID = false
    @State private var mutatingMedalId: Int64? = nil
    @State private var pendingDeleteMedal: FansMedalItem? = nil
    @State private var medalStatusMessage: String? = nil
    @State private var pendingRemoveFollower: RelationUserItem? = nil
    @State private var relationActionNotice: String? = nil

    var body: some View {
        Group {
            if let mid = userMid, mid > 0 {
                accountContent(mid: mid)
                    .sheet(isPresented: $isShowingFollowTagManager) {
                        FollowTagManagerSheetView(
                            accountToolsService: viewModel.service,
                            spaceService: SpaceService(client: viewModel.service.client)
                        )
                    }
                    .task(id: mid) {
                        await viewModel.loadActiveTabIfNeeded(mid: mid)
                    }
            } else {
                LoginRequiredPlaceholderView(
                    title: "登录查看账号中心",
                    subtitle: "登录后可查看你的关注/粉丝列表、粉丝勋章墙、黑名单、登录设备、空间隐私与多账号分流。",
                    onLogin: onRequestLogin
                )
            }
        }
        .toolbar {
            if isActiveTab, let mid = userMid, mid > 0 {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await viewModel.loadActiveTab(mid: mid) }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
    }

    private func accountHeaderSection(mid: Int64) -> some View {
        VStack(spacing: 0) {
            if let user = currentUser, user.isLogin {
                HStack(spacing: BiliSpacing.md) {
                    BiliAvatarView(urlString: user.face, size: 52)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(user.uname.isEmpty ? "已登录账号" : user.uname)
                                .biliFont(.sectionTitle)
                            if user.level > 0 {
                                Text("Lv.\(user.level)")
                                    .biliFont(.badge)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.biliThemeAccent, in: Capsule())
                            }
                            if user.vipStatus > 0 {
                                Text("大会员")
                                    .biliFont(.badge)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 1.5)
                                    .background(BiliPalette.biliPink, in: Capsule())
                            }
                        }
                        HStack(spacing: 12) {
                            Text("UID \(String(user.mid))")
                                .biliFont(.technicalCode)
                                .foregroundStyle(.secondary)
                            if user.money > 0 {
                                Label(String(format: "%.1f 硬币", user.money), systemImage: "bitcoinsign.circle")
                                    .biliFont(.metric)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer()

                    BiliGlassGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            NavigationLink(
                                value: UserSpaceRoute(
                                    mid: user.mid,
                                    name: user.uname,
                                    face: user.face
                                )
                            ) {
                                Label("个人空间", systemImage: "person.crop.circle")
                                    .biliFont(.controlLabel)
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .biliGlass(.regular, in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)

                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(String(user.mid), forType: .string)
                                didCopyUID = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.8))
                                    didCopyUID = false
                                }
                            } label: {
                                Label(didCopyUID ? "已复制 UID" : "复制 UID", systemImage: didCopyUID ? "checkmark" : "doc.on.doc")
                                    .biliFont(.controlLabel)
                                    .foregroundStyle(didCopyUID ? Color.green : Color.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .biliGlass(.regular, in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.vertical, 12)
                .biliCardSurface(cornerRadius: BiliRadius.card)
                .padding(.horizontal, BiliSpacing.md)
                .padding(.top, BiliSpacing.sm)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                BiliFilterChipBar(
                    options: AccountCenterTab.allCases.map { BiliTabOption(id: $0, title: $0.rawValue) },
                    selection: $viewModel.activeTab
                )
                .onChange(of: viewModel.activeTab) { _, _ in
                    Task { await viewModel.loadActiveTabIfNeeded(mid: mid) }
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.vertical, 10)
                .biliHideEnclosingScrollbars()
            }
            .scrollIndicators(.never)
            .fixedSize(horizontal: false, vertical: true)

            if viewModel.activeTab == .followings || viewModel.activeTab == .followers {
                HStack(spacing: BiliSpacing.sm) {
                    BiliCapsuleSearchField(
                        "搜索用户昵称或签名（回车服务端搜索）…",
                        text: $viewModel.searchKeyword,
                        onSubmit: {
                            if viewModel.activeTab == .followings {
                                Task { await viewModel.performServerFollowSearch(mid: mid) }
                            }
                        }
                    )
                    .frame(maxWidth: 280)

                    if viewModel.activeTab == .followings {
                        BiliFilterChipBar(
                            options: FollowRelationOrder.allCases.map { BiliTabOption(id: $0, title: $0.displayName) },
                            selection: $viewModel.followOrder
                        )
                        .onChange(of: viewModel.followOrder) { _, _ in
                            Task { await viewModel.loadActiveTab(mid: mid) }
                        }

                        Button {
                            isShowingFollowTagManager = true
                        } label: {
                            Label("管理分组", systemImage: "folder.badge.gearshape")
                                .biliFont(.controlLabel)
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .biliGlass(.regular, in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.bottom, 10)
            }

            Divider()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func accountContent(mid: Int64) -> some View {
        VStack(spacing: 0) {
            accountHeaderSection(mid: mid)
            contentBody(mid: mid)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func contentBody(mid: Int64) -> some View {
        switch viewModel.activeTab {
        case .loginDevices:
            LoginDevicesView(service: viewModel.service)
                .id(viewModel.subviewRefreshToken)
        case .blacklist:
            BlacklistManagerView(service: viewModel.service)
                .id(viewModel.subviewRefreshToken)
        case .spacePrivacy:
            SpacePrivacySettingsView(service: viewModel.service, mid: mid)
                .id(viewModel.subviewRefreshToken)
        case .multiAccount:
            MultiAccountManagerView(
                client: viewModel.service.client,
                onRequestLoginForRole: { targetRole, onComplete in
                    if let onRequestLoginForRole {
                        onRequestLoginForRole(targetRole, onComplete)
                    } else {
                        onRequestLogin()
                    }
                },
                onAccountRoleChanged: { changedRole in
                    onAccountRoleChanged?(changedRole)
                    if changedRole == nil || changedRole == .main {
                        Task { await viewModel.loadActiveTab(mid: mid) }
                    }
                }
            )
            .id(viewModel.subviewRefreshToken)
        default:
            if viewModel.isLoading {
                VStack(spacing: BiliSpacing.sm) {
                    ProgressView()
                    Text("正在加载\(viewModel.activeTab.rawValue)…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.errorMessage {
                VStack(spacing: BiliSpacing.md) {
                    Text(error).foregroundStyle(.secondary)
                    Button("重试") { Task { await viewModel.loadActiveTab(mid: mid) } }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch viewModel.activeTab {
                case .followings:
                    if viewModel.filteredFollowings.isEmpty {
                        ContentUnavailableView("暂无关注列表", systemImage: "person.2")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            relationUsersGridBody(viewModel.filteredFollowings)
                        }
                        .biliScrollEdgeEffect(.soft, for: .top)
                    }
                case .followers:
                    if viewModel.filteredFollowers.isEmpty {
                        ContentUnavailableView("暂无粉丝列表", systemImage: "person.2")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            relationUsersGridBody(viewModel.filteredFollowers)
                        }
                        .biliScrollEdgeEffect(.soft, for: .top)
                    }
                case .medals:
                    if viewModel.medals.isEmpty {
                        ContentUnavailableView("暂无粉丝勋章", systemImage: "medal")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            medalsGridBody
                        }
                        .biliScrollEdgeEffect(.soft, for: .top)
                    }
                case .coinExp:
                    coinExpView
                case .loginLogs:
                    loginLogsView
                case .loginDevices, .blacklist, .spacePrivacy, .multiAccount:
                    EmptyView()
                }
            }
        }
    }

    private func relationUsersGridBody(_ users: [RelationUserItem]) -> some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            if let relationActionNotice {
                Text(relationActionNotice)
                    .biliFont(.meta)
                    .foregroundStyle(BiliPalette.biliPink)
                    .padding(.horizontal, BiliSpacing.md)
                    .padding(.top, BiliSpacing.xs)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 260, maximum: 380), spacing: BiliSpacing.md)],
                spacing: BiliSpacing.md
            ) {
                ForEach(users) { user in
                    HStack(spacing: BiliSpacing.sm) {
                        NavigationLink(value: user.toSpaceRoute()) {
                            HStack(spacing: BiliSpacing.md) {
                                BiliAvatarView(urlString: user.face, size: 44)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(user.uname)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        if user.isMutual {
                                            Text("互相关注")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(Color.primary.opacity(0.08), in: Capsule())
                                        }
                                    }
                                    if !user.sign.isEmpty {
                                        Text(user.sign)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if viewModel.activeTab == .followers {
                            Menu {
                                Button(role: .destructive) {
                                    pendingRemoveFollower = user
                                } label: {
                                    Label("移除粉丝", systemImage: "person.badge.minus")
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .help("粉丝操作")
                        } else if viewModel.activeTab == .followings {
                            Menu {
                                Button {
                                    Task { await setSpecialFollow(user, isSpecial: true) }
                                } label: {
                                    Label("设为特别关注", systemImage: "star.fill")
                                }
                                Button {
                                    Task { await setSpecialFollow(user, isSpecial: false) }
                                } label: {
                                    Label("取消特别关注", systemImage: "star.slash")
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .help("关注操作")
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(10)
                    .biliCardSurface(cornerRadius: BiliRadius.card)
                    .contextMenu {
                        if viewModel.activeTab == .followers {
                            Button(role: .destructive) {
                                pendingRemoveFollower = user
                            } label: {
                                Label("移除粉丝", systemImage: "person.badge.minus")
                            }
                        } else if viewModel.activeTab == .followings {
                            Button {
                                Task { await setSpecialFollow(user, isSpecial: true) }
                            } label: {
                                Label("设为特别关注", systemImage: "star.fill")
                            }
                            Button {
                                Task { await setSpecialFollow(user, isSpecial: false) }
                            } label: {
                                Label("取消特别关注", systemImage: "star.slash")
                            }
                        }
                    }
                }
            }
            .padding(BiliSpacing.md)
        }
        .confirmationDialog(
            "确定要移除粉丝「\(pendingRemoveFollower?.uname ?? "")」吗？",
            isPresented: Binding(
                get: { pendingRemoveFollower != nil },
                set: { if !$0 { pendingRemoveFollower = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("移除粉丝", role: .destructive) {
                if let target = pendingRemoveFollower {
                    Task { await removeFollower(target) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("移除后对方将不再关注你，可随时重新关注。")
        }
    }

    private func removeFollower(_ user: RelationUserItem) async {
        do {
            try await SpaceService(client: viewModel.service.client).modifyRelation(
                mid: user.mid,
                action: .removeFollower
            )
            viewModel.followers.removeAll { $0.mid == user.mid }
            relationActionNotice = "已移除粉丝「\(user.uname)」"
        } catch {
            relationActionNotice = "移除粉丝失败：\(error.localizedDescription)"
        }
    }

    private func setSpecialFollow(_ user: RelationUserItem, isSpecial: Bool) async {
        do {
            try await viewModel.service.setSpecialFollow(mid: user.mid, isSpecial: isSpecial)
            relationActionNotice = isSpecial
                ? "已将「\(user.uname)」设为特别关注"
                : "已取消「\(user.uname)」的特别关注"
        } catch {
            relationActionNotice = "特别关注操作失败：\(error.localizedDescription)"
        }
    }

    private var medalsGridBody: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.sm) {
            if let medalStatusMessage {
                Text(medalStatusMessage)
                    .biliFont(.meta)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, BiliSpacing.md)
                    .padding(.top, BiliSpacing.xs)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: BiliSpacing.md)],
                spacing: BiliSpacing.md
            ) {
                ForEach(viewModel.medals) { medal in
                    VStack(alignment: .leading, spacing: 8) {
                        NavigationLink(
                            value: UserSpaceRoute(
                                mid: medal.targetMid,
                                name: medal.targetName,
                                face: ""
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text("\(medal.medalName) Lv.\(medal.level)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(medal.isLighted ? Color.biliThemeAccent : Color.secondary)
                                    if medal.isWearing {
                                        Text("佩戴中")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(BiliPalette.biliPink, in: Capsule())
                                    }
                                    Spacer()
                                    Text(medal.isLighted ? "已点亮" : "未点亮")
                                        .font(.caption2)
                                        .foregroundStyle(medal.isLighted ? .green : .secondary)
                                }
                                HStack {
                                    Text("主播：\(medal.targetName)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                if medal.nextIntimacy > 0 {
                                    ProgressView(
                                        value: min(Double(medal.intimacy), Double(medal.nextIntimacy)),
                                        total: Double(medal.nextIntimacy)
                                    )
                                    Text("亲密度 \(medal.intimacy) / \(medal.nextIntimacy)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.35)

                        HStack(spacing: 8) {
                            Button {
                                Task { await toggleWearMedal(medal) }
                            } label: {
                                if mutatingMedalId == medal.medalId {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Label(
                                        medal.isWearing ? "取消佩戴" : "佩戴勋章",
                                        systemImage: medal.isWearing ? "minus.circle" : "checkmark.seal"
                                    )
                                    .font(.caption.weight(.medium))
                                }
                            }
                            .biliGlassButton(prominent: !medal.isWearing)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .disabled(mutatingMedalId != nil)

                            Spacer()

                            Button(role: .destructive) {
                                pendingDeleteMedal = medal
                            } label: {
                                Label("删除", systemImage: "trash")
                                    .font(.caption)
                            }
                            .biliGlassButton()
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .disabled(mutatingMedalId != nil)
                        }
                    }
                    .padding(12)
                    .biliCardSurface(cornerRadius: BiliRadius.card)
                }
            }
            .padding(BiliSpacing.md)
        }
        .alert(
            "删除粉丝勋章",
            isPresented: Binding(
                get: { pendingDeleteMedal != nil },
                set: { if !$0 { pendingDeleteMedal = nil } }
            ),
            presenting: pendingDeleteMedal
        ) { medal in
            Button("取消", role: .cancel) {}
            Button("确认删除", role: .destructive) {
                Task { await deleteMedal(medal) }
            }
        } message: { medal in
            Text("确定要删除「\(medal.medalName) Lv.\(medal.level)」（\(medal.targetName)）吗？删除后将无法恢复。")
        }
    }

    private func toggleWearMedal(_ medal: FansMedalItem) async {
        guard mutatingMedalId == nil else { return }
        mutatingMedalId = medal.medalId
        defer { mutatingMedalId = nil }
        let extras = LiveRoomExtrasService(client: viewModel.service.client)
        do {
            if medal.isWearing {
                try await extras.takeOffMedal()
                medalStatusMessage = "已取消佩戴「\(medal.medalName)」"
            } else {
                try await extras.wearMedal(medalId: medal.medalId)
                medalStatusMessage = "已佩戴「\(medal.medalName)」"
            }
            if let mid = userMid, mid > 0 {
                await viewModel.loadActiveTab(mid: mid)
            }
        } catch {
            medalStatusMessage = "操作失败：\(error.localizedDescription)"
        }
    }

    private func deleteMedal(_ medal: FansMedalItem) async {
        guard mutatingMedalId == nil else { return }
        mutatingMedalId = medal.medalId
        defer { mutatingMedalId = nil }
        let extras = LiveRoomExtrasService(client: viewModel.service.client)
        do {
            try await extras.deleteMedal(medalId: medal.medalId)
            medalStatusMessage = "已删除粉丝勋章「\(medal.medalName)」"
            if let mid = userMid, mid > 0 {
                await viewModel.loadActiveTab(mid: mid)
            }
        } catch {
            medalStatusMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    private var coinExpView: some View {
        VStack(spacing: 0) {
            BiliFilterChipBar(
                options: [
                    BiliTabOption(id: 0, title: "硬币记录（\(viewModel.coinLogs.count)）"),
                    BiliTabOption(id: 1, title: "经验记录（\(viewModel.expLogs.count)）"),
                ],
                selection: $viewModel.logSubMode
            )
            .padding(BiliSpacing.sm)

            let entries = viewModel.logSubMode == 0 ? viewModel.coinLogs : viewModel.expLogs
            if entries.isEmpty {
                ContentUnavailableView("暂无变动记录", systemImage: "list.bullet.rectangle")
            } else {
                List(entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.reason.isEmpty ? "系统变动" : entry.reason)
                                .font(.subheadline)
                            Text(entry.time)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(entry.deltaText)
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(entry.deltaText.hasPrefix("+") ? Color.green : Color.orange)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var loginLogsView: some View {
        if viewModel.loginLogs.isEmpty {
            ContentUnavailableView("暂无近期登录记录", systemImage: "desktopcomputer")
        } else {
            List(viewModel.loginLogs) { log in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(log.deviceType) · \(log.geo.isEmpty ? "未知归属地" : log.geo)")
                            .font(.subheadline.weight(.medium))
                        Text("IP：\(log.ip)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(log.time)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - 分享与海报保存面板

struct SharePosterSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let item: VideoCardItem
    var client: BiliClient? = nil

    @State private var statusText: String?
    @State private var isPresentingWhisperShare = false

    private var videoURLString: String {
        "\(BiliHost.web)/video/\(item.bvid)"
    }

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(
                title: "分享与海报",
                onClose: { dismiss() }
            )

            posterCard

            HStack(spacing: BiliSpacing.sm) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(videoURLString, forType: .string)
                    statusText = "已复制视频链接"
                } label: {
                    Label("复制链接", systemImage: "link")
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.bvid, forType: .string)
                    statusText = "已复制 \(item.bvid)"
                } label: {
                    Label("复制 BV 号", systemImage: "doc.on.doc")
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)

                if client != nil {
                    Button {
                        isPresentingWhisperShare = true
                    } label: {
                        Label("私信好友", systemImage: "paperplane")
                    }
                    .biliGlassButton()
                    .buttonBorderShape(.capsule)
                }

                Button {
                    exportPosterPNG()
                } label: {
                    Label("保存海报", systemImage: "photo.badge.arrow.down")
                }
                .biliGlassButton(prominent: true)
                .buttonBorderShape(.capsule)
            }

            if let statusText {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 480)
        .sheet(isPresented: $isPresentingWhisperShare) {
            if let client {
                ShareToWhisperSheetView(
                    client: client,
                    payload: ShareToWhisperPayload(
                        shareType: .video,
                        aid: item.aid,
                        bvid: item.bvid,
                        title: item.title,
                        cover: item.pic,
                        author: item.owner.name,
                        shareURL: videoURLString
                    ),
                    onSent: { msg in
                        statusText = msg
                    }
                )
            }
        }
    }

    private var posterCard: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliCachedImage(urlString: item.pic)
                .frame(height: 180)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: BiliRadius.thumb, style: .continuous))

            Text(item.title)
                .font(.headline)
                .lineLimit(2)

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("UP 主：\(item.owner.name.isEmpty ? "Bilibili" : item.owner.name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.bvid)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Text("来自 BiliMac 分享")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if let qr = makeQRImage(from: videoURLString) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        }
        .padding(BiliSpacing.md)
        .background(
            Color(nsColor: .windowBackgroundColor),
            in: RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: BiliRadius.card, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        }
    }

    private func exportPosterPNG() {
        let renderer = ImageRenderer(content: posterCard.frame(width: 380))
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            statusText = "渲染海报失败"
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(item.bvid)_poster.png"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try png.write(to: url)
                statusText = "海报已保存至 \(url.lastPathComponent)"
            } catch {
                statusText = "保存失败：\(error.localizedDescription)"
            }
        }
    }

    private func makeQRImage(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 144, height: 144))
    }
}
