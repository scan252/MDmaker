import SwiftUI
import Combine

class EditorState: ObservableObject {
    // MARK: - 工作区状态
    @Published var rootFolderURL: URL? {
        didSet {
            // 记忆上次打开的文件夹 + 更新文件监听
            if let url = rootFolderURL {
                UserDefaults.standard.set(url.path, forKey: Self.lastFolderKey)
                addRecentFolder(url)
                fileWatcher.start(at: url)
            } else {
                fileWatcher.stop()
            }
        }
    }
    @Published var fileTree: [FileItem] = []

    // MARK: - 当前文档
    @Published var selectedFileURL: URL? {
        didSet { externalFileChanged = false }
    }
    @Published var editorContent: String = ""
    /// 存的是 body HTML（不含 <html><head>），完整文档由 WebView 负责包装
    @Published var renderedHTML: String = ""
    @Published var isModified: Bool = false
    /// 每次加载文件递增，驱动编辑器重置 undo 栈与光标（含外部重载场景）
    @Published private(set) var loadGeneration = 0
    /// 状态栏统计（防抖后更新，避免大文档逐键全量遍历）
    @Published private(set) var characterCount = 0
    @Published private(set) var lineCount = 0

    // MARK: - 外部修改提示
    /// 磁盘上的当前文件被外部程序修改/删除，等待用户决定重载或保留
    @Published var externalFileChanged: Bool = false

    // MARK: - UI 状态
    @Published var showSidebar: Bool = false
    @Published var showPreview: Bool = true  // 默认开启预览，让用户立即看到效果
    /// 仅预览模式：隐藏编辑器，预览占满主区域
    @Published var previewOnlyMode: Bool = false

    // MARK: - 自动保存（默认开启，可菜单切换）
    @Published var autoSaveEnabled: Bool {
        didSet { UserDefaults.standard.set(autoSaveEnabled, forKey: Self.autoSaveKey) }
    }

    // MARK: - 最近打开的文件夹
    @Published var recentFolders: [URL] = []

    // MARK: - 错误反馈
    @Published var errorMessage: String?
    @Published var showError: Bool = false

    // MARK: - 待确认对话框
    @Published var showSaveBeforeSwitchAlert: Bool = false

    /// 挂起的动作：切换到某文件，或执行关闭/退出
    private enum PendingAction {
        case select(URL)        // 文件树内切换
        case openExternal(URL)  // 外部打开（重放时可能需要先切换工作区）
        case close(() -> Void)
    }
    private var pendingAction: PendingAction?

    /// 当前未保存确认是否为"关闭/退出"场景
    var pendingSwitchIsClose: Bool {
        if case .close = pendingAction, showSaveBeforeSwitchAlert { return true }
        return false
    }

    private var cancellables = Set<AnyCancellable>()
    private let fileWatcher: FileWatcher
    /// 当前文件加载/保存时刻的磁盘修改时间，用于识别外部修改
    private var loadedFileDate: Date?
    /// 自动保存防抖任务
    private var autoSaveWorkItem: DispatchWorkItem?
    /// 文件树扫描代数，防止并发扫描乱序回写旧结果
    private var scanGeneration = 0

    private static let lastFolderKey = "lastRootFolderURL"
    private static let autoSaveKey = "autoSaveEnabled"
    private static let recentFoldersKey = "recentFolders"
    private static let maxRecentFolders = 10

