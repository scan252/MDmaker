import Foundation

struct HTMLTemplate {
    /// 独立的 CSS 字符串（供 WebView 注入与导出共用）。
    /// 深色适配统一放在文件末尾的 @media (prefers-color-scheme: dark) 块，
    /// 保证不被前面的浅色规则按顺序覆盖；由 WKWebView 跟随系统外观实时生效。
    static let css: String = """
        * { margin: 0; padding: 0; box-sizing: border-box; }

        body {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
            font-size: 15px;
            line-height: 1.7;
            color: #1d1d1f;
            padding: 32px 40px;
            max-width: 760px;
            margin: 0 auto;
            background-color: #ffffff;
            -webkit-text-size-adjust: 100%;
            word-wrap: break-word;
        }

        h1, h2, h3, h4, h5, h6 {
            color: #1d1d1f;
            font-weight: 600;
            margin-top: 1.5em;
            margin-bottom: 0.5em;
            line-height: 1.3;
        }
        h1 { font-size: 2em; margin-top: 0; }
        h2 { font-size: 1.5em; padding-bottom: 0.2em; border-bottom: 1px solid rgba(128,128,128,0.25); }
        h3 { font-size: 1.25em; }
        h4 { font-size: 1.1em; }

        p { margin-bottom: 1em; }

        a { color: #0066cc; text-decoration: none; }
        a:hover { text-decoration: underline; }

        code {
            font-family: "SF Mono", "Menlo", "Monaco", monospace;
            font-size: 0.88em;
            background-color: #f5f5f7;
            color: #e53935;
            padding: 2px 6px;
            border-radius: 4px;
        }

        pre {
            background-color: #f6f8fa;
            border: 1px solid rgba(128,128,128,0.2);
            border-radius: 8px;
            padding: 16px 20px;
            margin: 1em 0;
            overflow-x: auto;
        }

        pre code {
            background: none;
            color: inherit;
            padding: 0;
            font-size: 0.88em;
            line-height: 1.6;
            border-radius: 0;
        }

        blockquote {
            border-left: 3px solid #d2d2d7;
            color: #6e6e73;
            padding-left: 16px;
            margin: 1em 0;
        }

        ul, ol { padding-left: 1.5em; margin-bottom: 1em; }
        li { margin-bottom: 0.3em; }
        li > p { margin-bottom: 0.3em; }

        /* 任务列表 - [ ] / - [x]（勾选状态以源码为准，预览中禁止点击避免"假勾选"） */
        li.task-list-item { list-style-type: none; margin-left: -1.3em; }
        li.task-list-item input[type="checkbox"] {
            margin-right: 0.5em;
            vertical-align: -1px;
            accent-color: #0066cc;
            pointer-events: none;
        }
        li.task-list-item.done { color: #8e8e93; }
        li.task-list-item.done > * { text-decoration: line-through; }

        /* 删除线 */
        del { color: #6e6e73; }

        hr { border: none; border-top: 1px solid #d2d2d7; margin: 2em 0; }

        img { max-width: 100%; border-radius: 8px; }

        table { border-collapse: collapse; width: 100%; margin: 1em 0; display: block; overflow-x: auto; }
        table th, table td { border: 1px solid #d2d2d7; padding: 8px 12px; text-align: left; }
        table th { background-color: #f6f8fa; font-weight: 600; }
        table tr:nth-child(even) { background-color: #fafafa; }

        /* 代码高亮（highlight.js GitHub 浅色主题） */
        .hljs { color: #1f2328; }
        .hljs-keyword, .hljs-selector-tag, .hljs-literal, .hljs-section, .hljs-doctag, .hljs-type, .hljs-name, .hljs-strong { color: #cf222e; font-weight: 600; }
        .hljs-string, .hljs-title, .hljs-title.function_, .hljs-title.class_, .hljs-attr, .hljs-attribute, .hljs-symbol, .hljs-bullet, .hljs-addition, .hljs-template-tag, .hljs-template-variable, .hljs-variable { color: #0a3069; }
        .hljs-comment, .hljs-quote, .hljs-deletion, .hljs-meta { color: #6e7781; }
        .hljs-number, .hljs-regexp, .hljs-link, .hljs-selector-id, .hljs-selector-class { color: #0550ae; }
        .hljs-built_in, .hljs-class .hljs-title, .hljs-params, .hljs-property, .hljs-tag, .hljs-operator, .hljs-punctuation { color: #953800; }
        .hljs-emphasis { font-style: italic; }
        .hljs-subst { color: #1f2328; }

        /* ===== 深色模式（保持置于末尾以覆盖上面的浅色规则） ===== */
        @media (prefers-color-scheme: dark) {
            body { color: #f5f5f7; background-color: #1e1e20; }
            h1, h2, h3, h4, h5, h6 { color: #f5f5f7; }
            a { color: #64d2ff; }
            code { background-color: #2c2c2e; color: #ff6961; }
            pre { background-color: #1e1e20; border-color: #38383a; }
            pre code { color: #f5f5f7; }
            blockquote { border-left-color: #48484a; color: #98989d; }
            hr { border-color: #38383a; }
            table th, table td { border-color: #38383a; }
            table th { background-color: #2c2c2e; }
            table tr:nth-child(even) { background-color: #232325; }
            del { color: #98989d; }
            .hljs { color: #e6edf3; }
            .hljs-keyword, .hljs-selector-tag, .hljs-literal, .hljs-section, .hljs-doctag, .hljs-type, .hljs-name, .hljs-strong { color: #ff7b72; }
            .hljs-string, .hljs-title, .hljs-title.function_, .hljs-title.class_, .hljs-attr, .hljs-attribute, .hljs-symbol, .hljs-bullet, .hljs-addition, .hljs-template-tag, .hljs-template-variable, .hljs-variable { color: #a5d6ff; }
            .hljs-comment, .hljs-quote, .hljs-deletion, .hljs-meta { color: #8b949e; }
            .hljs-number, .hljs-regexp, .hljs-link, .hljs-selector-id, .hljs-selector-class { color: #79c0ff; }
            .hljs-built_in, .hljs-class .hljs-title, .hljs-params, .hljs-property, .hljs-tag, .hljs-operator, .hljs-punctuation { color: #ffa657; }
            .hljs-emphasis { font-style: italic; }
            .hljs-subst { color: #e6edf3; }
        }
    """

    /// 构建完整 HTML 文档（首次加载 / 导出用）。
    /// CSP 关闭脚本执行面（highlight.js 由 WKUserScript 注入，不受页面 CSP 约束）。
    static func document(withBody body: String, css: String = HTMLTemplate.css) -> String {
        """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
            <meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data: https: http:; font-src data:;">
            <style>\(css)</style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }
}
