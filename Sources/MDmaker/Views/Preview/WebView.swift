import SwiftUI
import WebKit
import AppKit

/// 弱引用包装 WKScriptMessageHandler，防止 WKUserContentController 强持有 Coordinator 造成循环引用
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

struct WebView: NSViewRepresentable {
    let htmlBody: String
    let css: String
    let baseURL: URL?
    /// 编辑器视口顶部精确行号（用于行级对齐同步滚动）
    var editorTopLine: Double = 1.0
    var scrollRatio: CGFloat = 0
    var fontSizePx: Double = 15.5
    var wideLayout: Bool = false
    var isSplitMode: Bool = false

    // 正在编辑的光标行（驱动右侧预览跟随并柔和指示当前修改块）
    var activeEditingLine: Int = 0
    var activeEditingToken: Int = 0

    // 页内查找控制
    var findQuery: String = ""
    var isFindBarVisible: Bool = false
    var findStepToken: Int = 0
    var findForward: Bool = true

    // TOC 章节滚动请求
    var headingScrollTarget: String?
    var headingScrollToken: Int = 0

    // 交互事件回调
    var onToggleTask: ((Int) -> Void)?
    var onActiveHeadingChange: ((String) -> Void)?
    var onFindResult: ((Int, Int) -> Void)?
    var onLocalLink: ((URL, String?) -> Void)?
    var onDoubleClickLine: ((Int) -> Void)?
    var onPreviewUserScroll: ((Int) -> Void)?
    var onVisibleLineChange: ((Int) -> Void)?

    private static let messageHandlerName = "mdmaker"

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let controller = config.userContentController

