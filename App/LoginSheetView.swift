import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI
import WebKit
import BiliAPI
import BiliDesign

enum LoginTabMethod: String, CaseIterable, Identifiable, Sendable {
    case qrCode = "扫码登录"
    case webPasswordSMS = "密码 / 短信"
    case cookie = "Cookie 登录"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .qrCode: return "qrcode.viewfinder"
        case .webPasswordSMS: return "key.fill"
        case .cookie: return "doc.text.fill"
        }
    }
}

@MainActor
@Observable
final class AuthSessionViewModel {
    private let client: BiliClient
    private let authService: AuthService
    private var pollTask: Task<Void, Never>?

    var currentUser: NavUserInfo?
    var isPresentingLoginSheet = false
    /// 本次登录弹窗绑定的目标角色；`nil` 表示仅添加到多账号池而不覆盖任何已有角色绑定。
    var loginTargetRole: AccountRole? = .main
    private var onLoginSuccess: ((AccountRole?, NavUserInfo) -> Void)?
    var qrAuthCode: QRAuthCode?
    var qrStatusText = "正在获取登录二维码…"
    var qrRemainingSeconds = 180
    var isGeneratingQR = false
    var isLoggingOut = false
    var isSubmittingLogin = false
    var loginErrorMessage: String?

    init(client: BiliClient) {
        self.client = client
        self.authService = AuthService(client: client)
    }

    func loadSavedSession() async {
        do {
            guard let creds = try await client.router.credentials(for: .main), creds.isLoggedIn else {
                currentUser = nil
                return
            }
            let navInfo = try await authService.fetchNavUserInfo(role: .main)
            if navInfo.isLogin {
                currentUser = navInfo
                _ = try? await client.router.activateBuvidIfNeeded(for: .main, using: client)
            } else {
                currentUser = nil
            }
        } catch {
            // Keep existing UI state on transient network error
        }
    }

    func openLoginSheet(
        for targetRole: AccountRole? = .main,
        onSuccess: ((AccountRole?, NavUserInfo) -> Void)? = nil
    ) {
        loginTargetRole = targetRole
        onLoginSuccess = onSuccess
        loginErrorMessage = nil
        isPresentingLoginSheet = true
    }

