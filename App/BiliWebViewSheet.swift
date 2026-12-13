import BiliAPI
import SwiftUI
import WebKit

struct BiliAuthenticatedWebView: NSViewRepresentable {
    let url: URL
    let cookies: [HTTPCookie]

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = BiliAppCreds.webUserAgent
        loadWithCookies(in: webView)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if nsView.url != url {
            loadWithCookies(in: nsView)
        }
    }

    private func loadWithCookies(in webView: WKWebView) {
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

            if isReady {
                BiliAuthenticatedWebView(url: url, cookies: cookies)
            } else {
                ProgressView("正在加载页面…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 640)
        .task {
            cookies = await buildAuthCookies()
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
