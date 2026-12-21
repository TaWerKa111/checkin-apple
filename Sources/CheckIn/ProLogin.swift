#if CLOUD_ENABLED
import SwiftUI
import WebKit
import GarageCore

@MainActor
final class ProLogin: NSObject, WKNavigationDelegate {
    let web: WKWebView

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        web.load(URLRequest(url: ProAPI.origin.appending(path: "api/v1/auth/telegram/login")))
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url,
              url.scheme == "https", url.port == nil || url.port == 443,
              [ProAPI.origin.host, "oauth.telegram.org", "telegram.org", "t.me"].contains(url.host) else {
            return .cancel
        }
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
            return .cancel
        }
        return .allow
    }

    func api() async throws -> ProAPI {
        let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
        guard let cookie = cookies.first(where: { $0.name == ProAPI.cookieName && $0.domain == ProAPI.origin.host }) else {
            throw GarageError("Завершите вход через Telegram, затем проверьте сеанс.")
        }
        return try ProAPI(cookie: cookie)
    }
}

#if os(macOS)
struct ProLoginPage: NSViewRepresentable {
    let login: ProLogin
    func makeNSView(context: Context) -> WKWebView { login.web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#else
struct ProLoginPage: UIViewRepresentable {
    let login: ProLogin
    func makeUIView(context: Context) -> WKWebView { login.web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
#endif
