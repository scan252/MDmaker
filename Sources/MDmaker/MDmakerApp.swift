import SwiftUI
import AppKit

@main
struct MDmakerApp: App {
    @StateObject private var editorState = EditorState()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("MDmaker", id: "main") {
            ContentView()
                .environmentObject(editorState)
                .frame(minWidth: 820, minHeight: 560)
                .onOpenURL { url in
                    AppDelegate.showMainWindowIfNeeded()
                    editorState.openExternalFile(url)
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1120, height: 760)
        .commands {
            // MARK: - 文件菜单
            CommandGroup(replacing: .newItem) {
                Button("新建文档...") {
                    AppDelegate.showMainWindowIfNeeded()
                    editorState.requestCreateFile()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("在当前目录快速新建") {
                    AppDelegate.showMainWindowIfNeeded()
                    editorState.createFile()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("打开...") {
                    AppDelegate.showMainWindowIfNeeded()
                    editorState.openDocumentOrFolder()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("打开文件夹...") {
                    AppDelegate.showMainWindowIfNeeded()
                    editorState.openFolder()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                if !editorState.recentFiles.isEmpty || !editorState.recentFolders.isEmpty {
                    Menu("打开最近使用") {
                        if !editorState.recentFiles.isEmpty {
                            Section("最近文档") {
                                ForEach(editorState.recentFiles, id: \.path) { url in
                                    Button(url.lastPathComponent) {
                                        AppDelegate.showMainWindowIfNeeded()
                                        editorState.openRecentFile(url)
                                    }
                                }
                            }
                        }
                        if !editorState.recentFolders.isEmpty {
                            Section("最近工作区") {
                                ForEach(editorState.recentFolders, id: \.path) { url in
                                    Button(url.lastPathComponent) {
                                        AppDelegate.showMainWindowIfNeeded()
                                        editorState.openRecentFolder(url)
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("清除最近记录") {
                            editorState.clearRecentHistory()
                        }
                    }
                }

                Divider()

                Button("保存") {
                    _ = editorState.saveFile()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil || (!editorState.isModified && !editorState.externalFileChanged))

                Toggle("自动保存", isOn: $editorState.autoSaveEnabled)

                Divider()

                Button("导出为 HTML...") {
                    ExportService.exportHTML(
                        bodyHTML: editorState.staticExportHTML,
                        sourceFileURL: editorState.selectedFileURL
                    )
                }
                .disabled(editorState.selectedFileURL == nil || editorState.staticExportHTML.isEmpty)

                Button("导出为 PDF...") {
                    ExportService.exportPDF(
                        bodyHTML: editorState.staticExportHTML,
                        sourceFileURL: editorState.selectedFileURL
                    )
                }
                .disabled(editorState.selectedFileURL == nil || editorState.staticExportHTML.isEmpty)

                Divider()

                Button("刷新文件树") {
                    editorState.refreshFileTree()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(editorState.rootFolderURL == nil && editorState.selectedFileURL == nil)
            }

            // MARK: - 查找菜单增强（阅读模式与编辑模式统一响应 ⌘F / ⌘G）
            CommandGroup(after: .textEditing) {
                Divider()
                Button("在文档中查找...") {
                    editorState.triggerFind()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)

                Button("查找下一个") {
                    if editorState.showPreviewFindBar {
                        editorState.stepPreviewFind(forward: true)
                    } else if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                        let item = NSMenuItem()
                        item.tag = Int(NSTextFinder.Action.nextMatch.rawValue)
                        tv.performTextFinderAction(item)
                    }
                }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)

                Button("查找上一个") {
                    if editorState.showPreviewFindBar {
                        editorState.stepPreviewFind(forward: false)
                    } else if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                        let item = NSMenuItem()
                        item.tag = Int(NSTextFinder.Action.previousMatch.rawValue)
                        tv.performTextFinderAction(item)
                    }
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(editorState.selectedFileURL == nil)
            }

            // MARK: - 格式菜单
            CommandMenu("格式") {
                Button("加粗") {
                    NSApp.sendAction(#selector(EditorTextView.toggleBold), to: nil, from: nil)
                }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil || !editorState.viewMode.showsEditor)

                Button("斜体") {
                    NSApp.sendAction(#selector(EditorTextView.toggleItalic), to: nil, from: nil)
                }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil || !editorState.viewMode.showsEditor)

                Button("删除线") {
                    NSApp.sendAction(#selector(EditorTextView.toggleStrikethrough), to: nil, from: nil)
                }
                .keyboardShortcut("x", modifiers: [.command, .shift])
                .disabled(editorState.selectedFileURL == nil || !editorState.viewMode.showsEditor)

                Button("行内代码") {
                    NSApp.sendAction(#selector(EditorTextView.toggleInlineCode), to: nil, from: nil)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(editorState.selectedFileURL == nil || !editorState.viewMode.showsEditor)

                Divider()

                Button("插入链接") {
                    NSApp.sendAction(#selector(EditorTextView.insertLinkFromMenu), to: nil, from: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil || !editorState.viewMode.showsEditor)
            }

            // MARK: - 视图菜单（独立 Button 确保 ⌘1 / ⌘2 / ⌘3 快捷键 100% 生效）
            CommandMenu("视图") {
                Button(editorState.viewMode == .read ? "✓ 阅读模式" : "阅读模式") {
                    withAnimation(.easeInOut(duration: 0.2)) { editorState.viewMode = .read }
                }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)

                Button(editorState.viewMode == .split ? "✓ 双栏编辑（实时预览）" : "双栏编辑（实时预览）") {
                    withAnimation(.easeInOut(duration: 0.2)) { editorState.viewMode = .split }
                }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)

                Button(editorState.viewMode == .source ? "✓ 纯源码模式" : "纯源码模式") {
                    withAnimation(.easeInOut(duration: 0.2)) { editorState.viewMode = .source }
                }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)

                Divider()

                Button(editorState.viewMode == .read ? "进入双栏编辑" : "返回阅读模式") {
                    editorState.toggleReadEdit()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)

                Button("切换预览面板") {
                    editorState.togglePreviewPane()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(editorState.selectedFileURL == nil)

                Button("仅阅读模式") {
                    editorState.toggleReadOnlyMode()
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(editorState.selectedFileURL == nil)

                Divider()

                Toggle("显示文件侧边栏", isOn: $editorState.showSidebar.animation(.easeInOut(duration: 0.2)))
                    .keyboardShortcut("\\", modifiers: .command)

                Toggle("显示文档大纲", isOn: $editorState.showTOC.animation(.easeInOut(duration: 0.2)))
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(editorState.selectedFileURL == nil)

                Toggle("宽屏阅读版心", isOn: $editorState.wideReadingLayout)
                    .disabled(editorState.selectedFileURL == nil)

                Divider()

                Button("放大字号") {
                    editorState.zoomIn()
                }
                .keyboardShortcut("+", modifiers: .command)

                Button("缩小字号") {
                    editorState.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("实际大小 (100%)") {
                    editorState.resetZoom()
                }
                .keyboardShortcut("0", modifiers: .command)
            }
        }
    }
}

// MARK: - AppDelegate（窗口重唤醒、文件打开兜底与退出保护）

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var sharedEditorState: EditorState?
    static weak var mainWindow: NSWindow?

    static func showMainWindowIfNeeded() {
        if let win = mainWindow ?? NSApp.windows.first {
            if !win.isVisible || win.isMiniaturized {
                win.deminiaturize(nil)
                win.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Self.showMainWindowIfNeeded()
        }
        return true
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        Self.showMainWindowIfNeeded()
        guard let first = urls.first, let state = Self.sharedEditorState else { return }
        state.openDroppedOrPickedURL(first, explicitWorkspaceIfDirectory: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let state = AppDelegate.sharedEditorState else {
            return .terminateNow
        }
        return state.handleApplicationTerminate()
    }
}
