import AppKit
import WebKit

/// 导出功能：自包含 HTML / 印刷级 PDF。
/// 修复项：
/// 1. 每次导出使用独立的 ExportSession 实例自持有生命周期，消除单例并发覆盖导致的内存泄漏与回调丢失；
/// 2. 导出 HTML 与 PDF 均注入 highlight.js 预渲染代码语法高亮（导出 HTML 提取静态着色 DOM，无需内联脚本即可离线呈现高亮）；
/// 3. 导出 PDF 强制使用浅色 Aqua 外观与打印换行样式，解决系统深色模式下导出黑底 PDF 与长代码截断问题。
enum ExportService {
    private static let maxPDFHeightPx: CGFloat = 19200
    private static let a4WidthPx: CGFloat = 794 // A4 @96dpi

    // MARK: - 导出 HTML

    static func exportHTML(bodyHTML: String, sourceFileURL: URL?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = (sourceFileURL?.deletingPathExtension().lastPathComponent ?? "导出") + ".html"
        panel.message = "导出为自包含 HTML（含样式、代码高亮与内嵌图片）"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let prepared = MarkdownParser.inlineLocalImages(bodyHTML, baseURL: sourceFileURL?.deletingLastPathComponent())

        // 若无代码块或无 highlight.js，直接同步写出静态文档
        guard prepared.contains("<pre"), let hljs = ResourceLoader.highlightScript() else {
            writeHTMLDocument(body: prepared, to: url)
            return
        }

        // 通过离屏 WebView 将代码块预着色为纯静态 `<span class="hljs-...">` 标签，产物无脚本即可带高亮
        let session = ExportSession()
        session.renderHighlightedBody(initialBody: prepared, highlightJS: hljs) { highlightedBody in
            writeHTMLDocument(body: highlightedBody ?? prepared, to: url)
        }
    }

    private static func writeHTMLDocument(body: String, to url: URL) {
        do {
            let document = HTMLTemplate.document(withBody: body)
            try document.write(to: url, atomically: true, encoding: .utf8)
            presentDone("已导出 HTML：\(url.lastPathComponent)")
        } catch {
            presentError("导出 HTML 失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 导出 PDF

    static func exportPDF(bodyHTML: String, sourceFileURL: URL?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (sourceFileURL?.deletingPathExtension().lastPathComponent ?? "导出") + ".pdf"
        panel.message = "导出为 PDF（浅色印刷排版，含代码语法高亮）"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let prepared = MarkdownParser.inlineLocalImages(bodyHTML, baseURL: sourceFileURL?.deletingLastPathComponent())
        let html = HTMLTemplate.document(withBody: prepared)

        let session = ExportSession()
        session.renderPDF(
            fullHTML: html,
            highlightJS: ResourceLoader.highlightScript(),
            width: a4WidthPx,
            maxHeight: maxPDFHeightPx
        ) { result in
            switch result {
            case .success(let (data, truncated)):
                do {
                    try data.write(to: url, options: .atomic)
                    if truncated {
                        presentDone("已导出 PDF（文档超长，超出 200 英寸上限的部分已截断）：\(url.lastPathComponent)")
                    } else {
                        presentDone("已导出 PDF：\(url.lastPathComponent)")
                    }
                } catch {
                    presentError("写入 PDF 失败：\(error.localizedDescription)")
                }
            case .failure(let error):
                presentError("生成 PDF 失败：\(error.localizedDescription)")
            }
        }
    }

    private static func presentDone(_ message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "导出完成"
            alert.informativeText = message
            alert.alertStyle = .informational
            alert.runModal()
        }
    }

    private static func presentError(_ message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "导出失败"
            alert.informativeText = message
            alert.alertStyle = .critical
            alert.runModal()
        }
    }
}

// MARK: - 独立离屏渲染会话（支持并发导出，完成即自动销毁）

private final class ExportSession: NSObject, WKNavigationDelegate {
    private static var activeSessions = Set<ExportSession>()

    private var webView: WKWebView?
    private var onLoaded: (() -> Void)?

    private func keepAlive() {
        Self.activeSessions.insert(self)
    }

    private func finishAndRelease() {
        onLoaded = nil
        webView?.navigationDelegate = nil
        webView = nil
        Self.activeSessions.remove(self)
    }

