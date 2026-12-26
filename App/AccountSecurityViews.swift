import SwiftUI
import Observation
import BiliAPI
import BiliDesign

// MARK: - 多账号切换与分流管理视图（对齐 PiliPlus 多账号池 + 分模块独立绑定）

@MainActor
@Observable
final class MultiAccountViewModel {
    private let authService: AuthService
    var snapshot = MultiAccountSnapshot()
    var isLoading = false
    var statusMessage: String?
    var errorMessage: String?

    init(client: BiliClient) {
        self.authService = AuthService(client: client)
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        snapshot = await authService.fetchMultiAccountSnapshot()
    }

    func assignAccount(mid: Int64, uname: String, to role: AccountRole) async {
        errorMessage = nil
        do {
            try await authService.assignAccount(mid: mid, to: role)
            statusMessage = "已将「\(uname)」绑定至「\(role.displayTitle)」"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func assignAccountToAllRoles(mid: Int64, uname: String) async {
        errorMessage = nil
        do {
            try await authService.assignAccountToAllRoles(mid: mid)
            statusMessage = "已将「\(uname)」快速应用至全部模块"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setAnonymous(for role: AccountRole) async {
        errorMessage = nil
        do {
            try await authService.setRoleAnonymous(role)
            statusMessage = "已将「\(role.displayTitle)」设为匿名/无痕模式"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setFollowMain(for role: AccountRole) async {
        errorMessage = nil
        do {
            try await authService.setRoleFollowMain(role)
            statusMessage = "已将「\(role.displayTitle)」设为跟随主账号"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeAccountFromPool(mid: Int64, uname: String) async {
        errorMessage = nil
        do {
            try await authService.removeAccountFromPool(mid: mid)
            statusMessage = "已从本地账号池移除「\(uname)」"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct MultiAccountManagerView: View {
    @State private var viewModel: MultiAccountViewModel
    @State private var isShowingModeHelp = false
    let onRequestLoginForRole: (AccountRole?, @escaping () -> Void) -> Void
    let onAccountRoleChanged: (AccountRole?) -> Void

    init(
        client: BiliClient,
        onRequestLoginForRole: @escaping (AccountRole?, @escaping () -> Void) -> Void,
        onAccountRoleChanged: @escaping (AccountRole?) -> Void
    ) {
        _viewModel = State(initialValue: MultiAccountViewModel(client: client))
        self.onRequestLoginForRole = onRequestLoginForRole
        self.onAccountRoleChanged = onAccountRoleChanged
    }

    private let configurableRoles: [AccountRole] = [.main, .recommend, .video, .heartbeat]

    private func assignedRoles(for mid: Int64) -> [AccountRole] {
        configurableRoles.filter { role in
            if case let .account(boundMid, _, _, _) = viewModel.snapshot.bindings[role] {
                return boundMid == mid
            }
            return false
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BiliSpacing.lg) {
                // 顶部标题与操作栏
                HStack(alignment: .center, spacing: BiliSpacing.sm) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("多账号角色分流")
                                .biliFont(.sectionTitle)
                            Button {
                                isShowingModeHelp.toggle()
                            } label: {
                                Label("了解模式", systemImage: "questionmark.circle")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .popover(isPresented: $isShowingModeHelp) {
                                modeHelpPopover
                            }
                        }
                        Text("可为主账号、首页推荐、视频播放与历史心跳分别登录或绑定不同账号，支持无痕匿名与一键切换。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .biliGlassButton()
                    .controlSize(.small)
                    .disabled(viewModel.isLoading)
                    .help("刷新账号状态")

                    Button {
                        onRequestLoginForRole(nil) {
                            Task { await viewModel.refresh() }
                        }
                    } label: {
                        Label("添加新账号", systemImage: "person.badge.plus")
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                }

                if let status = viewModel.statusMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let err = viewModel.errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                // 第一部分：按模块分流配置（对应 PiliPlus 详细模式）
                VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                    Text("分模块账号绑定")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(configurableRoles, id: \.self) { role in
                        roleBindingRow(for: role)
                    }
                }

                // 第二部分：已保存账号池（对应 PiliPlus 快速切换与账号管理）
                VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                    HStack {
                        Text("已保存账号池（\(viewModel.snapshot.pool.count)）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("本地加密存储，登出某个角色不会丢失其他已保存账号")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    if viewModel.snapshot.pool.isEmpty {
                        HStack(spacing: BiliSpacing.sm) {
                            Image(systemName: "person.2.slash")
                                .foregroundStyle(.secondary)
                            Text("暂未保存任何账号，点击右上角「添加新账号」即可登录多个 B 站账号。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(14)
                        .biliCardSurface(cornerRadius: BiliRadius.card)
                    } else {
                        ForEach(viewModel.snapshot.pool) { account in
                            pooledAccountRow(account)
                        }
                    }
                }
            }
            .padding(BiliSpacing.md)
        }
        .task {
            await viewModel.refresh()
        }
    }

    @ViewBuilder
    private func roleBindingRow(for role: AccountRole) -> some View {
        let binding = viewModel.snapshot.bindings[role] ?? (role == .main ? .anonymous : .followMain)

        HStack(spacing: BiliSpacing.md) {
            roleLeadingAvatar(for: role, binding: binding)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label(role.displayTitle, systemImage: role.symbolName)
                        .font(.subheadline.weight(.semibold))
                    roleStatusBadge(for: binding)
                }

                roleBindingSubtitle(for: role, binding: binding)

                Text(role.roleDescription)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Menu {
                    if !viewModel.snapshot.pool.isEmpty {
                        Section("切换为已保存账号") {
                            ForEach(viewModel.snapshot.pool) { account in
                                let isSelected: Bool = {
                                    if case let .account(boundMid, _, _, _) = binding {
                                        return boundMid == account.mid
                                    }
                                    return false
                                }()
                                Button {
                                    Task {
                                        await viewModel.assignAccount(mid: account.mid, uname: account.uname, to: role)
                                        onAccountRoleChanged(role)
                                    }
                                } label: {
                                    HStack {
                                        Text("\(account.uname) (UID \(account.mid))")
                                        if isSelected {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Section("特殊模式") {
                        if role != .main {
                            Button {
                                Task {
                                    await viewModel.setFollowMain(for: role)
                                    onAccountRoleChanged(role)
                                }
                            } label: {
                                HStack {
                                    Text("跟随主账号")
                                    if case .followMain = binding {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }

                        Button {
                            Task {
                                await viewModel.setAnonymous(for: role)
                                onAccountRoleChanged(role)
                            }
                        } label: {
                            HStack {
                                Text(role == .main ? "退出主账号（匿名）" : "匿名 / 无痕（不登录）")
                                if case .anonymous = binding {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }

                    Divider()

                    Button {
                        onRequestLoginForRole(role) {
                            Task { await viewModel.refresh() }
                        }
                    } label: {
                        Label("登录其他账号…", systemImage: "person.badge.plus")
                    }
                } label: {
                    Label(roleSwitchButtonTitle(for: binding), systemImage: "arrow.left.arrow.right")
                        .font(.caption.weight(.medium))
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(BiliPalette.subtleFill, in: Capsule())

                Button {
                    onRequestLoginForRole(role) {
                        Task { await viewModel.refresh() }
                    }
                } label: {
                    Label("登录账号", systemImage: "person.crop.circle.badge.plus")
                }
                .biliGlassButton()
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .help("直接登录一个新账号并绑定至「\(role.displayTitle)」")
            }
        }
        .padding(12)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    @ViewBuilder
    private func roleLeadingAvatar(for role: AccountRole, binding: AccountRoleBinding) -> some View {
        switch binding {
        case let .account(_, _, face, _):
            BiliAvatarView(urlString: face, size: 42)
        case .followMain:
            if case let .account(_, _, mainFace, _) = viewModel.snapshot.bindings[.main] {
                ZStack(alignment: .bottomTrailing) {
                    BiliAvatarView(urlString: mainFace, size: 42)
                        .opacity(0.75)
                    Image(systemName: "link.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.white, Color.biliThemeAccent)
                        .offset(x: 2, y: 2)
                }
            } else {
                rolePlaceholderIcon(systemName: "link", tint: .secondary)
            }
        case .anonymous:
            rolePlaceholderIcon(systemName: "eye.slash.fill", tint: .orange)
        }
    }

    private func rolePlaceholderIcon(systemName: String, tint: Color) -> some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.14))
                .frame(width: 42, height: 42)
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
        }
    }

    @ViewBuilder
    private func roleStatusBadge(for binding: AccountRoleBinding) -> some View {
        switch binding {
        case let .account(_, _, _, vipStatus):
            if vipStatus > 0 {
                Text("大会员")
                    .biliFont(.badge)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(BiliPalette.biliPink, in: Capsule())
            }
        case .followMain:
            Text("跟随主账号")
                .biliFont(.badge)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(BiliPalette.subtleFill, in: Capsule())
        case .anonymous:
            Text("匿名/无痕")
                .biliFont(.badge)
                .foregroundStyle(.orange)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.orange.opacity(0.14), in: Capsule())
        }
    }

    @ViewBuilder
    private func roleBindingSubtitle(for role: AccountRole, binding: AccountRoleBinding) -> some View {
        switch binding {
        case let .account(mid, uname, _, _):
            HStack(spacing: 6) {
                Text(uname)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text("UID \(String(mid))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        case .followMain:
            if case let .account(_, mainName, _, _) = viewModel.snapshot.bindings[.main] {
                Text("当前跟随主账号：\(mainName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("跟随主账号（当前主账号未登录）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .anonymous:
            Text(role == .main ? "当前未登录主账号" : "已开启独立无痕，不发送该模块的登录凭证")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func roleSwitchButtonTitle(for binding: AccountRoleBinding) -> String {
        switch binding {
        case let .account(_, uname, _, _):
            return uname.count > 10 ? String(uname.prefix(9)) + "…" : uname
        case .followMain:
            return "跟随主账号"
        case .anonymous:
            return "匿名 / 无痕"
        }
    }

    @ViewBuilder
    private func pooledAccountRow(_ account: PooledAccountInfo) -> some View {
        let roles = assignedRoles(for: account.mid)
        HStack(spacing: BiliSpacing.md) {
            BiliAvatarView(urlString: account.face, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(account.uname)
                        .font(.subheadline.weight(.semibold))
                    if account.level > 0 {
                        Text("Lv.\(account.level)")
                            .biliFont(.badge)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.biliThemeAccent, in: Capsule())
                    }
                    if account.vipStatus > 0 {
                        Text("大会员")
                            .biliFont(.badge)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(BiliPalette.biliPink, in: Capsule())
                    }
                }
                HStack(spacing: 6) {
                    Text("UID \(String(account.mid))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if roles.isEmpty {
                        Text("未绑定任何模块")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(roles, id: \.self) { role in
                            Text(role.displayTitle)
                                .font(.caption2)
                                .foregroundStyle(Color.biliThemeAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.biliThemeAccent.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
            Spacer()

            Button("应用到全部") {
                Task {
                    await viewModel.assignAccountToAllRoles(mid: account.mid, uname: account.uname)
                    onAccountRoleChanged(nil)
                }
            }
            .biliGlassButton()
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .help("将该账号同时绑定至主账号、首页推荐、视频播放与历史心跳")

            Button("移除", role: .destructive) {
                Task {
                    await viewModel.removeAccountFromPool(mid: account.mid, uname: account.uname)
                    onAccountRoleChanged(nil)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .biliCardSurface(cornerRadius: BiliRadius.card)
    }

    private var modeHelpPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("多账号角色分流说明")
                .font(.headline)
            Text("参考 PiliPlus 账号分流架构，BiliMac 将网络请求按功能划分为 4 个独立角色，你可以同时保存多个账号并自由组合：")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(configurableRoles, id: \.self) { role in
                VStack(alignment: .leading, spacing: 2) {
                    Label(role.displayTitle, systemImage: role.symbolName)
                        .font(.caption.weight(.semibold))
                    Text(role.roleDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("典型用法：主账号用大号交互，视频播放绑定大会员账号看 4K，首页推荐绑定小号养兴趣流，历史与心跳设为「匿名/无痕」即可无痕观影。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 340)
    }
}

// MARK: - 云端黑名单管理视图

struct BlacklistManagerView: View {
    let service: AccountToolsService
    @State private var users: [RelationUserItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if isLoading && users.isEmpty {
                ProgressView("正在加载黑名单…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: BiliSpacing.sm) {
                    Text(errorMessage).foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if users.isEmpty {
                ContentUnavailableView("黑名单为空", systemImage: "person.slash")
            } else {
                List {
                    ForEach(users) { user in
                        HStack(spacing: BiliSpacing.md) {
                            BiliAvatarView(urlString: user.face, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(user.uname).font(.subheadline.weight(.medium))
                                if !user.sign.isEmpty {
                                    Text(user.sign)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Button("移出黑名单") {
                                Task { await unblock(mid: user.mid) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await service.fetchBlacklist(page: 1, pageSize: 50)
            users = page.items
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func unblock(mid: Int64) async {
        do {
            try await service.removeFromBlacklist(mid: mid)
            users.removeAll { $0.mid == mid }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 登录设备列表视图

struct LoginDevicesView: View {
    let service: AccountToolsService
    @State private var devices: [LoginDeviceItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if isLoading && devices.isEmpty {
                ProgressView("正在加载登录设备…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: BiliSpacing.sm) {
                    Text(errorMessage).foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if devices.isEmpty {
                ContentUnavailableView("暂无已记录的登录设备", systemImage: "laptopcomputer.and.iphone")
            } else {
                List(devices) { device in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(device.deviceName)
                                    .font(.subheadline.weight(.medium))
                                if device.isCurrentDevice {
                                    Text("当前设备")
                                        .font(.caption2)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.green, in: Capsule())
                                }
                            }
                            if !device.source.isEmpty {
                                Text("来源：\(device.source)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(device.latestLoginAt)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            devices = try await service.fetchLoginDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 空间隐私设置视图

struct SpacePrivacySettingsView: View {
    let service: AccountToolsService
    let mid: Int64

    @State private var items: [SpacePrivacySettingItem] = []
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var statusText: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            if isLoading && items.isEmpty {
                ProgressView("正在读取空间隐私设置…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: BiliSpacing.sm) {
                    Text(errorMessage).foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    sectionGroup(title: "主页公开内容", section: 0)
                    sectionGroup(title: "勋章与资料展示", section: 1)
                    sectionGroup(title: "投稿列表展示", section: 2)
                }
                .formStyle(.grouped)

                HStack {
                    if let statusText {
                        Text(statusText).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("保存空间隐私设置", systemImage: "checkmark.circle")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving || items.isEmpty)
                }
                .padding(BiliSpacing.md)
            }
        }
        .task(id: mid) { await load() }
    }

    @ViewBuilder
    private func sectionGroup(title: String, section: Int) -> some View {
        let indices = items.indices.filter { items[$0].section == section }
        if !indices.isEmpty {
            Section(title) {
                ForEach(indices, id: \.self) { idx in
                    Toggle(items[idx].title, isOn: Binding(
                        get: { items[idx].isEnabled },
                        set: { items[idx].isEnabled = $0 }
                    ))
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            items = try await service.fetchSpacePrivacySettings(mid: mid)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        isSaving = true
        statusText = nil
        defer { isSaving = false }
        do {
            try await service.updateSpacePrivacySettings(items)
            statusText = "空间隐私设置已保存"
        } catch {
            statusText = "保存失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 关注分组管理弹窗（新建/重命名/删除/排序 + 分组成员查看与特别关注）

struct FollowTagManagerSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let accountToolsService: AccountToolsService
    let spaceService: SpaceService

    @State private var tags: [FollowTagItem] = []
    @State private var selectedTagID: Int64?
    @State private var tagUsers: [RelationUserItem] = []
    @State private var isLoadingUsers = false
    @State private var specialToggledMids: Set<Int64> = []
    @State private var newTagName = ""
    @State private var editingTagID: Int64?
    @State private var editingName = ""
    @State private var isLoading = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(
                title: "管理关注分组",
                subtitle: "支持新建、重命名、删除、拖拽排序，点击分组可查看成员与设置特别关注",
                onClose: { dismiss() }
            )
            Divider().opacity(0.4)

            HStack(spacing: 0) {
                // 左侧分组列表
                VStack(spacing: BiliSpacing.sm) {
                    HStack(spacing: BiliSpacing.sm) {
                        TextField("输入新分组名称…", text: $newTagName)
                            .textFieldStyle(.roundedBorder)
                        Button("新建") {
                            Task { await createTag() }
                        }
                        .biliGlassButton(prominent: true)
                        .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if isLoading && tags.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(selection: $selectedTagID) {
                            ForEach(tags) { tag in
                                HStack {
                                    if editingTagID == tag.id {
                                        TextField("分组名称", text: $editingName)
                                            .textFieldStyle(.roundedBorder)
                                        Button("保存") {
                                            Task { await saveRename(tagId: tag.id) }
                                        }
                                        .biliGlassButton(prominent: true)
                                        .controlSize(.small)
                                        Button("取消") { editingTagID = nil }
                                            .biliGlassButton()
                                            .controlSize(.small)
                                    } else {
                                        Text(tag.name)
                                            .font(.subheadline)
                                        Text("(\(tag.count))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        if tag.id > 0 {
                                            Button("重命名") {
                                                editingTagID = tag.id
                                                editingName = tag.name
                                            }
                                            .biliGlassButton()
                                            .controlSize(.small)

                                            Button("删除", role: .destructive) {
                                                Task { await deleteTag(tagId: tag.id) }
                                            }
                                            .biliGlassButton()
                                            .controlSize(.small)
                                        }
                                    }
                                }
                                .tag(tag.id)
                            }
                            .onMove { source, destination in
                                tags.move(fromOffsets: source, toOffset: destination)
                                Task { await persistSort() }
                            }
                        }
                        .listStyle(.inset)
                    }
                }
                .padding(BiliSpacing.md)
                .frame(width: 340)

                Divider().opacity(0.4)

                // 右侧分组成员列表
                VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                    if let selectedTag = tags.first(where: { $0.id == selectedTagID }) {
                        HStack {
                            Text("「\(selectedTag.name)」成员（\(tagUsers.count)）")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button {
                                Task { await loadUsers(for: selectedTag.id) }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .biliGlassButton()
                            .controlSize(.small)
                        }

                        if isLoadingUsers {
                            ProgressView("正在加载分组成员…")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if tagUsers.isEmpty {
                            ContentUnavailableView("该分组暂无关注用户", systemImage: "person.2")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            List(tagUsers) { user in
                                HStack(spacing: 10) {
                                    BiliAvatarView(urlString: user.face, size: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(user.uname)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        if !user.sign.isEmpty {
                                            Text(user.sign)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    let isSpecial = selectedTag.id == -10 || specialToggledMids.contains(user.mid)
                                    Button {
                                        Task { await toggleSpecialFollow(mid: user.mid, currentlySpecial: isSpecial) }
                                    } label: {
                                        Label(
                                            isSpecial ? "已特关" : "特别关注",
                                            systemImage: isSpecial ? "star.fill" : "star"
                                        )
                                        .font(.caption)
                                    }
                                    .biliGlassButton(prominent: isSpecial)
                                    .controlSize(.small)
                                }
                                .padding(.vertical, 2)
                            }
                            .listStyle(.inset)
                        }
                    } else {
                        ContentUnavailableView("选择左侧分组查看成员", systemImage: "tag")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(BiliSpacing.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let message {
                Divider().opacity(0.35)
                HStack {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(BiliPalette.biliPink)
                    Spacer()
                }
                .padding(.horizontal, BiliSpacing.md)
                .padding(.vertical, 8)
            }
        }
        .frame(width: 720, height: 480)
        .task { await loadTags() }
        .onChange(of: selectedTagID) { _, newID in
            guard let newID else {
                tagUsers = []
                return
            }
            Task { await loadUsers(for: newID) }
        }
    }

    private func loadTags() async {
        isLoading = true
        defer { isLoading = false }
        do {
            tags = try await spaceService.fetchFollowTags()
            if selectedTagID == nil, let first = tags.first {
                selectedTagID = first.id
            }
        } catch {
            message = "加载分组失败：\(error.localizedDescription)"
        }
    }

    private func loadUsers(for tagId: Int64) async {
        isLoadingUsers = true
        defer { isLoadingUsers = false }
        do {
            guard let creds = try await accountToolsService.client.router.credentials(for: .main),
                  creds.mid > 0 else {
                tagUsers = []
                return
            }
            let users = try await accountToolsService.fetchFollowTagUsers(
                tagId: tagId,
                mid: creds.mid,
                page: 1,
                pageSize: 50
            )
            tagUsers = users
            if tagId == -10 {
                specialToggledMids = Set(users.map(\.mid))
            }
        } catch {
            tagUsers = []
            message = "加载分组成员失败：\(error.localizedDescription)"
        }
    }

    private func toggleSpecialFollow(mid: Int64, currentlySpecial: Bool) async {
        do {
            try await accountToolsService.setSpecialFollow(mid: mid, isSpecial: !currentlySpecial)
            if currentlySpecial {
                specialToggledMids.remove(mid)
                if selectedTagID == -10 {
                    tagUsers.removeAll { $0.mid == mid }
                }
                message = "已取消特别关注"
            } else {
                specialToggledMids.insert(mid)
                message = "已设为特别关注"
            }
        } catch {
            message = "操作失败：\(error.localizedDescription)"
        }
    }

    private func createTag() async {
        let name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            _ = try await accountToolsService.createFollowTag(name: name)
            newTagName = ""
            message = "已创建分组「\(name)」"
            await loadTags()
        } catch {
            message = error.localizedDescription
        }
    }

    private func saveRename(tagId: Int64) async {
        let name = editingName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            try await accountToolsService.renameFollowTag(tagId: tagId, name: name)
            editingTagID = nil
            message = "分组已重命名"
            await loadTags()
        } catch {
            message = error.localizedDescription
        }
    }

    private func deleteTag(tagId: Int64) async {
        do {
            try await accountToolsService.deleteFollowTag(tagId: tagId)
            tags.removeAll { $0.id == tagId }
            if selectedTagID == tagId {
                selectedTagID = tags.first?.id
            }
            message = "分组已删除"
        } catch {
            message = error.localizedDescription
        }
    }

    private func persistSort() async {
        let customIDs = tags.map(\.id).filter { $0 > 0 }
        guard !customIDs.isEmpty else { return }
        do {
            try await accountToolsService.sortFollowTags(tagIDs: customIDs)
            message = "分组排序已保存"
        } catch {
            message = error.localizedDescription
        }
    }
}
