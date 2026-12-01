import SwiftUI
import AppKit

struct EditorView: View {
    @EnvironmentObject var editorState: EditorState
    @Binding var editorTopLine: Double
    @Binding var scrollRatio: CGFloat
    @Binding var cursorLine: Int
    @Binding var cursorColumn: Int

    var body: some View {
        MarkdownTextEditor(
            text: Binding(
                get: { editorState.editorContent },
                set: { newValue in
                    if newValue != editorState.editorContent {
                        editorState.editorContent = newValue
                        editorState.isModified = true
                    }
                }
            ),
            contentID: editorState.selectedFileURL?.path ?? "",
            sourceFileURL: editorState.selectedFileURL,
            loadGeneration: editorState.loadGeneration,
            fontSizePt: editorState.editorFontSizePt,
            jumpLine: editorState.editorJumpLine,
            jumpToken: editorState.editorJumpToken,
            syncScrollLine: editorState.previewSyncScrollLine,
            syncScrollToken: editorState.previewSyncScrollToken,
            focusToken: editorState.editorFocusToken,
            onScroll: { topLine, ratio in
                editorTopLine = topLine
                scrollRatio = ratio
            },
            onCursorChange: { line, column in
                cursorLine = line
                cursorColumn = column
                editorState.notifyActiveEditingLine(line)
            },
            onTextEditedAtLine: { line in
                editorState.notifyActiveEditingLine(line)
            },
            onPasteError: { msg in
                editorState.showError(message: msg)
            }
        )
    }
}

// MARK: - 纯逻辑辅助（独立无状态，便于单元测试精准覆盖）

enum EditorTextLogic {
    struct WrapResult: Equatable {
        let replacementRange: NSRange
        let replacementText: String
        let newSelectedRange: NSRange
    }

    enum NewlineDisposition: Equatable {
        /// 普通换行（如处于围栏代码块内或非列表行）
        case standard
        /// 替换指定范围且不插入换行（用于空列表项退出列表或回退一级缩进）
        case replaceWithoutNewline(range: NSRange, replacement: String)
        /// 插入换行并在新行自动补全下一列表项前缀
        case continueList(nextPrefix: String)
    }

