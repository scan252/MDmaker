import SwiftUI

struct ContentView: View {
    @EnvironmentObject var editorState: EditorState
    /// 编辑器滚动比例（0~1），由编辑器写入、预览读取
    @State private var editorScrollRatio: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            // 外部修改提示条（文件在磁盘上被其他程序修改/删除）
            if editorState.externalFileChanged {
                externalChangeBanner
            }

            HStack(spacing: 0) {
                // 左侧栏：文件浏览器
                if editorState.showSidebar {
                    FileBrowserView()
                        .frame(width: 220)
                        .transition(.move(edge: .leading))
                    Divider()
                }

                // 编辑器：previewOnlyMode 时零宽保活（保留光标/undo/滚动状态）
                editorArea
                    .frame(maxWidth: editorState.previewOnlyMode ? 0 : .infinity)
                    .opacity(editorState.previewOnlyMode ? 0 : 1)
                    .allowsHitTesting(!editorState.previewOnlyMode)
                    .clipped()

                // 预览：仅预览模式占满；平时按开关显隐（零宽保活，避免 WebView 重建闪烁）；
                // 未打开任何文件时隐藏，把空间让给空状态引导
                if editorState.selectedFileURL != nil {
                    Divider()
                        .opacity(editorState.previewOnlyMode || editorState.showPreview ? 1 : 0)
                    previewArea
                        .frame(maxWidth: editorState.previewOnlyMode ? .infinity : (editorState.showPreview ? 420 : 0))
                        .opacity(editorState.previewOnlyMode || editorState.showPreview ? 1 : 0)
                        .allowsHitTesting(editorState.previewOnlyMode || editorState.showPreview)
                        .clipped()
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: editorState.showSidebar)
        .animation(.easeInOut(duration: 0.25), value: editorState.showPreview)
        .animation(.easeInOut(duration: 0.25), value: editorState.previewOnlyMode)
        .animation(.easeInOut(duration: 0.2), value: editorState.selectedFileURL == nil)
        // 窗口标题：文件名 + 未保存标记
        .navigationTitle(windowTitle)
        // 注入 EditorState 给 AppDelegate 供退出检查使用
        .onAppear {
            AppDelegate.sharedEditorState = editorState
        }
        // 未保存确认对话框
        .alert("有未保存的修改", isPresented: $editorState.showSaveBeforeSwitchAlert) {
            Button("保存") {
                editorState.confirmSaveAndProceed()
            }
            Button("不保存") {
                editorState.confirmDiscardAndProceed()
            }
            Button("取消", role: .cancel) {
                editorState.cancelSwitch()
            }
        } message: {
            Text("是否保存当前文件的修改？")
        }
        // 错误提示
        .alert("出错了", isPresented: $editorState.showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(editorState.errorMessage ?? "未知错误")
        }
    }

    // MARK: - 窗口标题

    private var windowTitle: String {
        guard let fileName = editorState.selectedFileURL?.lastPathComponent else {
            return "MDmaker"
        }
        return editorState.isModified ? "\(fileName) — 已修改" : fileName
    }

    // MARK: - 编辑/预览区域（单一 identity，切换模式不销毁重建）

    private var editorArea: some View {
        EditorView(scrollRatio: $editorScrollRatio)
    }

    private var previewArea: some View {
        PreviewView(scrollRatio: editorScrollRatio)
    }

    // MARK: - 外部修改提示条

    private var externalChangeBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(editorState.selectedFileURL.map { url in
                FileManager.default.fileExists(atPath: url.path)
                    ? "「\(url.lastPathComponent)」已在磁盘上被其他程序修改，保存已暂停"
                    : "「\(url.lastPathComponent)」已在磁盘上被删除"
            } ?? "文件已在磁盘上被修改")
            .font(.system(size: 12.5))

            Spacer()

            Button(editorState.isModified ? "放弃修改并重载" : "重新加载") {
                editorState.reloadFromDisk()
            }
            .controlSize(.small)

            Button("忽略，保留我的版本") {
                editorState.ignoreExternalChange()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(Divider(), alignment: .bottom)
    }
}