    /// 离屏执行 highlight.js 提取静态高亮后的 `#md-root` innerHTML
    func renderHighlightedBody(initialBody: String, highlightJS: String, completion: @escaping (String?) -> Void) {
        keepAlive()
        let config = WKWebViewConfiguration()
        let scriptSource = highlightJS + "\n" + """
        (function() {
            if (window.hljs) {
                document.querySelectorAll('pre code').forEach(function(el) {
                    try { window.hljs.highlightElement(el); } catch (e) {}
                });
            }
        })();
        """
        config.userContentController.addUserScript(
            WKUserScript(source: scriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        )

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        wv.navigationDelegate = self
        self.webView = wv

        self.onLoaded = { [weak self] in
            guard let self, let wv = self.webView else {
                completion(nil)
                return
            }
            wv.evaluateJavaScript("document.getElementById('md-root') ? document.getElementById('md-root').innerHTML : document.body.innerHTML") { [weak self] res, _ in
                let html = res as? String
                self?.finishAndRelease()
                completion(html)
            }
        }

        wv.loadHTMLString(HTMLTemplate.document(withBody: initialBody), baseURL: nil)
    }

    /// 离屏渲染印刷级浅色 PDF（含代码高亮与长代码自动折行）
    func renderPDF(
        fullHTML: String,
        highlightJS: String?,
        width: CGFloat,
        maxHeight: CGFloat,
        completion: @escaping (Result<(Data, Bool), Error>) -> Void
    ) {
        keepAlive()
        let config = WKWebViewConfiguration()
        let pdfEnhanceScript = (highlightJS ?? "") + "\n" + """
        (function() {
            if (window.hljs) {
                document.querySelectorAll('pre code').forEach(function(el) {
                    try { window.hljs.highlightElement(el); } catch (e) {}
                });
            }
            // PDF 导出强制长代码行软折行，防止右侧代码被硬裁切丢失
            document.querySelectorAll('pre').forEach(function(pre) {
                pre.style.whiteSpace = 'pre-wrap';
                pre.style.wordBreak = 'break-word';
                pre.style.overflowX = 'visible';
            });
        })();
        """
        config.userContentController.addUserScript(
            WKUserScript(source: pdfEnhanceScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        )

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 1123), configuration: config)
        // 强制浅色外观，防止 macOS 深色模式下导出整页黑底 PDF
        wv.appearance = NSAppearance(named: .aqua)
        wv.navigationDelegate = self
        self.webView = wv

        self.onLoaded = { [weak self] in
            guard let self, let wv = self.webView else { return }
            self.pollReady(wv) { [weak self] in
                guard let self, let wv = self.webView else { return }
                wv.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") { [weak self] result, error in
                    guard let self, let wv = self.webView else { return }
                    let contentHeight = (result as? CGFloat) ?? 0
                    guard error == nil, contentHeight > 0 else {
                        self.finishAndRelease()
                        completion(.failure(NSError(domain: "MDmaker", code: 10, userInfo: [NSLocalizedDescriptionKey: "测量文档高度失败"])))
                        return
                    }
                    let truncated = contentHeight + 48 > maxHeight
                    let height = min(max(contentHeight + 48, 400), maxHeight)
                    wv.frame = NSRect(x: 0, y: 0, width: width, height: height)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        guard let self, let wv = self.webView else { return }
                        let pdfConfig = WKPDFConfiguration()
                        pdfConfig.rect = NSRect(x: 0, y: 0, width: width, height: height)
                        wv.createPDF(configuration: pdfConfig) { [weak self] pdfResult in
                            self?.finishAndRelease()
                            switch pdfResult {
                            case .success(let data):
                                completion(.success((data, truncated)))
                            case .failure(let err):
                                completion(.failure(err))
                            }
                        }
                    }
                }
            }
        }

        wv.loadHTMLString(fullHTML, baseURL: nil)
    }

    private func pollReady(_ webView: WKWebView, completion: @escaping () -> Void) {
        var attempts = 0
        func check() {
            attempts += 1
            webView.evaluateJavaScript("document.readyState === 'complete'") { result, _ in
                if (result as? Bool) == true || attempts > 80 {
                    completion()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { check() }
                }
            }
        }
        check()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onLoaded?()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishAndRelease()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishAndRelease()
    }
}