    /// 判断文档前缀（从文件头到当前行首）是否处于未闭合的围栏代码块内
    static func isInsideCodeFence(_ textBeforeLine: String) -> Bool {
        var activeFence: MarkdownParser.FenceState?
        for line in textBeforeLine.components(separatedBy: "\n") {
            var idx = line.startIndex
            while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t" || line[idx] == ">") {
                idx = line.index(after: idx)
            }
            let unquoted = String(line[idx...])
            _ = MarkdownParser.updateFenceState(&activeFence, withLine: unquoted)
        }
        return activeFence != nil
    }

    /// 计算对称标记（`**`、`*`、`~~`、`` ` ``）的包裹或取消包裹结果。
    /// 修复连按两次 ⌘B / ⌘I 无法取消反而叠加星号的 Bug，并正确处理 `***bold+italic***` 组合态。
    static func computeToggleWrap(in text: String, selectedRange range: NSRange, marker: String) -> WrapResult {
        let nsText = text as NSString
        let mLen = (marker as NSString).length

        // 针对 `*` 与 `**` 做星号代数精确判定，避免 `**bold**` 按 ⌘I 时误拆成 `*bold*`
        if marker == "*" || marker == "**" {
            let needStars = marker.count // 1 或 2

            // 1. 无选区：若光标恰位于空标记对中间（如 `**|**`），再按一次直接清除空标记对
            if range.length == 0 {
                let leftStars = countAdjacentStars(in: nsText, before: range.location)
                let rightStars = countAdjacentStars(in: nsText, from: range.location)
                let pairStars = min(leftStars, rightStars)
                let hasTarget = (needStars == 1) ? (pairStars == 1 || pairStars >= 3) : (pairStars >= 2)
                if hasTarget {
                    let removeRange = NSRange(location: range.location - needStars, length: needStars * 2)
                    return WrapResult(
                        replacementRange: removeRange,
                        replacementText: "",
                        newSelectedRange: NSRange(location: removeRange.location, length: 0)
                    )
                }
                return WrapResult(
                    replacementRange: range,
                    replacementText: marker + marker,
                    newSelectedRange: NSRange(location: range.location + mLen, length: 0)
                )
            }

            // 2. 有选区：先检查选区外侧紧邻的星号对（覆盖连按两次 ⌘B / ⌘I 的主流路径）
            let outerLeft = countAdjacentStars(in: nsText, before: range.location)
            let outerRight = countAdjacentStars(in: nsText, from: range.location + range.length)
            let outerPairs = min(outerLeft, outerRight)
            let outerHasTarget = (needStars == 1) ? (outerPairs == 1 || outerPairs >= 3) : (outerPairs >= 2)
            if outerHasTarget {
                let expanded = NSRange(location: range.location - needStars, length: range.length + needStars * 2)
                let innerText = nsText.substring(with: range)
                return WrapResult(
                    replacementRange: expanded,
                    replacementText: innerText,
                    newSelectedRange: NSRange(location: expanded.location, length: range.length)
                )
            }

            // 3. 再检查选区内部首尾是否已包含目标星号对（覆盖用户连同星号一起选中的路径）
            let selected = nsText.substring(with: range)
            let nsSel = selected as NSString
            let innerLeft = countAdjacentStars(in: nsSel, from: 0)
            let innerRight = countAdjacentStars(in: nsSel, before: nsSel.length)
            if innerLeft + innerRight <= nsSel.length {
                let innerPairs = min(innerLeft, innerRight)
                let innerHasTarget = (needStars == 1) ? (innerPairs == 1 || innerPairs >= 3) : (innerPairs >= 2)
                if innerHasTarget && range.length >= needStars * 2 {
                    let strippedRange = NSRange(location: needStars, length: range.length - needStars * 2)
                    let stripped = nsSel.substring(with: strippedRange)
                    return WrapResult(
                        replacementRange: range,
                        replacementText: stripped,
                        newSelectedRange: NSRange(location: range.location, length: strippedRange.length)
                    )
                }
            }

            // 4. 尚未包裹：执行包裹并将选区保持在内部正文上
            let wrapped = marker + selected + marker
            return WrapResult(
                replacementRange: range,
                replacementText: wrapped,
                newSelectedRange: NSRange(location: range.location + mLen, length: range.length)
            )
        }

        // 通用对称标记（如 `~~`、`` ` ``）
        if range.length == 0 {
            if range.location >= mLen && range.location + mLen <= nsText.length {
                let left = nsText.substring(with: NSRange(location: range.location - mLen, length: mLen))
                let right = nsText.substring(with: NSRange(location: range.location, length: mLen))
                if left == marker && right == marker {
                    let removeRange = NSRange(location: range.location - mLen, length: mLen * 2)
                    return WrapResult(
                        replacementRange: removeRange,
                        replacementText: "",
                        newSelectedRange: NSRange(location: removeRange.location, length: 0)
                    )
                }
            }
            return WrapResult(
                replacementRange: range,
                replacementText: marker + marker,
                newSelectedRange: NSRange(location: range.location + mLen, length: 0)
            )
        }

        // 外侧已包裹 -> 取消包裹
        if range.location >= mLen && range.location + range.length + mLen <= nsText.length {
            let left = nsText.substring(with: NSRange(location: range.location - mLen, length: mLen))
            let right = nsText.substring(with: NSRange(location: range.location + range.length, length: mLen))
            if left == marker && right == marker {
                let expanded = NSRange(location: range.location - mLen, length: range.length + mLen * 2)
                let inner = nsText.substring(with: range)
                return WrapResult(
                    replacementRange: expanded,
                    replacementText: inner,
                    newSelectedRange: NSRange(location: expanded.location, length: range.length)
                )
            }
        }

        // 内侧已包裹 -> 取消包裹
        if range.length >= mLen * 2 {
            let head = nsText.substring(with: NSRange(location: range.location, length: mLen))
            let tail = nsText.substring(with: NSRange(location: range.location + range.length - mLen, length: mLen))
            if head == marker && tail == marker {
                let innerRange = NSRange(location: range.location + mLen, length: range.length - mLen * 2)
                let inner = nsText.substring(with: innerRange)
                return WrapResult(
                    replacementRange: range,
                    replacementText: inner,
                    newSelectedRange: NSRange(location: range.location, length: innerRange.length)
                )
            }
        }

        let selected = nsText.substring(with: range)
        return WrapResult(
            replacementRange: range,
            replacementText: marker + selected + marker,
            newSelectedRange: NSRange(location: range.location + mLen, length: range.length)
        )
    }

    private static func countAdjacentStars(in text: NSString, before index: Int) -> Int {
        var count = 0
        var i = index - 1
        while i >= 0 && text.character(at: i) == 0x2A { // '*'
            count += 1
            i -= 1
        }
        return count
    }

    private static func countAdjacentStars(in text: NSString, from index: Int) -> Int {
        var count = 0
        var i = index
        while i < text.length && text.character(at: i) == 0x2A { // '*'
            count += 1
            i += 1
        }
        return count
    }

    // MARK: - 列表回车续行与退出计算

    private struct ListMatch {
        enum Kind {
            case bullet(marker: String)
            case ordered(number: Int, delimiter: String)
            case taskBullet(marker: String)
            case taskOrdered(number: Int, delimiter: String)
        }
        let indent: String
        /// 光标前属于列表引导符本身的完整切片长度（含尾随空格）
        let fullPrefixLength: Int
        let kind: Kind
    }

    private static let taskPrefixRegex = try! NSRegularExpression(
        pattern: "^(\\s*)(([-*+])|(\\d+)([.)]))(\\s+)(\\[ ?\\]|\\[[xX]\\])(\\s+|$)"
    )
    private static let listPrefixRegex = try! NSRegularExpression(
        pattern: "^(\\s*)(([-*+])|(\\d+)([.)]))(\\s+)"
    )

    static func computeNewlineDisposition(in fullText: String, selectedRange range: NSRange) -> NewlineDisposition {
        guard range.length == 0 else { return .standard }
        let nsText = fullText as NSString
        guard range.location <= nsText.length else { return .standard }

        let lineRange = nsText.lineRange(for: NSRange(location: range.location, length: 0))
        // 关键修复：传入第 0 行至当前行首之前的全文文本检测围栏代码块，而非当前行片段
        if lineRange.location > 0 {
            let textBeforeCurrentLine = nsText.substring(with: NSRange(location: 0, length: lineRange.location - 1))
            if isInsideCodeFence(textBeforeCurrentLine) {
                return .standard
            }
        }

        let beforeCursor = nsText.substring(with: NSRange(location: lineRange.location, length: range.location - lineRange.location))
        guard let match = parseListPrefix(of: beforeCursor) else {
            return .standard
        }

        // 获取光标到本行行尾（不含换行符）的剩余文本
        var lineEndNoNewline = lineRange.location + lineRange.length
        while lineEndNoNewline > range.location {
            let ch = nsText.character(at: lineEndNoNewline - 1)
            if ch == 0x0A || ch == 0x0D { lineEndNoNewline -= 1 } else { break }
        }
        let afterCursor = nsText.substring(with: NSRange(location: range.location, length: lineEndNoNewline - range.location))

        // 判断是否为空列表项（光标前只有列表前缀，且光标后也无内容）
        let beforeLen = (beforeCursor as NSString).length
        let isItemEmpty = (beforeLen == match.fullPrefixLength)
            && afterCursor.trimmingCharacters(in: .whitespaces).isEmpty

        if isItemEmpty {
            let fullItemRange = NSRange(location: lineRange.location, length: lineEndNoNewline - lineRange.location)
            // 若是嵌套缩进列表项，回车先退一级缩进；顶格列表项则直接清空列表符留在当前行（不再多插一行空行！）
            if !match.indent.isEmpty {
                let unindented: String
                if match.indent.hasPrefix("    ") {
                    unindented = String(match.indent.dropFirst(4))
                } else if match.indent.hasPrefix("\t") {
                    unindented = String(match.indent.dropFirst())
                } else {
                    unindented = ""
                }
                let markerText = nextMarkerString(for: match.kind, incrementOrdered: false)
                return .replaceWithoutNewline(range: fullItemRange, replacement: "\(unindented)\(markerText) ")
            } else {
                return .replaceWithoutNewline(range: fullItemRange, replacement: "")
            }
        }

        let nextMarker = nextMarkerString(for: match.kind, incrementOrdered: true)
        return .continueList(nextPrefix: "\(match.indent)\(nextMarker) ")
    }

    private static func nextMarkerString(for kind: ListMatch.Kind, incrementOrdered: Bool) -> String {
        switch kind {
        case .bullet(let marker):
            return marker
        case .ordered(let num, let delim):
            return "\(incrementOrdered ? num + 1 : num)\(delim)"
        case .taskBullet(let marker):
            return "\(marker) [ ]"
        case .taskOrdered(let num, let delim):
            return "\(incrementOrdered ? num + 1 : num)\(delim) [ ]"
        }
    }

    private static func parseListPrefix(of text: String) -> ListMatch? {
        let nsText = text as NSString
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String {
            m.range(at: i).location == NSNotFound ? "" : nsText.substring(with: m.range(at: i))
        }
        let fullRange = NSRange(location: 0, length: nsText.length)

        if let m = taskPrefixRegex.firstMatch(in: text, range: fullRange) {
            let indent = group(m, 1)
            let kind: ListMatch.Kind
            if m.range(at: 4).location != NSNotFound {
                let number = Int(group(m, 4)) ?? 1
                kind = .taskOrdered(number: number, delimiter: group(m, 5))
            } else {
                kind = .taskBullet(marker: group(m, 3))
            }
            return ListMatch(indent: indent, fullPrefixLength: m.range.length, kind: kind)
        }

        guard let m = listPrefixRegex.firstMatch(in: text, range: fullRange) else {
            return nil
        }
        let indent = group(m, 1)
        let kind: ListMatch.Kind
        if m.range(at: 4).location != NSNotFound {
            let number = Int(group(m, 4)) ?? 1
            kind = .ordered(number: number, delimiter: group(m, 5))
        } else {
            kind = .bullet(marker: group(m, 3))
        }
        return ListMatch(indent: indent, fullPrefixLength: m.range.length, kind: kind)
    }
}

