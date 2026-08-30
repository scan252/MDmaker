import Foundation
import cmark_gfm

/// Markdown -> HTML 渲染器，基于 cmark-gfm（GitHub 官方 CommonMark + GFM 扩展实现）。
/// 支持 GFM 全量语法：表格、删除线、任务列表、自动链接（tagfilter 过滤危险标签）。
/// 返回 body 片段 HTML（不含 <html><head>），完整文档由 WebView/HTMLTemplate 负责包装。
enum MarkdownParser {
    /// 需要启用的 GFM 扩展。tagfilter 过滤 <script>/<iframe>/<style> 等危险原始标签
    private static let extensionNames = ["table", "strikethrough", "autolink", "tasklist", "tagfilter"]
    /// 解析与渲染选项：unsafe 保留常规内嵌 HTML（本地笔记特性），危险标签由 tagfilter 拦截
    private static let options: Int32 = CMARK_OPT_UNSAFE

    /// cmark-gfm 核心扩展只需注册一次
    private static let ensureRegistered: Void = {
        cmark_gfm_core_extensions_ensure_registered()
    }()

    /// 内嵌 fork 的 tasklist 渲染不输出 class（上游 GitHub 服务端行为），
    /// 在此补齐 CSS 依赖的 task-list-item / done 标记
    private static func decorateTaskItems(_ html: String) -> String {
        html.replacingOccurrences(
            of: "<li><input type=\"checkbox\" checked=\"\" disabled=\"\" />",
            with: "<li class=\"task-list-item done\"><input type=\"checkbox\" checked=\"\" disabled=\"\" />"
        ).replacingOccurrences(
            of: "<li><input type=\"checkbox\" disabled=\"\" />",
            with: "<li class=\"task-list-item\"><input type=\"checkbox\" disabled=\"\" />"
        )
    }

    /// 目的地含空格的图片/链接宽容解析（Typora/Obsidian 行为）。
    /// CommonMark 规范不允许目的地址含未转义空格，cmark 会按原文处理——
    /// 而 macOS 截图默认命名带空格，这里在解析前为含空格的目的地补 `<>` 包裹。
    /// 跳过围栏代码块与含行内反引号的行，避免改写代码示例。
    private static let destinationRegex = try! NSRegularExpression(pattern: "(!?\\[[^\\]]*\\]\\()([^)<>]+)(\\))")

