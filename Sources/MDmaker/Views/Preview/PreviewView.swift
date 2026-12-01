import SwiftUI

struct PreviewView: View {
    @EnvironmentObject var editorState: EditorState
    var editorTopLine: Double = 1.0
    var scrollRatio: CGFloat = 0
    @FocusState private var isFindFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if editorState.showPreviewFindBar {
                previewFindBar
                Divider()
            }

            WebView(
                htmlBody: editorState.renderedHTML,
                css: HTMLTemplate.css,
                baseURL: editorState.selectedFileURL?.deletingLastPathComponent(),
                editorTopLine: editorTopLine,
                scrollRatio: scrollRatio,
                fontSizePx: editorState.previewFontSizePx,
                wideLayout: editorState.wideReadingLayout,
                isSplitMode: editorState.viewMode == .split,
                activeEditingLine: editorState.activeEditingLine,
                activeEditingToken: editorState.activeEditingToken,
                findQuery: editorState.previewFindQuery,
                isFindBarVisible: editorState.showPreviewFindBar,
                findStepToken: editorState.previewFindStepToken,
                findForward: editorState.previewFindForward,
                headingScrollTarget: editorState.headingScrollTarget,
                headingScrollToken: editorState.headingScrollToken,
                onToggleTask: { idx in
                    editorState.toggleTaskAtIndex(idx)
                },
                onActiveHeadingChange: { id in
                    if editorState.activeHeadingID != id {
                        editorState.activeHeadingID = id
                    }
                },
                onFindResult: { current, total in
                    editorState.previewFindCurrent = current
                    editorState.previewFindTotal = total
                },
                onLocalLink: { url, anchor in
                    editorState.handleLocalLink(url, anchor: anchor)
                },
                onDoubleClickLine: { line in
                    editorState.handlePreviewDoubleClick(line: line)
                },
                onPreviewUserScroll: { topLine in
                    editorState.handlePreviewUserScroll(topLine: topLine)
                },
                onVisibleLineChange: { topLine in
                    editorState.previewVisibleTopLine = topLine
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if editorState.editorContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 32))
                            .foregroundStyle(.tertiary)
                        Text("空白文档")
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                        if editorState.viewMode == .read {
                            Button("进入双栏编辑 (⌘E)") {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    editorState.viewMode = .split
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
            .id(editorState.selectedFileURL)
        }
    }

    // MARK: - 阅读页内查找条

    private var previewFindBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)

            TextField("在文档中查找…", text: $editorState.previewFindQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFindFieldFocused)
                .onSubmit {
                    editorState.stepPreviewFind(forward: true)
                }
                .onExitCommand {
                    editorState.closePreviewFindBar()
                }
                .onAppear {
                    DispatchQueue.main.async { isFindFieldFocused = true }
                }
                .onChange(of: editorState.previewFindFocusToken) { _, _ in
                    isFindFieldFocused = true
                }

            if !editorState.previewFindQuery.isEmpty {
                Text(editorState.previewFindTotal > 0
                     ? "\(editorState.previewFindCurrent) / \(editorState.previewFindTotal)"
                     : "无匹配")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(editorState.previewFindTotal > 0 ? Color.secondary : Color.orange)

                Button {
                    editorState.previewFindQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .help("清空搜索词")
            }

            Divider()
                .frame(height: 14)

            Button {
                editorState.stepPreviewFind(forward: false)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .disabled(editorState.previewFindTotal == 0)
            .help("上一个匹配项 (⇧⌘G)")

            Button {
                editorState.stepPreviewFind(forward: true)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .disabled(editorState.previewFindTotal == 0)
            .help("下一个匹配项 (⌘G)")

            Button {
                editorState.closePreviewFindBar()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help("关闭查找栏 (Esc)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}