// MARK: - 轻量级原生 Markdown 语法着色器（严守 IME 组字边界，不改字符不污染 Undo）

enum MarkdownSyntaxHighlighter {
    private static let headingRegex = try! NSRegularExpression(pattern: "^(#{1,6})(\\s+)(.+)$", options: [.anchorsMatchLines])
    private static let quoteRegex = try! NSRegularExpression(pattern: "^(\\s*>+.*)$", options: [.anchorsMatchLines])
    private static let listMarkerRegex = try! NSRegularExpression(pattern: "^(\\s*)((?:[-*+]|\\d+[.)])(?:\\s+\\[[ xX]\\])?)(\\s+)", options: [.anchorsMatchLines])
    private static let inlineCodeRegex = try! NSRegularExpression(pattern: "`[^`\\n]+`")
    private static let boldRegex = try! NSRegularExpression(pattern: "\\*\\*[^*\\n]+\\*\\*")
    private static let italicRegex = try! NSRegularExpression(pattern: "(?<!\\*)\\*[^*\\n]+\\*(?!\\*)")
    private static let strikeRegex = try! NSRegularExpression(pattern: "~~[^~\\n]+~~")
    private static let linkRegex = try! NSRegularExpression(pattern: "(!?\\[[^\\]\\n]*\\])(\\([^)\\n]+\\))")

