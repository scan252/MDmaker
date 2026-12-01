import Foundation
import AppKit
import cmark_gfm

/// Markdown -> HTML 渲染与文档结构解析器，基于内嵌 cmark-gfm。
/// 支持：
/// - GFM 表格、双波浪线删除线（避免 `10~20` 范围波浪号误触发删除线）、任务列表、自动链接、脚注、tagfilter 安全过滤
/// - YAML Frontmatter 元数据识别与卡片渲染
/// - GitHub 风格提示块（`> [!NOTE]` / `TIP` / `IMPORTANT` / `WARNING` / `CAUTION`）
/// - 标题自动生成 GitHub 兼容锚点 `id` + 基于 AST 提取精准文档大纲（TOC）
/// - 宽松/紧凑任务列表渲染与源码双向勾选回写
/// - 含空格/括号/标题的图片与链接宽容解析（严格遵守围栏代码块与行内代码边界）
/// - 本地图片 Data URI 内联（基于路径 + mtime + 文件大小缓存，同名图片更新即时生效）
enum MarkdownParser {
    /// 启用的 GFM 扩展。tagfilter 过滤 <script>/<iframe>/<style> 等危险原始标签
    private static let extensionNames = ["table", "strikethrough", "autolink", "tasklist", "tagfilter"]

    /// 解析与渲染选项：
    /// - UNSAFE: 保留常规内嵌 HTML（危险标签由 tagfilter 拦截）
    /// - SOURCEPOS: 输出 data-sourcepos 供精准标题锚点绑定与行级滚动定位
    /// - FOOTNOTES: 支持 [^1] 脚注语法
    /// - STRIKETHROUGH_DOUBLE_TILDE: 仅 `~~text~~` 识别为删除线，防止中文/数字区间 `10~20，30~40` 被误划删除线
    /// - VALIDATE_UTF8: 非法字节序列安全兜底
    private static let options: Int32 =
        CMARK_OPT_UNSAFE
        | CMARK_OPT_SOURCEPOS
        | CMARK_OPT_FOOTNOTES
        | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE
        | CMARK_OPT_VALIDATE_UTF8

    /// cmark-gfm 核心扩展只需注册一次
    private static let ensureRegistered: Void = {
        cmark_gfm_core_extensions_ensure_registered()
    }()

    /// 保护 cmark-gfm 内部全局静态表（如 inlines.c 中的 SPECIAL_CHARS）：
    /// cmark_parser_free 会重置全局 SPECIAL_CHARS['~']，多线程并发调用会导致删除线/自动链接随机失效甚至内存竞争
    private static let cmarkLock = NSLock()

    // MARK: - 主渲染入口

    static func renderBody(_ markdown: String) -> String {
        render(markdown).interactiveBodyHTML
    }

    static func render(_ markdown: String) -> RenderedDocument {
        _ = ensureRegistered

        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let wordCount = countWordsAndCJK(in: normalized)
        let readingMinutes = wordCount == 0 ? 0 : max(1, Int(ceil(Double(wordCount) / 350.0)))

        // 1. 提取头部 YAML Frontmatter（若存在）
        let frontmatterHTML: String
        let bodyMarkdown: String
        let lineOffset: Int
        if let fm = extractFrontmatter(normalized) {
            frontmatterHTML = renderFrontmatterHTML(fm.entries)
            bodyMarkdown = fm.body
            lineOffset = fm.lineOffset
        } else {
            frontmatterHTML = ""
            bodyMarkdown = normalized
            lineOffset = 0
        }

        // 2. 宽容处理链接/图片地址中的空格与括号
        let preparedMarkdown = tolerateSpacesInDestinations(bodyMarkdown)

        cmarkLock.lock()
        defer { cmarkLock.unlock() }

        guard let parser = cmark_parser_new(options) else {
            let fb = frontmatterHTML + fallback(bodyMarkdown)
            return RenderedDocument(
                interactiveBodyHTML: fb,
                staticBodyHTML: fb,
                headings: [],
                wordCount: wordCount,
                estimatedReadingMinutes: readingMinutes
            )
        }
        defer { cmark_parser_free(parser) }

        let extensions = extensionNames.compactMap { cmark_find_syntax_extension($0) }
        for ext in extensions {
            _ = cmark_parser_attach_syntax_extension(parser, ext)
        }

        let byteCount = preparedMarkdown.utf8.count
        if byteCount > 0 {
            preparedMarkdown.withCString { cstr in
                cmark_parser_feed(parser, cstr, byteCount)
            }
        }

        guard let doc = cmark_parser_finish(parser) else {
            let fb = frontmatterHTML + fallback(bodyMarkdown)
            return RenderedDocument(
                interactiveBodyHTML: fb,
                staticBodyHTML: fb,
                headings: [],
                wordCount: wordCount,
                estimatedReadingMinutes: readingMinutes
            )
        }
        defer { cmark_node_free(doc) }

        // 3. 从 AST 精准提取标题大纲（不受代码块内 `# 注释` 干扰）
        let rawHeadings = extractHeadings(from: doc, lineOffset: lineOffset)

        // 4. 渲染基础 HTML
        let mem = cmark_get_default_mem_allocator()
        var list: UnsafeMutablePointer<cmark_llist>?
        for ext in extensions {
            list = cmark_llist_append(mem, list, UnsafeMutableRawPointer(ext))
        }
        defer { if let list { cmark_llist_free(mem, list) } }

        guard let cString = cmark_render_html(doc, options, list) else {
            let fb = frontmatterHTML + fallback(bodyMarkdown)
            return RenderedDocument(
                interactiveBodyHTML: fb,
                staticBodyHTML: fb,
                headings: rawHeadings.map(\.item),
                wordCount: wordCount,
                estimatedReadingMinutes: readingMinutes
            )
        }
        defer { free(cString) }

        var baseHTML = String(cString: cString)
        // 修正 data-sourcepos 行号偏移（加回 Frontmatter 占用的行数）并注入标题 id
        baseHTML = applySourceLineOffsetAndHeadingIDs(baseHTML, rawHeadings: rawHeadings, lineOffset: lineOffset)
        // GitHub 风格 Alerts 转换 (> [!NOTE] 等)
        baseHTML = decorateGitHubAlerts(baseHTML)

        let interactiveHTML = frontmatterHTML + decorateTaskItems(baseHTML, interactive: true)
        let staticHTML = frontmatterHTML + decorateTaskItems(baseHTML, interactive: false)

        return RenderedDocument(
            interactiveBodyHTML: interactiveHTML,
            staticBodyHTML: staticHTML,
            headings: rawHeadings.map(\.item),
            wordCount: wordCount,
            estimatedReadingMinutes: readingMinutes
        )
    }

