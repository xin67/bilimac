import AppKit
import BiliAPI
import SwiftUI
import WebKit

struct BiliAuthenticatedWebView: NSViewRepresentable {
    let url: URL
    let cookies: [HTTPCookie]

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            guard let targetURL = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if targetURL.scheme?.lowercased() == "about" {
                decisionHandler(.allow)
                return
            }
            guard targetURL.scheme?.lowercased() == "https",
                  let host = targetURL.host?.lowercased(),
                  AccountRouter.isTrustedBiliHost(host) else {
                // 非 Bilibili 官方 HTTPS 链接禁止在已登录内置浏览器内打开，改为交给系统默认浏览器
                if navigationAction.navigationType == .linkActivated,
                   let scheme = targetURL.scheme?.lowercased(),
                   scheme == "https" || scheme == "http" {
                    NSWorkspace.shared.open(targetURL)
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        var lastLoadedInputURL: URL?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = BiliAppCreds.webUserAgent
        context.coordinator.lastLoadedInputURL = url
        loadWithCookies(in: webView)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.lastLoadedInputURL != url {
            context.coordinator.lastLoadedInputURL = url
            loadWithCookies(in: nsView)
        }
    }

    private func loadWithCookies(in webView: WKWebView) {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              AccountRouter.isTrustedBiliHost(host) else {
            return
        }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let group = DispatchGroup()
        for cookie in cookies {
            group.enter()
            store.setCookie(cookie) {
                group.leave()
            }
        }
        group.notify(queue: .main) {
            webView.load(URLRequest(url: url))
        }
    }
}

struct BiliWebViewSheet: View {
    let url: URL
    let title: String
    let client: BiliClient
    @Environment(\.dismiss) private var dismiss
    @State private var cookies: [HTTPCookie] = []
    @State private var isReady = false

    private var isTrustedTarget: Bool {
        url.scheme?.lowercased() == "https"
            && (url.host.map(AccountRouter.isTrustedBiliHost) ?? false)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.isEmpty ? "内置浏览器" : title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(url.absoluteString)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Link("在浏览器中打开", destination: url)
                    .font(.caption)
                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)

            Divider()

            if !isTrustedTarget {
                ContentUnavailableView {
                    Label("非 Bilibili 官方 HTTPS 页面", systemImage: "lock.shield")
                } description: {
                    Text("为保护账号凭证，内置已登录浏览器仅允许访问 Bilibili 官方 HTTPS 页面。")
                } actions: {
                    Link("在系统默认浏览器中打开", destination: url)
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isReady {
                BiliAuthenticatedWebView(url: url, cookies: cookies)
            } else {
                ProgressView("正在加载页面…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 640)
        .task {
            if isTrustedTarget {
                cookies = await buildAuthCookies()
            }
            isReady = true
        }
    }

    private func buildAuthCookies() async -> [HTTPCookie] {
        let router = await client.router
        guard let creds = try? await router.credentials(for: .main), creds.isLoggedIn else {
            return []
        }
        let pairs: [(String, String)] = [
            ("SESSDATA", creds.cookies["SESSDATA"] ?? ""),
            ("bili_jct", creds.csrf),
            ("DedeUserID", String(creds.mid)),
        ].filter { !$0.1.isEmpty }
        return pairs.compactMap { name, value in
            HTTPCookie(properties: [
                .domain: ".bilibili.com",
                .path: "/",
                .name: name,
                .value: value,
                .secure: true,
            ])
        }
    }
}