    func startQRLoginFlow() {
        stopQRPolling()
        loginErrorMessage = nil
        isGeneratingQR = true
        qrAuthCode = nil
        qrRemainingSeconds = 180
        qrStatusText = "正在获取登录二维码…"

        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let qr = try await self.authService.getQRCode()
                guard !Task.isCancelled else { return }
                self.qrAuthCode = qr
                self.isGeneratingQR = false
                self.qrStatusText = "请使用哔哩哔哩 App 扫描二维码登录"
                await self.pollLoop(authCode: qr.authCode)
            } catch is CancellationError {
                return
            } catch {
                self.isGeneratingQR = false
                self.loginErrorMessage = error.localizedDescription
                self.qrStatusText = "获取二维码失败"
            }
        }
    }

    func stopQRPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func loginWithCookieString(_ rawCookie: String) async -> Bool {
        let parsed = AuthService.parseCookieString(rawCookie)
        guard !parsed.isEmpty else {
            loginErrorMessage = "未解析到有效的 Cookie 键值对，请确认格式为 SESSDATA=...; bili_jct=..."
            return false
        }
        return await loginWithCookies(parsed)
    }

    func loginWithCookies(_ cookies: [String: String]) async -> Bool {
        guard !isSubmittingLogin else { return false }
        isSubmittingLogin = true
        loginErrorMessage = nil
        defer { isSubmittingLogin = false }

        do {
            let targetRole = loginTargetRole
            let navInfo = try await authService.loginWithCookiesToPool(cookies, targetRole: targetRole)
            stopQRPolling()
            if targetRole == .main {
                currentUser = navInfo
            }
            let callback = onLoginSuccess
            onLoginSuccess = nil
            isPresentingLoginSheet = false
            callback?(targetRole, navInfo)
            return true
        } catch {
            loginErrorMessage = error.localizedDescription
            return false
        }
    }

    func sendNativeSmsCode(cid: String, tel: String) async -> (captchaKey: String?, recaptchaURL: String?) {
        loginErrorMessage = nil
        do {
            _ = try? await authService.fetchPreCaptcha()
            return try await authService.sendAppSmsCode(cid: cid, tel: tel)
        } catch {
            loginErrorMessage = "发送验证码失败：\(error.localizedDescription)"
            return (nil, nil)
        }
    }

    func loginWithNativeSms(captchaKey: String, cid: String, tel: String, code: String) async -> Bool {
        guard !isSubmittingLogin else { return false }
        isSubmittingLogin = true
        loginErrorMessage = nil
        defer { isSubmittingLogin = false }
        do {
            let targetRole = loginTargetRole
            let creds = try await authService.loginByAppSms(
                captchaKey: captchaKey,
                tel: tel,
                code: code,
                cid: cid,
                targetRole: targetRole
            )
            return await finishNativeAppLogin(creds: creds, targetRole: targetRole)
        } catch {
            loginErrorMessage = "短信登录失败：\(error.localizedDescription)"
            return false
        }
    }

    func loginWithNativePassword(username: String, password: String) async -> Bool {
        guard !isSubmittingLogin else { return false }
        isSubmittingLogin = true
        loginErrorMessage = nil
        defer { isSubmittingLogin = false }
        do {
            let targetRole = loginTargetRole
            let creds = try await authService.loginByAppPassword(
                username: username,
                password: password,
                targetRole: targetRole
            )
            return await finishNativeAppLogin(creds: creds, targetRole: targetRole)
        } catch {
            loginErrorMessage = "密码登录失败：\(error.localizedDescription)"
            return false
        }
    }

    private func finishNativeAppLogin(creds: BiliCredentials, targetRole: AccountRole?) async -> Bool {
        stopQRPolling()
        if let targetRole {
            _ = try? await client.router.activateBuvidIfNeeded(for: targetRole, using: client)
        }
        let navInfo = (try? await authService.fetchNavUserInfo(using: creds))
        let resolvedUser = (navInfo?.isLogin == true)
            ? navInfo!
            : NavUserInfo(isLogin: true, mid: creds.mid, uname: "UID \(creds.mid)", face: "", vipStatus: 0, wbiImg: nil)
        if targetRole == .main {
            currentUser = resolvedUser
        }
        let callback = onLoginSuccess
        onLoginSuccess = nil
        isPresentingLoginSheet = false
        callback?(targetRole, resolvedUser)
        return true
    }

    func logout() async {
        guard !isLoggingOut else { return }
        isLoggingOut = true
        defer { isLoggingOut = false }
        stopQRPolling()

        do {
            try await authService.logout(role: .main)
            currentUser = nil
        } catch {
            try? await client.router.deleteCredentials(for: .main)
            currentUser = nil
        }
    }

    private func pollLoop(authCode: String) async {
        let targetRole = loginTargetRole
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            qrRemainingSeconds = max(0, qrRemainingSeconds - 2)
            if qrRemainingSeconds == 0 {
                qrStatusText = "二维码已过期，请点击刷新"
                return
            }

            do {
                let status = try await authService.pollQRCode(authCode: authCode, targetRole: targetRole)
                guard !Task.isCancelled else { return }

                switch status {
                case .waiting:
                    qrStatusText = "请使用哔哩哔哩 App 扫描二维码登录"
                case .scanned:
                    qrStatusText = "已扫码，请在手机上点击确认登录"
                case .expired:
                    qrStatusText = "二维码已过期，请点击刷新"
                    return
                case let .confirmed(creds):
                    qrStatusText = "登录成功，正在同步账号信息…"
                    if let targetRole {
                        _ = try? await client.router.activateBuvidIfNeeded(for: targetRole, using: client)
                    }
                    let navInfo = (try? await authService.fetchNavUserInfo(using: creds))
                    let resolvedUser: NavUserInfo
                    if let navInfo, navInfo.isLogin {
                        resolvedUser = navInfo
                    } else {
                        resolvedUser = NavUserInfo(
                            isLogin: true,
                            mid: creds.mid,
                            uname: "UID \(creds.mid)",
                            face: "",
                            vipStatus: 0,
                            wbiImg: nil
                        )
                    }
                    if targetRole == .main {
                        currentUser = resolvedUser
                    }
                    let callback = onLoginSuccess
                    onLoginSuccess = nil
                    isPresentingLoginSheet = false
                    callback?(targetRole, resolvedUser)
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                loginErrorMessage = error.localizedDescription
                qrStatusText = "轮询状态异常，请稍后重试"
                return
            }
        }
    }
}

