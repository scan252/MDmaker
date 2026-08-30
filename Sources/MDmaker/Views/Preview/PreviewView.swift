import SwiftUI

struct PreviewView: View {
    @EnvironmentObject var editorState: EditorState
    /// 编辑器滚动比例（0~1），单向同步到预览
    var scrollRatio: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            // 预览标题栏
            HStack {
                Text("预览")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.secondary)
                Spacer()
                // 仅预览模式下显示退出按钮
                if editorState.previewOnlyMode {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            editorState.previewOnlyMode = false
                        }
                    }) {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.borderless)
                    .help("退出仅预览模式 (⌘⌥P)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()

            // WebView 预览（常驻，空内容仅叠加占位层，避免销毁重建）
            WebView(
                htmlBody: editorState.renderedHTML,
                css: HTMLTemplate.css,
                baseURL: editorState.selectedFileURL?.deletingLastPathComponent(),
                scrollRatio: scrollRatio
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if editorState.editorContent.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 28))
                            .foregroundColor(.secondary)
                        Text("暂无内容可预览")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
            .id(editorState.selectedFileURL) // 切换文件时重建 WebView（重置滚动与状态）
        }
    }
}
