import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var editorState: EditorState
    /// 编辑器滚动比例（0~1），由编辑器写入、预览读取
    @State private var editorScrollRatio: CGFloat = 0
    /// 光标行列（编辑态下底部状态栏展示）
    @State private var cursorLine: Int = 1
    @State private var cursorColumn: Int = 1
    /// 拖拽文件进入窗口的高亮态
    @State private var isDropTargeted: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            globalToolbar
            Divider()

            if editorState.externalFileChanged {
                externalChangeBanner
            }

            // 主工作区：左侧文件树 + 中部（编辑/阅读分栏） + 右侧大纲目录
            HStack(spacing: 0) {
                if editorState.showSidebar {
                    FileBrowserView()
                        .frame(width: editorState.sidebarWidth)

                    VerticalSplitDivider { delta in
                        let updated = editorState.sidebarWidth + delta
                        editorState.sidebarWidth = min(440, max(180, updated))
                    }
                }

                mainDocumentArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if editorState.showTOC && editorState.selectedFileURL != nil {
                    Divider()
                    TableOfContentsView()
                        .frame(width: 220)
                        .transition(.move(edge: .trailing))
                }
            }

            if editorState.selectedFileURL != nil {
                Divider()
                globalStatusBar
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .background(WindowCloseInterceptor(editorState: editorState))
        .navigationTitle(windowTitle)
        .onAppear {
            AppDelegate.sharedEditorState = editorState
        }
        // 切换文件时归零滚动同步比例与光标显示，防止旧文件的滚动比例污染新文件
        .onChange(of: editorState.loadGeneration) { _, _ in
            editorScrollRatio = 0
            cursorLine = 1
            cursorColumn = 1
        }
        // 拖拽 .md 文件或文件夹进窗口直接打开
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    editorState.openDroppedOrPickedURL(url, explicitWorkspaceIfDirectory: true)
                }
            }
            return true
        }
        // 未保存确认对话框
        .alert("有未保存的修改", isPresented: $editorState.showSaveBeforeSwitchAlert) {
            Button("保存") {
                editorState.confirmSaveAndProceed()
            }
            Button("不保存", role: .destructive) {
                editorState.confirmDiscardAndProceed()
            }
            Button("取消", role: .cancel) {
                editorState.cancelSwitch()
            }
        } message: {
            let name = editorState.selectedFileURL?.lastPathComponent ?? "当前文件"
            Text("是否保存对「\(name)」的修改？")
        }
        // 错误提示
        .alert("操作提示", isPresented: $editorState.showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(editorState.errorMessage ?? "发生未知错误")
        }
    }

    // MARK: - 全局常驻顶部工具栏（阅读/分栏/编辑全模式统一可见）

    private var globalToolbar: some View {
        HStack(spacing: 10) {
            // 左区：侧边栏、打开、新建
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        editorState.showSidebar.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 14))
                        .foregroundStyle(editorState.showSidebar ? Color.accentColor : Color.primary)
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .help("切换文件侧边栏 (⌘\\)")

                Button {
                    editorState.openDocumentOrFolder()
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 13.5))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .help("打开文档或文件夹... (⌘O)")

                Button {
                    editorState.requestCreateFile()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13.5))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .help("新建 Markdown 文档 (⌘N)")
            }

            Divider()
                .frame(height: 16)

            // 中区：当前文档标题与路径操作菜单
            if let fileURL = editorState.selectedFileURL {
                Menu {
                    Text(fileURL.path)
                    Divider()
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    }
                    Button("复制文件路径") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(fileURL.path, forType: .string)
                    }
                    Button("将所在目录设为工作区") {
                        editorState.promoteCurrentFileDirectoryToWorkspace()
                    }
                    Divider()
                    Button("导出为 HTML...") {
                        ExportService.exportHTML(
                            bodyHTML: editorState.staticExportHTML,
                            sourceFileURL: fileURL
                        )
                    }
                    Button("导出为 PDF...") {
                        ExportService.exportPDF(
                            bodyHTML: editorState.staticExportHTML,
                            sourceFileURL: fileURL
                        )
                    }
                    Divider()
                    Button("关闭当前文档") {
                        if editorState.isModified && !editorState.autoSaveEnabled {
                            _ = editorState.flushAutoSave()
                        } else {
                            if editorState.autoSaveEnabled { _ = editorState.flushAutoSave() }
                            editorState.closeCurrentDocument()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text(fileURL.lastPathComponent)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if editorState.isModified {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6, height: 6)
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)
                .help(fileURL.path)
            } else {
                Text("MDmaker")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            // 右区：三态视图选择器 + 页内搜索 + 排版缩放 + TOC 大纲
            if editorState.selectedFileURL != nil {
                Picker("", selection: $editorState.viewMode) {
                    ForEach(ViewMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 156)
                .controlSize(.small)
                .help("切换视图模式：阅读 (⌘1) / 分栏 (⌘2) / 编辑 (⌘3)，或按 ⌘E 快速切换")

                Divider()
                    .frame(height: 16)

                Button {
                    editorState.triggerFind()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13.5))
                        .foregroundStyle(editorState.showPreviewFindBar ? Color.accentColor : Color.primary)
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .help("在文档中查找 (⌘F)")

                Menu {
                    Button("放大字号 (⌘+)") { editorState.zoomIn() }
                    Button("缩小字号 (⌘-)") { editorState.zoomOut() }
                    Button("实际大小 100% (⌘0)") { editorState.resetZoom() }
                        .disabled(abs(editorState.zoomScale - 1.0) < 0.01)
                    Divider()
                    Toggle("宽屏阅读版心", isOn: $editorState.wideReadingLayout)
                } label: {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 13.5))
                        .frame(width: 26, height: 24)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("字号缩放与阅读版心")

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        editorState.showTOC.toggle()
                    }
                } label: {
                    Image(systemName: "list.bullet.indent")
                        .font(.system(size: 14))
                        .foregroundStyle(editorState.showTOC ? Color.accentColor : Color.primary)
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .help("切换文档大纲目录 (⌘⇧T)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 主文档内容区（编辑器保活 + 可拖拽分栏比例 + 欢迎空状态）

    @ViewBuilder
    private var mainDocumentArea: some View {
        if editorState.selectedFileURL == nil {
            welcomeEmptyView
        } else {
            GeometryReader { geo in
                let totalW = max(geo.size.width, 1)
                let dividerW: CGFloat = editorState.viewMode == .split ? 5 : 0
                let availableW = max(totalW - dividerW, 1)
                let editorW: CGFloat = {
                    switch editorState.viewMode {
                    case .read: return 0
                    case .source: return availableW
                    case .split: return floor(availableW * CGFloat(editorState.splitEditorFraction))
                    }
                }()
                let previewW: CGFloat = {
                    switch editorState.viewMode {
                    case .read: return availableW
                    case .source: return 0
                    case .split: return max(0, availableW - editorW)
                    }
                }()

                HStack(spacing: 0) {
                    // 编辑器保活（切到阅读模式时 0 宽隐藏，保留 undo 栈与光标位置）
                    EditorView(
                        scrollRatio: $editorScrollRatio,
                        cursorLine: $cursorLine,
                        cursorColumn: $cursorColumn
                    )
                    .frame(width: editorW)
                    .opacity(editorState.viewMode.showsEditor ? 1 : 0)
                    .allowsHitTesting(editorState.viewMode.showsEditor)
                    .clipped()

                    if editorState.viewMode == .split {
                        VerticalSplitDivider(
                            onDrag: { delta in
                                let newEditorW = editorW + delta
                                let fraction = Double(newEditorW / availableW)
                                editorState.splitEditorFraction = min(0.75, max(0.25, fraction))
                            },
                            onDoubleClick: {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    editorState.splitEditorFraction = 0.5
                                }
                            }
                        )
                    }

                    // 预览保活（切到纯源码模式时 0 宽隐藏，避免 WebView 重建闪烁）
                    PreviewView(scrollRatio: editorScrollRatio)
                        .frame(width: previewW)
                        .opacity(editorState.viewMode.showsPreview ? 1 : 0)
                        .allowsHitTesting(editorState.viewMode.showsPreview)
                        .clipped()
                }
            }
        }
    }

    // MARK: - 欢迎空状态（带最近阅读文档与文件夹一键直达）

    private var welcomeEmptyView: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(.secondary.opacity(0.65))

                Text("打开 Markdown 文档或工作区")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)

                Text("支持直接拖入 .md 文件或文件夹 · ⌘O 打开 · ⌘N 新建")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button("打开文件或文件夹...") {
                    editorState.openDocumentOrFolder()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("新建文档...") {
                    editorState.requestCreateFile()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            if !editorState.recentFiles.isEmpty || !editorState.recentFolders.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("最近使用")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 2) {
                        ForEach(editorState.recentFiles.prefix(5), id: \.path) { fileURL in
                            WelcomeRecentRow(
                                icon: "doc.text",
                                title: fileURL.lastPathComponent,
                                subtitle: (fileURL.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
                            ) {
                                editorState.openRecentFile(fileURL)
                            }
                        }
                        ForEach(editorState.recentFolders.prefix(3), id: \.path) { dirURL in
                            WelcomeRecentRow(
                                icon: "folder",
                                title: dirURL.lastPathComponent,
                                subtitle: (dirURL.path as NSString).abbreviatingWithTildeInPath
                            ) {
                                editorState.openRecentFolder(dirURL)
                            }
                        }
                    }
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                    )
                }
                .frame(width: 420)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    // MARK: - 全局底部状态栏（阅读与编辑模式共享）

    private var globalStatusBar: some View {
        HStack(spacing: 14) {
            Text("\(editorState.wordCount) 字 · \(editorState.characterCount) 字符 · \(editorState.lineCount) 行")

            if editorState.estimatedReadingMinutes > 0 {
                Text("约 \(editorState.estimatedReadingMinutes) 分钟阅读")
            }

            if editorState.viewMode.showsEditor {
                Text("第 \(cursorLine) 行，第 \(cursorColumn) 列")
            }

            Spacer()

            if abs(editorState.zoomScale - 1.0) >= 0.01 {
                Button("\(Int((editorState.zoomScale * 100).rounded()))%") {
                    editorState.resetZoom()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11, design: .monospaced))
                .help("点击重置缩放为 100% (⌘0)")
            }

            saveStatusLabel
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var saveStatusLabel: some View {
        if editorState.externalFileChanged {
            Label("外部已修改，暂停保存", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.orange)
        } else if editorState.autoSaveEnabled {
            Label(
                editorState.isModified ? "即将自动保存…" : "已保存",
                systemImage: editorState.isModified ? "circle.dotted" : "checkmark.circle"
            )
            .foregroundStyle(editorState.isModified ? Color.secondary : Color.green)
        } else if editorState.isModified {
            Button {
                _ = editorState.saveFile()
            } label: {
                Label("未保存 (点击保存)", systemImage: "pencil.tip.crop.circle.badge.exclamationmark")
                    .foregroundStyle(Color.orange)
            }
            .buttonStyle(.borderless)
        } else {
            Label("已保存", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 窗口标题与外部冲突提示条

    private var windowTitle: String {
        guard let fileName = editorState.selectedFileURL?.lastPathComponent else {
            return "MDmaker"
        }
        return editorState.isModified ? "\(fileName) — 已修改" : fileName
    }

    private var externalChangeBanner: some View {
        let fileExists = editorState.selectedFileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let fileName = editorState.selectedFileURL?.lastPathComponent ?? "当前文件"

        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)

            Text(fileExists
                 ? "「\(fileName)」在磁盘上已被其他程序修改，自动保存已暂停"
                 : "「\(fileName)」在磁盘上已被外部删除")
                .font(.system(size: 12.5))

            Spacer()

            if fileExists {
                Button("放弃本地改动并重载") {
                    editorState.reloadFromDisk()
                }
                .controlSize(.small)

                Button("保留我的版本并覆盖") {
                    editorState.keepLocalVersionAndSave()
                }
                .controlSize(.small)
            } else {
                Button("关闭文档") {
                    editorState.closeCurrentDocument()
                }
                .controlSize(.small)

                Button("重新保存到磁盘") {
                    editorState.keepLocalVersionAndSave()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(Divider(), alignment: .bottom)
    }
}

// MARK: - 欢迎页最近打开项

private struct WelcomeRecentRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18)

                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()

                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - 可拖拽纵向分割条（支持悬停拉伸光标与双击重置）

struct VerticalSplitDivider: View {
    let onDrag: (CGFloat) -> Void
    var onDoubleClick: (() -> Void)? = nil
    @State private var isHovered = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)

            if isHovered {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.45))
                    .frame(width: 3)
            }
        }
        .frame(width: 5)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !isHovered {
                isHovered = true
                NSCursor.resizeLeftRight.push()
            } else if !hovering && isHovered {
                isHovered = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    // 以增量方式通知父级（每次读取 translation 与上一次的差值）
                    dragTracker.report(currentX: value.location.x, startX: value.startLocation.x, handler: onDrag)
                }
                .onEnded { _ in
                    dragTracker.reset()
                }
        )
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                onDoubleClick?()
            }
        )
    }

    @State private var dragTracker = DragDeltaTracker()
}

