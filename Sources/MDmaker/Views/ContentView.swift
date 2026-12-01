import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var editorState: EditorState
    /// 编辑器视口顶部精确行号与比例（双向同步用）
    @State private var editorTopLine: Double = 1.0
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

            // 主工作区：左侧文件树 + 中部（阅读 / 双栏实时编辑 / 纯源码） + 右侧大纲目录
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
                        .frame(width: 230)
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
        .onChange(of: editorState.loadGeneration) { _, _ in
            editorTopLine = 1.0
            editorScrollRatio = 0
            cursorLine = 1
            cursorColumn = 1
        }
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
        .alert("操作提示", isPresented: $editorState.showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(editorState.errorMessage ?? "发生未知错误")
        }
    }

    // MARK: - 全局常驻顶部工具栏（黄金三段式对称布局 + 大尺寸图文模式胶囊）

    private var globalToolbar: some View {
        ZStack {
            HStack(spacing: 10) {
                // 左区：侧边栏、打开、新建 + 紧凑型当前文档菜单
                HStack(spacing: 4) {
                    ToolbarIconButton(
                        icon: "sidebar.leading",
                        isActive: editorState.showSidebar,
                        help: "切换文件侧边栏 (⌘\\)"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            editorState.showSidebar.toggle()
                        }
                    }

                    ToolbarIconButton(
                        icon: "folder",
                        help: "打开文档或文件夹... (⌘O)"
                    ) {
                        editorState.openDocumentOrFolder()
                    }

                    ToolbarIconButton(
                        icon: "square.and.pencil",
                        help: "新建 Markdown 文档 (⌘N)"
                    ) {
                        editorState.requestCreateFile()
                    }
                }

                Divider()
                    .frame(height: 18)

                documentTitleMenu

                Spacer(minLength: 16)

                // 右区：页内查找 + 排版字号 + 大纲目录
                if editorState.selectedFileURL != nil {
                    HStack(spacing: 4) {
                        ToolbarIconButton(
                            icon: "magnifyingglass",
                            isActive: editorState.showPreviewFindBar,
                            help: "在文档中查找 (⌘F)"
                        ) {
                            editorState.triggerFind()
                        }

                        Menu {
                            Button("放大字号 (⌘+)") { editorState.zoomIn() }
                            Button("缩小字号 (⌘-)") { editorState.zoomOut() }
                            Button("重置字号 100% (⌘0)") { editorState.resetZoom() }
                                .disabled(abs(editorState.zoomScale - 1.0) < 0.01)
                            Divider()
                            Toggle("宽屏阅读版心", isOn: $editorState.wideReadingLayout)
                        } label: {
                            HStack(spacing: 2) {
                                Image(systemName: "textformat.size")
                                    .font(.system(size: 14, weight: .medium))
                            }
                            .frame(width: 32, height: 28)
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("字号缩放与阅读版心")

                        ToolbarIconButton(
                            icon: "list.bullet.indent",
                            isActive: editorState.showTOC,
                            help: "切换文档大纲目录 (⌘⇧T)"
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                editorState.showTOC.toggle()
                            }
                        }
                    }
                }
            }

            // 中区视觉重心：大尺寸图文三态切换器 [ 📖 阅读 | ◫ 双栏编辑 | </> 纯源码 ]
            if editorState.selectedFileURL != nil {
                ModeSwitcherBar(selection: Binding(
                    get: { editorState.viewMode },
                    set: { newMode in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            editorState.viewMode = newMode
                        }
                    }
                ))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var documentTitleMenu: some View {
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
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.accentColor.opacity(0.85))
                    Text(fileURL.lastPathComponent)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if editorState.isModified {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 4)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .frame(maxWidth: 240, alignment: .leading)
            .help(fileURL.path)
        } else {
            Text("MDmaker")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 主文档内容区（编辑器保活 + 可拖拽分栏比例 + 欢迎空状态）

    @ViewBuilder
    private var mainDocumentArea: some View {
        if editorState.selectedFileURL == nil {
            welcomeEmptyView
        } else {
            GeometryReader { geo in
                let totalW = max(geo.size.width, 1)
                let dividerW: CGFloat = editorState.viewMode == .split ? 6 : 0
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
                    // 左侧编辑器（保活，保留光标与 Undo 栈）
                    EditorView(
                        editorTopLine: $editorTopLine,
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

                    // 右侧实时阅读预览（保活，切换不闪白）
                    PreviewView(editorTopLine: editorTopLine, scrollRatio: editorScrollRatio)
                        .frame(width: previewW)
                        .opacity(editorState.viewMode.showsPreview ? 1 : 0)
                        .allowsHitTesting(editorState.viewMode.showsPreview)
                        .clipped()
                }
            }
        }
    }

    // MARK: - 欢迎空状态

    private var welcomeEmptyView: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(.secondary.opacity(0.65))

                Text("打开 Markdown 文档或工作区")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("支持直接拖入 .md 文件或文件夹 · ⌘O 打开 · ⌘N 新建")
                    .font(.system(size: 12.5))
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
                .frame(width: 440)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    // MARK: - 全局底部状态栏

    private var globalStatusBar: some View {
        HStack(spacing: 14) {
            Text("\(editorState.wordCount) 字 · \(editorState.characterCount) 字符 · \(editorState.lineCount) 行")

            if editorState.estimatedReadingMinutes > 0 {
                Text("约 \(editorState.estimatedReadingMinutes) 分钟阅读")
            }

            if editorState.viewMode.showsEditor {
                Text("第 \(cursorLine) 行，第 \(cursorColumn) 列")
            } else {
                Text("提示：双击任意段落可直接进入双栏定位编辑 (⌘E)")
                    .foregroundStyle(.tertiary)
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
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var saveStatusLabel: some View {
        if editorState.externalFileChanged {
            Label("外部已修改，暂停保存", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.orange)
        } else if editorState.autoSaveEnabled {
            Label(
                editorState.isModified ? "正在同步保存…" : "已保存",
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

// MARK: - 大尺寸图文三态胶囊切换器 [ 📖 阅读 | ◫ 双栏编辑 | </> 纯源码 ]

private struct ModeSwitcherBar: View {
    @Binding var selection: ViewMode

    var body: some View {
        HStack(spacing: 3) {
            ForEach(ViewMode.allCases) { mode in
                ModeTabButton(
                    mode: mode,
                    isSelected: selection == mode
                ) {
                    selection = mode
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.065))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }
}

private struct ModeTabButton: View {
    let mode: ViewMode
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: mode.iconName)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

                Text(mode.label)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 5)
            .background(
                Group {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .shadow(color: Color.black.opacity(0.10), radius: 2, x: 0, y: 1)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    }
                }
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(mode.helpText)
    }
}

// MARK: - 顶栏标准大热区图标按钮

private struct ToolbarIconButton: View {
    let icon: String
    var isActive: Bool = false
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14.5, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isActive
                                ? Color.accentColor.opacity(0.12)
                                : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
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

// MARK: - 可拖拽纵向分割条

struct VerticalSplitDivider: View {
    let onDrag: (CGFloat) -> Void
    var onDoubleClick: (() -> Void)? = nil
    @State private var isHovered = false
    @State private var dragTracker = DragDeltaTracker()

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)

            if isHovered {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.5))
                    .frame(width: 3)
            }
        }
        .frame(width: 6)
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
        .help("左右拖拽调整比例，双击恢复 50:50 对半分")
    }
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
            window.isReleasedWhenClosed = false
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard editorState.handleWindowShouldClose(sender) else {
                return false
            }
            sender.orderOut(nil)
            return false
        }
    }
}
