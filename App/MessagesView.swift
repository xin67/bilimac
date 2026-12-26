import Observation
import SwiftUI
import BiliAPI
import BiliDesign
import BiliWire

private struct ImUserInfoEntry: Decodable, Sendable {
    let mid: Int64?
    let name: String?
    let face: String?
}

extension MessageService {
    /// 参考 PiliPlus (`MsgHttp.imUserInfos` -> `https://api.vc.bilibili.com/x/im/user_infos`)
    /// `get_sessions` 仅对系统通知号填充 `account_info`，普通用户私信会话需通过 `uids` 批量补全头像与昵称。
    func fetchImUserInfos(uids: [Int64]) async -> [Int64: (name: String, face: String)] {
        let uniqueUids = Array(Set(uids.filter { $0 > 0 }))
        guard !uniqueUids.isEmpty,
              let url = URL(string: "\(BiliHost.vc)/x/im/user_infos") else {
            return [:]
        }

        let csrf = (try? await client.router.credentials(for: .main))?.csrf ?? ""
        var result: [Int64: (name: String, face: String)] = [:]
        let chunkSize = 50

        for start in stride(from: 0, to: uniqueUids.count, by: chunkSize) {
            let end = min(start + chunkSize, uniqueUids.count)
            let uidsParam = uniqueUids[start..<end].map(String.init).joined(separator: ",")
            var queryItems = [
                SignedQueryItem(name: "uids", value: uidsParam),
                SignedQueryItem(name: "build", value: "0"),
                SignedQueryItem(name: "mobi_app", value: "web"),
            ]
            if !csrf.isEmpty {
                queryItems.append(SignedQueryItem(name: "csrf_token", value: csrf))
                queryItems.append(SignedQueryItem(name: "csrf", value: csrf))
            }

            if let entries: [ImUserInfoEntry] = try? await client.request(
                url: url,
                method: .get,
                queryItems: queryItems,
                role: .main,
                signing: .none
            ) {
                for entry in entries {
                    guard let mid = entry.mid, mid > 0 else { continue }
                    let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let face = BiliURLNormalizer.normalizeImageURL(entry.face ?? "")
                    result[mid] = (name: name, face: face)
                }
            }
        }
        return result
    }

    func fetchWhisperSessionsEnriched(size: Int = 30) async throws -> [WhisperSession] {
        let rawSessions = try await fetchWhisperSessions(size: size)
        let missingUids = rawSessions.compactMap { session -> Int64? in
            let needsProfile = session.talkerFace.isEmpty || session.talkerName == "用户 \(session.talkerId)"
            return needsProfile ? session.talkerId : nil
        }

        let profiles = await fetchImUserInfos(uids: missingUids)
        return rawSessions.map { session in
            let profile = profiles[session.talkerId]
            let resolvedName: String = {
                if let name = profile?.name, !name.isEmpty {
                    return name
                }
                return session.talkerName
            }()
            let resolvedFace: String = {
                if let face = profile?.face, !face.isEmpty {
                    return face
                }
                return BiliURLNormalizer.normalizeImageURL(session.talkerFace)
            }()
            return WhisperSession(
                talkerId: session.talkerId,
                sessionType: session.sessionType,
                unreadCount: session.unreadCount,
                lastMessageText: session.lastMessageText,
                lastTimestamp: session.lastTimestamp,
                talkerName: resolvedName,
                talkerFace: resolvedFace
            )
        }
    }
}

enum MessagesTab: String, CaseIterable, Identifiable, Sendable {
    case whisper = "私信"
    case reply = "回复我的"
    case at = "@我的"
    case like = "收到的赞"
    case system = "系统通知"

    var id: String { rawValue }
}

@MainActor
@Observable
final class MessagesViewModel {
    let messageService: MessageService
    let toastCenter = BiliToastCenter()

    var activeTab: MessagesTab = .whisper
    var unreadSummary = MessageUnreadSummary()

    var sessions: [WhisperSession] = []
    var selectedSession: WhisperSession?
    var sessionMessages: [WhisperMessage] = []
    var draftMessage = ""
    var isSendingDM = false

