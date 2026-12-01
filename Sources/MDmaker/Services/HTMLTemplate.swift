import Foundation

struct HTMLTemplate {
    /// 预览与导出共用的排版样式表
    static let css: String = """
        :root {
            --doc-font-size: 15.5px;
            --doc-max-width: 800px;
            --bg-color: #ffffff;
            --text-color: #1d1d1f;
            --muted-color: #6e6e73;
            --border-color: #e2e2e7;
            --subtle-bg: #f6f7f9;
            --code-inline-bg: rgba(135, 131, 120, 0.12);
            --code-inline-fg: #c7254e;
            --pre-bg: #f6f8fa;
            --link-color: #0066cc;
            --table-stripe: #fafbfc;
            --mark-bg: rgba(255, 212, 0, 0.42);
            --mark-current-bg: #ff9500;
            --mark-current-fg: #ffffff;
        }

        @media (prefers-color-scheme: dark) {
            :root {
                --bg-color: #1c1c1e;
                --text-color: #f2f2f7;
                --muted-color: #98989d;
                --border-color: #343438;
                --subtle-bg: #262629;
                --code-inline-bg: rgba(255, 255, 255, 0.11);
                --code-inline-fg: #ff7b72;
                --pre-bg: #232428;
                --link-color: #5ac8fa;
                --table-stripe: #222225;
                --mark-bg: rgba(255, 214, 10, 0.35);
                --mark-current-bg: #ff9f0a;
                --mark-current-fg: #1c1c1e;
            }
        }

        * { margin: 0; padding: 0; box-sizing: border-box; }

        html {
            background-color: var(--bg-color);
            color: var(--text-color);
        }

        body {
            font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "SF Pro Text", "Helvetica Neue", sans-serif;
            font-size: var(--doc-font-size);
            line-height: 1.75;
            color: var(--text-color);
            background-color: var(--bg-color);
            -webkit-text-size-adjust: 100%;
            -webkit-font-smoothing: antialiased;
            word-wrap: break-word;
            overflow-wrap: break-word;
        }

        #md-root {
            max-width: var(--doc-max-width);
            margin: 0 auto;
            padding: 36px 44px 72px;
            transition: max-width 0.2s ease;
        }

        body.wide-layout #md-root {
            max-width: 96%;
        }

        body.split-mode #md-root {
            padding: 28px 30px 72px;
        }

        /* 双栏编辑模式下正在修改的段落柔和指示（纯阅读模式自动隐藏） */
        body.split-mode .md-editing-active {
            box-shadow: -3px 0 0 0 var(--link-color);
            background-color: rgba(0, 122, 255, 0.045);
            border-radius: 0 4px 4px 0;
            transition: background-color 0.15s ease;
        }

        /* ===== 标题与定位闪烁 ===== */
        h1, h2, h3, h4, h5, h6 {
            color: var(--text-color);
            font-weight: 650;
            margin-top: 1.6em;
            margin-bottom: 0.55em;
            line-height: 1.32;
            scroll-margin-top: 20px;
        }
        h1 { font-size: 1.95em; margin-top: 0; padding-bottom: 0.25em; border-bottom: 1px solid var(--border-color); }
        h2 { font-size: 1.48em; padding-bottom: 0.2em; border-bottom: 1px solid var(--border-color); }
        h3 { font-size: 1.22em; }
        h4 { font-size: 1.06em; }
        h5 { font-size: 0.96em; color: var(--muted-color); }
        h6 { font-size: 0.9em; color: var(--muted-color); }

        @keyframes mdHeadingPulse {
            0% { background-color: rgba(0, 122, 255, 0.22); border-radius: 6px; }
            100% { background-color: transparent; }
        }
        .md-heading-flash {
            animation: mdHeadingPulse 1.2s ease-out;
        }

        p { margin-bottom: 1em; }

        a {
            color: var(--link-color);
            text-decoration: none;
            word-break: break-word;
        }
        a:hover { text-decoration: underline; }

        /* ===== YAML Frontmatter 元数据卡片 ===== */
        .frontmatter-card {
            background-color: var(--subtle-bg);
            border: 1px solid var(--border-color);
            border-radius: 8px;
            padding: 10px 14px;
            margin-bottom: 1.6em;
            font-size: 0.86em;
            line-height: 1.55;
        }
        .fm-row {
            display: flex;
            align-items: baseline;
            gap: 12px;
            padding: 2px 0;
        }
        .fm-key {
            flex: 0 0 auto;
            min-width: 72px;
            font-family: "SF Mono", "Menlo", monospace;
            font-weight: 600;
            color: var(--muted-color);
        }
        .fm-val {
            color: var(--text-color);
            word-break: break-word;
        }

        /* ===== 代码与一键复制 ===== */
        code {
            font-family: "SF Mono", "JetBrains Mono", "Menlo", "Monaco", monospace;
            font-size: 0.87em;
            background-color: var(--code-inline-bg);
            color: var(--code-inline-fg);
            padding: 0.18em 0.42em;
            border-radius: 5px;
        }

        .md-code-wrap {
            position: relative;
            margin: 1.1em 0;
        }

        pre {
            background-color: var(--pre-bg);
            border: 1px solid var(--border-color);
            border-radius: 8px;
            padding: 16px 18px;
            margin: 1.1em 0;
            overflow-x: auto;
        }

        .md-code-wrap > pre {
            margin: 0;
            padding-top: 18px;
        }

        pre code {
            background: none;
            color: inherit;
            padding: 0;
            font-size: 0.87em;
            line-height: 1.6;
            border-radius: 0;
            tab-size: 4;
        }

        .md-code-toolbar {
            position: absolute;
            top: 7px;
            right: 8px;
            display: flex;
            align-items: center;
            gap: 6px;
            opacity: 0;
            transition: opacity 0.15s ease;
            z-index: 2;
        }

        .md-code-wrap:hover .md-code-toolbar {
            opacity: 1;
        }

        .md-code-lang {
            font-family: "SF Mono", "Menlo", monospace;
            font-size: 11px;
            color: var(--muted-color);
            background: var(--bg-color);
            border: 1px solid var(--border-color);
            padding: 1px 6px;
            border-radius: 4px;
            user-select: none;
            pointer-events: none;
        }

        .md-copy-btn {
            font-family: -apple-system, BlinkMacSystemFont, sans-serif;
            font-size: 11.5px;
            color: var(--text-color);
            background: var(--bg-color);
            border: 1px solid var(--border-color);
            padding: 2px 8px;
            border-radius: 5px;
            cursor: pointer;
            user-select: none;
        }
        .md-copy-btn:hover {
            border-color: var(--link-color);
            color: var(--link-color);
        }
        .md-copy-btn.copied {
            color: #28a745;
            border-color: #28a745;
        }

        /* ===== 引用块与 GitHub Alerts ===== */
        blockquote {
            border-left: 3.5px solid var(--border-color);
            color: var(--muted-color);
            padding: 2px 0 2px 16px;
            margin: 1.1em 0;
        }
        blockquote > :last-child { margin-bottom: 0; }

        .markdown-alert {
            padding: 12px 16px;
            margin: 1.1em 0;
            border-left: 4px solid var(--border-color);
            border-radius: 6px;
            background-color: var(--subtle-bg);
        }
        .markdown-alert > :last-child { margin-bottom: 0; }
        .markdown-alert-title {
            display: flex;
            align-items: center;
            gap: 7px;
            font-weight: 600;
            margin-bottom: 6px;
            font-size: 0.95em;
        }
        .markdown-alert .alert-icon { flex-shrink: 0; }
        .markdown-alert-note { border-left-color: #0969da; background-color: rgba(9, 105, 218, 0.06); }
        .markdown-alert-note .markdown-alert-title { color: #0969da; }
        .markdown-alert-tip { border-left-color: #1a7f37; background-color: rgba(26, 127, 55, 0.06); }
        .markdown-alert-tip .markdown-alert-title { color: #1a7f37; }
        .markdown-alert-important { border-left-color: #8250df; background-color: rgba(130, 80, 223, 0.06); }
        .markdown-alert-important .markdown-alert-title { color: #8250df; }
        .markdown-alert-warning { border-left-color: #9a6700; background-color: rgba(154, 103, 0, 0.07); }
        .markdown-alert-warning .markdown-alert-title { color: #9a6700; }
        .markdown-alert-caution { border-left-color: #cf222e; background-color: rgba(207, 34, 46, 0.06); }
        .markdown-alert-caution .markdown-alert-title { color: #cf222e; }

        @media (prefers-color-scheme: dark) {
            .markdown-alert-note { border-left-color: #4493f8; background-color: rgba(68, 147, 248, 0.1); }
            .markdown-alert-note .markdown-alert-title { color: #4493f8; }
            .markdown-alert-tip { border-left-color: #3fb950; background-color: rgba(63, 185, 80, 0.1); }
            .markdown-alert-tip .markdown-alert-title { color: #3fb950; }
            .markdown-alert-important { border-left-color: #ab7df8; background-color: rgba(171, 125, 248, 0.1); }
            .markdown-alert-important .markdown-alert-title { color: #ab7df8; }
            .markdown-alert-warning { border-left-color: #d29922; background-color: rgba(210, 153, 34, 0.11); }
            .markdown-alert-warning .markdown-alert-title { color: #d29922; }
            .markdown-alert-caution { border-left-color: #f85149; background-color: rgba(248, 81, 73, 0.1); }
            .markdown-alert-caution .markdown-alert-title { color: #f85149; }
        }

        /* ===== 列表与任务列表（修复嵌套子列表误加删除线问题） ===== */
        ul, ol { padding-left: 1.65em; margin-bottom: 1em; }
        li { margin-bottom: 0.3em; }
        li > p { margin-bottom: 0.35em; }
        li > ul, li > ol { margin-top: 0.3em; margin-bottom: 0.3em; }

        li.task-list-item {
            list-style-type: none;
            margin-left: -1.35em;
        }
        li.task-list-item input[type="checkbox"] {
            margin-right: 0.5em;
            vertical-align: -1px;
            accent-color: var(--link-color);
            cursor: pointer;
            width: 14px;
            height: 14px;
        }
        li.task-list-item input[type="checkbox"][disabled] {
            cursor: default;
        }
        li.task-list-item.done {
            color: var(--muted-color);
            text-decoration: line-through;
        }
        /* 保护嵌套的子列表不被父级完成项的删除线与浅色传染 */
        li.task-list-item.done > ul,
        li.task-list-item.done > ol {
            display: block;
            color: var(--text-color);
            text-decoration: none;
        }

        del { color: var(--muted-color); }

        hr { border: none; border-top: 1px solid var(--border-color); margin: 2em 0; }

        /* ===== 图片与放大灯箱 ===== */
        img {
            max-width: 100%;
            height: auto;
            border-radius: 6px;
        }
        #md-root img {
            cursor: zoom-in;
        }

        #md-lightbox {
            position: fixed;
            inset: 0;
            background: rgba(0, 0, 0, 0.82);
            backdrop-filter: blur(8px);
            -webkit-backdrop-filter: blur(8px);
            display: none;
            align-items: center;
            justify-content: center;
            z-index: 9999;
            padding: 28px;
            cursor: zoom-out;
        }
        #md-lightbox.visible {
            display: flex;
        }
        #md-lightbox img {
            max-width: 94vw;
            max-height: 92vh;
            object-fit: contain;
            border-radius: 6px;
            box-shadow: 0 20px 60px rgba(0, 0, 0, 0.5);
            transition: transform 0.12s ease-out;
            cursor: grab;
        }

        /* ===== 表格 ===== */
        table {
            border-collapse: collapse;
            width: max-content;
            max-width: 100%;
            min-width: 50%;
            margin: 1.15em 0;
            display: block;
            overflow-x: auto;
            font-size: 0.95em;
        }
        table th, table td {
            border: 1px solid var(--border-color);
            padding: 8px 13px;
            text-align: left;
        }
        table th {
            background-color: var(--subtle-bg);
            font-weight: 600;
        }
        table tr:nth-child(even) {
            background-color: var(--table-stripe);
        }

        /* ===== 脚注 ===== */
        section.footnotes {
            margin-top: 2.5em;
            padding-top: 1em;
            border-top: 1px solid var(--border-color);
            font-size: 0.88em;
            color: var(--muted-color);
        }

        /* ===== 页内查找高亮 ===== */
        mark.md-find-hit {
            background-color: var(--mark-bg);
            color: inherit;
            border-radius: 2px;
            padding: 0 1px;
        }
        mark.md-find-hit.current {
            background-color: var(--mark-current-bg);
            color: var(--mark-current-fg);
            box-shadow: 0 0 0 2px rgba(255, 149, 0, 0.35);
        }

        /* ===== 代码高亮（highlight.js GitHub 双主题） ===== */
        .hljs { color: #1f2328; }
        .hljs-keyword, .hljs-selector-tag, .hljs-literal, .hljs-section, .hljs-doctag, .hljs-type, .hljs-name, .hljs-strong { color: #cf222e; font-weight: 600; }
        .hljs-string, .hljs-title, .hljs-title.function_, .hljs-title.class_, .hljs-attr, .hljs-attribute, .hljs-symbol, .hljs-bullet, .hljs-addition, .hljs-template-tag, .hljs-template-variable, .hljs-variable { color: #0a3069; }
        .hljs-comment, .hljs-quote, .hljs-deletion, .hljs-meta { color: #6e7781; }
        .hljs-number, .hljs-regexp, .hljs-link, .hljs-selector-id, .hljs-selector-class { color: #0550ae; }
        .hljs-built_in, .hljs-class .hljs-title, .hljs-params, .hljs-property, .hljs-tag, .hljs-operator, .hljs-punctuation { color: #953800; }
        .hljs-emphasis { font-style: italic; }
        .hljs-subst { color: #1f2328; }

        @media (prefers-color-scheme: dark) {
            .hljs { color: #e6edf3; }
            .hljs-keyword, .hljs-selector-tag, .hljs-literal, .hljs-section, .hljs-doctag, .hljs-type, .hljs-name, .hljs-strong { color: #ff7b72; }
            .hljs-string, .hljs-title, .hljs-title.function_, .hljs-title.class_, .hljs-attr, .hljs-attribute, .hljs-symbol, .hljs-bullet, .hljs-addition, .hljs-template-tag, .hljs-template-variable, .hljs-variable { color: #a5d6ff; }
            .hljs-comment, .hljs-quote, .hljs-deletion, .hljs-meta { color: #8b949e; }
            .hljs-number, .hljs-regexp, .hljs-link, .hljs-selector-id, .hljs-selector-class { color: #79c0ff; }
            .hljs-built_in, .hljs-class .hljs-title, .hljs-params, .hljs-property, .hljs-tag, .hljs-operator, .hljs-punctuation { color: #ffa657; }
            .hljs-emphasis { font-style: italic; }
            .hljs-subst { color: #e6edf3; }
        }

        /* ===== 打印与导出 PDF 专属优化 ===== */
        @media print {
            :root {
                --bg-color: #ffffff !important;
                --text-color: #1d1d1f !important;
                --muted-color: #555558 !important;
                --border-color: #d2d2d7 !important;
                --subtle-bg: #f6f8fa !important;
                --pre-bg: #f6f8fa !important;
                --table-stripe: #fafafa !important;
            }
            #md-root {
                max-width: 100% !important;
                padding: 20px 28px !important;
            }
            .md-code-toolbar, #md-lightbox {
                display: none !important;
            }
            pre {
                white-space: pre-wrap !important;
                word-break: break-word !important;
                overflow-x: visible !important;
            }
            h1, h2, h3, h4 {
                break-after: avoid;
                page-break-after: avoid;
            }
            tr, img, blockquote, .markdown-alert {
                break-inside: avoid;
                page-break-inside: avoid;
            }
        }
    """