    // MARK: - AST 标题大纲与 GitHub Slug 生成

    private struct RawHeading {
        let astStartLine: Int
        let item: HeadingItem
    }

    private static func extractHeadings(from doc: UnsafeMutablePointer<cmark_node>, lineOffset: Int) -> [RawHeading] {
        guard let iter = cmark_iter_new(doc) else { return [] }
        defer { cmark_iter_free(iter) }

        var seenSlugs: [String: Int] = [:]
        var results: [RawHeading] = []

        while true {
            let event = cmark_iter_next(iter)
            if event == CMARK_EVENT_DONE { break }
            guard event == CMARK_EVENT_ENTER,
                  let node = cmark_iter_get_node(iter),
                  cmark_node_get_type(node) == CMARK_NODE_HEADING else {
                continue
            }

            let level = Int(cmark_node_get_heading_level(node))
            let astLine = Int(cmark_node_get_start_line(node))
            let plainText = extractPlainText(from: node)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !plainText.isEmpty else { continue }

            let slug = makeSlug(plainText, seen: &seenSlugs)
            let heading = HeadingItem(
                id: slug,
                level: max(1, min(6, level)),
                title: plainText,
                sourceLine: max(1, astLine + lineOffset)
            )
            results.append(RawHeading(astStartLine: astLine, item: heading))
        }
        return results
    }

    /// 递归提取节点内的可见文本（含行内代码与强调，忽略 HTML 标签）
    private static func extractPlainText(from rootNode: UnsafeMutablePointer<cmark_node>) -> String {
        guard let iter = cmark_iter_new(rootNode) else { return "" }
        defer { cmark_iter_free(iter) }

        var parts: [String] = []
        while true {
            let event = cmark_iter_next(iter)
            if event == CMARK_EVENT_DONE { break }
            guard event == CMARK_EVENT_ENTER,
                  let node = cmark_iter_get_node(iter) else { continue }
            let type = cmark_node_get_type(node)
            switch type {
            case CMARK_NODE_TEXT, CMARK_NODE_CODE:
                if let lit = cmark_node_get_literal(node) {
                    parts.append(String(cString: lit))
                }
            case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK:
                parts.append(" ")
            default:
                break
            }
        }
        return parts.joined()
    }

