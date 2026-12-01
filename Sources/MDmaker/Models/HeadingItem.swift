import Foundation

/// 文档标题节点（供右侧 TOC 大纲导航与锚点跳转使用）
struct HeadingItem: Identifiable, Equatable, Hashable {
    /// GitHub 兼容的唯一锚点 ID（对应 HTML <h1>~<h6> 的 id 属性）
    let id: String
    /// 标题层级（1 ... 6）
    let level: Int
    /// 纯文本标题内容
    let title: String
    /// 在原始 Markdown 文档中的起始行号（1-based，含 Frontmatter 偏移）
    let sourceLine: Int
}

/// 一次 Markdown 渲染的结构化产物
struct RenderedDocument: Equatable {
    /// 供预览展示的交互式 HTML body（checkbox 可点击）
    let interactiveBodyHTML: String
    /// 供导出静态 HTML / PDF 使用的只读 HTML body（checkbox disabled）
    let staticBodyHTML: String
    /// 文档大纲列表
    let headings: [HeadingItem]
    /// 阅读字数统计（中日韩字符数 + 英文词数）
    let wordCount: Int
    /// 预计阅读分钟数（按 350 字/分钟估算，最少 1 分钟；空文档为 0）
    let estimatedReadingMinutes: Int
}
