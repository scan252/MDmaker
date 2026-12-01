import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

/// 主视图三态模式（参考 HackMD / Obsidian 清晰语义：阅读 vs 双栏实时编辑 vs 纯源码）
enum ViewMode: String, CaseIterable, Identifiable {
    case read = "read"     // 纯阅读（沉浸浏览，双击段落可直达双栏对应行）
    case split = "split"   // 双栏编辑（左编辑 + 右实时同步预览，主编辑模式）
    case source = "source" // 纯源码（全宽仅源码）

    var id: String { rawValue }

    var label: String {
        switch self {
        case .read: return "阅读"
        case .split: return "双栏编辑"
        case .source: return "纯源码"
        }
    }

    var iconName: String {
        switch self {
        case .read: return "book"
        case .split: return "rectangle.split.2x1"
        case .source: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var helpText: String {
        switch self {
        case .read: return "阅读模式 (⌘1)：沉浸浏览，双击任意段落可直接定位编辑"
        case .split: return "双栏编辑 (⌘2)：一边编辑源码，一边实时查看阅读界面变化"
        case .source: return "纯源码模式 (⌘3)：隐藏预览，全屏编写 Markdown 源码"
        }
    }

    var showsEditor: Bool { self != .read }
    var showsPreview: Bool { self != .source }
}

/// 新建文件/文件夹弹窗请求
struct CreationRequest: Identifiable {
    enum Kind {
        case file
        case folder
    }
    let id = UUID()
    let kind: Kind
    let directory: URL
    var suggestedName: String
}

final class EditorState: ObservableObject {
    // MARK: - 工作区与文件树状态

    @Published private(set) var rootFolderURL: URL?
    /// 当前 rootFolderURL 是否仅为打开外部单文件时挂载的临时目录（不写入常驻工作区与最近文件夹）
    @Published private(set) var isTemporaryFolderContext: Bool = false
    @Published var fileTree: [FileItem] = []
    /// 侧边栏已展开文件夹的标准化路径集合
    @Published var expandedFolderIDs: Set<String> = []
    /// 侧边栏搜索过滤词
    @Published var sidebarFilterQuery: String = ""
    /// 是否隐藏不含 Markdown 的空子文件夹
    @Published var hideEmptyFolders: Bool {
        didSet { UserDefaults.standard.set(hideEmptyFolders, forKey: Self.hideEmptyFoldersKey) }
    }

    // MARK: - 当前文档与渲染产物

    @Published var selectedFileURL: URL? {
        didSet { externalFileChanged = false }
    }
    @Published var editorContent: String = ""
    /// 交互式预览 HTML body（任务列表可点击）
    @Published private(set) var renderedHTML: String = ""
    /// 静态导出 HTML body（任务列表只读）
    @Published private(set) var staticExportHTML: String = ""
    /// 文档标题大纲（TOC）
    @Published private(set) var headings: [HeadingItem] = []
    /// 当前阅读视口命中的章节 ID
    @Published var activeHeadingID: String?

    @Published var isModified: Bool = false
    /// 每次加载/重载文件递增，驱动编辑器清空 undo 栈并归零滚动
    @Published private(set) var loadGeneration: Int = 0
    /// 状态栏统计
    @Published private(set) var characterCount: Int = 0
    @Published private(set) var wordCount: Int = 0
    @Published private(set) var estimatedReadingMinutes: Int = 0
    @Published private(set) var lineCount: Int = 0

    // MARK: - 外部修改冲突提示

    @Published var externalFileChanged: Bool = false

    // MARK: - UI 布局与阅读器外观偏好（持久化）

    @Published var viewMode: ViewMode {
        didSet {
            UserDefaults.standard.set(viewMode.rawValue, forKey: Self.viewModeKey)
            if viewMode != .read {
                lastEditingMode = viewMode
            }
            // 从纯阅读切入双栏编辑或纯源码时：自动对齐到刚才阅读视口所在行，并聚焦编辑器可直接打字
            if oldValue == .read && viewMode.showsEditor {
                let targetLine = previewVisibleTopLine
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self else { return }
                    if targetLine > 1 {
                        self.previewSyncScrollLine = targetLine
                        self.previewSyncScrollToken += 1
                    }
                    self.editorFocusToken += 1
                }
            }
        }
    }
    private var lastEditingMode: ViewMode = .split

    @Published var showSidebar: Bool {
        didSet { UserDefaults.standard.set(showSidebar, forKey: Self.showSidebarKey) }
    }
    @Published var showTOC: Bool {
        didSet { UserDefaults.standard.set(showTOC, forKey: Self.showTOCKey) }
    }
    @Published var wideReadingLayout: Bool {
        didSet { UserDefaults.standard.set(wideReadingLayout, forKey: Self.wideLayoutKey) }
    }
    @Published var zoomScale: Double {
        didSet {
            let clamped = min(1.8, max(0.75, (zoomScale * 100).rounded() / 100))
            if abs(clamped - zoomScale) > 0.001 {
                zoomScale = clamped
                return
            }
            UserDefaults.standard.set(zoomScale, forKey: Self.zoomScaleKey)
        }
    }
    @Published var sidebarWidth: CGFloat {
        didSet { UserDefaults.standard.set(Double(sidebarWidth), forKey: Self.sidebarWidthKey) }
    }
    @Published var splitEditorFraction: Double {
        didSet { UserDefaults.standard.set(splitEditorFraction, forKey: Self.splitFractionKey) }
    }

    // MARK: - 预览页内查找状态（阅读模式下支持 ⌘F）

    @Published var showPreviewFindBar: Bool = false
    @Published var previewFindFocusToken: Int = 0
    @Published var previewFindQuery: String = ""
    @Published var previewFindCurrent: Int = 0
    @Published var previewFindTotal: Int = 0
    @Published private(set) var previewFindStepToken: Int = 0
    @Published private(set) var previewFindForward: Bool = true

    // MARK: - 跨组件滚动/定位/焦点同步信号

    @Published private(set) var headingScrollTarget: String?
    @Published private(set) var headingScrollToken: Int = 0
    @Published private(set) var editorJumpLine: Int?
    @Published private(set) var editorJumpToken: Int = 0
    @Published private(set) var editorFocusToken: Int = 0

    /// 预览视口当前顶部对应的源码行号（用于阅读切编辑时无缝对齐，以及预览->编辑器反向同步滚动）
    var previewVisibleTopLine: Int = 1
    @Published private(set) var previewSyncScrollLine: Int?
    @Published private(set) var previewSyncScrollToken: Int = 0

    /// 正在编辑的光标行（驱动双栏模式下右侧预览实时滚入视口并微光标记正在修改的段落）
    @Published private(set) var activeEditingLine: Int = 0
    @Published private(set) var activeEditingToken: Int = 0

    // MARK: - 自动保存与最近记录

    @Published var autoSaveEnabled: Bool {
        didSet { UserDefaults.standard.set(autoSaveEnabled, forKey: Self.autoSaveKey) }
    }
    @Published private(set) var recentFolders: [URL] = []
    @Published private(set) var recentFiles: [URL] = []

    // MARK: - 弹窗与错误反馈

    @Published var creationRequest: CreationRequest?
    @Published var errorMessage: String?
    @Published var showError: Bool = false
    @Published var showSaveBeforeSwitchAlert: Bool = false

    private enum PendingAction {
        case select(URL, anchor: String?)
        case openExternal(URL, anchor: String?)
        case close(onConfirm: () -> Void, onCancel: () -> Void)
    }
    private var pendingAction: PendingAction?

    private var cancellables = Set<AnyCancellable>()
    private let workspaceWatcher = FileWatcher()
    private let singleFileWatcher = FileWatcher()
    private var loadedFileDate: Date?
    private var lastSelfSaveTime: Date = .distantPast
    private var autoSaveWorkItem: DispatchWorkItem?
    private var renderWorkItem: DispatchWorkItem?
    private var scanGeneration = 0

    // MARK: - UserDefaults Keys

    private static let lastFolderKey = "lastRootFolderURL"
    private static let autoSaveKey = "autoSaveEnabled"
    private static let recentFoldersKey = "recentFolders"
    private static let recentFilesKey = "recentFiles"
    private static let viewModeKey = "preferredViewMode_v2"
    private static let showSidebarKey = "showSidebar"
    private static let showTOCKey = "showTOC"
    private static let wideLayoutKey = "wideReadingLayout"
    private static let zoomScaleKey = "readerZoomScale"
    private static let sidebarWidthKey = "sidebarWidth"
    private static let splitFractionKey = "splitEditorFraction"
    private static let hideEmptyFoldersKey = "hideEmptyFolders"
    private static let maxRecentCount = 10

    init() {
        autoSaveEnabled = UserDefaults.standard.object(forKey: Self.autoSaveKey) as? Bool ?? true
        hideEmptyFolders = UserDefaults.standard.object(forKey: Self.hideEmptyFoldersKey) as? Bool ?? false

        if let rawMode = UserDefaults.standard.string(forKey: Self.viewModeKey),
           let savedMode = ViewMode(rawValue: rawMode) {
            viewMode = savedMode
            if savedMode != .read { lastEditingMode = savedMode }
        } else {
            // 默认以阅读模式启动，贴合 Markdown 阅读器的直觉定位
            viewMode = .read
        }

        showSidebar = UserDefaults.standard.object(forKey: Self.showSidebarKey) as? Bool ?? false
        showTOC = UserDefaults.standard.object(forKey: Self.showTOCKey) as? Bool ?? false
        wideReadingLayout = UserDefaults.standard.object(forKey: Self.wideLayoutKey) as? Bool ?? false

        let savedZoom = UserDefaults.standard.double(forKey: Self.zoomScaleKey)
        zoomScale = (savedZoom >= 0.75 && savedZoom <= 1.8) ? savedZoom : 1.0

        let savedSidebarW = UserDefaults.standard.double(forKey: Self.sidebarWidthKey)
        sidebarWidth = (savedSidebarW >= 180 && savedSidebarW <= 440) ? CGFloat(savedSidebarW) : 240

        let savedSplit = UserDefaults.standard.double(forKey: Self.splitFractionKey)
        splitEditorFraction = (savedSplit >= 0.25 && savedSplit <= 0.75) ? savedSplit : 0.5

        loadRecentLists()

        workspaceWatcher.onChange = { [weak self] in
            self?.refreshFileTree()
            self?.checkExternalChange()
        }
        singleFileWatcher.onChange = { [weak self] in
            self?.checkExternalChange()
        }

        // 极速实时渲染（常规文档 60ms，超过 30k 字符的大文档自适应 140ms），打字时右侧阅读界面实时同步变化
        $editorContent
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] content in
                guard let self else { return }
                self.renderWorkItem?.cancel()
                let delay: TimeInterval = content.utf16.count > 30_000 ? 0.14 : 0.06
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.applyRenderedDocument(MarkdownParser.render(content), rawText: content)
                    self.scheduleAutoSave()
                }
                self.renderWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            }
            .store(in: &cancellables)

        // 恢复上次显式打开的常驻工作区（不强制篡改用户的侧边栏开闭偏好）
        if let path = UserDefaults.standard.string(forKey: Self.lastFolderKey) {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
               isDir.boolValue,
               !Self.isTransientCachePath(path) {
                let url = URL(fileURLWithPath: path)
                rootFolderURL = url
                isTemporaryFolderContext = false
                workspaceWatcher.start(at: url)
                refreshFileTree()
            } else {
                UserDefaults.standard.removeObject(forKey: Self.lastFolderKey)
            }
        }
    }

    private func applyRenderedDocument(_ doc: RenderedDocument, rawText: String) {
        renderedHTML = doc.interactiveBodyHTML
        staticExportHTML = doc.staticBodyHTML
        headings = doc.headings
        wordCount = doc.wordCount
        estimatedReadingMinutes = doc.estimatedReadingMinutes
        characterCount = rawText.count
        lineCount = rawText.isEmpty ? 0 : rawText.components(separatedBy: "\n").count
        if let active = activeHeadingID, !doc.headings.contains(where: { $0.id == active }) {
            activeHeadingID = doc.headings.first?.id
        } else if activeHeadingID == nil {
            activeHeadingID = doc.headings.first?.id
        }
    }

    // MARK: - 视图与阅读控制

    /// 在「阅读」与「编辑/分栏」间快速切换 (⌘E)
    func toggleReadEdit() {
        withAnimation(.easeInOut(duration: 0.2)) {
            if viewMode == .read {
                viewMode = lastEditingMode
            } else {
                lastEditingMode = viewMode
                viewMode = .read
            }
        }
    }

    /// 切换预览面板显隐 (⌘⇧P)
    func togglePreviewPane() {
        withAnimation(.easeInOut(duration: 0.2)) {
            switch viewMode {
            case .read:
                viewMode = .split
            case .split:
                viewMode = .source
            case .source:
                viewMode = .split
            }
        }
    }

    /// 切换仅阅读模式 (⌘⌥P)
    func toggleReadOnlyMode() {
        withAnimation(.easeInOut(duration: 0.2)) {
            if viewMode == .read {
                viewMode = lastEditingMode
            } else {
                lastEditingMode = viewMode
                viewMode = .read
            }
        }
    }

    func zoomIn() { zoomScale = min(1.8, zoomScale + 0.1) }
    func zoomOut() { zoomScale = max(0.75, zoomScale - 0.1) }
    func resetZoom() { zoomScale = 1.0 }

    var previewFontSizePx: Double {
        (15.5 * zoomScale * 10).rounded() / 10
    }

    var editorFontSizePt: CGFloat {
        CGFloat((14.0 * zoomScale * 10).rounded() / 10)
    }

    // MARK: - 页内查找调度（全模式支持 ⌘F）

    func triggerFind() {
        guard selectedFileURL != nil else { return }
        // 若当前编辑器可见且持有焦点，调用 NSTextView 原生查找替换条
        if viewMode.showsEditor,
           let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
            let item = NSMenuItem()
            item.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
            textView.performTextFinderAction(item)
            return
        }
        // 阅读模式或焦点在预览：呼出预览页内查找条并聚焦输入框
        withAnimation(.easeOut(duration: 0.15)) {
            showPreviewFindBar = true
        }
        previewFindFocusToken += 1
    }

    func stepPreviewFind(forward: Bool) {
        previewFindForward = forward
        previewFindStepToken += 1
    }

    func closePreviewFindBar() {
        withAnimation(.easeOut(duration: 0.15)) {
            showPreviewFindBar = false
        }
        previewFindQuery = ""
        previewFindCurrent = 0
        previewFindTotal = 0
    }

    // MARK: - 大纲目录跳转与预览交互

    func jumpToHeading(_ heading: HeadingItem) {
        activeHeadingID = heading.id
        if viewMode.showsPreview {
            headingScrollTarget = heading.id
            headingScrollToken += 1
        }
        if viewMode.showsEditor {
            editorJumpLine = heading.sourceLine
            editorJumpToken += 1
        }
    }

    /// 预览中点击任务列表 checkbox 回写源码
    func toggleTaskAtIndex(_ index: Int) {
        guard selectedFileURL != nil,
              let updated = MarkdownParser.toggleTaskItem(in: editorContent, at: index) else {
            return
        }
        editorContent = updated
        isModified = true
        applyRenderedDocument(MarkdownParser.render(updated), rawText: updated)
        scheduleAutoSave()
    }

    /// 预览中双击某一段落：
    /// - 若当前处于纯「阅读」模式：自动平滑展开为「双栏编辑」，并将左侧光标精准跳到所点段落行直接修改！
    /// - 若已处于「双栏编辑」模式：直接将左侧光标跳到对应源码行并获焦
    func handlePreviewDoubleClick(line: Int) {
        guard line > 0 else { return }
        if viewMode == .read {
            previewVisibleTopLine = line
            withAnimation(.easeInOut(duration: 0.2)) {
                viewMode = .split
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self else { return }
                self.editorJumpLine = line
                self.editorJumpToken += 1
                self.editorFocusToken += 1
                self.notifyActiveEditingLine(line)
            }
        } else if viewMode.showsEditor {
            editorJumpLine = line
            editorJumpToken += 1
            editorFocusToken += 1
            notifyActiveEditingLine(line)
        }
    }

    /// 预览区用户主动滚轮滚动时反向同步左侧编辑器位置
    func handlePreviewUserScroll(topLine: Int) {
        guard topLine > 0 else { return }
        previewVisibleTopLine = topLine
        if viewMode == .split {
            previewSyncScrollLine = topLine
            previewSyncScrollToken += 1
        }
    }

    /// 编辑器正在输入或选中某行时，通知右侧预览跟随并柔和指示当前修改块
    func notifyActiveEditingLine(_ line: Int) {
        guard line > 0, viewMode == .split else { return }
        activeEditingLine = line
        activeEditingToken += 1
    }

    /// 预览中点击本地相对链接（如 `./other.md#install`）
    func handleLocalLink(_ targetURL: URL, anchor: String?) {
        let standardized = targetURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path) else {
            showError(message: "链接指向的文件不存在：\(standardized.lastPathComponent)")
            return
        }
        if FileService.isMarkdownFile(standardized) {
            selectFile(url: standardized, anchor: anchor)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([standardized])
        }
    }

    // MARK: - 自动保存

    private func scheduleAutoSave() {
        autoSaveWorkItem?.cancel()
        guard autoSaveEnabled, isModified, !externalFileChanged, selectedFileURL != nil else { return }
        let item = DispatchWorkItem { [weak self] in
            _ = self?.saveFile()
        }
        autoSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    @discardableResult
    func flushAutoSave() -> Bool {
        autoSaveWorkItem?.cancel()
        autoSaveWorkItem = nil
        guard isModified else { return true }
        return saveFile()
    }

    // MARK: - 打开文件 / 文件夹（⌘O 同时支持单文件与工作区目录）

    /// 统一「打开...」(⌘O)：既可选 `.md` 文件直接阅读，也可选文件夹作为工作区
    func openDocumentOrFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        var allowed: [UTType] = [.folder, .plainText]
        if let mdType = UTType("net.daringfireball.markdown") {
            allowed.insert(mdType, at: 0)
        }
        for ext in FileService.supportedExtensions {
            if let t = UTType(filenameExtension: ext), !allowed.contains(t) {
                allowed.append(t)
            }
        }
        panel.allowedContentTypes = allowed
        panel.message = "选择 Markdown 文档或包含文档的文件夹"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        openDroppedOrPickedURL(url, explicitWorkspaceIfDirectory: true)
    }

    /// 专门「打开文件夹...」(⌘⇧O)
    func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选择包含 Markdown 文件的工作区文件夹"

        if panel.runModal() == .OK, let url = panel.url {
            setExplicitWorkspace(url)
        }
    }

    /// 处理拖拽进窗口或面板选中的 URL（自动识别文件夹或 Markdown 文档）
    func openDroppedOrPickedURL(_ url: URL, explicitWorkspaceIfDirectory: Bool = true) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            showError(message: "路径不存在：\(url.path)")
            return
        }
        if isDir.boolValue {
            if explicitWorkspaceIfDirectory {
                setExplicitWorkspace(url)
            }
        } else {
            openExternalFile(url)
        }
    }

    func openRecentFolder(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            removeInvalidRecent(url)
            showError(message: "文件夹不存在或已被移动：\(url.path)")
            return
        }
        setExplicitWorkspace(url)
    }

    func openRecentFile(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            removeInvalidRecent(url)
            showError(message: "文件不存在或已被移动：\(url.path)")
            return
        }
        openExternalFile(url)
    }

    func clearRecentHistory() {
        recentFiles = []
        recentFolders = []
        UserDefaults.standard.removeObject(forKey: Self.recentFilesKey)
        UserDefaults.standard.removeObject(forKey: Self.recentFoldersKey)
    }

    /// 将当前打开文件所在的目录提升为正式工作区并展开侧边栏
    func promoteCurrentFileDirectoryToWorkspace() {
        if let dir = selectedFileURL?.deletingLastPathComponent() ?? rootFolderURL {
            setExplicitWorkspace(dir)
            if let fileURL = selectedFileURL {
                expandAncestors(of: fileURL)
            }
        }
    }

    /// 设为用户主动选择的常驻工作区（持久化记忆 + 展开侧边栏）
    func setExplicitWorkspace(_ url: URL) {
        let std = url.standardizedFileURL
        rootFolderURL = std
        isTemporaryFolderContext = false
        UserDefaults.standard.set(std.path, forKey: Self.lastFolderKey)
        if !Self.isTransientCachePath(std.path) {
            addRecentFolder(std)
        }
        workspaceWatcher.start(at: std)
        showSidebar = true
        refreshFileTree()
    }

    /// 挂载临时同级目录上下文（仅用于无工作区时方便按 ⌘\ 查看同目录文件，不覆盖常驻记忆）
    private func setTemporaryFolderContext(_ url: URL) {
        let std = url.standardizedFileURL
        rootFolderURL = std
        isTemporaryFolderContext = true
        workspaceWatcher.start(at: std)
        refreshFileTree()
    }

    /// 刷新文件树（后台异步扫描 + 代数防乱序回写）
    func refreshFileTree() {
        let target: URL?
        if let url = rootFolderURL {
            target = url
        } else if let fileURL = selectedFileURL {
            let parent = fileURL.deletingLastPathComponent()
            setTemporaryFolderContext(parent)
            return
        } else {
            return
        }
        guard let dir = target else { return }

        scanGeneration += 1
        let generation = scanGeneration
        Task.detached(priority: .userInitiated) { [weak self] in
            let tree = FileService.shared.scanDirectory(at: dir)
            guard let self else { return }
            await MainActor.run {
                guard generation == self.scanGeneration else { return }
                self.fileTree = tree
                if let current = self.selectedFileURL {
                    self.expandAncestors(of: current)
                }
            }
        }
    }

    /// 自动展开从 rootFolderURL 到目标文件之间的全部父级文件夹
    func expandAncestors(of fileURL: URL) {
        guard let rootPath = rootFolderURL?.standardizedFileURL.path else { return }
        var parent = fileURL.standardizedFileURL.deletingLastPathComponent()
        while parent.path.count > rootPath.count && parent.path.hasPrefix(rootPath + "/") {
            expandedFolderIDs.insert(parent.path)
            parent = parent.deletingLastPathComponent()
        }
    }

    // MARK: - 选择与加载文档

    func selectFile(_ item: FileItem) {
        selectFile(url: item.url)
    }

    func selectFile(url: URL, anchor: String? = nil, force: Bool = false) {
        let std = url.standardizedFileURL
        if selectedFileURL?.standardizedFileURL == std && !force {
            if let anchor, !anchor.isEmpty {
                headingScrollTarget = anchor
                headingScrollToken += 1
            }
            return
        }

        if isModified && !force {
            if autoSaveEnabled && !externalFileChanged {
                guard flushAutoSave() else {
                    showError(message: "保存当前文件失败，已取消切换。请检查文件是否可写。")
                    return
                }
            } else {
                pendingAction = .select(std, anchor: anchor)
                showSaveBeforeSwitchAlert = true
                return
            }
        }

        loadFile(url: std, anchor: anchor)
    }

    private func loadFile(url: URL, anchor: String? = nil) {
        let std = url.standardizedFileURL
        do {
            let content = try FileService.shared.loadFile(at: std)
            selectedFileURL = std
            editorContent = content
            isModified = false
            externalFileChanged = false
            loadGeneration += 1
            loadedFileDate = FileService.shared.modificationDate(of: std)
            addRecentFile(std)
            expandAncestors(of: std)

            // 若该文件不在当前 workspaceWatcher 监听范围内，启用单文件目录监听
            if let root = rootFolderURL?.standardizedFileURL,
               std.path.hasPrefix(root.path + "/") {
                singleFileWatcher.stop()
            } else {
                singleFileWatcher.start(at: std.deletingLastPathComponent())
            }

            let doc = MarkdownParser.render(content)
            applyRenderedDocument(doc, rawText: content)

            // 关闭上一个文件的预览查找条
            if showPreviewFindBar {
                closePreviewFindBar()
            }

            if let anchor, !anchor.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    guard let self else { return }
                    self.headingScrollTarget = anchor
                    self.headingScrollToken += 1
                }
            }
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    /// 外部直接打开文件（Finder / 微信双击 `.md`、拖拽或 `⌘O` 选单文件）
    func openExternalFile(_ url: URL, anchor: String? = nil) {
        let std = url.standardizedFileURL
        guard FileService.isMarkdownFile(std) else {
            showError(message: "仅支持打开 Markdown 文件（.md / .markdown）")
            return
        }

        if isModified && selectedFileURL?.standardizedFileURL != std {
            if autoSaveEnabled && !externalFileChanged {
                guard flushAutoSave() else {
                    showError(message: "保存当前文件失败，无法打开新文件。请检查文件是否可写。")
                    return
                }
            } else {
                pendingAction = .openExternal(std, anchor: anchor)
                showSaveBeforeSwitchAlert = true
                return
            }
        }

        // 若尚未设置常驻工作区（或当前仅为临时目录），挂载新文件的父目录作为临时上下文，但不强弹侧边栏、不污染工作区记忆
        if rootFolderURL == nil || isTemporaryFolderContext {
            let parent = std.deletingLastPathComponent()
            if rootFolderURL?.standardizedFileURL != parent {
                setTemporaryFolderContext(parent)
            }
        }

        loadFile(url: std, anchor: anchor)
    }

    // MARK: - 保存当前文件

    @discardableResult
    func saveFile(ignoreConflict: Bool = false) -> Bool {
        guard let url = selectedFileURL else { return false }
        autoSaveWorkItem?.cancel()
        autoSaveWorkItem = nil

        if !ignoreConflict && !isModified {
            return true
        }

        // 写盘前检测外部修改（除非用户明确点击“覆盖保存/重新保存”）
        if !ignoreConflict {
            if let diskDate = FileService.shared.modificationDate(of: url),
               let known = loadedFileDate,
               abs(diskDate.timeIntervalSince(known)) > 0.5 {
                externalFileChanged = true
                return false
            } else if FileService.shared.modificationDate(of: url) == nil && loadedFileDate != nil {
                // 文件已被外部删除，暂停自动覆盖，交由冲突横幅裁决
                externalFileChanged = true
                return false
            }
        }

        do {
            lastSelfSaveTime = Date()
            try FileService.shared.saveFile(content: editorContent, to: url)
            isModified = false
            loadedFileDate = FileService.shared.modificationDate(of: url)
            externalFileChanged = false
            return true
        } catch {
            showError(message: error.localizedDescription)
            return false
        }
    }

    // MARK: - 新建 / 删除 / 重命名

    /// 请求新建文件：有目录上下文时弹出命名框；无任何目录上下文时弹出系统保存面板直接创建新文档
    func requestCreateFile(in directory: URL? = nil) {
        if let dir = directory ?? rootFolderURL ?? selectedFileURL?.deletingLastPathComponent() {
            let suggested = FileService.shared.suggestedNewFileName(in: dir)
            creationRequest = CreationRequest(kind: .file, directory: dir, suggestedName: suggested)
        } else {
            createStandaloneFileViaSavePanel()
        }
    }

    /// 请求新建文件夹
    func requestCreateFolder(in directory: URL? = nil) {
        guard let dir = directory ?? rootFolderURL ?? selectedFileURL?.deletingLastPathComponent() else {
            showError(message: "请先打开一个文件夹，再新建子文件夹。")
            return
        }
        let suggested = FileService.shared.suggestedNewFolderName(in: dir)
        creationRequest = CreationRequest(kind: .folder, directory: dir, suggestedName: suggested)
    }

    /// 确认执行新建操作
    func performCreation(_ req: CreationRequest, finalName: String) {
        switch req.kind {
        case .file:
            createFile(in: req.directory, named: finalName)
        case .folder:
            createFolder(in: req.directory, named: finalName)
        }
    }

    /// 无工作区时通过 NSSavePanel 新建空白文档并立即进入编辑
    private func createStandaloneFileViaSavePanel() {
        if isModified {
            guard flushAutoSave() else {
                showError(message: "保存当前文件失败，已取消新建。")
                return
            }
        }
        let panel = NSSavePanel()
        if let mdType = UTType("net.daringfireball.markdown") {
            panel.allowedContentTypes = [mdType, .plainText]
        }
        panel.nameFieldStringValue = "未命名.md"
        panel.message = "选择新 Markdown 文档的保存位置"
        guard panel.runModal() == .OK, let targetURL = panel.url else { return }

        var finalURL = targetURL
        if !FileService.isMarkdownFile(finalURL) {
            finalURL = finalURL.appendingPathExtension("md")
        }
        do {
            try FileService.shared.saveFile(content: "", to: finalURL)
            if rootFolderURL == nil {
                setTemporaryFolderContext(finalURL.deletingLastPathComponent())
            }
            loadFile(url: finalURL)
            if viewMode == .read {
                viewMode = .split
            }
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    /// 在指定目录新建文件（同时保留无参调用供测试/快捷使用）
    func createFile(in directory: URL? = nil, named customName: String? = nil) {
        guard let root = directory ?? rootFolderURL ?? selectedFileURL?.deletingLastPathComponent() else {
            createStandaloneFileViaSavePanel()
            return
        }
        if rootFolderURL == nil {
            setTemporaryFolderContext(root)
        }
        let name = customName ?? FileService.shared.suggestedNewFileName(in: root)
        if isModified {
            guard flushAutoSave() else {
                showError(message: "保存当前文件失败，已取消新建。请检查文件是否可写。")
                return
            }
        }
        do {
            let url = try FileService.shared.createFile(in: root, named: name)
            expandedFolderIDs.insert(root.standardizedFileURL.path)
            loadFile(url: url)
            // 新建空白文档时若处于纯阅读态，自动切至分栏以便直接输入
            if viewMode == .read {
                viewMode = .split
            }
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    func createFolder(in directory: URL? = nil, named customName: String? = nil) {
        guard let root = directory ?? rootFolderURL else {
            showError(message: "请先打开一个文件夹，再新建文件夹。")
            return
        }
        let name = customName ?? FileService.shared.suggestedNewFolderName(in: root)
        do {
            let created = try FileService.shared.createFolder(in: root, named: name)
            expandedFolderIDs.insert(root.standardizedFileURL.path)
            expandedFolderIDs.insert(created.standardizedFileURL.path)
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    func deleteFile(_ item: FileItem) {
        do {
            try FileService.shared.deleteFile(at: item.url)
            let itemStd = item.url.standardizedFileURL.path
            if let current = selectedFileURL?.standardizedFileURL.path,
               current == itemStd || current.hasPrefix(itemStd + "/") {
                closeCurrentDocument()
            }
            expandedFolderIDs = expandedFolderIDs.filter { id in
                id != itemStd && !id.hasPrefix(itemStd + "/")
            }
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    func renameFile(_ item: FileItem, to newName: String) {
        do {
            let oldStd = item.url.standardizedFileURL
            let newURL = try FileService.shared.renameFile(at: oldStd, to: newName).standardizedFileURL
            if let current = selectedFileURL?.standardizedFileURL {
                if current == oldStd {
                    selectedFileURL = newURL
                    loadedFileDate = FileService.shared.modificationDate(of: newURL)
                    addRecentFile(newURL)
                } else if current.path.hasPrefix(oldStd.path + "/") {
                    let relative = String(current.path.dropFirst(oldStd.path.count + 1))
                    let updatedCurrent = newURL.appendingPathComponent(relative).standardizedFileURL
                    selectedFileURL = updatedCurrent
                    loadedFileDate = FileService.shared.modificationDate(of: updatedCurrent)
                }
            }
            // 同步更新已展开文件夹集合的路径前缀
            if item.isDirectory {
                var updatedSet = Set<String>()
                for id in expandedFolderIDs {
                    if id == oldStd.path {
                        updatedSet.insert(newURL.path)
                    } else if id.hasPrefix(oldStd.path + "/") {
                        let rel = String(id.dropFirst(oldStd.path.count + 1))
                        updatedSet.insert(newURL.appendingPathComponent(rel).path)
                    } else {
                        updatedSet.insert(id)
                    }
                }
                expandedFolderIDs = updatedSet
            }
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    func closeCurrentDocument() {
        autoSaveWorkItem?.cancel()
        autoSaveWorkItem = nil
        singleFileWatcher.stop()
        selectedFileURL = nil
        editorContent = ""
        renderedHTML = ""
        staticExportHTML = ""
        headings = []
        activeHeadingID = nil
        isModified = false
        externalFileChanged = false
        loadedFileDate = nil
        characterCount = 0
        wordCount = 0
        estimatedReadingMinutes = 0
        lineCount = 0
        if showPreviewFindBar { closePreviewFindBar() }
    }

    // MARK: - 外部修改检测与冲突裁决

    private func checkExternalChange() {
        guard let url = selectedFileURL else { return }
        // 忽略刚由本进程保存写盘后 0.8s 内的 FSEvents 尾随通知
        if Date().timeIntervalSince(lastSelfSaveTime) < 0.8 {
            return
        }
        guard let diskDate = FileService.shared.modificationDate(of: url) else {
            // 磁盘文件已被外部删除：无论当前内存是否有未保存改动，均需提示用户裁决
            autoSaveWorkItem?.cancel()
            externalFileChanged = true
            return
        }
        if let known = loadedFileDate, abs(diskDate.timeIntervalSince(known)) > 0.5 {
            autoSaveWorkItem?.cancel()
            // 若内存无未保存修改，静默无缝重载最新内容（阅读器场景：外部 AI/脚本正在更新文档，阅读器实时自动跟进！）
            if !isModified {
                loadFile(url: url)
            } else {
                externalFileChanged = true
            }
        }
    }

    /// 放弃内存修改，重新加载磁盘文件；若文件已被删除则关闭文档
    func reloadFromDisk() {
        guard let url = selectedFileURL else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            closeCurrentDocument()
            return
        }
        externalFileChanged = false
        loadFile(url: url)
    }

    /// 保留内存版本并立即覆盖写回磁盘（即使文件已被外部删除也会在原路径恢复保存！）
    func keepLocalVersionAndSave() {
        _ = saveFile(ignoreConflict: true)
    }

    // MARK: - 未保存确认对话框回调（修复退出/关窗会话死锁）

    func confirmSaveAndProceed() {
        showSaveBeforeSwitchAlert = false
        let action = pendingAction
        pendingAction = nil

        guard saveFile() else {
            // 保存失败（权限错误或外部冲突）：若挂起的是退出/关窗，必须回复取消以解除系统等待，防止死锁
            if case .close(_, let onCancel) = action {
                onCancel()
            }
            if externalFileChanged {
                showError(message: "当前文件在磁盘上已被其他程序改动，请先在顶部黄色提示条中选择「保留我的版本并覆盖」或「重新加载」。")
            }
            return
        }

        executeConfirmedAction(action)
    }

    func confirmDiscardAndProceed() {
        showSaveBeforeSwitchAlert = false
        let action = pendingAction
        pendingAction = nil
        autoSaveWorkItem?.cancel()
        autoSaveWorkItem = nil
        isModified = false
        externalFileChanged = false
        executeConfirmedAction(action)
    }

    func cancelSwitch() {
        let action = pendingAction
        pendingAction = nil
        showSaveBeforeSwitchAlert = false
        if case .close(_, let onCancel) = action {
            onCancel()
        }
    }

    private func executeConfirmedAction(_ action: PendingAction?) {
        switch action {
        case .select(let url, let anchor):
            loadFile(url: url, anchor: anchor)
        case .openExternal(let url, let anchor):
            openExternalFile(url, anchor: anchor)
        case .close(let onConfirm, _):
            onConfirm()
        case nil:
            break
        }
    }

    // MARK: - 窗口关闭与退出保护

    private func commitMarkedTextIfNeeded() {
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
           textView.hasMarkedText() {
            textView.unmarkText()
            if textView.string != editorContent {
                editorContent = textView.string
                isModified = true
            }
        }
    }

    /// 拦截主窗口红叉关闭（⌘W）：未保存时先落盘或弹确认框
    func handleWindowShouldClose(_ window: NSWindow) -> Bool {
        commitMarkedTextIfNeeded()
        if !isModified {
            return true
        }
        if autoSaveEnabled && !externalFileChanged && flushAutoSave() && !isModified {
            return true
        }
        pendingAction = .close(
            onConfirm: { [weak window] in
                window?.orderOut(nil)
            },
            onCancel: {}
        )
        showSaveBeforeSwitchAlert = true
        return false
    }

    /// 应用退出前检查（⌘Q）
    func handleApplicationTerminate() -> NSApplication.TerminateReply {
        commitMarkedTextIfNeeded()
        if !isModified {
            return .terminateNow
        }
        if autoSaveEnabled && !externalFileChanged && flushAutoSave() && !isModified {
            return .terminateNow
        }
        pendingAction = .close(
            onConfirm: { NSApp.reply(toApplicationShouldTerminate: true) },
            onCancel: { NSApp.reply(toApplicationShouldTerminate: false) }
        )
        showSaveBeforeSwitchAlert = true
        return .terminateLater
    }

    // MARK: - 最近文件与最近文件夹管理

    /// 识别微信/企业微信/系统临时目录，避免将一次性附件缓存目录记入常驻工作区或最近文件夹
    static func isTransientCachePath(_ path: String) -> Bool {
        let markers = [
            "/Library/Containers/com.tencent.xinWeChat/",
            "/Library/Containers/com.tencent.WeWorkMac/",
            "/WXWork Files/Caches/",
            "/Library/Caches/",
            "/private/var/folders/",
            "/tmp/"
        ]
        return markers.contains { path.contains($0) }
    }

    private func loadRecentLists() {
        let folderPaths = UserDefaults.standard.stringArray(forKey: Self.recentFoldersKey) ?? []
        recentFolders = folderPaths
            .filter { !Self.isTransientCachePath($0) && FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }

        let filePaths = UserDefaults.standard.stringArray(forKey: Self.recentFilesKey) ?? []
        recentFiles = filePaths
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    private func addRecentFolder(_ url: URL) {
        let std = url.standardizedFileURL
        var list = recentFolders.filter { $0.standardizedFileURL.path != std.path }
        list.insert(std, at: 0)
        if list.count > Self.maxRecentCount {
            list = Array(list.prefix(Self.maxRecentCount))
        }
        recentFolders = list
        UserDefaults.standard.set(list.map(\.path), forKey: Self.recentFoldersKey)
    }

    private func addRecentFile(_ url: URL) {
        let std = url.standardizedFileURL
        var list = recentFiles.filter { $0.standardizedFileURL.path != std.path }
        list.insert(std, at: 0)
        if list.count > Self.maxRecentCount {
            list = Array(list.prefix(Self.maxRecentCount))
        }
        recentFiles = list
        UserDefaults.standard.set(list.map(\.path), forKey: Self.recentFilesKey)
    }

    private func removeInvalidRecent(_ url: URL) {
        let stdPath = url.standardizedFileURL.path
        recentFolders.removeAll { $0.standardizedFileURL.path == stdPath }
        recentFiles.removeAll { $0.standardizedFileURL.path == stdPath }
        UserDefaults.standard.set(recentFolders.map(\.path), forKey: Self.recentFoldersKey)
        UserDefaults.standard.set(recentFiles.map(\.path), forKey: Self.recentFilesKey)
    }

    // MARK: - 错误展示

    func showError(message: String) {
        errorMessage = message
        showError = true
    }
}