    /// 生成与 GitHub 锚点规则兼容的唯一 slug（支持中英文混合与重复标题编号）
    static func makeSlug(_ text: String, seen: inout [String: Int]) -> String {
        var cleaned = ""
        cleaned.reserveCapacity(text.count)
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
                cleaned.unicodeScalars.append(scalar)
            } else if scalar == "_" || scalar == "-" {
                cleaned.unicodeScalars.append(scalar)
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                cleaned.append("-")
            }
        }
        let base = cleaned.isEmpty ? "section" : cleaned
        if let count = seen[base] {
            let next = count + 1
            seen[base] = next
            return "\(base)-\(next)"
        } else {
            seen[base] = 0
            return base
        }
    }

    private static let sourceposAttrRegex = try! NSRegularExpression(
        pattern: "(<(?:h[1-6]|p|ul|ol|li|pre|blockquote|table|div|hr)\\b[^>]*?)data-sourcepos=\"(\\d+):(\\d+)-(\\d+):(\\d+)\""
    )

    /// 为块元素注入真实行号 `data-line`，并为 AST 标题节点精确写入 `id` 属性
    private static func applySourceLineOffsetAndHeadingIDs(
        _ html: String,
        rawHeadings: [RawHeading],
        lineOffset: Int
    ) -> String {
        var headingsByLine: [Int: [HeadingItem]] = [:]
        for rh in rawHeadings {
            headingsByLine[rh.astStartLine, default: []].append(rh.item)
        }

        let nsHTML = html as NSString
        let matches = sourceposAttrRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        guard !matches.isEmpty else { return html }

        // 正向扫描消费同行的多个标题（极端单行场景保序），收集替换指令后逆序写回
        struct Replacement {
            let range: NSRange
            let text: String
        }
        var replacements: [Replacement] = []
        replacements.reserveCapacity(matches.count)

        for m in matches {
            let prefix = nsHTML.substring(with: m.range(at: 1))
            let startLine = Int(nsHTML.substring(with: m.range(at: 2))) ?? 1
            let startCol = nsHTML.substring(with: m.range(at: 3))
            let endLine = (Int(nsHTML.substring(with: m.range(at: 4))) ?? startLine) + lineOffset
            let endCol = nsHTML.substring(with: m.range(at: 5))
            let realStartLine = startLine + lineOffset

            var extraAttr = "data-line=\"\(realStartLine)\" data-sourcepos=\"\(realStartLine):\(startCol)-\(endLine):\(endCol)\""
            if prefix.range(of: "^<h[1-6]\\b", options: .regularExpression) != nil,
               !(prefix.contains(" id=\"")),
               var bucket = headingsByLine[startLine], !bucket.isEmpty {
                let heading = bucket.removeFirst()
                headingsByLine[startLine] = bucket
                let escapedID = escapeHTMLAttribute(heading.id)
                extraAttr = "id=\"\(escapedID)\" " + extraAttr
            }
            replacements.append(Replacement(range: m.range, text: prefix + extraAttr))
        }

        let mutable = NSMutableString(string: html)
        for rep in replacements.reversed() {
            mutable.replaceCharacters(in: rep.range, with: rep.text)
        }
        return mutable as String
    }

    // MARK: - YAML Frontmatter 识别与渲染

    /// 提取文档首部合法的 YAML Frontmatter（防误判：必须包含至少一个 `key: value` 对，避免首行 `<hr>` 分割线被误吞）
    static func extractFrontmatter(_ normalizedMarkdown: String) -> (entries: [(key: String, value: String)], body: String, lineOffset: Int)? {
        guard normalizedMarkdown.hasPrefix("---\n") || normalizedMarkdown.hasPrefix("--- \n") else {
            return nil
        }
        let lines = normalizedMarkdown.components(separatedBy: "\n")
        guard lines.count >= 3,
              lines[0].trimmingCharacters(in: .whitespaces) == "---" else {
            return nil
        }

        var closingIndex: Int?
        let maxScan = min(lines.count - 1, 80)
        for idx in 1...maxScan {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = idx
                break
            }
        }
        guard let endIdx = closingIndex, endIdx >= 2 else { return nil }

        let yamlLines = Array(lines[1..<endIdx])
        var entries: [(key: String, value: String)] = []
        var currentKey: String?
        var currentListItems: [String] = []

        func flushListIfNeeded() {
            if let key = currentKey, !currentListItems.isEmpty {
                entries.append((key: key, value: currentListItems.joined(separator: ", ")))
            }
            currentKey = nil
            currentListItems = []
        }

        for rawLine in yamlLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            // 缩进列表项 `- item`
            if (rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t")) && trimmed.hasPrefix("- ") {
                if currentKey != nil {
                    let val = cleanYAMLValue(String(trimmed.dropFirst(2)))
                    if !val.isEmpty { currentListItems.append(val) }
                    continue
                }
            }

            guard let colonIdx = rawLine.firstIndex(of: ":") else {
                // 出现既不是注释也不是列表也不是 key: value 的普通文本段落，判定不是合法 Frontmatter
                return nil
            }
            flushListIfNeeded()

            let key = rawLine[..<colonIdx].trimmingCharacters(in: .whitespaces)
            // YAML key 不应含空格开头或过长句子
            guard !key.isEmpty, key.count <= 48, !rawLine.hasPrefix(" ") else {
                return nil
            }
            let rawVal = rawLine[rawLine.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
            if rawVal.isEmpty {
                currentKey = key
            } else {
                entries.append((key: key, value: cleanYAMLValue(rawVal)))
            }
        }
        flushListIfNeeded()

        guard !entries.isEmpty else { return nil }

        let remainingLines = Array(lines[(endIdx + 1)...])
        let body = remainingLines.joined(separator: "\n")
        return (entries: entries, body: body, lineOffset: endIdx + 1)
    }

    private static func cleanYAMLValue(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if (s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2)
            || (s.hasPrefix("'") && s.hasSuffix("'") && s.count >= 2) {
            s = String(s.dropFirst().dropLast())
        } else if s.hasPrefix("[") && s.hasSuffix("]") && s.count >= 2 {
            let inner = s.dropFirst().dropLast()
            s = inner.split(separator: ",")
                .map { cleanYAMLValue(String($0)) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
        }
        return s
    }

    private static func renderFrontmatterHTML(_ entries: [(key: String, value: String)]) -> String {
        var rows = ""
        for entry in entries {
            let k = escapeHTML(entry.key)
            let v = escapeHTML(entry.value)
            rows += "<div class=\"fm-row\"><span class=\"fm-key\">\(k)</span><span class=\"fm-val\">\(v)</span></div>"
        }
        return "<section class=\"frontmatter-card\" data-line=\"1\">\(rows)</section>\n"
    }

    // MARK: - 任务列表装饰与交互式回写

    private static let taskCheckboxRegex = try! NSRegularExpression(
        pattern: "(<li\\b[^>]*>)(\\s*(?:<p\\b[^>]*>\\s*)?)(<input type=\"checkbox\" (checked=\"\" )?disabled=\"\" />)"
    )

    /// 装饰紧凑与宽松任务列表：
    /// - 兼容 `<li><input...>` 与 `<li>\n<p><input...>` 两种 CommonMark 形态
    /// - `interactive == true` 时启用点击勾选并注入 `data-task-index`
    static func decorateTaskItems(_ html: String, interactive: Bool) -> String {
        let nsHTML = html as NSString
        let matches = taskCheckboxRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        guard !matches.isEmpty else { return html }

        struct Replacement {
            let range: NSRange
            let text: String
        }
        var replacements: [Replacement] = []
        replacements.reserveCapacity(matches.count)

        for (index, m) in matches.enumerated() {
            let liOpen = nsHTML.substring(with: m.range(at: 1))
            let middle = nsHTML.substring(with: m.range(at: 2))
            let isChecked = m.range(at: 4).location != NSNotFound

            let classes = isChecked ? "task-list-item done" : "task-list-item"
            let updatedLi: String
            if liOpen.contains("class=\"") {
                updatedLi = liOpen.replacingOccurrences(of: "class=\"", with: "class=\"\(classes) ")
            } else {
                updatedLi = String(liOpen.dropLast()) + " class=\"\(classes)\">"
            }

            let inputHTML: String
            if interactive {
                let checkedAttr = isChecked ? "checked " : ""
                inputHTML = "<input type=\"checkbox\" class=\"md-task-checkbox\" data-task-index=\"\(index)\" \(checkedAttr)/>"
            } else {
                let checkedAttr = isChecked ? "checked=\"\" " : ""
                inputHTML = "<input type=\"checkbox\" \(checkedAttr)disabled=\"\" />"
            }

            replacements.append(Replacement(range: m.range, text: updatedLi + middle + inputHTML))
        }

        let mutable = NSMutableString(string: html)
        for rep in replacements.reversed() {
            mutable.replaceCharacters(in: rep.range, with: rep.text)
        }
        return mutable as String
    }

    private static let sourceTaskLineRegex = try! NSRegularExpression(
        pattern: "^((?:\\s*>)*\\s*(?:[-*+]|\\d+[.)])\\s+\\[)([ xX])(\\])(?=\\s|$)"
    )

    /// 在原始 Markdown 中切换第 `targetIndex` 个任务列表项的勾选状态（跳过 Frontmatter 与围栏代码块）
    static func toggleTaskItem(in markdown: String, at targetIndex: Int) -> String? {
        guard targetIndex >= 0 else { return nil }
        let usesCRLF = markdown.contains("\r\n")
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")

        let startLineIndex: Int
        if let fm = extractFrontmatter(normalized) {
            startLineIndex = fm.lineOffset
        } else {
            startLineIndex = 0
        }

        var activeFence: FenceState?
        var currentTaskIndex = 0

        for i in startLineIndex..<lines.count {
            let line = lines[i]
            // 剥离前导 blockquote `>` 后再识别代码块围栏
            let unquoted = stripLeadingBlockquoteMarkers(line)
            if updateFenceState(&activeFence, withLine: unquoted) {
                continue
            }
            if activeFence != nil {
                continue
            }

            let nsLine = line as NSString
            if let m = sourceTaskLineRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) {
                if currentTaskIndex == targetIndex {
                    let currentState = nsLine.substring(with: m.range(at: 2))
                    let newState = (currentState == " ") ? "x" : " "
                    let updated = nsLine.replacingCharacters(in: m.range(at: 2), with: newState)
                    lines[i] = updated
                    let separator = usesCRLF ? "\r\n" : "\n"
                    return lines.joined(separator: separator)
                }
                currentTaskIndex += 1
            }
        }
        return nil
    }

    // MARK: - GitHub Alerts (> [!NOTE] 等)

    private static let githubAlertRegex = try! NSRegularExpression(
        pattern: "(<blockquote\\b[^>]*>)\\s*<p\\b([^>]*)>\\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\\](?:[ \\t]*\\n([\\s\\S]*?)|[ \\t]*)</p>([\\s\\S]*?)</blockquote>"
    )

    private static func decorateGitHubAlerts(_ html: String) -> String {
        let nsHTML = html as NSString
        let matches = githubAlertRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        guard !matches.isEmpty else { return html }

        let titles: [String: String] = [
            "NOTE": "说明",
            "TIP": "提示",
            "IMPORTANT": "重要",
            "WARNING": "注意",
            "CAUTION": "警告"
        ]

        let mutable = NSMutableString(string: html)
        for m in matches.reversed() {
            let bqOpen = nsHTML.substring(with: m.range(at: 1))
            let pAttrs = nsHTML.substring(with: m.range(at: 2))
            let kind = nsHTML.substring(with: m.range(at: 3))
            let inlineRest = m.range(at: 4).location != NSNotFound ? nsHTML.substring(with: m.range(at: 4)) : ""
            let trailingBlocks = nsHTML.substring(with: m.range(at: 5))

            let lower = kind.lowercased()
            let label = titles[kind] ?? kind
            // 保留 data-line 等属性以便大纲/同步定位
            var divAttrs = ""
            if let lineRange = bqOpen.range(of: "data-line=\"\\d+\"", options: .regularExpression) {
                divAttrs = " " + String(bqOpen[lineRange])
            }
            var bodyContent = ""
            if !inlineRest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                bodyContent += "<p\(pAttrs)>\(inlineRest)</p>"
            }
            bodyContent += trailingBlocks

            let replacement = """
            <div class="markdown-alert markdown-alert-\(lower)"\(divAttrs)><p class="markdown-alert-title">\(alertIconSVG(for: kind))<span>\(label)</span></p>\(bodyContent)</div>
            """
            mutable.replaceCharacters(in: m.range, with: replacement)
        }
        return mutable as String
    }

    private static func alertIconSVG(for kind: String) -> String {
        switch kind {
        case "TIP":
            return "<svg class=\"alert-icon\" viewBox=\"0 0 16 16\" width=\"16\" height=\"16\" aria-hidden=\"true\"><path fill=\"currentColor\" d=\"M8 1.5c-2.363 0-4 1.69-4 3.75 0 .984.424 1.625.984 2.304l.214.253c.223.264.47.556.673.848.284.411.537.896.621 1.49a.75.75 0 0 1-1.484.211c-.04-.282-.163-.547-.37-.847a8.456 8.456 0 0 0-.542-.68c-.084-.1-.173-.205-.268-.32C3.201 7.75 2.5 6.766 2.5 5.25 2.5 2.31 4.863 0 8 0s5.5 2.31 5.5 5.25c0 1.516-.701 2.5-1.328 3.259-.095.115-.184.22-.268.319-.207.245-.383.453-.541.681-.208.3-.33.565-.37.847a.751.751 0 0 1-1.485-.212c.084-.593.337-1.078.621-1.489.203-.292.45-.584.673-.848.075-.088.147-.173.213-.253.561-.679.985-1.32.985-2.304 0-2.06-1.637-3.75-4-3.75ZM5.75 12h4.5a.75.75 0 0 1 0 1.5h-4.5a.75.75 0 0 1 0-1.5ZM6 15.25a.75.75 0 0 1 .75-.75h2.5a.75.75 0 0 1 0 1.5h-2.5a.75.75 0 0 1-.75-.75Z\"></path></svg>"
        case "IMPORTANT":
            return "<svg class=\"alert-icon\" viewBox=\"0 0 16 16\" width=\"16\" height=\"16\" aria-hidden=\"true\"><path fill=\"currentColor\" d=\"M0 1.75C0 .784.784 0 1.75 0h12.5C15.216 0 16 .784 16 1.75v9.5A1.75 1.75 0 0 1 14.25 13H8.06l-2.573 2.573A1.458 1.458 0 0 1 3 14.543V13H1.75A1.75 1.75 0 0 1 0 11.25Zm1.75-.25a.25.25 0 0 0-.25.25v9.5c0 .138.112.25.25.25h2a.75.75 0 0 1 .75.75v2.19l2.72-2.72a.749.749 0 0 1 .53-.22h6.5a.25.25 0 0 0 .25-.25v-9.5a.25.25 0 0 0-.25-.25Zm7 2.25v2.5a.75.75 0 0 1-1.5 0v-2.5a.75.75 0 0 1 1.5 0ZM9 9a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z\"></path></svg>"
        case "WARNING":
            return "<svg class=\"alert-icon\" viewBox=\"0 0 16 16\" width=\"16\" height=\"16\" aria-hidden=\"true\"><path fill=\"currentColor\" d=\"M6.457 1.047c.659-1.234 2.427-1.234 3.086 0l6.082 11.378A1.75 1.75 0 0 1 14.082 15H1.918a1.75 1.75 0 0 1-1.543-2.575Zm1.763.707a.25.25 0 0 0-.44 0L1.698 13.132a.25.25 0 0 0 .22.368h12.164a.25.25 0 0 0 .22-.368Zm.53 3.996v2.5a.75.75 0 0 1-1.5 0v-2.5a.75.75 0 0 1 1.5 0ZM9 11a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z\"></path></svg>"
        case "CAUTION":
            return "<svg class=\"alert-icon\" viewBox=\"0 0 16 16\" width=\"16\" height=\"16\" aria-hidden=\"true\"><path fill=\"currentColor\" d=\"M4.47.22A.749.749 0 0 1 5 0h6c.199 0 .389.079.53.22l4.25 4.25c.141.14.22.331.22.53v6a.749.749 0 0 1-.22.53l-4.25 4.25A.749.749 0 0 1 11 16H5a.749.749 0 0 1-.53-.22L.22 11.53A.749.749 0 0 1 0 11V5c0-.199.079-.389.22-.53Zm.84 1.28L1.5 5.31v5.38l3.81 3.81h5.38l3.81-3.81V5.31L10.69 1.5ZM8 4a.75.75 0 0 1 .75.75v3.5a.75.75 0 0 1-1.5 0v-3.5A.75.75 0 0 1 8 4Zm0 8a1 1 0 1 1 0-2 1 1 0 0 1 0 2Z\"></path></svg>"
        default: // NOTE
            return "<svg class=\"alert-icon\" viewBox=\"0 0 16 16\" width=\"16\" height=\"16\" aria-hidden=\"true\"><path fill=\"currentColor\" d=\"M0 8a8 8 0 1 1 16 0A8 8 0 0 1 0 8Zm8-6.5a6.5 6.5 0 1 0 0 13 6.5 6.5 0 0 0 0-13ZM6.5 7.75A.75.75 0 0 1 7.25 7h1a.75.75 0 0 1 .75.75v2.75h.25a.75.75 0 0 1 0 1.5h-2a.75.75 0 0 1 0-1.5h.25v-2h-.25a.75.75 0 0 1-.75-.75ZM8 6a1 1 0 1 1 0-2 1 1 0 0 1 0 2Z\"></path></svg>"
        }
    }

    // MARK: - 链接/图片目的地址宽容解析（支持空格、圆括号与引号标题，严守代码边界）

    struct FenceState {
        let char: Character
        let length: Int
    }

    /// 识别并更新围栏代码块状态；若当前行本身是围栏开/闭行则返回 true
    static func updateFenceState(_ activeFence: inout FenceState?, withLine line: String) -> Bool {
        let trimmedLead = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let first = trimmedLead.first, first == "`" || first == "~" else {
            return false
        }
        var count = 0
        for ch in trimmedLead {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return false }
        let rest = trimmedLead.dropFirst(count)

        if let current = activeFence {
            // 闭合围栏必须是同种字符、长度不小于开围栏，且后续只有空白
            if first == current.char && count >= current.length && rest.allSatisfy({ $0 == " " || $0 == "\t" }) {
                activeFence = nil
                return true
            }
            return false
        } else {
            // CommonMark 规范：反引号围栏的 info string 不能包含反引号（否则是单行行内代码如 ```foo```）
            if first == "`" && rest.contains("`") {
                return false
            }
            activeFence = FenceState(char: first, length: count)
            return true
        }
    }

    private static func stripLeadingBlockquoteMarkers(_ line: String) -> String {
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == " " || ch == "\t" || ch == ">" {
                idx = line.index(after: idx)
            } else {
                break
            }
        }
        return String(line[idx...])
    }

    static func tolerateSpacesInDestinations(_ markdown: String) -> String {
        var activeFence: FenceState?
        let rawLines = markdown.components(separatedBy: "\n")
        var resultLines: [String] = []
        resultLines.reserveCapacity(rawLines.count)

        for line in rawLines {
            let unquoted = stripLeadingBlockquoteMarkers(line)
            if updateFenceState(&activeFence, withLine: unquoted) {
                resultLines.append(line)
                continue
            }
            if activeFence != nil {
                resultLines.append(line)
                continue
            }
            resultLines.append(rewriteDestinationsInLine(line))
        }
        return resultLines.joined(separator: "\n")
    }

    /// 单行字符级扫描：跳过行内反引号代码跨度，为含空格（且可含圆括号与引号标题）的链接/图片地址补 `<>`
    private static func rewriteDestinationsInLine(_ line: String) -> String {
        guard line.contains("](") else { return line }
        let chars = Array(line)
        let n = chars.count
        var out = String()
        out.reserveCapacity(line.count + 8)
        var i = 0

        while i < n {
            let ch = chars[i]

            // 转义字符原样跳过
            if ch == "\\" && i + 1 < n {
                out.append(ch)
                out.append(chars[i + 1])
                i += 2
                continue
            }

            // 行内代码跨度 `...` / ``...`` 原样保护
            if ch == "`" {
                var tickCount = 0
                while i + tickCount < n && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                for _ in 0..<tickCount { out.append("`") }
                i += tickCount
                // 寻找等长闭合反引号串
                while i < n {
                    if chars[i] == "`" {
                        var closeTicks = 0
                        while i + closeTicks < n && chars[i + closeTicks] == "`" {
                            closeTicks += 1
                        }
                        for _ in 0..<closeTicks { out.append("`") }
                        i += closeTicks
                        if closeTicks == tickCount { break }
                    } else {
                        out.append(chars[i])
                        i += 1
                    }
                }
                continue
            }

            // 识别 `[label](destination)` 或 `![alt](destination)`
            if ch == "[" {
                var j = i + 1
                var bracketDepth = 1
                while j < n && bracketDepth > 0 {
                    if chars[j] == "\\" && j + 1 < n {
                        j += 2
                        continue
                    }
                    if chars[j] == "[" { bracketDepth += 1 }
                    else if chars[j] == "]" { bracketDepth -= 1 }
                    j += 1
                }
                // j 指向 `]` 之后的位置
                if bracketDepth == 0 && j < n && chars[j] == "(" {
                    // 先把 `[label](` 输出
                    out.append(contentsOf: chars[i...j])
                    let destStart = j + 1
                    if destStart < n && chars[destStart] == "<" {
                        // 已经是 `<...>` 包裹，跳过不改写
                        i = destStart
                        continue
                    }
                    // 寻找配对的 `)`，支持路径自身的圆括号嵌套如 `arch (v2).png` 与引号内的圆括号
                    var k = destStart
                    var parenDepth = 0
                    var inQuote: Character?
                    while k < n {
                        let c = chars[k]
                        if c == "\\" && k + 1 < n {
                            k += 2
                            continue
                        }
                        if let q = inQuote {
                            if c == q { inQuote = nil }
                        } else if c == "\"" || c == "'" {
                            // 仅在空白后的引号视为 title 起始引号（避免 O'Reilly.png 单引号文件名误入引号态）
                            if k > destStart && (chars[k - 1] == " " || chars[k - 1] == "\t") {
                                inQuote = c
                            }
                        } else if c == "(" {
                            parenDepth += 1
                        } else if c == ")" {
                            if parenDepth == 0 {
                                break
                            }
                            parenDepth -= 1
                        }
                        k += 1
                    }

                    if k < n && chars[k] == ")" {
                        let rawInner = String(chars[destStart..<k])
                        out.append(wrapDestinationIfNeeded(rawInner))
                        out.append(")")
                        i = k + 1
                        continue
                    } else {
                        i = destStart
                        continue
                    }
                }
            }

            out.append(ch)
            i += 1
        }
        return out
    }

    /// 拆分可选的链接 title（如 `my img.png "标题"`），仅当路径部分包含空格时用 `<>` 包裹路径
    private static func wrapDestinationIfNeeded(_ rawInner: String) -> String {
        let trimmed = rawInner.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("<") else { return rawInner }

        // 检查末尾是否有合法的 `"title"` 或 `'title'`
        var destPart = trimmed
        var titleSuffix = ""
        if let lastChar = trimmed.last, (lastChar == "\"" || lastChar == "'") {
            let withoutLast = trimmed.dropLast()
            // 从后往前寻找前面紧邻空白的同种开引号
            var idx = withoutLast.endIndex
            while idx > withoutLast.startIndex {
                idx = withoutLast.index(before: idx)
                if withoutLast[idx] == lastChar {
                    if idx > withoutLast.startIndex {
                        let prev = withoutLast[withoutLast.index(before: idx)]
                        if prev == " " || prev == "\t" {
                            let d = withoutLast[..<withoutLast.index(before: idx)].trimmingCharacters(in: .whitespaces)
                            if !d.isEmpty {
                                destPart = d
                                titleSuffix = " " + String(trimmed[idx...])
                            }
                            break
                        }
                    }
                }
            }
        }

        guard destPart.contains(" ") else {
            return rawInner
        }
        return "<\(destPart)>\(titleSuffix)"
    }

    // MARK: - 字数统计与 HTML 工具

    /// 统计中日韩字符数 + 西文/数字单词数（符合中文阅读器的直觉字数统计）
    static func countWordsAndCJK(in text: String) -> Int {
        var count = 0
        var inASCIIWord = false
        for scalar in text.unicodeScalars {
            if isCJKScalar(scalar) {
                if inASCIIWord {
                    count += 1
                    inASCIIWord = false
                }
                count += 1
            } else if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" {
                inASCIIWord = true
            } else {
                if inASCIIWord {
                    count += 1
                    inASCIIWord = false
                }
            }
        }
        if inASCIIWord { count += 1 }
        return count
    }

    private static func isCJKScalar(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        return (0x4E00...0x9FFF).contains(v)    // CJK Unified Ideographs
            || (0x3400...0x4DBF).contains(v)    // CJK Extension A
            || (0x20000...0x2A6DF).contains(v)  // CJK Extension B
            || (0x3040...0x30FF).contains(v)    // Hiragana & Katakana
            || (0xAC00...0xD7AF).contains(v)    // Hangul
            || (0xF900...0xFAFF).contains(v)    // CJK Compatibility
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func escapeHTMLAttribute(_ text: String) -> String {
        escapeHTML(text)
    }

    private static func fallback(_ markdown: String) -> String {
        "<pre>\(escapeHTML(markdown))</pre>"
    }

    // MARK: - 本地图片内联（预览与导出共用，带 mtime 缓存失效）

    private static let imageCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    private static let imgSrcRegex = try! NSRegularExpression(
        pattern: "(<img\\b[^>]*?\\bsrc=)(['\"])([^'\"]+)(\\2)",
        options: [.caseInsensitive]
    )

    /// 把 HTML 内的本地图片 `<img>`（支持单双引号与 `file://`）替换为 data URI，返回自包含 HTML
    static func inlineLocalImages(_ html: String, baseURL: URL?) -> String {
        let nsHTML = html as NSString
        let matches = imgSrcRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        guard !matches.isEmpty else { return html }

        let mutable = NSMutableString(string: html)
        for m in matches.reversed() {
            guard m.range(at: 3).location != NSNotFound else { continue }
            let src = nsHTML.substring(with: m.range(at: 3))
            if src.hasPrefix("http://") || src.hasPrefix("https://") || src.hasPrefix("data:") {
                continue
            }
            guard let dataURI = imageDataURI(for: src, baseURL: baseURL) else { continue }
            mutable.replaceCharacters(in: m.range(at: 3), with: dataURI)
        }
        return mutable as String
    }

    /// 相对/绝对/`file://` 路径图片 -> data URI；缓存键包含文件 mtime 与字节大小，同名文件覆盖后自动更新
    private static func imageDataURI(for rawSrc: String, baseURL: URL?) -> String? {
        // 还原 HTML 实体（如 `&amp;`）与百分号编码
        let unescaped = rawSrc.replacingOccurrences(of: "&amp;", with: "&")
        let decoded = unescaped.removingPercentEncoding ?? unescaped
        if decoded.hasPrefix("http://") || decoded.hasPrefix("https://") || decoded.hasPrefix("data:") {
            return nil
        }

        let fileURL: URL
        if decoded.lowercased().hasPrefix("file://"), let u = URL(string: unescaped) ?? URL(string: decoded), u.isFileURL {
            fileURL = u
        } else if decoded.hasPrefix("/") {
            fileURL = URL(fileURLWithPath: decoded)
        } else if decoded.hasPrefix("~/") {
            let expanded = (decoded as NSString).expandingTildeInPath
            fileURL = URL(fileURLWithPath: expanded)
        } else if let schemeRange = decoded.range(of: "://"), !decoded[..<schemeRange.lowerBound].contains("/") {
            return nil
        } else if let baseURL {
            fileURL = baseURL.appendingPathComponent(decoded)
        } else {
            return nil
        }

        let standardizedPath = fileURL.standardizedFileURL.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: standardizedPath) else {
            return nil
        }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0 else { return nil }

        let cacheKey = "\(standardizedPath)#\(mtime)#\(size)" as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached as String
        }

        guard let rawData = try? Data(contentsOf: URL(fileURLWithPath: standardizedPath)), !rawData.isEmpty else {
            return nil
        }

        let ext = fileURL.pathExtension.lowercased()
        let mimeAndData: (String, Data)?
        switch ext {
        case "png": mimeAndData = ("image/png", rawData)
        case "jpg", "jpeg": mimeAndData = ("image/jpeg", rawData)
        case "gif": mimeAndData = ("image/gif", rawData)
        case "webp": mimeAndData = ("image/webp", rawData)
        case "svg": mimeAndData = ("image/svg+xml", rawData)
        case "bmp": mimeAndData = ("image/bmp", rawData)
        case "ico": mimeAndData = ("image/x-icon", rawData)
        case "avif": mimeAndData = ("image/avif", rawData)
        case "heic", "heif", "tif", "tiff":
            // macOS 常见原生截图/照片格式自动无损转 PNG 供 WebView 与导出跨平台兼容展示
            if let image = NSImage(data: rawData),
               let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let pngData = rep.representation(using: .png, properties: [:]) {
                mimeAndData = ("image/png", pngData)
            } else {
                mimeAndData = nil
            }
        default:
            mimeAndData = nil
        }

        guard let (mime, finalData) = mimeAndData else { return nil }
        let dataURI = "data:\(mime);base64,\(finalData.base64EncodedString())"
        imageCache.setObject(dataURI as NSString, forKey: cacheKey, cost: finalData.count)
        return dataURI
    }
}