        if let hljs = ResourceLoader.highlightScript() {
            let hlScript = WKUserScript(source: hljs, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            controller.addUserScript(hlScript)
        }
        let runtimeScript = WKUserScript(
            source: HTMLTemplate.previewRuntimeScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        controller.addUserScript(runtimeScript)
        controller.add(WeakScriptMessageHandler(target: context.coordinator), name: Self.messageHandlerName)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.underPageBackgroundColor = .clear
        webView.navigationDelegate = context.coordinator

        let coordinator = context.coordinator
        coordinator.parent = self

        let prepared = MarkdownParser.inlineLocalImages(htmlBody, baseURL: baseURL)
        coordinator.loadedRawBody = htmlBody
        coordinator.pendingRawBody = nil
        coordinator.lastEditorTopLine = editorTopLine
        coordinator.lastScrollRatio = scrollRatio
        coordinator.lastFontSizePx = fontSizePx
        coordinator.lastWideLayout = wideLayout
        coordinator.lastSplitMode = isSplitMode
        coordinator.isFirstLoad = true

        let fullHTML = HTMLTemplate.document(
            withBody: prepared,
            css: css,
            fontSizePx: fontSizePx,
            wideLayout: wideLayout,
            splitMode: isSplitMode
        )
        webView.loadHTMLString(fullHTML, baseURL: nil)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        if coordinator.isFirstLoad {
            if htmlBody != coordinator.loadedRawBody {
                coordinator.pendingRawBody = htmlBody
            }
            if headingScrollToken != coordinator.lastHeadingScrollToken {
                coordinator.lastHeadingScrollToken = headingScrollToken
                coordinator.pendingHeadingID = headingScrollTarget
            }
            return
        }

        // 1. 字号、宽屏版心与分栏模式标记实时无刷更新
        if abs(coordinator.lastFontSizePx - fontSizePx) > 0.05
            || coordinator.lastWideLayout != wideLayout
            || coordinator.lastSplitMode != isSplitMode {
            coordinator.lastFontSizePx = fontSizePx
            coordinator.lastWideLayout = wideLayout
            coordinator.lastSplitMode = isSplitMode
            coordinator.applyAppearance(fontSizePx: fontSizePx, wideLayout: wideLayout, splitMode: isSplitMode, to: nsView)
        }

        // 2. 文档内容增量实时更新（保持滚动位置）
        if coordinator.loadedRawBody != htmlBody {
            coordinator.loadedRawBody = htmlBody
            let prepared = MarkdownParser.inlineLocalImages(htmlBody, baseURL: baseURL)
            coordinator.injectBody(prepared, into: nsView, keepScroll: true)
        }

        // 3. 编辑器 -> 预览基于 data-line 的行级精准滚动同步
        if abs(coordinator.lastEditorTopLine - editorTopLine) > 0.02 || abs(coordinator.lastScrollRatio - scrollRatio) > 0.001 {
            coordinator.lastEditorTopLine = editorTopLine
            coordinator.lastScrollRatio = scrollRatio
            coordinator.applySourceLineScroll(line: editorTopLine, fallbackRatio: scrollRatio, to: nsView)
        }

        // 4. 正在编辑的光标行实时跟随与微光标记
        if coordinator.lastActiveEditingToken != activeEditingToken {
            coordinator.lastActiveEditingToken = activeEditingToken
            if isSplitMode && activeEditingLine > 0 {
                coordinator.focusEditingLine(activeEditingLine, in: nsView)
            }
        }

        // 5. TOC 点击滚动定位
        if coordinator.lastHeadingScrollToken != headingScrollToken {
            coordinator.lastHeadingScrollToken = headingScrollToken
            if let target = headingScrollTarget, !target.isEmpty {
                coordinator.scrollToHeading(target, in: nsView)
            }
        }

        // 6. 页内查找状态同步
        if !isFindBarVisible {
            if coordinator.wasFindBarVisible {
                coordinator.wasFindBarVisible = false
                coordinator.lastFindQuery = ""
                nsView.evaluateJavaScript("window.__mdmaker && window.__mdmaker.clearFind();", completionHandler: nil)
            }
        } else {
            coordinator.wasFindBarVisible = true
            if coordinator.lastFindQuery != findQuery {
                coordinator.lastFindQuery = findQuery
                coordinator.runFind(query: findQuery, in: nsView)
            }
            if coordinator.lastFindStepToken != findStepToken {
                coordinator.lastFindStepToken = findStepToken
                let fn = findForward ? "findNext" : "findPrevious"
                nsView.evaluateJavaScript("window.__mdmaker && window.__mdmaker.\(fn)();", completionHandler: nil)
            }
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: WebView
        var loadedRawBody: String = ""
        var pendingRawBody: String?
        var pendingHeadingID: String?
        var isFirstLoad = true

        var lastEditorTopLine: Double = 1.0
        var lastScrollRatio: CGFloat = 0
        var lastFontSizePx: Double = 15.5
        var lastWideLayout: Bool = false
        var lastSplitMode: Bool = false
        var lastActiveEditingToken: Int = 0

        var wasFindBarVisible = false
        var lastFindQuery = ""
        var lastFindStepToken = 0

        var lastHeadingScrollToken = 0
        private var lastReportedHeadingID: String?

        init(parent: WebView) {
            self.parent = parent
        }

        func injectBody(_ preparedBody: String, into webView: WKWebView, keepScroll: Bool) {
            guard let jsonString = Self.jsonLiteral(preparedBody) else { return }
            let js = "window.__mdmaker && window.__mdmaker.updateBody(\(jsonString), \(keepScroll ? "true" : "false"));"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        func applySourceLineScroll(line: Double, fallbackRatio: CGFloat, to webView: WKWebView) {
            let r = Double(max(min(fallbackRatio, 1), 0))
            let js = String(format: "window.__mdmaker && window.__mdmaker.scrollToSourceLine(%.3f, %.4f);", line, r)
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        func focusEditingLine(_ line: Int, in webView: WKWebView) {
            webView.evaluateJavaScript("window.__mdmaker && window.__mdmaker.focusEditingLine(\(line));", completionHandler: nil)
        }

        func applyAppearance(fontSizePx: Double, wideLayout: Bool, splitMode: Bool, to webView: WKWebView) {
            let js = String(
                format: "window.__mdmaker && window.__mdmaker.setAppearance(%.1f, %@, %@);",
                fontSizePx,
                wideLayout ? "true" : "false",
                splitMode ? "true" : "false"
            )
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        func scrollToHeading(_ id: String, in webView: WKWebView) {
            guard let jsonID = Self.jsonLiteral(id) else { return }
            webView.evaluateJavaScript("window.__mdmaker && window.__mdmaker.scrollToHeading(\(jsonID));", completionHandler: nil)
        }

        func runFind(query: String, in webView: WKWebView) {
            guard let jsonQuery = Self.jsonLiteral(query) else { return }
            webView.evaluateJavaScript("window.__mdmaker && window.__mdmaker.findInPage(\(jsonQuery));", completionHandler: nil)
        }

        private static func jsonLiteral(_ string: String) -> String? {
            guard let data = try? JSONSerialization.data(withJSONObject: [string], options: []),
                  let arrStr = String(data: data, encoding: .utf8),
                  arrStr.count >= 2 else {
                return nil
            }
            return "(\(arrStr))[0]"
        }

        // MARK: WKScriptMessageHandler

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String else { return }

            switch type {
            case "copy":
                if let text = dict["text"] as? String {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }

            case "toggleTask":
                if let index = dict["index"] as? Int {
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onToggleTask?(index)
                    }
                }

            case "activeHeading":
                if let id = dict["id"] as? String, id != lastReportedHeadingID {
                    lastReportedHeadingID = id
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onActiveHeadingChange?(id)
                    }
                }

            case "findResult":
                let current = dict["current"] as? Int ?? 0
                let total = dict["total"] as? Int ?? 0
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onFindResult?(current, total)
                }

            case "localLink":
                if let rawHref = dict["href"] as? String {
                    handleLocalHref(rawHref)
                }

            case "doubleClickLine":
                if let line = dict["line"] as? Int {
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onDoubleClickLine?(line)
                    }
                }

            case "previewUserScroll":
                if let line = dict["line"] as? Int {
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onPreviewUserScroll?(line)
                    }
                }

            case "visibleLine":
                if let line = dict["line"] as? Int {
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onVisibleLineChange?(line)
                    }
                }

            default:
                break
            }
        }

        private func handleLocalHref(_ rawHref: String) {
            let parts = rawHref.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            let rawPath = String(parts[0])
            let rawAnchor = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? String(parts[1])) : nil
            let decodedPath = rawPath.removingPercentEncoding ?? rawPath

            let resolvedURL: URL?
            if decodedPath.lowercased().hasPrefix("file://"), let u = URL(string: rawPath) ?? URL(string: decodedPath) {
                resolvedURL = u
            } else if decodedPath.hasPrefix("/") {
                resolvedURL = URL(fileURLWithPath: decodedPath)
            } else if decodedPath.hasPrefix("~/") {
                resolvedURL = URL(fileURLWithPath: (decodedPath as NSString).expandingTildeInPath)
            } else if let base = parent.baseURL, !decodedPath.isEmpty {
                resolvedURL = base.appendingPathComponent(decodedPath)
            } else {
                resolvedURL = nil
            }

            if let target = resolvedURL {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onLocalLink?(target, rawAnchor)
                }
            }
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard isFirstLoad else { return }
            isFirstLoad = false
            applyAppearance(fontSizePx: parent.fontSizePx, wideLayout: parent.wideLayout, splitMode: parent.isSplitMode, to: webView)
            if let newerRaw = pendingRawBody, newerRaw != loadedRawBody {
                loadedRawBody = newerRaw
                pendingRawBody = nil
                let prepared = MarkdownParser.inlineLocalImages(newerRaw, baseURL: parent.baseURL)
                injectBody(prepared, into: webView, keepScroll: false)
            }
            if let anchor = pendingHeadingID ?? parent.headingScrollTarget,
               parent.headingScrollToken > 0 {
                pendingHeadingID = nil
                scrollToHeading(anchor, in: webView)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isFirstLoad = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isFirstLoad = false
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.navigationType == .linkActivated,
                  let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if url.fragment != nil && (url.scheme == nil || url.scheme == "about") {
                decisionHandler(.allow)
                return
            }
            if let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" || scheme == "mailto" {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }
    }
}