    var systemMessages: [SystemMessageItem] = []
    var emoteMap: [String: ReplyCommentEmote] = [:]
    var isLoading = false
    var isLoadingThread = false
    var errorMessage: String?

    private var requestGeneration = 0
    private var threadGeneration: UInt64 = 0
    private var loadedTabs: Set<MessagesTab> = []
    private var cachedSystemMessages: [MessagesTab: [SystemMessageItem]] = [:]
    private var cachedThreads: [Int64: [WhisperMessage]] = [:]
    private var hasLoadedEmotes = false

    init(messageService: MessageService) {
        self.messageService = messageService
    }

    func loadEmotesIfNeeded() async {
        guard !hasLoadedEmotes else { return }
        hasLoadedEmotes = true
        let replyService = ReplyService(client: messageService.client)
        if let items = try? await replyService.fetchReplyEmotes(), !items.isEmpty {
            var map: [String: ReplyCommentEmote] = [:]
            map.reserveCapacity(items.count)
            for item in items where !item.text.isEmpty && !item.url.isEmpty {
                map[item.text] = ReplyCommentEmote(text: item.text, url: item.url, size: 1)
            }
            emoteMap = map
        }
    }

    func loadIfNeeded() async {
        async let emotesTask: Void = loadEmotesIfNeeded()
        if !loadedTabs.contains(activeTab), !isLoading {
            await refresh()
        }
        _ = await emotesTask
    }

    func switchTab(_ tab: MessagesTab) async {
        activeTab = tab
        if tab != .whisper {
            systemMessages = cachedSystemMessages[tab] ?? []
        }
        if !loadedTabs.contains(tab) {
            await refresh()
        } else {
            requestGeneration += 1
            isLoading = false
        }
    }

    func refresh() async {
        requestGeneration += 1
        let gen = requestGeneration
        let targetTab = activeTab
        isLoading = true
        errorMessage = nil
        defer {
            if gen == requestGeneration {
                isLoading = false
            }
        }

        async let unreadFetch = try? messageService.fetchUnreadSummary()

        do {
            switch targetTab {
            case .whisper:
                let fetchedSessions = try await messageService.fetchWhisperSessionsEnriched(size: 30)
                guard gen == requestGeneration else { return }
                sessions = fetchedSessions
                loadedTabs.insert(.whisper)
                if let current = selectedSession,
                   let refreshed = sessions.first(where: { $0.talkerId == current.talkerId }) {
                    selectedSession = refreshed
                } else if selectedSession == nil, let first = sessions.first {
                    selectedSession = first
                }
                if let target = selectedSession {
                    await loadThread(for: target, force: true)
                }
            case .reply:
                let fetched = try await messageService.fetchSystemMessages(category: .reply)
                guard gen == requestGeneration else { return }
                cachedSystemMessages[.reply] = fetched
                systemMessages = fetched
                loadedTabs.insert(.reply)
            case .at:
                let fetched = try await messageService.fetchSystemMessages(category: .at)
                guard gen == requestGeneration else { return }
                cachedSystemMessages[.at] = fetched
                systemMessages = fetched
                loadedTabs.insert(.at)
            case .like:
                let fetched = try await messageService.fetchSystemMessages(category: .like)
                guard gen == requestGeneration else { return }
                cachedSystemMessages[.like] = fetched
                systemMessages = fetched
                loadedTabs.insert(.like)
            case .system:
                loadedTabs.insert(.system)
            }
        } catch {
            guard gen == requestGeneration else { return }
            errorMessage = error.localizedDescription
        }

        if let summary = await unreadFetch, gen == requestGeneration {
            unreadSummary = summary
        }
    }

    func selectSession(_ session: WhisperSession) {
        selectedSession = session
        clearLocalUnread(for: session.talkerId)
        if let cached = cachedThreads[session.talkerId] {
            threadGeneration &+= 1
            isLoadingThread = false
            sessionMessages = cached
            let lastSeq = cached.last?.msgSeqno ?? 0
            Task { await ackSessionRead(session, ackSeqno: lastSeq) }
            return
        }
        Task { await loadThread(for: session, force: false) }
    }

