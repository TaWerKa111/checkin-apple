#if PRO_ENABLED
import SwiftUI
import WebKit
import GarageCore

@MainActor
final class ProLogin: NSObject, WKNavigationDelegate {
    enum Provider {
        case dadg
        case telegram

        var loginPath: String {
            switch self {
            case .dadg: "api/v1/auth/dadg/login"
            case .telegram: "api/v1/auth/telegram/login"
            }
        }

        func allowedHosts(for origin: URL) -> Set<String> {
            var hosts: Set<String> = ["oauth.telegram.org", "telegram.org", "t.me"]
            if let originHost = origin.host?.lowercased() { hosts.insert(originHost) }
            if case .dadg = self { hosts.insert("id.dadg.ru") }
            return hosts
        }
    }

    let provider: Provider
    let origin: URL
    let web: WKWebView

    init(provider: Provider = .dadg, origin: URL = ProAPI.origin) {
        self.provider = provider
        self.origin = origin
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        web.load(URLRequest(url: origin.appending(path: provider.loginPath)))
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url,
              let host = url.host?.lowercased(),
              provider.allowedHosts(for: origin).contains(host) else {
            return .cancel
        }
        if host == origin.host?.lowercased() {
            guard url.scheme?.lowercased() == origin.scheme?.lowercased(),
                  url.port == origin.port else {
                return .cancel
            }
        } else {
            guard url.scheme?.lowercased() == "https",
                  url.port == nil || url.port == 443 else {
                return .cancel
            }
        }
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
            return .cancel
        }
        return .allow
    }

    func api() async throws -> ProAPI {
        let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
        let targetHost = origin.host?.lowercased()
        let isLocal = targetHost == "localhost" || targetHost == "127.0.0.1"
        guard let cookie = cookies.first(where: {
            ($0.name == ProAPI.cookieName || (isLocal && $0.name == "checkin_session")) &&
            $0.domain.lowercased() == targetHost
        }) else {
            throw GarageError("Завершите вход, затем проверьте сеанс.")
        }
        return try ProAPI(cookie: cookie, origin: origin)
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