    /// 由 WKUserScript 在 `.atDocumentEnd` 注入的交互增强运行时（不受页面严格 CSP 限制）
    static let previewRuntimeScript: String = """
    (function() {
        if (window.__mdmaker) return;

        function post(payload) {
            try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mdmaker) {
                    window.webkit.messageHandlers.mdmaker.postMessage(payload);
                }
            } catch (e) {}
        }

        let currentFindQuery = '';
        let findHits = [];
        let findIndex = -1;
        let lightboxScale = 1;

        function enhanceCodeBlocks(root) {
            if (window.hljs) {
                root.querySelectorAll('pre code:not(.hljs)').forEach(function(block) {
                    try { window.hljs.highlightElement(block); } catch (e) {}
                });
            }
            root.querySelectorAll('pre').forEach(function(pre) {
                if (pre.parentElement && pre.parentElement.classList.contains('md-code-wrap')) return;
                const code = pre.querySelector('code');
                if (!code) return;

                const wrap = document.createElement('div');
                wrap.className = 'md-code-wrap';
                pre.parentNode.insertBefore(wrap, pre);
                wrap.appendChild(pre);

                const toolbar = document.createElement('div');
                toolbar.className = 'md-code-toolbar';

                let lang = '';
                (code.className || '').split(/\\s+/).forEach(function(cls) {
                    if (cls.indexOf('language-') === 0) {
                        lang = cls.slice(9);
                    }
                });
                if (lang && lang !== 'plaintext' && lang !== 'text') {
                    const badge = document.createElement('span');
                    badge.className = 'md-code-lang';
                    badge.textContent = lang;
                    toolbar.appendChild(badge);
                }

                const btn = document.createElement('button');
                btn.type = 'button';
                btn.className = 'md-copy-btn';
                btn.textContent = '复制';
                btn.addEventListener('click', function(ev) {
                    ev.preventDefault();
                    ev.stopPropagation();
                    post({ type: 'copy', text: code.innerText || code.textContent || '' });
                    btn.textContent = '已复制 ✓';
                    btn.classList.add('copied');
                    setTimeout(function() {
                        btn.textContent = '复制';
                        btn.classList.remove('copied');
                    }, 1500);
                });
                toolbar.appendChild(btn);
                wrap.appendChild(toolbar);
            });
        }

        function bindInteractiveElements(root) {
            root.querySelectorAll('input.md-task-checkbox').forEach(function(cb) {
                if (cb.dataset.bound) return;
                cb.dataset.bound = '1';
                cb.addEventListener('change', function(ev) {
                    const idx = parseInt(cb.getAttribute('data-task-index') || '-1', 10);
                    if (idx >= 0) {
                        post({ type: 'toggleTask', index: idx });
                    }
                });
            });

            root.querySelectorAll('img').forEach(function(img) {
                if (img.dataset.bound) return;
                img.dataset.bound = '1';
                img.addEventListener('click', function(ev) {
                    // 若图片包裹在超链接内，优先走链接跳转
                    if (img.closest('a')) return;
                    ev.preventDefault();
                    openLightbox(img.src, img.alt || '');
                });
            });

            // 拦截同页 #anchor 与本地相对链接，避免 about:blank 下相对路径解析失效
            root.querySelectorAll('a[href]').forEach(function(anchor) {
                if (anchor.dataset.bound) return;
                anchor.dataset.bound = '1';
                anchor.addEventListener('click', function(ev) {
                    const raw = (anchor.getAttribute('href') || '').trim();
                    if (!raw) return;
                    if (raw.charAt(0) === '#') {
                        ev.preventDefault();
                        if (raw.length > 1) {
                            let id = raw.slice(1);
                            try { id = decodeURIComponent(id); } catch (e) {}
                            scrollToHeading(id, false);
                        }
                        return;
                    }
                    const lower = raw.toLowerCase();
                    if (lower.indexOf('http://') === 0 || lower.indexOf('https://') === 0 || lower.indexOf('mailto:') === 0) {
                        return; // 交由 WKNavigationDelegate 用系统默认应用打开
                    }
                    ev.preventDefault();
                    post({ type: 'localLink', href: raw });
                });
            });
        }

        function ensureLightbox() {
            let lb = document.getElementById('md-lightbox');
            if (lb) return lb;
            lb = document.createElement('div');
            lb.id = 'md-lightbox';
            const img = document.createElement('img');
            lb.appendChild(img);
            lb.addEventListener('click', function(ev) {
                if (ev.target === lb) closeLightbox();
            });
            lb.addEventListener('wheel', function(ev) {
                if (!lb.classList.contains('visible')) return;
                ev.preventDefault();
                const delta = ev.deltaY < 0 ? 0.15 : -0.15;
                lightboxScale = Math.min(4, Math.max(0.5, lightboxScale + delta));
                img.style.transform = 'scale(' + lightboxScale + ')';
            }, { passive: false });
            document.body.appendChild(lb);
            return lb;
        }

        function openLightbox(src, alt) {
            if (!src) return;
            const lb = ensureLightbox();
            const img = lb.querySelector('img');
            lightboxScale = 1;
            img.style.transform = 'scale(1)';
            img.src = src;
            img.alt = alt;
            lb.classList.add('visible');
        }

        function closeLightbox() {
            const lb = document.getElementById('md-lightbox');
            if (lb) lb.classList.remove('visible');
        }

        document.addEventListener('keydown', function(ev) {
            if (ev.key === 'Escape') {
                const lb = document.getElementById('md-lightbox');
                if (lb && lb.classList.contains('visible')) {
                    ev.preventDefault();
                    closeLightbox();
                }
            }
        });

        // 双击正文块通知宿主（支持在阅读模式下可选定位行号）
        document.addEventListener('dblclick', function(ev) {
            const block = ev.target && ev.target.closest ? ev.target.closest('[data-line]') : null;
            if (block) {
                const line = parseInt(block.getAttribute('data-line') || '0', 10);
                if (line > 0) post({ type: 'doubleClickLine', line: line });
            }
        });

        // 滚动监听：向 TOC 同步当前章节 + 双向行级滚动同步
        let scrollTimer = null;
        let lastUserWheelAt = 0;
        let programmaticScrollUntil = 0;
        let currentEditingLine = 0;

        window.addEventListener('wheel', function() {
            lastUserWheelAt = Date.now();
        }, { passive: true });

        function collectLineBlocks() {
            const root = document.getElementById('md-root');
            if (!root) return [];
            const nodes = root.querySelectorAll('[data-line]');
            const list = [];
            for (let i = 0; i < nodes.length; i++) {
                const el = nodes[i];
                const ln = parseInt(el.getAttribute('data-line') || '0', 10);
                if (ln > 0) {
                    const rect = el.getBoundingClientRect();
                    list.push({ el: el, line: ln, docTop: rect.top + window.scrollY, height: rect.height });
                }
            }
            list.sort(function(a, b) { return a.line - b.line || a.docTop - b.docTop; });
            return list;
        }

        function computeTopVisibleLine() {
            if (window.scrollY <= 8) return 1;
            const blocks = collectLineBlocks();
            if (!blocks.length) return 1;
            const probeY = window.scrollY + 36;
            let current = blocks[0].line;
            for (let i = 0; i < blocks.length; i++) {
                if (blocks[i].docTop <= probeY) {
                    current = blocks[i].line;
                } else {
                    break;
                }
            }
            return current;
        }

        function reportScrollState() {
            const root = document.getElementById('md-root');
            if (!root) return;
            const headings = root.querySelectorAll('h1[id], h2[id], h3[id], h4[id], h5[id], h6[id]');
            if (headings.length) {
                let activeId = headings[0].id;
                const threshold = 90;
                for (let i = 0; i < headings.length; i++) {
                    const rect = headings[i].getBoundingClientRect();
                    if (rect.top <= threshold) {
                        activeId = headings[i].id;
                    } else {
                        break;
                    }
                }
                post({ type: 'activeHeading', id: activeId });
            }

            const topLine = computeTopVisibleLine();
            const now = Date.now();
            if (now - lastUserWheelAt < 380 && now > programmaticScrollUntil) {
                post({ type: 'previewUserScroll', line: topLine });
            } else {
                post({ type: 'visibleLine', line: topLine });
            }
        }

        window.addEventListener('scroll', function() {
            if (scrollTimer) return;
            scrollTimer = setTimeout(function() {
                scrollTimer = null;
                reportScrollState();
            }, 65);
        }, { passive: true });

        // 页内查找高亮与导航
        function clearMarks(root) {
            findHits = [];
            findIndex = -1;
            if (!root) return;
            const marks = root.querySelectorAll('mark.md-find-hit');
            marks.forEach(function(mark) {
                const parent = mark.parentNode;
                if (!parent) return;
                parent.replaceChild(document.createTextNode(mark.textContent || ''), mark);
                parent.normalize();
            });
        }

        function applyFind(query) {
            const root = document.getElementById('md-root');
            clearMarks(root);
            currentFindQuery = query || '';
            if (!root || !currentFindQuery) {
                post({ type: 'findResult', current: 0, total: 0 });
                return;
            }
            const needle = currentFindQuery.toLowerCase();
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
                acceptNode: function(node) {
                    const p = node.parentElement;
                    if (!p) return NodeFilter.FILTER_REJECT;
                    if (p.closest('.md-code-toolbar')) return NodeFilter.FILTER_REJECT;
                    const tag = p.tagName;
                    if (tag === 'SCRIPT' || tag === 'STYLE') return NodeFilter.FILTER_REJECT;
                    return (node.nodeValue && node.nodeValue.toLowerCase().indexOf(needle) !== -1)
                        ? NodeFilter.FILTER_ACCEPT
                        : NodeFilter.FILTER_SKIP;
                }
            });

            const textNodes = [];
            let cur;
            while ((cur = walker.nextNode())) {
                textNodes.push(cur);
            }

            textNodes.forEach(function(textNode) {
                const text = textNode.nodeValue || '';
                const lower = text.toLowerCase();
                let pos = 0;
                let idx;
                const frag = document.createDocumentFragment();
                while ((idx = lower.indexOf(needle, pos)) !== -1) {
                    if (idx > pos) {
                        frag.appendChild(document.createTextNode(text.slice(pos, idx)));
                    }
                    const mark = document.createElement('mark');
                    mark.className = 'md-find-hit';
                    mark.textContent = text.slice(idx, idx + needle.length);
                    frag.appendChild(mark);
                    findHits.push(mark);
                    pos = idx + needle.length;
                }
                if (pos < text.length) {
                    frag.appendChild(document.createTextNode(text.slice(pos)));
                }
                if (textNode.parentNode) {
                    textNode.parentNode.replaceChild(frag, textNode);
                }
            });

            if (findHits.length > 0) {
                findIndex = 0;
                focusCurrentHit(true);
            } else {
                post({ type: 'findResult', current: 0, total: 0 });
            }
        }

        function focusCurrentHit(scroll) {
            findHits.forEach(function(m) { m.classList.remove('current'); });
            if (findIndex >= 0 && findIndex < findHits.length) {
                const target = findHits[findIndex];
                target.classList.add('current');
                if (scroll) {
                    target.scrollIntoView({ behavior: 'smooth', block: 'center' });
                }
                post({ type: 'findResult', current: findIndex + 1, total: findHits.length });
            }
        }

        function findStep(forward) {
            if (!findHits.length) return;
            if (forward) {
                findIndex = (findIndex + 1) % findHits.length;
            } else {
                findIndex = (findIndex - 1 + findHits.length) % findHits.length;
            }
            focusCurrentHit(true);
        }

        function scrollToHeading(id, flash) {
            if (!id) return;
            const el = document.getElementById(id);
            if (!el) return;
            el.scrollIntoView({ behavior: 'smooth', block: 'start' });
            if (flash) {
                el.classList.remove('md-heading-flash');
                void el.offsetWidth;
                el.classList.add('md-heading-flash');
            }
            post({ type: 'activeHeading', id: id });
        }

        function applyEditingHighlight(line, ensureVisible) {
            const root = document.getElementById('md-root');
            if (!root) return;
            root.querySelectorAll('.md-editing-active').forEach(function(el) {
                el.classList.remove('md-editing-active');
            });
            currentEditingLine = line || 0;
            if (!currentEditingLine || !document.body.classList.contains('split-mode')) return;

            const blocks = collectLineBlocks();
            if (!blocks.length) return;
            // 选择 line <= currentEditingLine 的最深层（最后匹配）块元素
            let match = blocks[0];
            for (let i = 0; i < blocks.length; i++) {
                if (blocks[i].line <= currentEditingLine) {
                    match = blocks[i];
                } else {
                    break;
                }
            }
            if (match && match.el) {
                match.el.classList.add('md-editing-active');
                if (ensureVisible) {
                    const rect = match.el.getBoundingClientRect();
                    const margin = 72;
                    if (rect.top < margin || rect.bottom > window.innerHeight - margin) {
                        programmaticScrollUntil = Date.now() + 260;
                        match.el.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
                    }
                }
            }
        }

        function enhanceAll() {
            const root = document.getElementById('md-root');
            if (!root) return;
            enhanceCodeBlocks(root);
            bindInteractiveElements(root);
            if (currentFindQuery) {
                const savedIdx = findIndex;
                applyFind(currentFindQuery);
                if (savedIdx >= 0 && savedIdx < findHits.length) {
                    findIndex = savedIdx;
                    focusCurrentHit(false);
                }
            }
            if (currentEditingLine > 0) {
                applyEditingHighlight(currentEditingLine, false);
            }
            reportScrollState();
        }

        window.__mdmaker = {
            enhance: enhanceAll,
            updateBody: function(html, keepScroll) {
                const root = document.getElementById('md-root');
                if (!root) return;
                const sy = window.scrollY;
                root.innerHTML = html;
                enhanceAll();
                if (keepScroll) {
                    programmaticScrollUntil = Date.now() + 120;
                    window.scrollTo(0, sy);
                }
            },
            scrollToSourceLine: function(targetLine, fallbackRatio) {
                const scrollable = Math.max(document.documentElement.scrollHeight - window.innerHeight, 0);
                if (scrollable <= 0) return;
                programmaticScrollUntil = Date.now() + 220;
                if (fallbackRatio >= 0.992) {
                    window.scrollTo(0, scrollable);
                    return;
                }
                if (targetLine <= 1.05 && fallbackRatio <= 0.008) {
                    window.scrollTo(0, 0);
                    return;
                }
                const blocks = collectLineBlocks();
                if (!blocks.length) {
                    window.scrollTo(0, scrollable * Math.max(0, Math.min(1, fallbackRatio)));
                    return;
                }
                let prev = blocks[0];
                let next = null;
                for (let i = 0; i < blocks.length; i++) {
                    if (blocks[i].line <= targetLine) {
                        prev = blocks[i];
                    } else {
                        next = blocks[i];
                        break;
                    }
                }
                let targetDocY = prev.docTop;
                if (next && next.line > prev.line) {
                    const t = (targetLine - prev.line) / (next.line - prev.line);
                    targetDocY = prev.docTop + (next.docTop - prev.docTop) * Math.max(0, Math.min(1, t));
                }
                window.scrollTo(0, Math.max(0, Math.min(scrollable, targetDocY - 24)));
            },
            scrollToRatio: function(ratio) {
                const scrollable = Math.max(document.documentElement.scrollHeight - window.innerHeight, 0);
                programmaticScrollUntil = Date.now() + 180;
                window.scrollTo(0, scrollable * Math.max(0, Math.min(1, ratio)));
            },
            focusEditingLine: function(line) {
                applyEditingHighlight(line, true);
            },
            scrollToHeading: function(id) {
                programmaticScrollUntil = Date.now() + 350;
                scrollToHeading(id, true);
            },
            setAppearance: function(fontSizePx, wideLayout, splitMode) {
                document.documentElement.style.setProperty('--doc-font-size', fontSizePx + 'px');
                if (wideLayout) {
                    document.body.classList.add('wide-layout');
                } else {
                    document.body.classList.remove('wide-layout');
                }
                if (splitMode) {
                    document.body.classList.add('split-mode');
                } else {
                    document.body.classList.remove('split-mode');
                    applyEditingHighlight(0, false);
                }
            },
            findInPage: function(query) {
                applyFind(query);
            },
            findNext: function() {
                findStep(true);
            },
            findPrevious: function() {
                findStep(false);
            },
            clearFind: function() {
                currentFindQuery = '';
                clearMarks(document.getElementById('md-root'));
                post({ type: 'findResult', current: 0, total: 0 });
            }
        };

        enhanceAll();
    })();
    """

    /// 构建完整 HTML 文档（预览与导出共用）
    static func document(
        withBody body: String,
        css: String = HTMLTemplate.css,
        fontSizePx: Double = 15.5,
        wideLayout: Bool = false,
        splitMode: Bool = false
    ) -> String {
        var classes: [String] = []
        if wideLayout { classes.append("wide-layout") }
        if splitMode { classes.append("split-mode") }
        let bodyClass = classes.isEmpty ? "" : " class=\"\(classes.joined(separator: " "))\""
        let fontStyle = String(format: "--doc-font-size: %.1fpx;", fontSizePx)
        return """
        <!DOCTYPE html>
        <html lang="zh-CN" style="\(fontStyle)">
        <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data: https: http:; font-src data:;">
            <style>\(css)</style>
        </head>
        <body\(bodyClass)>
        <article id="md-root">
        \(body)
        </article>
        </body>
        </html>
        """
    }
}