    func loadThread(for session: WhisperSession, force: Bool = true) async {
        if !force, let cached = cachedThreads[session.talkerId] {
            threadGeneration &+= 1
            isLoadingThread = false
            sessionMessages = cached
            await ackSessionRead(session, ackSeqno: cached.last?.msgSeqno ?? 0)
            return
        }
        threadGeneration &+= 1
        let gen = threadGeneration
        isLoadingThread = true
        defer {
            if gen == threadGeneration {
                isLoadingThread = false
            }
        }
        do {
            let fetched = try await messageService.fetchSessionMessages(
                talkerId: session.talkerId,
                sessionType: session.sessionType,
                size: 30
            )
            cachedThreads[session.talkerId] = fetched
            guard gen == threadGeneration else { return }
            if selectedSession?.talkerId == session.talkerId {
                sessionMessages = fetched
            }
            clearLocalUnread(for: session.talkerId)
            await ackSessionRead(session, ackSeqno: fetched.last?.msgSeqno ?? 0)
        } catch {
            guard gen == threadGeneration else { return }
            toastCenter.show("加载私信记录失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }

    func removeSessionLocally(_ talkerId: Int64) {
        sessions.removeAll { $0.talkerId == talkerId }
        cachedThreads.removeValue(forKey: talkerId)
        if selectedSession?.talkerId == talkerId {
            selectedSession = sessions.first
            sessionMessages = []
            if let next = selectedSession {
                Task { await loadThread(for: next, force: false) }
            }
        }
    }

    func deleteSession(_ session: WhisperSession) async {
        do {
            try await messageService.removeSession(talkerId: session.talkerId)
            removeSessionLocally(session.talkerId)
            toastCenter.show("已删除会话「\(session.talkerName)」", systemImage: "trash")
        } catch {
            toastCenter.show("删除会话失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
        }
    }

    private func clearLocalUnread(for talkerId: Int64) {
        if let idx = sessions.firstIndex(where: { $0.talkerId == talkerId }), sessions[idx].unreadCount > 0 {
            let old = sessions[idx]
            let updated = WhisperSession(
                talkerId: old.talkerId,
                sessionType: old.sessionType,
                unreadCount: 0,
                lastMessageText: old.lastMessageText,
                lastTimestamp: old.lastTimestamp,
                talkerName: old.talkerName,
                talkerFace: old.talkerFace
            )
            sessions[idx] = updated
            if selectedSession?.talkerId == talkerId {
                selectedSession = updated
            }
        }
    }

    private func ackSessionRead(_ session: WhisperSession, ackSeqno: Int64) async {
        try? await WhisperM26Service(client: messageService.client).markSessionRead(
            talkerId: session.talkerId,
            sessionType: session.sessionType,
            ackSeqno: ackSeqno
        )
        if let refreshedSummary = try? await messageService.fetchUnreadSummary() {
            unreadSummary = refreshedSummary
        }
    }

    func sendCurrentDM() async {
        guard let session = selectedSession else { return }
        let trimmed = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSendingDM else { return }

        isSendingDM = true
        defer { isSendingDM = false }

        do {
            let sent = try await messageService.sendWhisperMessage(
                receiverId: session.talkerId,
                text: trimmed
            )
            draftMessage = ""
            sessionMessages.append(sent)
            cachedThreads[session.talkerId] = sessionMessages
            toastCenter.show("私信已发送", systemImage: "paperplane.fill")
        } catch BiliAPIError.unauthenticated {
            toastCenter.show("请先登录后再发送私信", systemImage: "person.crop.circle.badge.exclamationmark")
        } catch {
            toastCenter.show("发送私信失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle.fill")
        }
    }
}

struct MessagesScreen: View {
    @Bindable var viewModel: MessagesViewModel
    let currentUserMid: Int64
    let isLoggedIn: Bool
    let onRequestLogin: () -> Void
    var isActiveTab: Bool = true
    var hideLikedTab: Bool = false
    @State private var isPresentingSessionSettings = false
    @State private var isPresentingKeywordBlock = false
    @State private var isPresentingSecondaryInbox = false
    @State private var isPresentingGlobalSettings = false
    @State private var isPresentingContactPicker = false

    var body: some View {
        Group {
            if !isLoggedIn {
                LoginRequiredPlaceholderView(
                    title: "登录查看消息与私信",
                    subtitle: "登录后可查看回复、@提醒、获赞通知并与好友收发私信。",
                    onLogin: onRequestLogin
                )
            } else if viewModel.isLoading && viewModel.sessions.isEmpty && viewModel.systemMessages.isEmpty {
                VStack(spacing: BiliSpacing.sm) {
                    ProgressView()
                    Text("正在加载消息中心…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.errorMessage, viewModel.sessions.isEmpty && viewModel.systemMessages.isEmpty {
                VStack(spacing: BiliSpacing.md) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await viewModel.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.activeTab == .whisper {
                whisperSplitView
            } else if viewModel.activeTab == .system {
                SystemNotificationsListView(client: viewModel.messageService.client)
            } else {
                systemFeedListView
            }
        }
        .biliToastHost(center: viewModel.toastCenter)
        .toolbar {
            if isActiveTab && isLoggedIn {
                ToolbarItem(placement: .principal) {
                    Picker("消息类型", selection: $viewModel.activeTab) {
                        ForEach(MessagesTab.allCases.filter { !hideLikedTab || $0 != .like }) { tab in
                            Text(tabLabel(for: tab)).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: viewModel.activeTab) { _, newTab in
                        Task { await viewModel.switchTab(newTab) }
                    }
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    if viewModel.activeTab == .whisper {
                        Button {
                            isPresentingContactPicker = true
                        } label: {
                            Label("新私信", systemImage: "square.and.pencil")
                        }
                        .help("选择联系人发起私信")

                        Button {
                            isPresentingSecondaryInbox = true
                        } label: {
                            Label("未关注人", systemImage: "tray")
                        }
                        .help("查看未关注人消息折叠收件箱")

                        Button {
                            isPresentingKeywordBlock = true
                        } label: {
                            Label("关键词屏蔽", systemImage: "text.badge.xmark")
                        }
                        .help("管理私信关键词屏蔽（gRPC）")
                    }

                    Button {
                        isPresentingGlobalSettings = true
                    } label: {
                        Label("消息设置", systemImage: "bell.and.waves.left.and.right")
                    }
                    .help("私信全局设置与消息通知偏好")

                    if viewModel.activeTab == .whisper, viewModel.selectedSession != nil {
                        Button {
                            isPresentingSessionSettings = true
                        } label: {
                            Label("会话设置", systemImage: "gearshape")
                        }
                    }

                    Button {
                        Task { await viewModel.refresh() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                }
            }
        }
        .sheet(isPresented: $isPresentingKeywordBlock) {
            WhisperKeywordBlockSheetView(client: viewModel.messageService.client)
        }
        .sheet(isPresented: $isPresentingSecondaryInbox) {
            WhisperSecondaryInboxSheetView(client: viewModel.messageService.client) { picked in
                if !viewModel.sessions.contains(where: { $0.talkerId == picked.talkerId }) {
                    viewModel.sessions.insert(picked, at: 0)
                }
                viewModel.selectSession(picked)
            }
        }
        .sheet(isPresented: $isPresentingGlobalSettings) {
            WhisperGlobalSettingsSheetView(
                client: viewModel.messageService.client,
                toastCenter: viewModel.toastCenter
            )
        }
        .sheet(isPresented: $isPresentingContactPicker) {
            ContactPickerSheetView(
                client: viewModel.messageService.client,
                currentMid: currentUserMid
            ) { user in
                let session = WhisperSession(
                    talkerId: user.mid,
                    sessionType: 1,
                    unreadCount: 0,
                    lastMessageText: "",
                    lastTimestamp: Int64(Date().timeIntervalSince1970),
                    talkerName: user.uname,
                    talkerFace: user.face
                )
                if !viewModel.sessions.contains(where: { $0.talkerId == user.mid }) {
                    viewModel.sessions.insert(session, at: 0)
                }
                viewModel.selectSession(session)
            }
        }
        .sheet(isPresented: $isPresentingSessionSettings) {
            if let session = viewModel.selectedSession {
                WhisperSessionSettingsSheetView(
                    talkerUid: session.talkerId,
                    talkerName: session.talkerName,
                    service: viewModel.messageService,
                    onSessionDeleted: {
                        viewModel.removeSessionLocally(session.talkerId)
                        viewModel.toastCenter.show("已删除会话「\(session.talkerName)」", systemImage: "trash")
                    }
                )
            }
        }
        .task(id: isLoggedIn) {
            if isLoggedIn {
                await viewModel.loadIfNeeded()
            }
        }
    }

    private func tabLabel(for tab: MessagesTab) -> String {
        switch tab {
        case .whisper:
            let count = viewModel.unreadSummary.totalWhisperUnread
            return count > 0 ? "私信(\(count))" : "私信"
        case .reply:
            let count = viewModel.unreadSummary.reply
            return count > 0 ? "回复(\(count))" : "回复我的"
        case .at:
            let count = viewModel.unreadSummary.at
            return count > 0 ? "@我(\(count))" : "@我的"
        case .like:
            let count = viewModel.unreadSummary.like
            return count > 0 ? "赞(\(count))" : "收到的赞"
        case .system:
            let count = viewModel.unreadSummary.sysMsg
            return count > 0 ? "通知(\(count))" : "系统通知"
        }
    }

    private var whisperSplitView: some View {
        HStack(spacing: 0) {
            List(viewModel.sessions, selection: Binding(
                get: { viewModel.selectedSession },
                set: { if let s = $0 { viewModel.selectSession(s) } }
            )) { session in
                HStack(spacing: BiliSpacing.sm) {
                    BiliAvatarView(urlString: session.talkerFace, size: 36)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(session.talkerName)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if session.unreadCount > 0 {
                                Text("\(session.unreadCount)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.biliThemeAccent, in: Capsule())
                            }
                        }
                        Text(session.lastMessageText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 4)
                .tag(session)
                .contextMenu {
                    Button("置顶此会话") {
                        Task {
                            do {
                                try await WhisperM26Service(client: viewModel.messageService.client)
                                    .setSessionTop(talkerId: session.talkerId, sessionType: session.sessionType, isTop: true)
                                viewModel.toastCenter.show("已置顶会话", systemImage: "pin.fill")
                            } catch {
                                viewModel.toastCenter.show("置顶失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
                            }
                        }
                    }
                    Button("取消置顶") {
                        Task {
                            do {
                                try await WhisperM26Service(client: viewModel.messageService.client)
                                    .setSessionTop(talkerId: session.talkerId, sessionType: session.sessionType, isTop: false)
                                viewModel.toastCenter.show("已取消置顶", systemImage: "pin.slash")
                            } catch {
                                viewModel.toastCenter.show("操作失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
                            }
                        }
                    }
                    Divider()
                    Button("删除会话", role: .destructive) {
                        Task { await viewModel.deleteSession(session) }
                    }
                }
            }
            .biliScrollEdgeEffect(.soft, for: .top)
            .frame(width: 260)

            Divider()

            if let session = viewModel.selectedSession {
                VStack(spacing: 0) {
                    HStack(spacing: BiliSpacing.sm) {
                        NavigationLink(
                            value: UserSpaceRoute(
                                mid: session.talkerId,
                                name: session.talkerName,
                                face: session.talkerFace
                            )
                        ) {
                            HStack(spacing: BiliSpacing.sm) {
                                BiliAvatarView(urlString: session.talkerFace, size: 28)
                                Text(session.talkerName)
                                    .font(.headline)
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(BiliSpacing.md)

                    Divider()

                    if viewModel.isLoadingThread && viewModel.sessionMessages.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: BiliSpacing.sm) {
                                ForEach(viewModel.sessionMessages) { msg in
                                    let isMine = currentUserMid > 0 && msg.senderUid == currentUserMid
                                    HStack {
                                        if isMine { Spacer(minLength: 60) }
                                        BiliRichEmoteTextView(
                                            message: msg.contentText,
                                            emotes: viewModel.emoteMap,
                                            font: .body
                                        )
                                            .textSelection(.enabled)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                isMine ? Color.biliThemeAccent.opacity(0.22) : Color.primary.opacity(0.06),
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            )
                                            .contextMenu {
                                                if isMine {
                                                    Button("撤回此消息", role: .destructive) {
                                                        Task {
                                                            do {
                                                                try await WhisperM26Service(client: viewModel.messageService.client)
                                                                    .recallWhisperMessage(talkerId: session.talkerId, sessionType: session.sessionType, msgKey: msg.msgKey)
                                                                viewModel.sessionMessages.removeAll { $0.msgKey == msg.msgKey }
                                                                viewModel.toastCenter.show("消息已撤回", systemImage: "arrow.uturn.backward")
                                                            } catch {
                                                                viewModel.toastCenter.show("撤回失败：\(error.localizedDescription)", systemImage: "exclamationmark.triangle")
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        if !isMine { Spacer(minLength: 60) }
                                    }
                                }
                            }
                            .padding(BiliSpacing.md)
                        }
                        .biliScrollEdgeEffect(.soft, for: .top)
                    }

                }
                .biliSafeAreaBar(edge: .bottom) {
                    HStack(spacing: BiliSpacing.sm) {
                        WhisperImagePickerButton(
                            client: viewModel.messageService.client,
                            talkerId: session.talkerId,
                            sessionType: session.sessionType,
                            toastCenter: viewModel.toastCenter
                        ) {
                            Task { await viewModel.loadThread(for: session, force: true) }
                        }

                        TextField("输入私信内容…", text: $viewModel.draftMessage)
                            .textFieldStyle(.plain)
                            .biliFont(.body)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .onSubmit {
                                Task { await viewModel.sendCurrentDM() }
                            }

                        Button {
                            Task { await viewModel.sendCurrentDM() }
                        } label: {
                            if viewModel.isSendingDM {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("发送", systemImage: "paperplane.fill")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(viewModel.draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSendingDM)
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 8)
                    .padding(.vertical, 6)
                    .biliGlass(.regular, in: Capsule())
                    .padding(.horizontal, BiliSpacing.md)
                    .padding(.bottom, BiliSpacing.sm)
                }
            } else {
                ContentUnavailableView("选择一个会话开始聊天", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var systemFeedListView: some View {
        Group {
            if viewModel.systemMessages.isEmpty {
                ContentUnavailableView("暂无消息通知", systemImage: "bell.slash")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: BiliSpacing.sm) {
                        ForEach(viewModel.systemMessages) { item in
                            HStack(alignment: .top, spacing: BiliSpacing.sm) {
                                NavigationLink(
                                    value: UserSpaceRoute(
                                        mid: item.senderMid,
                                        name: item.senderName,
                                        face: item.senderFace
                                    )
                                ) {
                                    BiliAvatarView(urlString: item.senderFace, size: 34)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(item.senderName)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        if item.timeSeconds > 0 {
                                            Text(Date(timeIntervalSince1970: TimeInterval(item.timeSeconds)).formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }

                                    if !item.sourceContent.isEmpty {
                                        BiliRichEmoteTextView(
                                            message: item.sourceContent,
                                            emotes: viewModel.emoteMap,
                                            font: .body
                                        )
                                            .textSelection(.enabled)
                                    }

                                    if !item.title.isEmpty {
                                        Text(item.title)
                                            .biliFont(.meta)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                            .padding(BiliSpacing.md)
                            .biliCardSurface(cornerRadius: BiliRadius.card)
                        }
                    }
                    .padding(BiliSpacing.md)
                    .frame(maxWidth: 840)
                    .frame(maxWidth: .infinity)
                }
                .biliScrollEdgeEffect(.soft, for: .top)
            }
        }
    }
}
