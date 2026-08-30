import SwiftUI
import AppKit

struct EditorView: View {
    @EnvironmentObject var editorState: EditorState
    /// 编辑器滚动比例（0~1），写入后由 ContentView 传给预览做同步
    @Binding var scrollRatio: CGFloat
    /// 光标行列（状态栏显示）
    @State private var cursorLine: Int = 1
    @State private var cursorColumn: Int = 1

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()

            // 编辑器主体
            if editorState.selectedFileURL != nil {
                VStack(spacing: 0) {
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
                        loadGeneration: editorState.loadGeneration,
                        onScroll: { ratio in scrollRatio = ratio },
                        onCursorChange: { line, column in
                            cursorLine = line
                            cursorColumn = column
                        }
                    )

                    Divider()

                    // 底部状态栏：字数 / 光标位置 / 自动保存状态
                    HStack(spacing: 14) {
                        Text("\(editorState.characterCount) 字符 · \(editorState.lineCount) 行")
                        Text("第 \(cursorLine) 行，第 \(cursorColumn) 列")
                        Spacer()
                        if editorState.autoSaveEnabled {
                            Label(
                                editorState.isModified ? "即将自动保存…" : "已自动保存",
                                systemImage: editorState.isModified ? "circle.dotted" : "checkmark.circle"
                            )
                            .foregroundStyle(editorState.isModified ? Color.secondary : Color.green)
                        } else if editorState.isModified {
                            Label("未保存", systemImage: "pencil.tip.crop.circle.badge.exclamationmark")
                                .foregroundStyle(Color.orange)
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
            } else {
                emptyState
            }
        }
    }

    // MARK: - 工具栏

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button(action: {
                withAnimation(.easeInOut(duration: 0.25)) {
                    editorState.showSidebar.toggle()
                }
            }) {
                Image(systemName: "sidebar.leading")
                    .font(.system(size: 14))
            }
            .buttonStyle(.borderless)
            .help("切换侧边栏 (⌘\\)")