struct LoginSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var viewModel: AuthSessionViewModel

    @State private var selectedTab: LoginTabMethod = .qrCode
    @State private var cookieInputText = ""
    @State private var webReloadToken = UUID()
    @State private var copiedQRFeedback = false
    @State private var passwordSmsSubMode: Int = 0 // 0: 网页/极验, 1: 原生短信, 2: 原生密码
    @State private var smsCid = "86"
    @State private var smsTel = ""
    @State private var smsCode = ""
    @State private var smsCaptchaKey = ""
    @State private var smsStatusText: String?
    @State private var isSendingSms = false
    @State private var nativeUsername = ""
    @State private var nativePassword = ""

    private var sheetTitle: String {
        switch viewModel.loginTargetRole {
        case .main:
            return "登录哔哩哔哩"
        case let .some(role):
            return "为「\(role.displayTitle)」登录账号"
        case .none:
            return "添加账号到账号池"
        }
    }

    private var sheetSubtitle: String {
        switch viewModel.loginTargetRole {
        case .main:
            return "支持扫码、账号密码、短信验证码与 Cookie 导入"
        case let .some(role):
            return "登录并独立绑定至「\(role.displayTitle)」，不会覆盖当前主账号"
        case .none:
            return "登录成功后将保存至本地加密账号池，可在各模块自由切换绑定"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(
                title: sheetTitle,
                subtitle: sheetSubtitle
            ) {
                viewModel.stopQRPolling()
                dismiss()
            }

            // Segmented Method Selector
            Picker("登录方式", selection: $selectedTab) {
                ForEach(LoginTabMethod.allCases) { tab in
                    Label(tab.rawValue, systemImage: tab.symbolName)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, BiliSpacing.lg)
            .padding(.vertical, 12)

            Divider().opacity(0.45)

            Group {
                switch selectedTab {
                case .qrCode:
                    qrLoginTabContent
                case .webPasswordSMS:
                    webLoginTabContent
                case .cookie:
                    cookieLoginTabContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let error = viewModel.loginErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, BiliSpacing.lg)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.08))
            }
        }
        .frame(width: 460, height: 540)
        .onAppear {
            if selectedTab == .qrCode {
                viewModel.startQRLoginFlow()
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            viewModel.loginErrorMessage = nil
            if newTab == .qrCode {
                viewModel.startQRLoginFlow()
            } else {
                viewModel.stopQRPolling()
            }
        }
        .onDisappear {
            viewModel.stopQRPolling()
            nativePassword = ""
            smsCode = ""
            cookieInputText = ""
        }
    }

    // MARK: - Tab 1: QR Code Login

    private var qrLoginTabContent: some View {
        VStack(spacing: BiliSpacing.md) {
            Spacer(minLength: 4)

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 216, height: 216)
                    .shadow(color: .black.opacity(0.1), radius: 10, y: 4)

                if viewModel.isGeneratingQR {
                    ProgressView()
                } else if let url = viewModel.qrAuthCode?.url,
                          let qrImage = QRCodeRenderer.makeNSImage(from: url) {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 188, height: 188)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 44))
                            .foregroundStyle(.secondary)
                        Text("点击下方刷新获取")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VStack(spacing: 4) {
                Text(viewModel.qrStatusText)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                if viewModel.qrAuthCode != nil && viewModel.qrRemainingSeconds > 0 {
                    Text("有效期剩余 \(viewModel.qrRemainingSeconds) 秒")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: BiliSpacing.sm) {
                Button {
                    viewModel.startQRLoginFlow()
                } label: {
                    Label("刷新二维码", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isGeneratingQR)

                if let qrURL = viewModel.qrAuthCode?.url {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(qrURL, forType: .string)
                        copiedQRFeedback = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            copiedQRFeedback = false
                        }
                    } label: {
                        Label(copiedQRFeedback ? "已复制链接" : "复制二维码链接", systemImage: copiedQRFeedback ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }
            }

            Spacer(minLength: 4)
        }
        .padding(BiliSpacing.lg)
    }

    // MARK: - Tab 2: Native App SMS / Password + WebKit Geetest Login

    private var webLoginTabContent: some View {
        VStack(spacing: 0) {
            Picker("登录通道", selection: $passwordSmsSubMode) {
                Text("网页 / 极验").tag(0)
                Text("原生短信").tag(1)
                Text("原生密码").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            if passwordSmsSubMode == 0 {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Text("官方安全登录页：支持账号密码、短信验证码与极验滑块验证，登录成功自动同步")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        webReloadToken = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("重新加载登录页面")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.03))

                ZStack {
                    BilibiliWebLoginView(reloadToken: webReloadToken) { capturedCookies in
                        Task {
                            _ = await viewModel.loginWithCookies(capturedCookies)
                        }
                    }

                    if viewModel.isSubmittingLogin {
                        VStack(spacing: 8) {
                            ProgressView()
                            Text("正在验证并同步登录凭证…")
                                .font(.callout.weight(.medium))
                        }
                        .padding(20)
                        .biliFloatingGlass(cornerRadius: BiliRadius.card)
                    }
                }
            } else if passwordSmsSubMode == 1 {
                nativeSmsLoginForm
            } else {
                nativePasswordLoginForm
            }
        }
    }

    private var nativeSmsLoginForm: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliPanelGroup("原生 App 短信登录（可获取 access_key）") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("区号", text: $smsCid)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                        TextField("手机号", text: $smsTel)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            Task {
                                isSendingSms = true
                                smsStatusText = nil
                                let res = await viewModel.sendNativeSmsCode(cid: smsCid, tel: smsTel)
                                isSendingSms = false
                                if let key = res.captchaKey, !key.isEmpty {
                                    smsCaptchaKey = key
                                    smsStatusText = "验证码已发送，请查收短信"
                                } else if let recaptcha = res.recaptchaURL, !recaptcha.isEmpty {
                                    smsStatusText = "触发极验人机验证，已为你切换至「网页 / 极验」通道完成验证"
                                    passwordSmsSubMode = 0
                                }
                            }
                        } label: {
                            if isSendingSms {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("获取验证码")
                            }
                        }
                        .biliGlassButton()
                        .disabled(isSendingSms || smsTel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    TextField("6 位短信验证码", text: $smsCode)
                        .textFieldStyle(.roundedBorder)

                    if let smsStatusText {
                        Text(smsStatusText)
                            .font(.caption)
                            .foregroundStyle(BiliPalette.biliPink)
                    }
                }
                .padding(12)
            }

            HStack {
                Spacer()
                Button {
                    Task {
                        if await viewModel.loginWithNativeSms(
                            captchaKey: smsCaptchaKey,
                            cid: smsCid,
                            tel: smsTel,
                            code: smsCode
                        ) {
                            smsCode = ""
                        }
                    }
                } label: {
                    if viewModel.isSubmittingLogin {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("短信登录", systemImage: "message.badge.filled.fill")
                    }
                }
                .biliGlassButton(prominent: true)
                .disabled(
                    viewModel.isSubmittingLogin
                        || smsCaptchaKey.isEmpty
                        || smsCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }

            Spacer()
        }
        .padding(BiliSpacing.lg)
    }

    private var nativePasswordLoginForm: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliPanelGroup("原生 App 密码登录（RSA 加密，支持 access_key）") {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("手机号 / 邮箱", text: $nativeUsername)
                        .textFieldStyle(.roundedBorder)
                    SecureField("密码", text: $nativePassword)
                        .textFieldStyle(.roundedBorder)
                    Text("若账号触发风控滑块验证，可一键切回「网页 / 极验」完成登录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
            }

            HStack {
                Spacer()
                Button {
                    Task {
                        if await viewModel.loginWithNativePassword(
                            username: nativeUsername,
                            password: nativePassword
                        ) {
                            nativePassword = ""
                        }
                    }
                } label: {
                    if viewModel.isSubmittingLogin {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("密码登录", systemImage: "key.fill")
                    }
                }
                .biliGlassButton(prominent: true)
                .disabled(
                    viewModel.isSubmittingLogin
                        || nativeUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || nativePassword.isEmpty
                )
            }

            Spacer()
        }
        .padding(BiliSpacing.lg)
    }

    // MARK: - Tab 3: Cookie Import Login

    private var cookieLoginTabContent: some View {
        VStack(alignment: .leading, spacing: BiliSpacing.md) {
            BiliPanelGroup("粘贴浏览器 Cookie") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("可在浏览器登录 B 站后，从开发者工具 Network 请求头复制 Cookie 字符串（至少需包含 SESSDATA、bili_jct、DedeUserID）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    TextEditor(text: $cookieInputText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(height: 150)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(
                            Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )

                    HStack(spacing: BiliSpacing.sm) {
                        Button {
                            if let str = NSPasteboard.general.string(forType: .string) {
                                cookieInputText = str
                            }
                        } label: {
                            Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if !cookieInputText.isEmpty {
                            Button("清空") {
                                cookieInputText = ""
                            }
                            .buttonStyle(.borderless)
                            .biliFont(.meta)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }
                }
                .padding(12)
            }

            HStack {
                Spacer()
                Button {
                    Task {
                        if await viewModel.loginWithCookieString(cookieInputText) {
                            cookieInputText = ""
                        }
                    }
                } label: {
                    if viewModel.isSubmittingLogin {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("验证并登录", systemImage: "checkmark.shield.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(cookieInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isSubmittingLogin)
            }

            Spacer()
        }
        .padding(BiliSpacing.lg)
    }
}

/// Embedded WKWebView pointing to official Bilibili Passport H5 login (supports Password, SMS, and Geetest).
private struct BilibiliWebLoginView: NSViewRepresentable {
    let reloadToken: UUID
    let onCookiesCaptured: ([String: String]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCookiesCaptured: onCookiesCaptured)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = BiliAppCreds.webUserAgent
        context.coordinator.attach(webView: webView)
        context.coordinator.loadLoginPage(in: webView)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.resetAndReload(in: nsView)
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
        nsView.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCookiesCaptured: ([String: String]) -> Void
        var lastReloadToken = UUID()
        private weak var webView: WKWebView?
        private var cookieCheckTask: Task<Void, Never>?
        private var hasCaptured = false

        init(onCookiesCaptured: @escaping ([String: String]) -> Void) {
            self.onCookiesCaptured = onCookiesCaptured
        }

        func attach(webView: WKWebView) {
            self.webView = webView
            startCookieObserver()
        }

        func loadLoginPage(in webView: WKWebView) {
            guard let url = URL(string: "\(BiliHost.passport)/h5-app/passport/login") else { return }
            webView.load(URLRequest(url: url))
        }

        func resetAndReload(in webView: WKWebView) {
            hasCaptured = false
            loadLoginPage(in: webView)
        }

        func stopPolling() {
            cookieCheckTask?.cancel()
            cookieCheckTask = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies()
        }

        private func startCookieObserver() {
            cookieCheckTask?.cancel()
            cookieCheckTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled, let self, !self.hasCaptured else { return }
                    self.checkCookies()
                }
            }
        }

        private func checkCookies() {
            guard !hasCaptured, let webView else { return }
            let store = webView.configuration.websiteDataStore.httpCookieStore
            store.getAllCookies { [weak self] allCookies in
                Task { @MainActor [weak self] in
                    guard let self, !self.hasCaptured else { return }
                    var biliCookies: [String: String] = [:]
                    for cookie in allCookies where cookie.domain.lowercased().contains("bilibili.com") {
                        biliCookies[cookie.name] = cookie.value
                    }
                    if let sess = biliCookies["SESSDATA"], !sess.isEmpty,
                       let uid = biliCookies["DedeUserID"], !uid.isEmpty {
                        self.hasCaptured = true
                        self.stopPolling()
                        self.onCookiesCaptured(biliCookies)
                    }
                }
            }
        }
    }
}

private enum QRCodeRenderer {
    static func makeNSImage(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 240, height: 240))
    }
}
