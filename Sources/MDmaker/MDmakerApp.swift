import SwiftUI
import AppKit

@main
struct MDmakerApp: App {
    @StateObject private var editorState = EditorState()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // 单实例窗口：所有窗口共享一份编辑状态，用 Window 场景禁用 ⌘N 开新窗口
        Window("MDmaker", id: "main") {
            ContentView()
                .environmentObject(editorState)
                .frame(minWidth: 800, minHeight: 600)
                .onOpenURL { url in
                    // 处理 Finder 双击 .md 文件打开
                    editorState.openExternalFile(url)
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1000, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
                Button("打开文件夹...") {
                    editorState.openFolder()
                }
                .keyboardShortcut("o", modifiers: .command)

                // 最近打开的文件夹
                if !editorState.recentFolders.isEmpty {
                    Menu("打开最近使用") {
                        ForEach(editorState.recentFolders, id: \.path) { url in
                            Button(url.lastPathComponent) {
                                editorState.openRecentFolder(url)
                            }
                        }
                    }
                }

                Divider()

                Button("新建文件") {
                    editorState.createFile()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(editorState.rootFolderURL == nil && editorState.selectedFileURL == nil)

                Button("保存") {
                    editorState.saveFile()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil || !editorState.isModified)

                Divider()

                Toggle("自动保存", isOn: $editorState.autoSaveEnabled)

                Divider()

                Button("导出为 HTML...") {
                    ExportService.exportHTML(
                        bodyHTML: editorState.renderedHTML,
                        sourceFileURL: editorState.selectedFileURL
                    )
                }
                .disabled(editorState.renderedHTML.isEmpty)

                Button("导出为 PDF...") {
                    ExportService.exportPDF(
                        bodyHTML: editorState.renderedHTML,
                        sourceFileURL: editorState.selectedFileURL
                    )
                }
                .disabled(editorState.renderedHTML.isEmpty)

                Divider()

                Button("刷新文件树") {
                    editorState.refreshFileTree()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(editorState.rootFolderURL == nil && editorState.selectedFileURL == nil)
            }

            CommandMenu("格式") {
                Button("加粗") {
                    NSApp.sendAction(#selector(EditorTextView.toggleBold), to: nil, from: nil)
                }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)

                Button("斜体") {
                    NSApp.sendAction(#selector(EditorTextView.toggleItalic), to: nil, from: nil)
                }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)

                Button("插入链接") {
                    NSApp.sendAction(#selector(EditorTextView.insertLinkFromMenu), to: nil, from: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(editorState.selectedFileURL == nil)
            }

            // 查找/替换由系统 Edit 菜单自带的 Find 子菜单提供（⌘F），不重复注册

            CommandMenu("视图") {
                Toggle("切换侧边栏", isOn: $editorState.showSidebar.animation(.easeInOut(duration: 0.25)))
                    .keyboardShortcut("\\", modifiers: .command)

                Toggle("切换预览", isOn: $editorState.showPreview.animation(.easeInOut(duration: 0.25)))
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(editorState.previewOnlyMode)

                Divider()

                Toggle("仅预览模式", isOn: $editorState.previewOnlyMode.animation(.easeInOut(duration: 0.25)))
                    .keyboardShortcut("p", modifiers: [.command, .option])
                    .disabled(editorState.selectedFileURL == nil)
            }
        }
    }
}

// MARK: - AppDelegate 处理退出前未保存检查

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 由 MDmakerApp 在首帧渲染时注入，供退出检查使用
    static var sharedEditorState: EditorState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 单窗口应用：禁止系统自动把新窗口折叠为标签页
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let state = AppDelegate.sharedEditorState else {
            return .terminateNow
        }
        return state.handleApplicationTerminate()
    }
}