    static func apply(to textView: NSTextView, baseFontSize: CGFloat) {
        guard !textView.hasMarkedText(),
              let storage = textView.textStorage else { return }
        let length = storage.length
        let regularFont = NSFont.monospacedSystemFont(ofSize: baseFontSize, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: baseFontSize, weight: .semibold)
        let headingFont = NSFont.monospacedSystemFont(ofSize: baseFontSize + 1.0, weight: .bold)
        let italicFont = NSFontManager.shared.convert(regularFont, toHaveTrait: .italicFontMask)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5.0

        textView.defaultParagraphStyle = paragraph
        let defaultTyping: [NSAttributedString.Key: Any] = [
            .font: regularFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]

        guard length > 0 else {
            textView.typingAttributes = defaultTyping
            return
        }

        // 超长文档（>12万字符）仅设基础字体，确保百万字编辑零卡顿
        if length > 120_000 {
            storage.beginEditing()
            storage.setAttributes(defaultTyping, range: NSRange(location: 0, length: length))
            storage.endEditing()
            textView.typingAttributes = defaultTyping
            return
        }

        let text = storage.string
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: length)

        storage.beginEditing()
        storage.setAttributes(defaultTyping, range: fullRange)

        // 1. 扫描围栏代码块范围（代码块内部不做行内粗斜体/标题着色）
        var codeFenceRanges: [NSRange] = []
        var activeFence: MarkdownParser.FenceState?
        var fenceStartLocation = 0
        var pos = 0
        while pos < length {
            let lineRange = nsText.lineRange(for: NSRange(location: pos, length: 0))
            let line = nsText.substring(with: lineRange).trimmingCharacters(in: .newlines)
            let wasInFence = (activeFence != nil)
            let toggled = MarkdownParser.updateFenceState(&activeFence, withLine: line)
            if !wasInFence && toggled && activeFence != nil {
                fenceStartLocation = lineRange.location
            } else if wasInFence && toggled && activeFence == nil {
                let end = lineRange.location + lineRange.length
                codeFenceRanges.append(NSRange(location: fenceStartLocation, length: end - fenceStartLocation))
            }
            pos = lineRange.location + lineRange.length
            if lineRange.length == 0 { break }
        }
        if activeFence != nil {
            codeFenceRanges.append(NSRange(location: fenceStartLocation, length: length - fenceStartLocation))
        }

        func isInsideFence(_ r: NSRange) -> Bool {
            for fr in codeFenceRanges {
                if NSIntersectionRange(fr, r).length > 0 { return true }
            }
            return false
        }

        // 2. 先对代码块以外的区域应用 Markdown 结构高亮
        for m in quoteRegex.matches(in: text, range: fullRange) where !isInsideFence(m.range) {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: m.range)
        }

        for m in listMarkerRegex.matches(in: text, range: fullRange) where !isInsideFence(m.range) {
            storage.addAttributes([
                .foregroundColor: NSColor.controlAccentColor,
                .font: boldFont
            ], range: m.range(at: 2))
        }

        for m in boldRegex.matches(in: text, range: fullRange) where !isInsideFence(m.range) {
            storage.addAttribute(.font, value: boldFont, range: m.range)
        }

        for m in italicRegex.matches(in: text, range: fullRange) where !isInsideFence(m.range) {
            storage.addAttribute(.font, value: italicFont, range: m.range)
        }

        for m in strikeRegex.matches(in: text, range: fullRange) where !isInsideFence(m.range) {
            storage.addAttributes([
                .foregroundColor: NSColor.tertiaryLabelColor,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue
            ], range: m.range)
        }

        for m in linkRegex.matches(in: text, range: fullRange) where !isInsideFence(m.range) {
            storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: m.range(at: 1))
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: m.range(at: 2))
        }

        for m in inlineCodeRegex.matches(in: text, range: fullRange) where !isInsideFence(m.range) {
            storage.addAttributes([
                .foregroundColor: NSColor.systemRed,
                .backgroundColor: NSColor.systemRed.withAlphaComponent(0.075)
            ], range: m.range)
        }

        for m in headingRegex.matches(in: text, range: fullRange) where !isInsideFence(m.range) {
            storage.addAttributes([
                .foregroundColor: NSColor.tertiaryLabelColor,
                .font: boldFont
            ], range: m.range(at: 1))
            storage.addAttributes([
                .foregroundColor: NSColor.controlAccentColor,
                .font: headingFont
            ], range: m.range(at: 3))
        }

        // 3. 围栏代码块着色
        let codeBlockBg = NSColor.controlAccentColor.withAlphaComponent(0.045)
        for fr in codeFenceRanges {
            storage.addAttributes([
                .foregroundColor: NSColor.secondaryLabelColor,
                .backgroundColor: codeBlockBg
            ], range: fr)
        }

        storage.endEditing()
        textView.typingAttributes = defaultTyping
    }
}

