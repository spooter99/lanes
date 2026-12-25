import SwiftUI
import AppKit
import WebKit
import LanesCore

/// A site running on this Mac, beside the chat: what Claude is building, live. It goes nowhere
/// else; links that lead away open in the account's browser.
struct SitePane: View {
    @Environment(\.openURL) private var openURL
    let url: URL
    let content: PanelContent
    let chat: ChatStore
    let shown: Bool
    @State private var page = SitePage()
    /// As wide as a phone, to see how it looks there.
    @State private var phone = false

    var body: some View {
        VStack(spacing: 0) {
            PaneBar(chat: chat, content: content) {
                if let here = page.here, LocalSite.name(here) != LocalSite.name(url) {
                    Text(here.path).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1).truncationMode(.middle)
                }
            } actions: {
                Button { page.view?.goBack() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(PaneButtonStyle()).disabled(!page.canGoBack).help("Back").accessibilityLabel("Back")
                Button { page.reload(url) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(PaneButtonStyle()).help("Load it again").accessibilityLabel("Load it again")
                Button { phone.toggle() } label: { Image(systemName: phone ? "macwindow" : "iphone") }
                    .buttonStyle(PaneButtonStyle()).help(phone ? "As wide as the panel" : "As wide as a phone").accessibilityLabel(phone ? "Panel width" : "Phone width")
                Button { NSWorkspace.shared.open(page.here ?? url) } label: { Image(systemName: "safari") }
                    .buttonStyle(PaneButtonStyle()).help("Open in your browser").accessibilityLabel("Open in your browser")
            }
            ZStack {
                SiteView(url: url, page: page) { openURL($0) }
                    .frame(maxWidth: phone ? 390 : .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: phone ? 10 : 0, style: .continuous))
                    .padding(.vertical, phone ? 12 : 0)
                    .opacity(page.failed ? 0 : 1)
                if page.failed {
                    PaneMessage(title: "\(LocalSite.name(url)) isn't answering", detail: "It may still be starting, or it has stopped. Lanes keeps trying.") {
                        Button("Try Now") { page.reload(url) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // A server that's starting, or that Claude restarted, comes back by itself.
        .task(id: page.failed && shown) {
            while page.failed, shown, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if page.failed, !Task.isCancelled { page.reload(url) }
            }
        }
    }
}

@MainActor
@Observable
final class SitePage {
    @ObservationIgnored weak var view: WKWebView?
    var here: URL?
    var canGoBack = false
    var failed = false

    func reload(_ url: URL) {
        guard let view else { return }
        if failed || view.url == nil { view.load(URLRequest(url: here ?? url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)) } else { view.reloadFromOrigin() }
    }
}

private struct SiteView: NSViewRepresentable {
    let url: URL
    let page: SitePage
    let onLink: (URL) -> Void

    /// Being signed in to the site lasts until Lanes quits, and never goes near a real browser.
    private static let store = WKWebsiteDataStore.nonPersistent()

    func makeCoordinator() -> Coordinator { Coordinator(page: page) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = Self.store
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsMagnification = true
        view.isInspectable = true
        page.view = view
        context.coordinator.onLink = onLink
        view.load(URLRequest(url: url, timeoutInterval: 8))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.onLink = onLink }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let page: SitePage
        var onLink: (URL) -> Void = { _ in }

        init(page: SitePage) { self.page = page }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            guard action.targetFrame?.isMainFrame != false else { return .allow }
            if LocalSite.isLocal(url) || url.scheme == "about" { return .allow }
            leave(url)
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            // A new window: the same one, or the browser when it leads away.
            if let url = action.request.url { if LocalSite.isLocal(url) { webView.load(action.request) } else { leave(url) } }
            return nil
        }

        /// A page that sends itself away again and again opens the browser once, not a hundred tabs.
        private func leave(_ url: URL) {
            guard ["http", "https"].contains(url.scheme), Date().timeIntervalSince(left) > 1 else { return }
            left = Date()
            onLink(url)
        }
        private var left = Date.distantPast

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            page.failed = false
            page.here = webView.url
            page.canGoBack = webView.canGoBack
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            page.here = webView.url
            page.canGoBack = webView.canGoBack
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            // Another page was asked for meanwhile: that isn't a failure.
            if (error as NSError).code != NSURLErrorCancelled, (error as NSError).domain == NSURLErrorDomain { page.failed = true }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
    }
}
