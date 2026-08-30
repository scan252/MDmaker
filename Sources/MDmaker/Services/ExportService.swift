import AppKit
import WebKit

/// 导出功能：HTML / PDF。
/// HTML 与 PDF 均先把本地图片内联为 data URI，生成自包含产物；
/// PDF 由离屏 WKWebView 渲染，以 didFinish + readyState 驱动，避免固定延时的截断风险。
enum ExportService {
    // MARK: - 导出 HTML

    static func exportHTML(bodyHTML: String, sourceFileURL: URL?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = (sourceFileURL?.deletingPathExtension().lastPathComponent ?? "导出") + ".html"
        panel.message = "导出为自包含 HTML（含样式与内嵌图片）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let prepared = MarkdownParser.inlineLocalImages(bodyHTML, baseURL: sourceFileURL?.deletingLastPathComponent())
            let document = HTMLTemplate.document(withBody: prepared)
            try document.write(to: url, atomically: true, encoding: .utf8)
            presentDone("已导出 HTML：\(url.lastPathComponent)")
        } catch {
            presentError("导出 HTML 失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 导出 PDF

    /// PDF 规范页面上限 200in = 14400pt；96dpi 下即 19200px
    private static let maxPDFHeightPx: CGFloat = 19200
    private static let a4WidthPx: CGFloat = 794 // A4 @96dpi

    static func exportPDF(bodyHTML: String, sourceFileURL: URL?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (sourceFileURL?.deletingPathExtension().lastPathComponent ?? "导出") + ".pdf"
        panel.message = "导出为 PDF（A4 宽度，高度按内容自适应）"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let prepared = MarkdownParser.inlineLocalImages(bodyHTML, baseURL: sourceFileURL?.deletingLastPathComponent())
        let html = HTMLTemplate.document(withBody: prepared)
        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: a4WidthPx, height: 1123), configuration: config)
        webView.navigationDelegate = ExportNavigationDelegate.shared

        // 离屏 webView 不进视图树，必须由 delegate 强持有到流程结束，
        // 否则函数返回后即被释放，didFinish 永不触发、导出静默失败
        ExportNavigationDelegate.shared.retain(webView: webView) { [weak webView] in
            guard let webView else { return }
            pollReady(webView) {
                measureAndCreate(webView: webView, url: url)
            }
        }
        webView.loadHTMLString(html, baseURL: nil)
    }

    /// 轮询 document.readyState === 'complete'（图片为 data URI，随 DOM 解码，无需单独等待）
    private static func pollReady(_ webView: WKWebView, completion: @escaping () -> Void) {
        var attempts = 0
        func check() {
            attempts += 1
            webView.evaluateJavaScript("document.readyState === 'complete'") { result, _ in
                if (result as? Bool) == true || attempts > 100 { // 上限约 20s
                    completion()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { check() }
                }
            }
        }
        check()
    }

    private static func measureAndCreate(webView: WKWebView, url: URL) {
        webView.evaluateJavaScript("document.body.scrollHeight") { result, error in
            let contentHeight = (result as? CGFloat) ?? 0
            guard error == nil, contentHeight > 0 else {
                ExportNavigationDelegate.shared.release()
                presentError("测量文档高度失败，导出已取消。")
                return
            }
            let truncated = contentHeight + 64 > maxPDFHeightPx
            let height = min(contentHeight + 64, maxPDFHeightPx)
            webView.frame = NSRect(x: 0, y: 0, width: a4WidthPx, height: height)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let pdfConfig = WKPDFConfiguration()
                pdfConfig.rect = NSRect(x: 0, y: 0, width: a4WidthPx, height: height)
                webView.createPDF(configuration: pdfConfig) { pdfResult in
                    ExportNavigationDelegate.shared.release() // 流程结束，释放离屏 webView
                    switch pdfResult {
                    case .success(let data):
                        do {
                            try data.write(to: url)
                            if truncated {
                                presentDone("已导出 PDF（内容超长，超出部分未包含）：\(url.lastPathComponent)")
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

/// 离屏 WebView 的导航回调桥（静态实例保活 delegate，并强持有 webView 至流程结束）
private final class ExportNavigationDelegate: NSObject, WKNavigationDelegate {
    static let shared = ExportNavigationDelegate()
    private var retainedWebView: WKWebView?
    private var onFinish: (() -> Void)?

    /// 强持有 webView 并挂载完成回调；流程结束调用 release() 释放
    func retain(webView: WKWebView, onFinish: @escaping () -> Void) {
        self.retainedWebView = webView
        self.onFinish = onFinish
    }

    func release() {
        onFinish = nil
        retainedWebView = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onFinish?()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        release()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        release()
    }
}