private final class DragDeltaTracker {
    private var lastX: CGFloat?

    func report(currentX: CGFloat, startX: CGFloat, handler: (CGFloat) -> Void) {
        let baseline = lastX ?? startX
        let delta = currentX - baseline
        lastX = currentX
        if abs(delta) > 0.1 {
            handler(delta)
        }
    }

    func reset() {
        lastX = nil
    }
}

// MARK: - 宿主窗口关闭拦截与 Dock 重唤醒注册

private struct WindowCloseInterceptor: NSViewRepresentable {
    let editorState: EditorState

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            AppDelegate.mainWindow = window
            context.coordinator.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.editorState = editorState
        if let window = nsView.window, AppDelegate.mainWindow !== window {
            AppDelegate.mainWindow = window
            context.coordinator.attach(to: window)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(editorState: editorState)
    }

    final class Coordinator: NSObject, NSWindowDelegate {
        var editorState: EditorState
        private weak var attachedWindow: NSWindow?

        init(editorState: EditorState) {
            self.editorState = editorState
        }

        func attach(to window: NSWindow) {
            guard attachedWindow !== window else { return }
            attachedWindow = window
            window.delegate = self
            // 防止关闭窗口时销毁底层窗口控制器，使 Dock 点击可秒级恢复显示
            window.isReleasedWhenClosed = false
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard editorState.handleWindowShouldClose(sender) else {
                return false
            }
            // 用 orderOut 隐藏而非销毁 SwiftUI 单例 Window，确保后续双击 .md 或点 Dock 图标 100% 正常唤起
            sender.orderOut(nil)
            return false
        }
    }
}