    init() {
        // 所有存储属性先完成初始化
        fileWatcher = FileWatcher()
        autoSaveEnabled = UserDefaults.standard.object(forKey: Self.autoSaveKey) as? Bool ?? true
        loadRecentFolders()
        // 挂接文件监听回调（此时全部存储属性已初始化完成）
        fileWatcher.onChange = { [weak self] in
            self?.refreshFileTree()
            self?.checkExternalChange()
        }

        // 监听编辑器内容变化：
        // 1) 防抖 300ms 后渲染预览（读当前 editorContent，避免切换文件后旧快照污染预览）并更新统计
        // 2) 触发自动保存调度
        $editorContent
            .removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] content in
                guard let self = self else { return }
                self.renderedHTML = MarkdownParser.renderBody(content)
                self.characterCount = content.count
                self.lineCount = content.isEmpty ? 0 : content.components(separatedBy: "\n").count
                self.scheduleAutoSave()
            }
            .store(in: &cancellables)

        // 恢复上次工作区。
        // 注意：init 内赋值不触发 didSet，监听与最近文件夹需在此显式启动。
        if let path = UserDefaults.standard.string(forKey: Self.lastFolderKey) {
            if FileManager.default.fileExists(atPath: path) {
                let url = URL(fileURLWithPath: path)
                rootFolderURL = url
                addRecentFolder(url)
                fileWatcher.start(at: url)
                showSidebar = true
                refreshFileTree()
            } else {
                UserDefaults.standard.removeObject(forKey: Self.lastFolderKey)
            }
        }
    }

    // MARK: - 自动保存

    /// 停止输入 1s 后自动保存；每次编辑重置计时
    private func scheduleAutoSave() {
        autoSaveWorkItem?.cancel()
        guard autoSaveEnabled, isModified, selectedFileURL != nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.saveFile() }
        autoSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    /// 立即落盘未保存内容（切换文件/退出前调用）。返回是否全部落盘
    @discardableResult
    func flushAutoSave() -> Bool {
        autoSaveWorkItem?.cancel()
        autoSaveWorkItem = nil
        guard isModified else { return true }
        return saveFile()
    }

    // MARK: - 文件操作

    /// 打开文件夹选择面板
    func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选择包含 Markdown 文件的文件夹"

        if panel.runModal() == .OK, let url = panel.url {
            setWorkspace(url)
        }
    }

    /// 打开最近文件夹
    func openRecentFolder(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            showError(message: "文件夹不存在或已被移动：\(url.path)")
            return
        }
        setWorkspace(url)
    }

    /// 切换工作区并刷新文件树
    private func setWorkspace(_ url: URL) {
        rootFolderURL = url
        showSidebar = true
        refreshFileTree()
    }

    /// 刷新文件树（保持选中态）。无工作区但有当前文件时，读取其所在目录。
    /// 后台扫描，避免大目录卡 UI；用代数防止乱序回写。
    func refreshFileTree() {
        let target: URL?
        if let url = rootFolderURL {
            target = url
        } else if let fileURL = selectedFileURL {
            target = fileURL.deletingLastPathComponent()
        } else {
            return
        }
        guard let dir = target else { return }

        if rootFolderURL == nil {
            rootFolderURL = dir
            showSidebar = true
        }

        scanGeneration += 1
        let generation = scanGeneration
        Task.detached(priority: .userInitiated) { [weak self] in
            let tree = FileService.shared.scanDirectory(at: dir)
            guard let self else { return }
            await MainActor.run {
                guard generation == self.scanGeneration else { return }
                self.fileTree = tree
            }
        }
    }

    /// 选择文件：自动保存开启时先落盘再切换；关闭时弹确认框
    func selectFile(_ item: FileItem) {
        selectFile(url: item.url)
    }

    func selectFile(url: URL, force: Bool = false) {
        // 已是当前文件，不重复加载
        if selectedFileURL == url { return }

        if isModified && !force {
            if autoSaveEnabled {
                guard flushAutoSave() else {
                    showError(message: "保存当前文件失败，已取消切换。请检查文件是否可写。")
                    return
                }
            } else {
                pendingAction = .select(url)
                showSaveBeforeSwitchAlert = true
                return
            }
        }

        loadFile(url: url)
    }

    /// 直接加载文件内容（不检查未保存状态，由调用方保证）
    private func loadFile(url: URL) {
        do {
            let content = try FileService.shared.loadFile(at: url)
            selectedFileURL = url
            editorContent = content
            isModified = false
            loadGeneration += 1 // 驱动编辑器清 undo 栈、光标回开头（外部重载同样生效）
            loadedFileDate = FileService.shared.modificationDate(of: url)
            // 加载时立即渲染，不等防抖
            renderedHTML = MarkdownParser.renderBody(content)
            characterCount = content.count
            lineCount = content.isEmpty ? 0 : content.components(separatedBy: "\n").count
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    /// 外部直接打开文件（双击 .md / onOpenURL）
    func openExternalFile(_ url: URL) {
        guard FileService.isMarkdownFile(url) else {
            showError(message: "仅支持打开 Markdown 文件（.md / .markdown）")
            return
        }
        if isModified {
            if autoSaveEnabled {
                guard flushAutoSave() else {
                    showError(message: "保存当前文件失败，无法打开新文件。请检查文件是否可写。")
                    return
                }
            } else {
                pendingAction = .openExternal(url)
                showSaveBeforeSwitchAlert = true
                return
            }
        }
        // 如果该文件在当前工作区内，直接选中
        // 用 path + "/" 防止 /doc 匹配 /docs 这类误判
        if let root = rootFolderURL,
           url.path.hasPrefix(root.path + "/") || url.path == root.path {
            loadFile(url: url)
        } else {
            // 不在工作区内：把该文件所在目录设为工作区，侧边栏自动显示同级文件
            setWorkspace(url.deletingLastPathComponent())
            loadFile(url: url)
        }
    }

    /// 保存当前文件。返回是否成功（失败时已给出相应提示）
    @discardableResult
    func saveFile() -> Bool {
        guard let url = selectedFileURL else { return false }
        // 无修改时只需撤销挂起的自动保存，避免残留 workItem 稍后覆盖外部修改
        guard isModified else {
            autoSaveWorkItem?.cancel()
            autoSaveWorkItem = nil
            return true
        }
        // 写盘前检测外部修改：磁盘 mtime 与已知基线不一致时暂停保存，等用户在横幅上裁决
        if let diskDate = FileService.shared.modificationDate(of: url),
           let known = loadedFileDate,
           abs(diskDate.timeIntervalSince(known)) > 0.5 {
            externalFileChanged = true
            return false
        }
        do {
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

    /// 新建文件。可指定目录，默认用工作区根目录；无工作区时取当前文件所在目录
    func createFile(in directory: URL? = nil) {
        let root: URL
        if let dir = directory {
            root = dir
        } else if let r = rootFolderURL {
            root = r
        } else if let fileURL = selectedFileURL {
            // 无工作区但有当前文件：取其所在目录作为工作区
            let dir = fileURL.deletingLastPathComponent()
            setWorkspace(dir)
            root = dir
        } else {
            showError(message: "请先打开一个文件夹，再新建文件。")
            return
        }
        // 生成不重名的文件名
        var name = "未命名.md"
        var counter = 1
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) {
            name = "未命名 \(counter).md"
            counter += 1
        }
        // 先落盘当前修改（失败则不创建新文件，避免残留空文件）
        if isModified {
            guard flushAutoSave() else {
                showError(message: "保存当前文件失败，已取消新建。请检查文件是否可写。")
                return
            }
        }
        do {
            let url = try FileService.shared.createFile(in: root, named: name)
            loadFile(url: url)
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    /// 新建文件夹。可指定目录，默认用工作区根目录
    func createFolder(in directory: URL? = nil) {
        let root: URL
        if let dir = directory {
            root = dir
        } else if let r = rootFolderURL {
            root = r
        } else {
            showError(message: "请先打开一个文件夹，再新建文件夹。")
            return
        }
        var name = "新建文件夹"
        var counter = 1
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) {
            name = "新建文件夹 \(counter)"
            counter += 1
        }
        do {
            try FileService.shared.createFolder(in: root, named: name)
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    /// 删除文件/文件夹（移入废纸篓）
    func deleteFile(_ item: FileItem) {
        do {
            try FileService.shared.deleteFile(at: item.url)
            // 删除范围覆盖当前文件则清空编辑器（含删除所在文件夹的情况）
            if let current = selectedFileURL,
               current == item.url || current.path.hasPrefix(item.url.path + "/") {
                selectedFileURL = nil
                editorContent = ""
                renderedHTML = ""
                isModified = false
                loadedFileDate = nil
                characterCount = 0
                lineCount = 0
            }
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    /// 重命名文件/文件夹
    func renameFile(_ item: FileItem, to newName: String) {
        do {
            let newURL = try FileService.shared.renameFile(at: item.url, to: newName)
            if let current = selectedFileURL {
                if current == item.url {
                    selectedFileURL = newURL
                    loadedFileDate = FileService.shared.modificationDate(of: newURL)
                } else if current.path.hasPrefix(item.url.path + "/") {
                    // 重命名的是当前文件所在的文件夹：同步路径前缀
                    let suffix = String(current.path.dropFirst(item.url.path.count))
                    selectedFileURL = newURL.appendingPathComponent(suffix)
                }
            }
            refreshFileTree()
        } catch {
            showError(message: error.localizedDescription)
        }
    }

    // MARK: - 外部修改检测

    /// 当前文件在磁盘上被外部修改时给出提示（自己保存写盘不算）
    private func checkExternalChange() {
        guard let url = selectedFileURL, !isModified else { return }
        guard let diskDate = FileService.shared.modificationDate(of: url) else {
            // 文件被外部删除，且内存无修改 → 提示
            externalFileChanged = true
            return
        }
        if let known = loadedFileDate, abs(diskDate.timeIntervalSince(known)) > 0.5 {
            externalFileChanged = true
        }
    }

    /// 放弃内存修改，重新加载磁盘上的文件。
    /// 文件已被外部删除时关闭该文件，避免编辑后静默重建。
    func reloadFromDisk() {
        guard let url = selectedFileURL else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            selectedFileURL = nil
            editorContent = ""
            renderedHTML = ""
            isModified = false
            loadedFileDate = nil
            characterCount = 0
            lineCount = 0
            externalFileChanged = false
            return
        }
        externalFileChanged = false
        loadFile(url: url)
    }

    /// 保留内存版本、接受磁盘当前状态为已知基线（之后保存不再拦截）
    func ignoreExternalChange() {
        externalFileChanged = false
        if let url = selectedFileURL {
            loadedFileDate = FileService.shared.modificationDate(of: url)
        }
    }

    // MARK: - 未保存确认对话框的回调

    /// 用户点"保存"
    func confirmSaveAndProceed() {
        showSaveBeforeSwitchAlert = false
        let action = pendingAction
        pendingAction = nil
        guard saveFile() else { return } // 保存失败：中止，保留现场
        switch action {
        case .select(let url):
            loadFile(url: url)
        case .openExternal(let url):
            openExternalFile(url) // 重放完整外部打开逻辑（含工作区切换）
        case .close(let closeAction):
            closeAction()
        case nil:
            break
        }
    }

    /// 用户点"不保存"
    func confirmDiscardAndProceed() {
        showSaveBeforeSwitchAlert = false
        let action = pendingAction
        pendingAction = nil
        isModified = false
        switch action {
        case .select(let url):
            loadFile(url: url)
        case .openExternal(let url):
            openExternalFile(url) // 重放完整外部打开逻辑（含工作区切换）
        case .close(let closeAction):
            closeAction()
        case nil:
            break
        }
    }

    /// 用户点"取消"
    func cancelSwitch() {
        // 取消的是退出/关窗确认：必须回复系统，否则 terminateLater 的会话悬挂
        if case .close = pendingAction {
            NSApp.reply(toApplicationShouldTerminate: false)
        }
        pendingAction = nil
        showSaveBeforeSwitchAlert = false
    }

    // MARK: - 退出/关窗前检查

    /// 退出前落盘检查。返回 terminate 决定；需要用户确认时挂起动作并弹框
    func handleApplicationTerminate() -> NSApplication.TerminateReply {
        // 先提交输入法组字，避免组中内容不经过 textDidChange 而丢失
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
           textView.hasMarkedText() {
            textView.unmarkText()
            editorContent = textView.string
            isModified = true
        }
        if !isModified {
            return .terminateNow
        }
        if autoSaveEnabled, flushAutoSave(), !isModified {
            return .terminateNow
        }
        pendingAction = .close { NSApp.reply(toApplicationShouldTerminate: true) }
        showSaveBeforeSwitchAlert = true
        return .terminateLater
    }

    // MARK: - 最近文件夹

    private func loadRecentFolders() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.recentFoldersKey) ?? []
        recentFolders = paths
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func addRecentFolder(_ url: URL) {
        var list = recentFolders.filter { $0.path != url.path }
        list.insert(url, at: 0)
        if list.count > Self.maxRecentFolders {
            list = Array(list.prefix(Self.maxRecentFolders))
        }
        recentFolders = list
        UserDefaults.standard.set(list.map(\.path), forKey: Self.recentFoldersKey)
    }

    // MARK: - 错误展示

    private func showError(message: String) {
        errorMessage = message
        showError = true
    }
}