    static func tolerateSpacesInDestinations(_ markdown: String) -> String {
        var inFence = false
        var lines: [String] = []
        lines.reserveCapacity(markdown.utf8.count / 32 + 1)
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                lines.append(line)
                continue
            }
            if inFence || line.contains("`") {
                lines.append(line)
                continue
            }
            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            var result = line
            for m in destinationRegex.matches(in: line, range: fullRange).reversed() {
                guard m.range(at: 2).location != NSNotFound else { continue }
                let dest = nsLine.substring(with: m.range(at: 2))
                guard dest.contains(" ") else { continue }
                result = (result as NSString).replacingCharacters(in: m.range(at: 2), with: "<\(dest)>")
            }
            lines.append(result)
        }
        return lines.joined(separator: "\n")
    }

    static func renderBody(_ markdown: String) -> String {
        _ = ensureRegistered
        let markdown = tolerateSpacesInDestinations(markdown)

        guard let parser = cmark_parser_new(options) else {
            return fallback(markdown)
        }
        defer { cmark_parser_free(parser) }

        // 挂载 GFM 扩展
        let extensions = extensionNames.compactMap { cmark_find_syntax_extension($0) }
        for ext in extensions {
            _ = cmark_parser_attach_syntax_extension(parser, ext)
        }

        // 送入完整 UTF-8 字节。不用 strlen：文档含 NUL 字节时 strlen 会提前截断
        let byteCount = markdown.utf8.count
        if byteCount > 0 {
            markdown.withCString { cstr in
                cmark_parser_feed(parser, cstr, byteCount)
            }
        }
        guard let doc = cmark_parser_finish(parser) else {
            return fallback(markdown)
        }
        defer { cmark_node_free(doc) }

        // 渲染 HTML：任务列表 checkbox 等由渲染端扩展生成，需以链表传入
        let mem = cmark_get_default_mem_allocator()
        var list: UnsafeMutablePointer<cmark_llist>?
        for ext in extensions {
            list = cmark_llist_append(mem, list, UnsafeMutableRawPointer(ext))
        }
        defer { if let list { cmark_llist_free(mem, list) } }

        guard let cString = cmark_render_html(doc, options, list) else {
            return fallback(markdown)
        }
        defer { free(cString) }
        return decorateTaskItems(String(cString: cString))
    }

    /// 渲染失败时降级为转义纯文本，保证预览不空白
    private static func fallback(_ markdown: String) -> String {
        var escaped = markdown
        escaped = escaped.replacingOccurrences(of: "&", with: "&amp;")
        escaped = escaped.replacingOccurrences(of: "<", with: "&lt;")
        escaped = escaped.replacingOccurrences(of: ">", with: "&gt;")
        return "<pre>\(escaped)</pre>"
    }

    // MARK: - 本地图片内联（预览与导出共用）

    /// 图片 data URI 缓存：文件绝对路径 -> data URI。
    /// WKWebView 的 loadHTMLString 无法可靠加载 file:// 相对资源，统一内联解决。
    private static let imageCache = NSCache<NSString, NSString>()

    /// 把 HTML 内的本地图片 <img> 换成 data URI，返回自包含 HTML。
    /// 相对路径基于 baseURL 解析；远程图片跳过。
    static func inlineLocalImages(_ html: String, baseURL: URL?) -> String {
        guard let baseURL else { return html }
        let pattern = "(<img[^>]*?\\bsrc=\")([^\"]+)(\")"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return html }
        let nsHTML = html as NSString
        var result = html
        // 从后往前替换，避免偏移失效
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)).reversed()
        for m in matches {
            guard m.range(at: 2).location != NSNotFound else { continue }
            let src = nsHTML.substring(with: m.range(at: 2))
            if src.hasPrefix("http://") || src.hasPrefix("https://") || src.hasPrefix("data:") { continue }
            guard let dataURI = imageDataURI(for: src, baseURL: baseURL) else { continue }
            result = (result as NSString).replacingCharacters(in: m.range(at: 2), with: dataURI)
        }
        return result
    }

    /// 相对/绝对路径图片 -> data URI；读取失败返回 nil（保留原 src）。
    /// cmark 输出的 src 是百分号编码（空格/中文等），需先解码再定位文件。
    private static func imageDataURI(for src: String, baseURL: URL) -> String? {
        let decoded = src.removingPercentEncoding ?? src
        if decoded.hasPrefix("http://") || decoded.hasPrefix("https://") || decoded.hasPrefix("data:") {
            return nil
        }
        let fileURL: URL
        if decoded.hasPrefix("/") {
            fileURL = URL(fileURLWithPath: decoded)
        } else if URL(string: decoded)?.scheme != nil {
            return nil // file:// 之外的其他 scheme 不处理
        } else {
            fileURL = baseURL.appendingPathComponent(decoded)
        }
        let path = fileURL.standardizedFileURL.path
        if let cached = imageCache.object(forKey: path as NSString) {
            return cached as String
        }
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return nil }
        let mime: String
        switch fileURL.pathExtension.lowercased() {
        case "png": mime = "image/png"
        case "jpg", "jpeg": mime = "image/jpeg"
        case "gif": mime = "image/gif"
        case "webp": mime = "image/webp"
        case "svg": mime = "image/svg+xml"
        case "bmp": mime = "image/bmp"
        default: return nil
        }
        let encoded = data.base64EncodedString()
        imageCache.totalCostLimit = 64 * 1024 * 1024
        imageCache.setObject("data:\(mime);base64,\(encoded)" as NSString, forKey: path as NSString, cost: data.count)
        return "data:\(mime);base64,\(encoded)"
    }
}