            if editorState.rootFolderURL != nil || editorState.selectedFileURL != nil {
                Button(action: { editorState.createFile() }) {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 14))
                }
                .buttonStyle(.borderless)
                .help("新建文件 (⌘⇧N)")
            }

            if let fileName = editorState.selectedFileURL?.lastPathComponent {
                Text(fileName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                if editorState.isModified {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .help("有未保存的修改")
                }
            } else {
                Text("未选择文件")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button(action: {
                withAnimation(.easeInOut(duration: 0.25)) {
                    editorState.showPreview.toggle()
                }
            }) {
                Image(systemName: editorState.showPreview ? "eye.fill" : "eye")
                    .font(.system(size: 14))
            }
            .buttonStyle(.borderless)
            .help("切换预览 (⌘⇧P)")

            Button(action: {
                withAnimation(.easeInOut(duration: 0.25)) {
                    editorState.previewOnlyMode.toggle()
                    if editorState.previewOnlyMode && !editorState.showPreview {
                        editorState.showPreview = true
                    }
                }
            }) {
                Image(systemName: editorState.previewOnlyMode ? "rectangle.expand.vertical" : "rectangle.split.2x1")
                    .font(.system(size: 14))
            }
            .buttonStyle(.borderless)
            .help("仅预览模式 (⌘⌥P)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - 空状态

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.text")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.5))

            Text("打开文件夹开始编辑")
                .font(.system(size: 15))
                .foregroundColor(.secondary)

            HStack(spacing: 12) {
                Button("打开文件夹...") {
                    editorState.openFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                if editorState.rootFolderURL != nil {
                    Button("新建文件") {
                        editorState.createFile()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 支持 Tab 缩进 / 列表续行 / 格式化快捷键的 Markdown 编辑器

/// 包装 NSTextView：
/// - Tab 插入缩进、Shift+Tab 回退缩进
/// - 回车自动续写列表（含有序/任务列表），空列表项回车退出列表
/// - ⌘B 加粗 / ⌘I 斜体 / ⌘K 链接
/// - 背景与文字使用系统动态语义色，跟随深浅色模式即时切换
/// - contentID 变化（切换文件）时清空 undo 栈并重置光标，防止跨文件 undo 污染
struct MarkdownTextEditor: NSViewRepresentable {
    @Binding var text: String
    /// 当前文件标识，用于识别文件切换
    let contentID: String
    /// 文件加载代数：外部重载等场景下递增，驱动编辑器清 undo 栈
    var loadGeneration: Int = 0
    /// 编辑器滚动比例回调（滚动同步到预览）
    var onScroll: ((CGFloat) -> Void)? = nil
    /// 光标行列变化回调
    var onCursorChange: ((Int, Int) -> Void)? = nil

    func makeNSView(context: Context) -> NSScrollView {
        let textView = EditorTextView()
        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.contentView.postsBoundsChangedNotifications = true
        // 监听滚动，向预览同步
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.scrollViewDidScroll(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        configure(textView: textView, context: context)
        // 有文档时聚焦编辑器，打开即可直接输入
        DispatchQueue.main.async { [weak textView] in
            guard let textView, textView.window != nil else { return }
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    private func configure(textView: EditorTextView, context: Context) {
        textView.delegate = context.coordinator
        textView.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.allowsUndo = true
        textView.isRichText = false
        // 深浅色跟随：全部使用动态语义色，系统切换外观时 AppKit 自动重绘
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlTextColor
        textView.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        textView.string = text
        context.coordinator.lastContentID = contentID
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? EditorTextView else { return }

        // 切换了文件/重新加载（loadGeneration 递增）：整体替换，清空 undo 栈，光标回开头，滚动回顶部
        let identity = "\(contentID)#\(loadGeneration)"
        if context.coordinator.lastContentID != identity {
            context.coordinator.lastContentID = identity
            textView.string = text
            textView.undoManager?.removeAllActions()
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            textView.suppressScrollEvent = true
            textView.scroll(.zero)
            return
        }

        // 输入法组字中不做外部同步，避免打断拼音
        guard !textView.hasMarkedText() else { return }

        if textView.string != text {
            let selectedRange = textView.selectedRange()
            let scrollOrigin = textView.enclosingScrollView?.contentView.bounds.origin ?? .zero
            textView.string = text
            if selectedRange.location <= (text as NSString).length {
                textView.setSelectedRange(selectedRange)
            }
            textView.scroll(scrollOrigin)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// 视图销毁时移除滚动通知观察，明确所有权
    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownTextEditor
        var lastContentID: String = ""
        /// 滚动同步节流
        private var lastScrollSent: Date = .distantPast

        init(parent: MarkdownTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? EditorTextView else { return }
            parent.text = textView.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? EditorTextView else { return }
            let (line, column) = Self.cursorPosition(in: textView)
            parent.onCursorChange?(line, column)
        }

        @objc func scrollViewDidScroll(_ notification: Notification) {
            guard let clipView = notification.object as? NSClipView,
                  let textView = clipView.documentView as? EditorTextView else { return }
            // 程序化滚动（切换文件）的下一次通知直接吞掉并复位
            if textView.suppressScrollEvent {
                textView.suppressScrollEvent = false
                return
            }
            // 节流 80ms
            let now = Date()
            guard now.timeIntervalSince(lastScrollSent) > 0.08 else { return }
            lastScrollSent = now

            let visible = clipView.bounds
            let documentHeight = max(textView.frame.height, 1)
            let scrollable = max(documentHeight - visible.height, 0)
            let ratio = scrollable > 0 ? min(max(visible.origin.y / scrollable, 0), 1) : 0
            parent.onScroll?(ratio)
        }

        /// 光标所在行列（1-based）。手动扫描换行计数，避免大文档全前缀拷贝
        private static func cursorPosition(in textView: NSTextView) -> (Int, Int) {
            let nsText = textView.string as NSString
            let location = textView.selectedRange().location
            guard location <= nsText.length else { return (1, 1) }
            let lineRange = nsText.lineRange(for: NSRange(location: location, length: 0))
            var line = 1
            var i = 0
            while i < lineRange.location {
                // 仅统计选中位置之前出现的换行符（支持 CRLF：\r\n 记一次）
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

// MARK: - 增强型 NSTextView

final class EditorTextView: NSTextView {
    /// 程序化滚动时吞掉下一次 bounds 变化通知（同步发出，标志须在 scroll 前置位）
    var suppressScrollEvent = false

    // MARK: 菜单可达的格式化入口（菜单项经 first responder 调用）

    @objc func toggleBold() { toggleWrap("**") }
    @objc func toggleItalic() { toggleWrap("*") }
    @objc func insertLinkFromMenu() { insertLink() }

    // MARK: Tab 缩进

    override func insertTab(_ sender: Any?) {
        // 选区跨行时整块缩进（以选区文本是否含换行为准，避免选区恰含行尾换行时的误判）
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
        // 多行选区：整块回退缩进
        if range.length > 0,
           range.location + range.length <= nsText.length,
           nsText.substring(with: range).contains("\n") {
            unindentSelectedLines()
            return
        }
        unindentSingleLine(location: range.location)
    }

    /// 单行回退缩进：光标在缩进内删除前导空格；在行首时回退整行前导缩进
    private func unindentSingleLine(location: Int) {
        let nsText = string as NSString
        let lineRange = nsText.lineRange(for: NSRange(location: location, length: 0))
        guard lineRange.location < nsText.length else { return }
        // 统计行首空白宽度（最多 4 空格或 1 Tab）
        var indentWidth = 0
        var i = lineRange.location
        while i < nsText.length, indentWidth < 4 {
            let ch = nsText.character(at: i)
            if ch == 0x20 { indentWidth += 1; i += 1 }
            else if ch == 0x09 { indentWidth = 4; break }
            else { break }
        }
        guard indentWidth > 0 else { return }
        // 光标在行首时回退整段行首缩进；否则只回退光标之前的部分
        let deleteCount = location == lineRange.location
            ? indentWidth
            : min(indentWidth, location - lineRange.location)
        guard deleteCount > 0 else { return }
        insertText("", replacementRange: NSRange(location: lineRange.location, length: deleteCount))
    }

    /// 多行块缩进
    private func indentSelectedLines() {
        let nsText = string as NSString
        let range = selectedRange()
        let lineRange = nsText.lineRange(for: range)
        let lines = nsText.substring(with: lineRange)
            .components(separatedBy: "\n")
            .map { $0.isEmpty ? $0 : "    " + $0 }
            .joined(separator: "\n")
        insertText(lines, replacementRange: lineRange)
    }

    /// 多行块回退缩进
    private func unindentSelectedLines() {
        let nsText = string as NSString
        let range = selectedRange()
        let lineRange = nsText.lineRange(for: range)
        let lines = nsText.substring(with: lineRange)
            .components(separatedBy: "\n")
            .map { line -> String in
                if line.hasPrefix("    ") { return String(line.dropFirst(4)) }
                if line.hasPrefix("\t") { return String(line.dropFirst()) }
                var l = line
                var count = 0
                while count < 4 && l.hasPrefix(" ") { l.removeFirst(); count += 1 }
                return l
            }
            .joined(separator: "\n")
        insertText(lines, replacementRange: lineRange)
    }

    // MARK: 回车自动列表续行

    override func insertNewline(_ sender: Any?) {
        let range = selectedRange()
        let nsText = string as NSString
        let lineRange = nsText.lineRange(for: NSRange(location: range.location, length: 0))
        let textBeforeCursor = nsText.substring(with: NSRange(location: lineRange.location, length: range.location - lineRange.location))

        guard let before = Self.listPrefix(of: textBeforeCursor),
              !Self.isInsideCodeFence(textBeforeCursor) else {
            super.insertNewline(sender)
            return
        }

        // 空列表项：回车退出列表，清除前缀
        if textBeforeCursor.trimmingCharacters(in: .whitespaces)
            == before.marker.trimmingCharacters(in: .whitespaces) {
            let prefixLength = (textBeforeCursor as NSString).length
            if prefixLength > 0 {
                insertText("", replacementRange: NSRange(location: range.location - prefixLength, length: prefixLength))
            }
            super.insertNewline(sender)
            return
        }

        // 续写：换行 + 下一项前缀（合并为一个 undo 单元）
        let nextMarker: String
        switch before.kind {
        case .ordered(let number, let delimiter):
            nextMarker = "\(number + 1)\(delimiter)"
        case .task(let listMarker):
            nextMarker = "\(listMarker) [ ]"
        case .bullet:
            nextMarker = before.marker
        }
        undoManager?.beginUndoGrouping()
        super.insertNewline(sender)
        insertText("\(before.indent)\(nextMarker) ", replacementRange: selectedRange())
        undoManager?.endUndoGrouping()
    }

    /// 光标前文本中未闭合的 ``` 围栏数为奇数时视为处于代码块内，不续写列表
    private static func isInsideCodeFence(_ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "^\\s*(```|~~~)", options: [.anchorsMatchLines]) else {
            return false
        }
        let nsText = text as NSString
        let fences = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        return fences.count % 2 == 1
    }

    // MARK: ⌘B / ⌘I / ⌘K 格式化

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // 仅当编辑器持有键盘焦点时拦截，避免焦点在文件树等处时 ⌘B/⌘I/⌘K 偷改文档；
        // 输入法组字中不拦截，防止打断拼音
        guard event.type == .keyDown,
              window?.firstResponder === self,
              !hasMarkedText(),
              event.modifierFlags.contains(.command),
              !event.modifierFlags.contains(.shift),
              !event.modifierFlags.contains(.option),
              !event.modifierFlags.contains(.control),
              let chars = event.charactersIgnoringModifiers, chars.count == 1 else {
            return super.performKeyEquivalent(with: event)
        }
        switch chars.lowercased() {
        case "b":
            toggleWrap("**")
            return true
        case "i":
            toggleWrap("*")
            return true
        case "k":
            insertLink()
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    /// 切换包裹标记：已包裹则取消，未包裹则包裹；无选区时插入空标记对并定位中间
    private func toggleWrap(_ marker: String) {
        let range = selectedRange()
        let nsText = string as NSString
        let m = marker as NSString

        // 选区已包含标记 → 取消包裹
        if range.length >= m.length * 2 {
            let head = nsText.substring(with: NSRange(location: range.location, length: m.length))
            let tail = nsText.substring(with: NSRange(location: range.location + range.length - m.length, length: m.length))
            if head == marker && tail == marker {
                let inner = NSRange(location: range.location + m.length, length: range.length - m.length * 2)
                insertText(nsText.substring(with: inner), replacementRange: range)
                setSelectedRange(inner)
                return
            }
        }

        if range.length == 0 {
            insertText(marker + marker, replacementRange: range)
            setSelectedRange(NSRange(location: range.location + m.length, length: 0))
        } else {
            let selected = nsText.substring(with: range)
            insertText(marker + selected + marker, replacementRange: range)
            setSelectedRange(NSRange(location: range.location + m.length, length: range.length))
        }
    }

    /// ⌘K：选中文本 → [text](url)；无选区 → [text](url) 占位，选中 url 便于直接输入
    private func insertLink() {
        let range = selectedRange()
        let nsText = string as NSString
        if range.length == 0 {
            insertText("[](url)", replacementRange: range)
            // 选中 url 占位符
            setSelectedRange(NSRange(location: range.location + 3, length: 3))
        } else {
            let selected = nsText.substring(with: range)
            let selectedLength = (selected as NSString).length // UTF-16 长度，与 NSTextView 偏移单位一致
            insertText("[\(selected)](url)", replacementRange: range)
            setSelectedRange(NSRange(location: range.location + selectedLength + 3, length: 3))
        }
    }

    // MARK: 列表前缀解析

    private struct ListMatch {
        enum Kind {
            case bullet
            case ordered(number: Int, delimiter: String)
            /// 任务列表：携带外层列表符（如 "-"、"3."），续行时有序任务编号递增
            case task(listMarker: String)
        }
        let indent: String
        /// 完整前缀（不含缩进与尾部空格）；任务列表形如 "- [ ]"
        let marker: String
        let kind: Kind
    }

    private static let taskPrefixRegex = try! NSRegularExpression(
        pattern: "^(\\s*)([-*+]|(\\d+)([.)]))(\\s+)(\\[ ?\\]|\\[[xX]\\])(\\s+|$)"
    )
    private static let listPrefixRegex = try! NSRegularExpression(
        pattern: "^(\\s*)([-*+]|(\\d+)([.)]))(\\s+)"
    )

    /// 解析光标前的列表前缀。任务列表优先匹配，避免 "- [ ]" 被 bullet 分支截胡
    private static func listPrefix(of text: String) -> ListMatch? {
        let nsText = text as NSString
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String {
            m.range(at: i).location == NSNotFound ? "" : nsText.substring(with: m.range(at: i))
        }
        let fullRange = NSRange(location: 0, length: nsText.length)

        // 任务列表：缩进 + 列表符 + 空格 + [ ]/[x] + 尾随空格或行尾
        if let m = taskPrefixRegex.firstMatch(in: text, range: fullRange) {
            let indent = group(m, 1)
            let listMarker = group(m, 2)
            let checkbox = group(m, 6)
            return ListMatch(indent: indent, marker: "\(listMarker) \(checkbox)", kind: .task(listMarker: listMarker))
        }

        // 普通列表：缩进 + (- | * | + | N. | N)) + 空格
        guard let m = listPrefixRegex.firstMatch(in: text, range: fullRange) else {
            return nil
        }
        let indent = group(m, 1)
        if m.range(at: 3).location != NSNotFound {
            let number = Int(group(m, 3)) ?? 1
            return ListMatch(indent: indent, marker: group(m, 2), kind: .ordered(number: number, delimiter: group(m, 4)))
        }
        return ListMatch(indent: indent, marker: group(m, 2), kind: .bullet)
    }
}
