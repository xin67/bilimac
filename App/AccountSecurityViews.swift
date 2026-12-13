import SwiftUI
import Observation
import BiliAPI
import BiliDesign

// MARK: - 多账号切换与分流管理视图

@MainActor
@Observable
final class MultiAccountViewModel {
    private let authService: AuthService
    var summaries: [SavedAccountSummary] = []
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
        summaries = await authService.fetchSavedAccountSummaries()
    }

    func assignMain(to targetRole: AccountRole) async {
        errorMessage = nil
        do {
            try await authService.copyCredentials(from: .main, to: targetRole)
            statusMessage = "已将主账号凭证同步至「\(targetRole.displayTitle)」"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func promoteToMain(from sourceRole: AccountRole) async {
        errorMessage = nil
        do {
            try await authService.copyCredentials(from: sourceRole, to: .main)
            statusMessage = "已将「\(sourceRole.displayTitle)」切换为主账号"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearRole(_ role: AccountRole) async {
        errorMessage = nil
        do {
            try await authService.clearRoleCredentials(role)
            statusMessage = "已清除「\(role.displayTitle)」凭证（将回落匿名/主账号）"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct MultiAccountManagerView: View {
    @State private var viewModel: MultiAccountViewModel
    let onRequestLogin: () -> Void
    let onMainAccountChanged: () -> Void

    init(
        client: BiliClient,
        onRequestLogin: @escaping () -> Void,
        onMainAccountChanged: @escaping () -> Void
    ) {
        _viewModel = State(initialValue: MultiAccountViewModel(client: client))
        self.onRequestLogin = onRequestLogin
        self.onMainAccountChanged = onMainAccountChanged
    }

    private let configurableRoles: [AccountRole] = [.main, .recommend, .video, .heartbeat]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BiliSpacing.md) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("多账号角色分流")
                            .biliFont(.sectionTitle)
                        Text("可为主账号、首页推荐、视频播放与历史心跳分别独立绑定凭证，互不干扰。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        onRequestLogin()
                    } label: {
                        Label("登录/切换主账号", systemImage: "person.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if let status = viewModel.statusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                if let err = viewModel.errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                ForEach(configurableRoles, id: \.self) { role in
                    let summary = viewModel.summaries.first(where: { $0.role == role })
                    HStack(spacing: BiliSpacing.md) {
                        BiliAvatarView(urlString: summary?.face ?? "", size: 42)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(role.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                if let summary, summary.isLoggedIn {
                                    Text(summary.uname)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("UID \(String(summary.mid))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                } else {
                                    Text(role == .main ? "未登录" : "未独立配置（默认跟随主账号或匿名）")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        if role != .main {
                            Button("同步主账号") {
                                Task { await viewModel.assignMain(to: role) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if summary?.isLoggedIn == true {
                                Button("设为主账号") {
                                    Task {
                                        await viewModel.promoteToMain(from: role)
                                        onMainAccountChanged()
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        if summary?.isLoggedIn == true {
                            Button("清除", role: .destructive) {
                                Task {
                                    await viewModel.clearRole(role)
                                    if role == .main {
                                        onMainAccountChanged()
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(12)
                    .biliCardSurface(cornerRadius: BiliRadius.card)
                }
            }
            .padding(BiliSpacing.md)
        }
        .task {
            await viewModel.refresh()
        }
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

// MARK: - 关注分组管理弹窗（新建/重命名/删除/排序）

struct FollowTagManagerSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let accountToolsService: AccountToolsService
    let spaceService: SpaceService

    @State private var tags: [FollowTagItem] = []
    @State private var newTagName = ""
    @State private var editingTagID: Int64?
    @State private var editingName = ""
    @State private var isLoading = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: BiliSpacing.md) {
            BiliSheetHeader(title: "管理关注分组", onClose: { dismiss() })

            HStack(spacing: BiliSpacing.sm) {
                TextField("输入新分组名称…", text: $newTagName)
                    .textFieldStyle(.roundedBorder)
                Button("新建") {
                    Task { await createTag() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if isLoading && tags.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                List {
                    ForEach(tags) { tag in
                        HStack {
                            if editingTagID == tag.id {
                                TextField("分组名称", text: $editingName)
                                    .textFieldStyle(.roundedBorder)
                                Button("保存") {
                                    Task { await saveRename(tagId: tag.id) }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                Button("取消") { editingTagID = nil }
                                    .buttonStyle(.borderless)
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
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Button("删除", role: .destructive) {
                                        Task { await deleteTag(tagId: tag.id) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                    .onMove { source, destination in
                        tags.move(fromOffsets: source, toOffset: destination)
                        Task { await persistSort() }
                    }
                }
                .frame(minHeight: 220)
            }

            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(BiliSpacing.lg)
        .frame(width: 440, height: 420)
        .task { await loadTags() }
    }

    private func loadTags() async {
        isLoading = true
        defer { isLoading = false }
        tags = (try? await spaceService.fetchFollowTags()) ?? []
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
