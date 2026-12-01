import SwiftUI

/// 右侧文档大纲目录（TOC）导航栏
struct TableOfContentsView: View {
    @EnvironmentObject var editorState: EditorState

    private var minHeadingLevel: Int {
        editorState.headings.map(\.level).min() ?? 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("大纲", systemImage: "list.bullet.indent")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !editorState.headings.isEmpty {
                    Text("\(editorState.headings.count)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        editorState.showTOC = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("关闭大纲 (⌘⇧T)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if editorState.headings.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text("当前文档无标题")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(editorState.headings) { heading in
                                TOCRow(
                                    heading: heading,
                                    indentDepth: max(0, heading.level - minHeadingLevel),
                                    isActive: editorState.activeHeadingID == heading.id
                                ) {
                                    editorState.jumpToHeading(heading)
                                }
                                .id(heading.id)
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 8)
                    }
                    .onChange(of: editorState.activeHeadingID) { _, newID in
                        guard let newID else { return }
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct TOCRow: View {
    let heading: HeadingItem
    let indentDepth: Int
    let isActive: Bool
    let onTap: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isActive ? Color.accentColor : Color.clear)
                    .frame(width: 3, height: 14)

                Text(heading.title)
                    .font(.system(
                        size: indentDepth == 0 ? 12.5 : 12,
                        weight: isActive ? .semibold : (indentDepth == 0 ? .medium : .regular)
                    ))
                    .foregroundStyle(isActive ? Color.accentColor : (indentDepth >= 2 ? Color.secondary : Color.primary))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, CGFloat(indentDepth) * 11)

                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(
                        isActive
                            ? Color.accentColor.opacity(0.11)
                            : (isHovered ? Color.primary.opacity(0.05) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(heading.title)
    }
}
