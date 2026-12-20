import AppKit
import BiliAPI
import BiliDesign
import SwiftUI
import UniformTypeIdentifiers

// MARK: - M26 系统通知列表视图

struct SystemNotificationsListView: View {
    let client: BiliClient
    @State private var items: [SystemNotificationItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if isLoading && items.isEmpty {
                ProgressView("正在加载系统通知…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, items.isEmpty {
                VStack(spacing: BiliSpacing.md) {
                    ContentUnavailableView(
                        "加载系统通知失败",
                        systemImage: "bell.slash",
                        description: Text(errorMessage)
                    )
                    Button("重试") {
                        Task { await load() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView(
                    "暂无系统通知",
                    systemImage: "bell.badge",
                    description: Text("来自哔哩哔哩官方的系统公告与活动提醒将显示在这里。")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.title)
                                        .biliFont(.rowTitle)
                                        .fontWeight(.semibold)
                                    Spacer()
                                    if !item.timeDesc.isEmpty {
                                        Text(item.timeDesc)
                                            .biliFont(.meta)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(item.content)
                                    .biliFont(.body)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .biliCardSurface(cornerRadius: BiliRadius.card)
                        }
                    }
                    .padding(16)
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
            items = try await WhisperM26Service(client: client).fetchSystemNotifications()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - M26 未关注人消息二级信箱弹窗

struct WhisperSecondaryInboxSheetView: View {
    let client: BiliClient
    let onSelectSession: (WhisperSession) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [WhisperSession] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "未关注人消息", subtitle: "折叠收件箱") {
                dismiss()
            }
            Divider().opacity(0.4)
            if isLoading && sessions.isEmpty {
                ProgressView("正在拉取未关注人会话…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, sessions.isEmpty {
                VStack(spacing: BiliSpacing.md) {
                    ContentUnavailableView(
                        "加载未关注人消息失败",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage)
                    )
                    Button("重试") {
                        Task { await loadSessions() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sessions.isEmpty {
                ContentUnavailableView(
                    "暂无未关注人消息",
                    systemImage: "tray",
                    description: Text("来自未关注用户的私信会集中折叠在此处。")
                )
            } else {
                List(sessions) { session in
                    Button {
                        Task {
                            try? await WhisperM26Service(client: client).markSessionRead(
                                talkerId: session.talkerId,
                                sessionType: session.sessionType
                            )
                        }
                        onSelectSession(session)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            BiliAvatarView(urlString: session.talkerFace, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.talkerName)
                                    .biliFont(.rowTitle)
                                Text(session.lastMessageText)
                                    .biliFont(.meta)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if session.unreadCount > 0 {
                                Text("\(session.unreadCount)")
                                    .biliFont(.badge)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BiliPalette.biliPink, in: Capsule())
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 460, height: 480)
        .task {
            await loadSessions()
        }
    }

    private func loadSessions() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            sessions = try await WhisperM26Service(client: client).fetchUnfollowedSessions()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - M26 私信全局设置与消息链接设置弹窗

struct WhisperGlobalSettingsSheetView: View {
    let client: BiliClient
    let toastCenter: BiliToastCenter

    @Environment(\.dismiss) private var dismiss
    @State private var globalSettings = WhisperGlobalSettings()
    @State private var linkSettings = WhisperLinkSettings()
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "私信与消息通知设置", subtitle: "同步至 B 站云端") {
                dismiss()
            }
            Divider().opacity(0.4)

            if isLoading {
                ProgressView("正在同步云端消息设置…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError {
                VStack(spacing: BiliSpacing.md) {
                    ContentUnavailableView(
                        "读取消息设置失败",
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadError)
                    )
                    Button("重新加载") {
                        Task { await loadRemoteSettings() }
                    }
                    .biliGlassButton(prominent: true)
                    .buttonBorderShape(.capsule)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    Section("私信收件箱") {
                        Toggle("折叠未关注人消息", isOn: $globalSettings.foldUnfollowed)
                        Toggle("接收私信推送提醒", isOn: $globalSettings.showPushNotification)
                        Toggle("拦截未关注人私信", isOn: $globalSettings.interceptUnfollowed)
                    }
                    Section("互动消息通知链接偏好") {
                        Toggle("接收「回复我的」消息提醒", isOn: $linkSettings.replyMeNotify)
                        Toggle("接收「@ 我的」消息提醒", isOn: $linkSettings.atMeNotify)
                        Toggle("接收「收到的赞」消息提醒", isOn: $linkSettings.likeMeNotify)
                        Toggle("接收系统通知提醒", isOn: $linkSettings.systemNotify)
                    }
                }
                .formStyle(.grouped)
            }

            Divider().opacity(0.4)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .biliGlassButton()
                Button {
                    Task { await save() }
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("保存设置")
                    }
                }
                .biliGlassButton(prominent: true)
                .disabled(isLoading || loadError != nil || isSaving)
            }
            .padding(14)
        }
        .frame(width: 440, height: 420)
        .task {
            await loadRemoteSettings()
        }
    }

    private func loadRemoteSettings() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let remote = try await WhisperM26Service(client: client).fetchLinkAndGlobalSettings()
            globalSettings = remote.global
            linkSettings = remote.links
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await WhisperM26Service(client: client).updateLinkAndGlobalSettings(
                global: globalSettings,
                links: linkSettings
            )
            toastCenter.show("私信与通知设置已保存", systemImage: "checkmark.circle.fill")
            dismiss()
        } catch {
            toastCenter.show("保存失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
        }
    }
}

// MARK: - M26 发起新私信联系人选择器

struct ContactPickerSheetView: View {
    let client: BiliClient
    let currentMid: Int64
    let onSelectUser: (RelationUserItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var users: [RelationUserItem] = []
    @State private var searchText = ""
    @State private var isLoading = false

    private var filtered: [RelationUserItem] {
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !kw.isEmpty else { return users }
        return users.filter { $0.uname.lowercased().contains(kw) || String($0.mid).contains(kw) }
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "选择联系人发起私信", subtitle: "从已关注列表选择") {
                dismiss()
            }
            BiliCapsuleSearchField("搜索关注的人或 UID…", text: $searchText)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            Divider().opacity(0.4)
            if isLoading && users.isEmpty {
                ProgressView("正在加载联系人…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                ContentUnavailableView("未找到联系人", systemImage: "person.2.slash")
            } else {
                List(filtered) { user in
                    Button {
                        onSelectUser(user)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            BiliAvatarView(urlString: user.face, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(user.uname).biliFont(.rowTitle)
                                if !user.sign.isEmpty {
                                    Text(user.sign)
                                        .biliFont(.meta)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 440, height: 500)
        .task {
            guard currentMid > 0 else { return }
            isLoading = true
            defer { isLoading = false }
            let page = try? await AccountToolsService(client: client).fetchFollowings(mid: currentMid, page: 1)
            users = page?.items ?? []
        }
    }
}

// MARK: - P7-25 通用「私信分享给好友」弹窗（视频 / 番剧 / 动态 / 专栏 / 直播）

struct ShareToWhisperPayload: Identifiable, Sendable {
    let id = UUID()
    let shareType: WhisperShareContentType
    let aid: Int64
    let bvid: String
    let title: String
    let cover: String
    let author: String
    let shareURL: String

    init(
        shareType: WhisperShareContentType,
        aid: Int64 = 0,
        bvid: String = "",
        title: String,
        cover: String = "",
        author: String = "",
        shareURL: String = ""
    ) {
        self.shareType = shareType
        self.aid = aid
        self.bvid = bvid
        self.title = title
        self.cover = cover
        self.author = author
        self.shareURL = shareURL
    }
}

struct ShareToWhisperSheetView: View {
    let client: BiliClient
    let payload: ShareToWhisperPayload
    var onSent: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    private struct Candidate: Identifiable, Hashable {
        let id: Int64
        let name: String
        let face: String
        let badge: String
    }

    @State private var candidates: [Candidate] = []
    @State private var selectedUid: Int64?
    @State private var searchText = ""
    @State private var noteText = ""
    @State private var isLoading = true
    @State private var isSending = false
    @State private var errorMessage: String?

    private var filteredCandidates: [Candidate] {
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !kw.isEmpty else { return candidates }
        return candidates.filter {
            $0.name.lowercased().contains(kw) || String($0.id).contains(kw)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(
                title: "私信分享给好友",
                subtitle: "[\(payload.shareType.displayLabel)] \(payload.title)"
            ) {
                dismiss()
            }

            HStack(spacing: 10) {
                if !payload.cover.isEmpty {
                    BiliCachedImage(urlString: payload.cover, contentMode: .fill, variant: .thumbnail)
                        .frame(width: 64, height: 40)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(payload.title)
                        .biliFont(.rowTitle)
                        .lineLimit(1)
                    if !payload.author.isEmpty {
                        Text(payload.author)
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .biliCardSurface(cornerRadius: BiliRadius.thumb)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            BiliCapsuleSearchField("搜索最近私信或关注的好友 / UID…", text: $searchText)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            Divider().opacity(0.4)

            if isLoading && candidates.isEmpty {
                ProgressView("正在加载好友列表…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredCandidates.isEmpty {
                ContentUnavailableView(
                    "暂无可选联系人",
                    systemImage: "person.2.slash",
                    description: Text("请确认已登录，或尝试搜索好友昵称 / UID。")
                )
            } else {
                List(filteredCandidates, selection: $selectedUid) { user in
                    HStack(spacing: 10) {
                        BiliAvatarView(urlString: user.face, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name)
                                .biliFont(.rowTitle)
                                .lineLimit(1)
                            Text("UID \(String(user.id))")
                                .biliFont(.meta)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(user.badge)
                            .biliFont(.badge)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(BiliPalette.subtleFill, in: Capsule())
                        Image(systemName: selectedUid == user.id ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selectedUid == user.id ? BiliPalette.biliPink : .secondary)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedUid = user.id
                    }
                    .tag(user.id)
                }
            }

            Divider().opacity(0.4)

            VStack(spacing: 8) {
                TextField("附言（可选）…", text: $noteText)
                    .textFieldStyle(.roundedBorder)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack {
                    Spacer()
                    Button("取消") { dismiss() }
                        .biliGlassButton()
                    Button {
                        Task { await sendShare() }
                    } label: {
                        if isSending {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("发送给好友", systemImage: "paperplane.fill")
                        }
                    }
                    .biliGlassButton(prominent: true)
                    .disabled(selectedUid == nil || isSending)
                }
            }
            .padding(14)
        }
        .frame(width: 480, height: 540)
        .task {
            await loadCandidates()
        }
    }

    private func loadCandidates() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var merged: [Candidate] = []
        var seen = Set<Int64>()

        if let sessions = try? await MessageService(client: client).fetchWhisperSessionsEnriched(size: 20) {
            for s in sessions where s.talkerId > 0 && seen.insert(s.talkerId).inserted {
                merged.append(Candidate(id: s.talkerId, name: s.talkerName, face: s.talkerFace, badge: "最近私信"))
            }
        }

        if let creds = try? await client.router.credentials(for: .main), creds.mid > 0,
           let page = try? await AccountToolsService(client: client).fetchFollowings(mid: creds.mid, page: 1, pageSize: 50) {
            for u in page.items where u.mid > 0 && seen.insert(u.mid).inserted {
                merged.append(Candidate(id: u.mid, name: u.uname, face: u.face, badge: "关注"))
            }
        }

        candidates = merged
        if selectedUid == nil {
            selectedUid = merged.first?.id
        }
    }

    private func sendShare() async {
        guard let targetUid = selectedUid else { return }
        let targetName = candidates.first(where: { $0.id == targetUid })?.name ?? "好友"
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        do {
            try await WhisperM26Service(client: client).sendWhisperShareCard(
                receiverId: targetUid,
                sessionType: 1,
                shareType: payload.shareType,
                aid: payload.aid,
                bvid: payload.bvid,
                title: payload.title,
                cover: payload.cover,
                author: payload.author,
                shareURL: payload.shareURL,
                extraText: noteText
            )
            onSent?("已私信分享给「\(targetName)」")
            dismiss()
        } catch {
            errorMessage = "发送失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - M26 私信图片发送按钮

struct WhisperImagePickerButton: View {
    let client: BiliClient
    let talkerId: Int64
    let sessionType: Int
    let toastCenter: BiliToastCenter
    let onSent: () -> Void

    @State private var isSending = false

    var body: some View {
        Button {
            pickAndSendImage()
        } label: {
            if isSending {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "photo")
            }
        }
        .buttonStyle(.bordered)
        .help("发送图片")
        .disabled(isSending)
    }

    private func pickAndSendImage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.jpeg, .png, .webP, .gif]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            isSending = true
            defer { isSending = false }
            do {
                let data = try Data(contentsOf: url)
                let uploaded = try await DynamicAdvancedService(client: client).uploadBfsImage(
                    data: data,
                    filename: url.lastPathComponent
                )
                try await WhisperM26Service(client: client).sendWhisperImage(
                    talkerId: talkerId,
                    sessionType: sessionType,
                    image: uploaded
                )
                toastCenter.show("图片已发送", systemImage: "photo.fill")
                onSent()
            } catch {
                toastCenter.show("发送图片失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
            }
        }
    }
}
