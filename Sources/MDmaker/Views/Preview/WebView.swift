import SwiftUI
import WebKit

/// Markdown 预览容器。
/// - 图片相对路径：Swift 端统一内联为 data URI（MarkdownParser.inlineLocalImages，带缓存）
/// - 内容注入：比较原始 body 判定变更；注入前后保持滚动位置（编辑时预览不跳顶）
/// - 链接：外部 http(s) 交给系统浏览器打开，预览区不被导航劫持；同页锚点放行
/// - 代码高亮：highlight.js 以用户脚本注入（bundle 内嵌，无 CDN 依赖）；无资源时静默跳过
/// - 深色模式：CSS @media (prefers-color-scheme: dark) 由 WebView 跟随系统实时生效
struct WebView: NSViewRepresentable {
    let htmlBody: String      // 仅 body 部分（Markdown -> HTML，不含 <html><head>）
    let css: String           // 独立的 CSS
    let baseURL: URL?         // 当前文件所在目录，用于内联相对路径图片
    /// 编辑器传来的滚动比例（0~1），单向同步：编辑器 -> 预览
    var scrollRatio: CGFloat = 0

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // 代码高亮脚本（bundle 内嵌）
        if let hljs = Self.highlightScript() {
            let userScript = WKUserScript(source: hljs, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            config.userContentController.addUserScript(userScript)
        }
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.underPageBackgroundColor = .clear
        webView.navigationDelegate = context.coordinator
        // 首次加载完整文档（图片已内联为 data URI）
        let prepared = MarkdownParser.inlineLocalImages(htmlBody, baseURL: baseURL)
        context.coordinator.lastRawBody = htmlBody
        context.coordinator.pendingBody = prepared
        let fullHTML = HTMLTemplate.document(withBody: prepared, css: css)
        webView.loadHTMLString(fullHTML, baseURL: nil)
        context.coordinator.isFirstLoad = true
        context.coordinator.lastScrollRatio = scrollRatio
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        let coordinator = context.coordinator

        // 页面尚未完成首次加载，存起来等 didFinish 后再注入
        if coordinator.isFirstLoad {
            coordinator.lastRawBody = htmlBody
            coordinator.pendingBody = MarkdownParser.inlineLocalImages(htmlBody, baseURL: baseURL)
            return
        }

        // 内容变化（以原始 body 为基准比较，避免与内联后的结果恒不等导致反复重注入）
        if coordinator.lastRawBody != htmlBody {
            coordinator.lastRawBody = htmlBody
            coordinator.pendingBody = MarkdownParser.inlineLocalImages(htmlBody, baseURL: baseURL)
            coordinator.injectBody(into: nsView, keepScroll: true)
        }

        // 编辑器滚动同步
        if abs(coordinator.lastScrollRatio - scrollRatio) > 0.0001 {
            coordinator.lastScrollRatio = scrollRatio
            coordinator.applyScrollRatio(scrollRatio, to: nsView)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, WKNavigationDelegate {
        /// 原始 body（变更比较基准）
        var lastRawBody: String = ""
        /// 内联图片后的 body（注入载荷）
        var pendingBody: String = ""
        var isFirstLoad = true
        var lastScrollRatio: CGFloat = 0

        /// 注入新 body；keepScroll 为 true 时替换前后保持滚动位置
        func injectBody(into webView: WKWebView, keepScroll: Bool) {
            guard let jsonData = try? JSONSerialization.data(withJSONObject: [pendingBody], options: []),
                  let jsonString = String(data: jsonData, encoding: .utf8) else {
                return
            }
            let scrollPart = keepScroll ? """
                const sy = window.scrollY;
                document.body.innerHTML = (\(jsonString))[0];
                enhance();
                window.scrollTo(0, sy);
            """ : """
                document.body.innerHTML = (\(jsonString))[0];
                enhance();
            """
            let js = """
            (function() {
                function enhance() {
                    try {
                        if (window.hljs) {
                            document.querySelectorAll('pre code:not(.hljs)').forEach(function(block) {
                                window.hljs.highlightElement(block);
                            });
                        }
                    } catch(e) { console.error('enhance failed', e); }
                }
                try {
                    \(scrollPart)
                } catch(e) {
                    console.error('预览渲染失败', e);
                }
            })();
            """
            webView.evaluateJavaScript(js) { _, _ in }
        }

        func applyScrollRatio(_ ratio: CGFloat, to webView: WKWebView) {
            let r = Double(max(min(ratio, 1), 0))
            let js = """
            (function() {
                const scrollable = Math.max(document.documentElement.scrollHeight - window.innerHeight, 0);
                window.scrollTo(0, scrollable * \(r));
            })();
            """
            webView.evaluateJavaScript(js) { _, _ in }
        }

        // MARK: WKNavigationDelegate

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if isFirstLoad {
                isFirstLoad = false
                if !pendingBody.isEmpty {
                    injectBody(into: webView, keepScroll: false)
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isFirstLoad = false // 兜底：首次加载失败也不能让预览永久停更
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isFirstLoad = false
        }

        /// 链接策略：预览区不被导航劫持。
        /// - 同页锚点（无 scheme 或 about: 文档内的 fragment）：放行
        /// - http(s)：交给系统浏览器
        /// - 其他（相对路径 .md 等）：忽略（避免预览内导航）
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard navigationAction.navigationType == .linkActivated,
                  let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if url.fragment != nil, url.scheme == nil || url.scheme == "about" {
                decisionHandler(.allow) // 同页锚点跳转
                return
            }
            if url.scheme == "http" || url.scheme == "https" {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }
    }

    /// 从 bundle 读取 highlight.js 源码（Sources/MDmaker/Resources/highlight.min.js）。
    /// SwiftPM 打包后资源位于 MDmaker_MDmaker.bundle，由 Bundle.module 访问。
    private static func highlightScript() -> String? {
        let url = Bundle.module.url(forResource: "highlight.min", withExtension: "js")
            ?? Bundle.main.url(forResource: "highlight.min", withExtension: "js")
        guard let url else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