// MARK: - NSViewRepresentable 包装器

struct MarkdownTextEditor: NSViewRepresentable {
    @Binding var text: String
    let contentID: String
    var sourceFileURL: URL?
    var loadGeneration: Int = 0
    var fontSizePt: CGFloat = 14
    var jumpLine: Int?
    var jumpToken: Int = 0
    var syncScrollLine: Int?
    var syncScrollToken: Int = 0
    var focusToken: Int = 0
    var onScroll: ((Double, CGFloat) -> Void)?
    var onCursorChange: ((Int, Int) -> Void)?
    var onTextEditedAtLine: ((Int) -> Void)?
    var onPasteError: ((String) -> Void)?

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let initialWidth = max(scrollView.contentSize.width, 400)
        let textView = EditorTextView(frame: NSRect(x: 0, y: 0, width: initialWidth, height: 400))
        configure(textView: textView, contentWidth: initialWidth, context: context)
        scrollView.documentView = textView

        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.scrollViewDidScroll(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.clipViewFrameDidChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: scrollView.contentView
        )
        return scrollView
    }

    private func configure(textView: EditorTextView, contentWidth: CGFloat, context: Context) {
        textView.delegate = context.coordinator
        textView.sourceFileURL = sourceFileURL
        textView.onPasteError = onPasteError

        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: max(contentWidth, 200), height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 26, height: 22)

        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true

        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.allowsUndo = true
        textView.isRichText = false

        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]

        textView.string = text
        MarkdownSyntaxHighlighter.apply(to: textView, baseFontSize: fontSizePt)
        context.coordinator.lastContentID = "\(contentID)#\(loadGeneration)"
        context.coordinator.lastFontSize = fontSizePt
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? EditorTextView else { return }
        context.coordinator.parent = self
        textView.sourceFileURL = sourceFileURL
        textView.onPasteError = onPasteError

        // 0. 容器宽度同步（彻底修复从 0 宽纯阅读切入双栏编辑时的宽度刷新）
        let cw = nsView.contentSize.width
        if cw > 40 && abs(textView.frame.width - cw) > 1 {
            textView.frame.size.width = cw
            textView.textContainer?.containerSize = NSSize(width: cw, height: CGFloat.greatestFiniteMagnitude)
        }

        // 1. 字号缩放联动
        if abs(context.coordinator.lastFontSize - fontSizePt) > 0.05 {
            context.coordinator.lastFontSize = fontSizePt
            MarkdownSyntaxHighlighter.apply(to: textView, baseFontSize: fontSizePt)
        }

        // 2. 切换文件或外部重载：重置文本、语法高亮、undo 栈与滚动位置
        let identity = "\(contentID)#\(loadGeneration)"
        if context.coordinator.lastContentID != identity {
            context.coordinator.lastContentID = identity
            textView.string = text
            MarkdownSyntaxHighlighter.apply(to: textView, baseFontSize: fontSizePt)
            textView.undoManager?.removeAllActions()
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            textView.suppressScrollEvent = true
            textView.scroll(.zero)
            return
        }

        // 3. 外部文本变更同步（例如在右侧预览点击了任务 checkbox）
        if !textView.hasMarkedText() && textView.string != text {
            let selectedRange = textView.selectedRange()
            let scrollOrigin = textView.enclosingScrollView?.contentView.bounds.origin ?? .zero
            textView.string = text
            MarkdownSyntaxHighlighter.apply(to: textView, baseFontSize: fontSizePt)
            let safeLen = (text as NSString).length
            let clampedLoc = min(selectedRange.location, safeLen)
            let clampedLen = min(selectedRange.length, safeLen - clampedLoc)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
            textView.suppressScrollEvent = true
            textView.scroll(scrollOrigin)
        }

        // 4. TOC 或双击预览跳转指定行（移动光标并滚动到视口）
        if context.coordinator.lastJumpToken != jumpToken {
            context.coordinator.lastJumpToken = jumpToken
            if let line = jumpLine, line > 0 {
                scrollToLine(line, moveCaret: true, in: textView)
            }
        }

        // 5. 预览区滚轮反向同步滚动（仅平滑滚视口，不打扰当前光标选区）
        if context.coordinator.lastSyncScrollToken != syncScrollToken {
            context.coordinator.lastSyncScrollToken = syncScrollToken
            if let line = syncScrollLine, line > 0 {
                scrollToLine(line, moveCaret: false, in: textView)
            }
        }

        // 6. 切入双栏编辑或双击段落时自动赋予编辑器键盘焦点
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { [weak textView] in
                guard let textView, let win = textView.window, textView.frame.width > 20 else { return }
                win.makeFirstResponder(textView)
            }
        }
    }

    private func scrollToLine(_ targetLine: Int, moveCaret: Bool, in textView: EditorTextView) {
        let nsText = textView.string as NSString
        var currentLine = 1
        var index = 0
        while index < nsText.length && currentLine < targetLine {
            let ch = nsText.character(at: index)
            if ch == 0x0A {
                currentLine += 1
            } else if ch == 0x0D {
                if index + 1 < nsText.length && nsText.character(at: index + 1) == 0x0A {
                    index += 1
                }
                currentLine += 1
            }
            index += 1
        }
        let safeLoc = min(index, nsText.length)
        let lineRange = nsText.lineRange(for: NSRange(location: safeLoc, length: 0))

        textView.suppressScrollEvent = true
        if moveCaret {
            textView.setSelectedRange(NSRange(location: lineRange.location, length: 0))
            textView.scrollRangeToVisible(lineRange)
        } else if let lm = textView.layoutManager,
                  let tc = textView.textContainer,
                  let clipView = textView.enclosingScrollView?.contentView {
            let glyphRange = lm.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            let rect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
            let targetY = max(0, rect.origin.y + textView.textContainerInset.height - 18)
            let maxScroll = max(0, textView.frame.height - clipView.bounds.height)
            textView.scroll(NSPoint(x: 0, y: min(targetY, maxScroll)))
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownTextEditor
        var lastContentID: String = ""
        var lastFontSize: CGFloat = 14
        var lastJumpToken: Int = 0
        var lastSyncScrollToken: Int = 0
        var lastFocusToken: Int = 0
        private var lastScrollSent: Date = .distantPast
        private var highlightWorkItem: DispatchWorkItem?

        init(parent: MarkdownTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? EditorTextView else { return }
            parent.text = textView.string
            let (line, _) = Self.cursorPosition(in: textView)
            parent.onTextEditedAtLine?(line)

            // 非输入法组字态下轻量刷新语法着色
            highlightWorkItem?.cancel()
            if !textView.hasMarkedText() {
                let fontSize = parent.fontSizePt
                let item = DispatchWorkItem { [weak textView] in
                    guard let textView, !textView.hasMarkedText() else { return }
                    MarkdownSyntaxHighlighter.apply(to: textView, baseFontSize: fontSize)
                }
                highlightWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? EditorTextView else { return }
            textView.needsDisplay = true // 重绘当前光标行微底色
            let (line, column) = Self.cursorPosition(in: textView)
            parent.onCursorChange?(line, column)
        }

        @objc func clipViewFrameDidChange(_ notification: Notification) {
            guard let clipView = notification.object as? NSClipView,
                  let textView = clipView.documentView as? EditorTextView else { return }
            let w = clipView.bounds.width
            if w > 40 && abs(textView.frame.width - w) > 1 {
                textView.frame.size.width = w
                textView.textContainer?.containerSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
            }
        }

        @objc func scrollViewDidScroll(_ notification: Notification) {
            guard let clipView = notification.object as? NSClipView,
                  let textView = clipView.documentView as? EditorTextView else { return }
            if textView.suppressScrollEvent {
                textView.suppressScrollEvent = false
                return
            }
            // 0 宽隐藏态忽略布局滚动事件
            guard clipView.bounds.width > 40 else { return }

            let now = Date()
            guard now.timeIntervalSince(lastScrollSent) > 0.045 else { return }
            lastScrollSent = now

            let visible = clipView.bounds
            let documentHeight = max(textView.frame.height, 1)
            let scrollable = max(documentHeight - visible.height, 0)
            let ratio = scrollable > 0 ? min(max(visible.origin.y / scrollable, 0), 1) : 0
            let topLine = Self.topVisibleLine(in: textView, visibleBounds: visible)
            parent.onScroll?(topLine, ratio)
        }

        /// 计算当前编辑器视口顶部可见文本对应的精确行号（含行内小数进度）
        private static func topVisibleLine(in textView: NSTextView, visibleBounds: NSRect) -> Double {
            if visibleBounds.origin.y <= 4 { return 1.0 }
            guard let lm = textView.layoutManager, let tc = textView.textContainer else { return 1.0 }
            let inset = textView.textContainerInset
            let probePoint = NSPoint(
                x: max(0, inset.width + 4),
                y: max(0, visibleBounds.origin.y + 12 - inset.height)
            )
            let glyphIndex = lm.glyphIndex(for: probePoint, in: tc)
            let charIndex = lm.characterIndexForGlyph(at: glyphIndex)
            let nsText = textView.string as NSString
            guard charIndex <= nsText.length else { return 1.0 }

            var line = 1
            var i = 0
            let limit = min(charIndex, nsText.length)
            while i < limit {
                let ch = nsText.character(at: i)
                if ch == 0x0A {
                    line += 1
                } else if ch == 0x0D {
                    if i + 1 < limit && nsText.character(at: i + 1) == 0x0A {
                        i += 1
                    }
                    line += 1
                }
                i += 1
            }
            return Double(line)
        }

        private static func cursorPosition(in textView: NSTextView) -> (Int, Int) {
            let nsText = textView.string as NSString
            let location = textView.selectedRange().location
            guard location <= nsText.length else { return (1, 1) }
            let lineRange = nsText.lineRange(for: NSRange(location: location, length: 0))
            var line = 1
            var i = 0
            while i < lineRange.location {
                let ch = nsText.character(at: i)
                if ch == 0x0A {
                    line += 1
                } else if ch == 0x0D {
                    if i + 1 < lineRange.location, nsText.character(at: i + 1) == 0x0A {
                        i += 1
                    }
                    line += 1
                }
                i += 1
            }
            let column = location - lineRange.location + 1
            return (line, column)
        }
    }
}

// MARK: - 增强型 NSTextView（支持智能格式化、列表续行、粘贴截图自动存盘）

final class EditorTextView: NSTextView {
    var suppressScrollEvent = false
    var sourceFileURL: URL?
    var onPasteError: ((String) -> Void)?

    // MARK: 当前光标所在行微底色高亮

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard window?.firstResponder === self,
              selectedRange().length == 0,
              let lm = layoutManager,
              let tc = textContainer else { return }

        let nsText = string as NSString
        let loc = min(selectedRange().location, nsText.length)
        let lineCharRange = nsText.lineRange(for: NSRange(location: loc, length: 0))
        let glyphRange = lm.glyphRange(forCharacterRange: lineCharRange, actualCharacterRange: nil)

        var lineRect: NSRect
        if glyphRange.length > 0 {
            lineRect = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
        } else if lm.extraLineFragmentTextContainer != nil {
            lineRect = lm.extraLineFragmentRect
        } else if loc > 0 && lm.numberOfGlyphs > 0 {
            lineRect = lm.lineFragmentRect(forGlyphAt: lm.numberOfGlyphs - 1, effectiveRange: nil)
        } else {
            return
        }

        let inset = textContainerInset
        let fullRowRect = NSRect(
            x: 0,
            y: lineRect.origin.y + inset.height - 2,
            width: bounds.width,
            height: max(lineRect.height + 2, 22)
        )
        if fullRowRect.intersects(rect) {
            NSColor.labelColor.withAlphaComponent(0.035).setFill()
            fullRowRect.fill()
        }
    }

    // MARK: 菜单可达的格式化动作

    @objc func toggleBold() { applyWrap("**") }
    @objc func toggleItalic() { applyWrap("*") }
    @objc func toggleStrikethrough() { applyWrap("~~") }
    @objc func toggleInlineCode() { applyWrap("`") }
    @objc func insertLinkFromMenu() { insertLink() }

    // MARK: 粘贴截图自动落盘至 assets/

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        // 若剪贴板含有普通文本字符串，优先执行常规纯文本粘贴
        if let str = pb.string(forType: .string), !str.isEmpty {
            insertText(str, replacementRange: selectedRange())
            return
        }

        // 若剪贴板是截图/图片数据（PNG 或 TIFF），自动保存到同目录 assets/ 并插入相对路径语法
        if let pngData = extractImagePNGData(from: pb) {
            guard let docURL = sourceFileURL else {
                onPasteError?("请先保存当前文档后再粘贴图片。")
                return
            }
            do {
                let relPath = try FileService.shared.savePastedImage(pngData, fileExtension: "png", alongside: docURL)
                let range = selectedRange()
                let snippet = "![](\(relPath))"
                insertText(snippet, replacementRange: range)
                // 光标定位进 `[]` 便于直接补写 alt 描述
                setSelectedRange(NSRange(location: range.location + 2, length: 0))
                return
            } catch {
                onPasteError?("保存粘贴图片失败：\(error.localizedDescription)")
                return
            }
        }

        super.paste(sender)
    }

    private func extractImagePNGData(from pasteboard: NSPasteboard) -> Data? {
        if let data = pasteboard.data(forType: .png), !data.isEmpty {
            return data
        }
        if let tiff = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        return nil
    }

    // MARK: Tab / Shift+Tab 缩进

    override func insertTab(_ sender: Any?) {
        let range = selectedRange()
        let nsText = string as NSString
        if range.length > 0,
           range.location + range.length <= nsText.length,
           nsText.substring(with: range).contains("\n") {
            indentSelectedLines()
            return
        }
        insertText("    ", replacementRange: range)
    }

    override func insertBacktab(_ sender: Any?) {
        let range = selectedRange()
        let nsText = string as NSString
        if range.length > 0,
           range.location + range.length <= nsText.length,
           nsText.substring(with: range).contains("\n") {
            unindentSelectedLines()
            return
        }
        unindentSingleLine(location: range.location)
    }

    private func unindentSingleLine(location: Int) {
        let nsText = string as NSString
        let lineRange = nsText.lineRange(for: NSRange(location: location, length: 0))
        guard lineRange.location < nsText.length else { return }
        var indentChars = 0
        var indentColumns = 0
        var i = lineRange.location
        while i < nsText.length, indentColumns < 4 {
            let ch = nsText.character(at: i)
            if ch == 0x20 { indentChars += 1; indentColumns += 1; i += 1 }
            else if ch == 0x09 { indentChars += 1; indentColumns = 4; break }
            else { break }
        }
        guard indentChars > 0 else { return }
        insertText("", replacementRange: NSRange(location: lineRange.location, length: indentChars))
    }

    private func indentSelectedLines() {
        let nsText = string as NSString
        let range = selectedRange()
        let lineRange = nsText.lineRange(for: range)
        let raw = nsText.substring(with: lineRange)
        let hasTrailingNewline = raw.hasSuffix("\n")
        var lines = raw.components(separatedBy: "\n")
        if hasTrailingNewline && lines.last == "" {
            lines.removeLast()
        }
        let replaced = lines.map { $0.isEmpty ? $0 : "    " + $0 }.joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
        insertText(replaced, replacementRange: lineRange)
        setSelectedRange(NSRange(location: lineRange.location, length: (replaced as NSString).length))
    }

    private func unindentSelectedLines() {
        let nsText = string as NSString
        let range = selectedRange()
        let lineRange = nsText.lineRange(for: range)
        let raw = nsText.substring(with: lineRange)
        let hasTrailingNewline = raw.hasSuffix("\n")
        var lines = raw.components(separatedBy: "\n")
        if hasTrailingNewline && lines.last == "" {
            lines.removeLast()
        }
        let replaced = lines.map { line -> String in
            if line.hasPrefix("    ") { return String(line.dropFirst(4)) }
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            var l = line
            var count = 0
            while count < 4 && l.hasPrefix(" ") { l.removeFirst(); count += 1 }
            return l
        }.joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
        insertText(replaced, replacementRange: lineRange)
        setSelectedRange(NSRange(location: lineRange.location, length: (replaced as NSString).length))
    }

    // MARK: 回车自动列表续行（修复代码块隔离、有序任务递增与空列表退出多空行问题）

    override func insertNewline(_ sender: Any?) {
        let disposition = EditorTextLogic.computeNewlineDisposition(in: string, selectedRange: selectedRange())
        switch disposition {
        case .standard:
            super.insertNewline(sender)

        case .replaceWithoutNewline(let targetRange, let replacement):
            insertText(replacement, replacementRange: targetRange)

        case .continueList(let nextPrefix):
            undoManager?.beginUndoGrouping()
            super.insertNewline(sender)
            insertText(nextPrefix, replacementRange: selectedRange())
            undoManager?.endUndoGrouping()
        }
    }

    // MARK: 格式化快捷键拦截

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              window?.firstResponder === self,
              !hasMarkedText(),
              let chars = event.charactersIgnoringModifiers?.lowercased(),
              chars.count == 1 else {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command {
            switch chars {
            case "b":
                applyWrap("**")
                return true
            case "i":
                applyWrap("*")
                return true
            case "k":
                insertLink()
                return true
            default:
                break
            }
        } else if flags == [.command, .shift] {
            switch chars {
            case "x":
                applyWrap("~~")
                return true
            case "c":
                applyWrap("`")
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func applyWrap(_ marker: String) {
        let res = EditorTextLogic.computeToggleWrap(in: string, selectedRange: selectedRange(), marker: marker)
        insertText(res.replacementText, replacementRange: res.replacementRange)
        setSelectedRange(res.newSelectedRange)
    }

    private func insertLink() {
        let range = selectedRange()
        let nsText = string as NSString
        // 若剪贴板恰为 http(s) 链接且有选中文本，智能填入该 URL
        let clipURL: String = {
            if let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
               (s.hasPrefix("http://") || s.hasPrefix("https://")),
               !s.contains(" ") && !s.contains("\n") {
                return s
            }
            return "url"
        }()
        let urlLen = (clipURL as NSString).length

        if range.length == 0 {
            insertText("[](\(clipURL))", replacementRange: range)
            if clipURL == "url" {
                setSelectedRange(NSRange(location: range.location + 1, length: 0))
            } else {
                setSelectedRange(NSRange(location: range.location + 1, length: 0))
            }
        } else {
            let selected = nsText.substring(with: range)
            let selectedLen = (selected as NSString).length
            insertText("[\(selected)](\(clipURL))", replacementRange: range)
            setSelectedRange(NSRange(location: range.location + selectedLen + 3, length: urlLen))
        }
    }
}
