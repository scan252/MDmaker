import SwiftUI
import AppKit

struct FileBrowserView: View {
    @EnvironmentObject var editorState: EditorState
    @State private var renamingItem: FileItem?
    @State private var renameText: String = ""
    @State private var deleteConfirmation: FileItem?

    private var filteredResult: (items: [FileItem], autoExpandIDs: Set<String>) {
        FileItem.filterTree(
            editorState.fileTree,
            query: editorState.sidebarFilterQuery,
            hideEmptyFolders: editorState.hideEmptyFolders
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            sidebarHeader
            Divider()
            filterBar
            Divider()

            let current = filteredResult
            if current.items.isEmpty {
                emptyTreePlaceholder
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(current.items) { item in
                            FileTreeNodeView(
                                item: item,
                                depth: 0,
                                isFiltering: !editorState.sidebarFilterQuery.trimmingCharacters(in: .whitespaces).isEmpty,
                                autoExpandIDs: current.autoExpandIDs,
                                onStartRename: { target in
                                    renamingItem = target
                                    renameText = target.name
                                },
                                onRequestDelete: { target in
                                    deleteConfirmation = target
                                }
                            )
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contextMenu {
                    workspaceContextMenu
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        // 删除确认
        .alert("移入废纸篓？", isPresented: Binding(
            get: { deleteConfirmation != nil },
            set: { if !$0 { deleteConfirmation = nil } }
        )) {
            Button("移入废纸篓", role: .destructive) {
                if let item = deleteConfirmation {
                    editorState.deleteFile(item)
                }
                deleteConfirmation = nil
            }
            Button("取消", role: .cancel) { deleteConfirmation = nil }
        } message: {
            Text(deleteConfirmation.map { item in
                let std = item.url.standardizedFileURL.path
                let coversCurrent = editorState.selectedFileURL.map {
                    let cur = $0.standardizedFileURL.path
                    return cur == std || cur.hasPrefix(std + "/")
                } ?? false
                let extra = (coversCurrent && editorState.isModified) ? "\n注意：当前文件有未保存的修改，将一并丢弃。" : ""
                return "确定要将「\(item.name)」移入废纸篓吗？可随时从废纸篓恢复。\(extra)"
            } ?? "")
        }
        // 重命名对话框
        .sheet(isPresented: Binding(
            get: { renamingItem != nil },
            set: { if !$0 { renamingItem = nil } }
        )) {
            if let target = renamingItem {
                NamePromptSheet(
                    title: target.isDirectory ? "重命名文件夹" : "重命名文件",
                    placeholder: target.isDirectory ? "文件夹名称" : "文件名",
                    initialName: renameText,
                    selectStemOnly: !target.isDirectory
                ) { finalName in
                    editorState.renameFile(target, to: finalName)
                    renamingItem = nil
                } onCancel: {
                    renamingItem = nil
                }
            }
        }
        // 新建文件 / 文件夹对话框
        .sheet(item: $editorState.creationRequest) { req in
            NamePromptSheet(
                title: req.kind == .file ? "新建 Markdown 文档" : "新建文件夹",
                subtitle: "位置：\(req.directory.lastPathComponent)",
                placeholder: req.kind == .file ? "文件名（自动补齐 .md）" : "文件夹名称",
                initialName: req.suggestedName,
                selectStemOnly: req.kind == .file
            ) { finalName in
                editorState.performCreation(req, finalName: finalName)
                editorState.creationRequest = nil
            } onCancel: {
                editorState.creationRequest = nil
            }
        }
    }

    // MARK: - 侧边栏顶栏

    private var sidebarHeader: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(editorState.rootFolderURL?.lastPathComponent ?? "未打开工作区")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if editorState.isTemporaryFolderContext && editorState.rootFolderURL != nil {
                        Text("临时")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                            .help("当前仅浏览单文件所在同级目录，点击右侧图钉可设为常驻工作区")
                    }
                }
            }

            Spacer(minLength: 4)

            if editorState.isTemporaryFolderContext && editorState.rootFolderURL != nil {
                Button {
                    editorState.promoteCurrentFileDirectoryToWorkspace()
                } label: {
                    Image(systemName: "pin")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .help("将此目录固定为常驻工作区")
            }

            Button {
                editorState.requestCreateFile()
            } label: {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 12.5))
            }
            .buttonStyle(.borderless)
            .help("新建文件 (⌘⇧N)")

            Button {
                editorState.requestCreateFolder()
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 12.5))
            }
            .buttonStyle(.borderless)
            .disabled(editorState.rootFolderURL == nil && editorState.selectedFileURL == nil)
            .help("新建文件夹")

            Menu {
                Toggle("隐藏无文档的空文件夹", isOn: $editorState.hideEmptyFolders)
                Divider()
                Button("全部展开") {
                    expandAllFolders(editorState.fileTree)
                }
                Button("全部收起") {
                    editorState.expandedFolderIDs.removeAll()
                }
                Divider()
                Button("刷新文件树 (⌘R)") {
                    editorState.refreshFileTree()
                }
                Button("切换工作区文件夹...") {
                    editorState.openFolder()
                }
                if let root = editorState.rootFolderURL {
                    Button("在 Finder 中显示工作区") {
                        NSWorkspace.shared.activateFileViewerSelecting([root])
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 12.5))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("目录选项")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - 过滤搜索框

    private var filterBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            TextField("筛选文件名…", text: $editorState.sidebarFilterQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !editorState.sidebarFilterQuery.isEmpty {
                Button {
                    editorState.sidebarFilterQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private var emptyTreePlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: editorState.rootFolderURL == nil ? "folder" : "doc.text.magnifyingglass")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text(editorState.rootFolderURL == nil
                 ? "尚未打开文件夹"
                 : (editorState.sidebarFilterQuery.isEmpty ? "目录中暂无 Markdown 文档" : "没有匹配的文件"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if editorState.rootFolderURL == nil {
                Button("打开文件夹...") {
                    editorState.openFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if editorState.sidebarFilterQuery.isEmpty {
                Button("新建文档") {
                    editorState.requestCreateFile()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .contextMenu {
            workspaceContextMenu
        }
    }

    @ViewBuilder
    private var workspaceContextMenu: some View {
        if editorState.rootFolderURL != nil {
            Button("新建文件...") {
                editorState.requestCreateFile()
            }
            Button("新建文件夹...") {
                editorState.requestCreateFolder()
            }
            Divider()
            Button("刷新文件树") {
                editorState.refreshFileTree()
            }
            if let root = editorState.rootFolderURL {
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([root])
                }
            }
        } else {
            Button("打开文件夹...") {
                editorState.openFolder()
            }
        }
    }

    private func expandAllFolders(_ items: [FileItem]) {
        for item in items where item.isDirectory {
            editorState.expandedFolderIDs.insert(item.id)
            if let children = item.children {
                expandAllFolders(children)
            }
        }
    }
}

// MARK: - 可控展开态的递归文件树节点（支持点击整行展开/折叠文件夹）

private struct FileTreeNodeView: View {
    @EnvironmentObject var editorState: EditorState
    let item: FileItem
    let depth: Int
    let isFiltering: Bool
    let autoExpandIDs: Set<String>
    let onStartRename: (FileItem) -> Void
    let onRequestDelete: (FileItem) -> Void
    @State private var isHovered = false

    private var isExpanded: Bool {
        if isFiltering && autoExpandIDs.contains(item.id) {
            return true
        }
        return editorState.expandedFolderIDs.contains(item.id)
    }

    private var isSelected: Bool {
        !item.isDirectory && editorState.selectedFileURL?.standardizedFileURL.path == item.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            rowView
                .contextMenu {
                    nodeContextMenu
                }

            if item.isDirectory && isExpanded, let children = item.children {
                ForEach(children) { child in
                    FileTreeNodeView(
                        item: child,
                        depth: depth + 1,
                        isFiltering: isFiltering,
                        autoExpandIDs: autoExpandIDs,
                        onStartRename: onStartRename,
                        onRequestDelete: onRequestDelete
                    )
                }
            }
        }
    }

    private var rowView: some View {
        HStack(spacing: 5) {
            if item.isDirectory {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
            } else {
                Spacer()
                    .frame(width: 12)
            }

            Image(systemName: item.isDirectory ? (isExpanded ? "folder.fill" : "folder") : "doc.text")
                .font(.system(size: 12.5))
                .foregroundStyle(isSelected ? Color.white : (item.isDirectory ? Color.accentColor : Color.secondary))

            Text(item.name)
                .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(depth) * 14 + 4)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(
                    isSelected
                        ? Color.accentColor
                        : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            if item.isDirectory {
                withAnimation(.easeInOut(duration: 0.15)) {
                    if editorState.expandedFolderIDs.contains(item.id) {
                        editorState.expandedFolderIDs.remove(item.id)
                    } else {
                        editorState.expandedFolderIDs.insert(item.id)
                    }
                }
            } else {
                editorState.selectFile(item)
            }
        }
        .help(item.url.path)
    }

    @ViewBuilder
    private var nodeContextMenu: some View {
        if item.isDirectory {
            Button("在此新建文件...") {
                editorState.requestCreateFile(in: item.url)
            }
            Button("在此新建文件夹...") {
                editorState.requestCreateFolder(in: item.url)
            }
            Divider()
        }
        Button("在 Finder 中显示") {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }
        Button("复制完整路径") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.url.path, forType: .string)
        }
        Divider()
        Button("重命名...") {
            onStartRename(item)
        }
        Divider()
        Button("移入废纸篓...", role: .destructive) {
            onRequestDelete(item)
        }
    }
}

// MARK: - 通用名称输入弹窗（新建与重命名共用，打开即自动聚焦）

struct NamePromptSheet: View {
    let title: String
    var subtitle: String? = nil
    let placeholder: String
    let initialName: String
    var selectStemOnly: Bool = false
    let onConfirm: (String) -> Void
    let onCancel: () -> Void

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    init(
        title: String,
        subtitle: String? = nil,
        placeholder: String,
        initialName: String,
        selectStemOnly: Bool = false,
        onConfirm: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.placeholder = placeholder
        self.initialName = initialName
        self.selectStemOnly = selectStemOnly
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        // 对文件默认填入主文件名（保存时若未带 .md 会自动补齐，避免用户每次手删 .md）
        if selectStemOnly, FileService.isMarkdownFile(URL(fileURLWithPath: initialName)) {
            let stem = (initialName as NSString).deletingPathExtension
            _text = State(initialValue: stem)
        } else {
            _text = State(initialValue: initialName)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit { submit() }

            HStack {
                Spacer()
                Button("取消") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("确定") {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onConfirm(trimmed)
    }
}
