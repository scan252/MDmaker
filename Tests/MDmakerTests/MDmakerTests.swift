import Foundation
import Testing
@testable import MDmaker

@Suite("MDmaker v0.5.0 核心回归测试套件")
struct MDmakerTests {

    // MARK: - 1. 渲染与解析回归测试

    @Test("单波浪号数值区间不误触发删除线，双波浪号正常渲染")
    func singleTildeRangeDoesNotTriggerStrikethrough() {
        let md = "预计耗时 10~20ms，网络延迟 30~50ms；而 ~~已废弃方案~~ 才是删除线。"
        let doc = MarkdownParser.render(md)
        #expect(!doc.interactiveBodyHTML.contains("<del>20ms"))
        #expect(doc.interactiveBodyHTML.contains("<del>已废弃方案</del>"))
    }

    @Test("YAML Frontmatter 解析与标题行号偏移修正")
    func frontmatterExtractionAndLineOffset() {
        let md = """
        ---
        title: "MDmaker 架构指南"
        tags: [macos, swift, markdown]
        ---

        # 第一章 概述

        正文内容
        """
        let doc = MarkdownParser.render(md)
        #expect(doc.interactiveBodyHTML.contains("frontmatter-card"))
        #expect(doc.interactiveBodyHTML.contains("MDmaker 架构指南"))
        #expect(doc.interactiveBodyHTML.contains("macos, swift, markdown"))
        #expect(doc.headings.count == 1)
        #expect(doc.headings.first?.title == "第一章 概述")
        #expect(doc.headings.first?.sourceLine == 6)
    }

    @Test("文档首行普通分割线 <hr> 不被误判为 Frontmatter")
    func horizontalRuleAtTopIsNotMisdetectedAsFrontmatter() {
        let md = """
        ---

        这是普通正文段落，不是 YAML。

        ---
        """
        #expect(MarkdownParser.extractFrontmatter(md) == nil)
        let doc = MarkdownParser.render(md)
        #expect(!doc.interactiveBodyHTML.contains("frontmatter-card"))
        #expect(doc.interactiveBodyHTML.contains("<hr"))
    }

    @Test("含空格、圆括号与引号标题的图片路径宽容解析且严守代码边界")
    func destinationsWithSpacesParenthesesAndTitles() {
        let md = """
        ![架构图](assets/system arch (v2).png "核心架构图")
        `![代码内不改](do not touch.png)`

        ````markdown
        ```
        ![嵌套围栏内不改](inside fence.png)
        ```
        ````

        ![围栏后正常生效](my folder/screen shot.png)
        """
        let rewritten = MarkdownParser.tolerateSpacesInDestinations(md)
        #expect(rewritten.contains("![架构图](<assets/system arch (v2).png> \"核心架构图\")"))
        #expect(rewritten.contains("`![代码内不改](do not touch.png)`"))
        #expect(rewritten.contains("![嵌套围栏内不改](inside fence.png)"))
        #expect(rewritten.contains("![围栏后正常生效](<my folder/screen shot.png>)"))

        let doc = MarkdownParser.render(md)
        #expect(doc.interactiveBodyHTML.contains("title=\"核心架构图\""))
    }

    @Test("紧凑与宽松任务列表渲染及双向勾选回写（跳过代码块）")
    func looseAndTightTaskListsAndInteractiveToggle() {
        let md = """
        - [x] 已完成紧凑项

        - [ ] 待办宽松项

          - [ ] 未完成子任务

        ```
        - [ ] 代码块里的假任务
        ```

        1. [ ] 有序任务项
        """
        let doc = MarkdownParser.render(md)
        let occurrences = doc.interactiveBodyHTML.components(separatedBy: "data-task-index=").count - 1
        #expect(occurrences == 4)
        #expect(doc.staticBodyHTML.contains("disabled=\"\""))

        // 勾选第 3 项（index = 3，即 `1. [ ] 有序任务项`）
        let toggled = MarkdownParser.toggleTaskItem(in: md, at: 3)
        #expect(toggled != nil)
        #expect(toggled!.contains("1. [x] 有序任务项"))
        #expect(toggled!.contains("- [ ] 代码块里的假任务"))
    }

    @Test("AST 提取标题大纲生成 GitHub 兼容唯一锚点并忽略代码块内注释")
    func headingSlugsAndIgnoreCodeComments() {
        let md = """
        # 1. 快速开始
        ```python
        # 这是一行 Python 注释，不是标题
        ```
        ## 安装 & 配置
        ## 安装 & 配置
        """
        let doc = MarkdownParser.render(md)
        #expect(doc.headings.map(\.title) == ["1. 快速开始", "安装 & 配置", "安装 & 配置"])
        #expect(doc.headings.map(\.id) == ["1-快速开始", "安装--配置", "安装--配置-1"])
        #expect(doc.interactiveBodyHTML.contains("id=\"1-快速开始\""))
        #expect(doc.interactiveBodyHTML.contains("id=\"安装--配置-1\""))
    }

    @Test("GitHub Alerts 五色提示块与 GFM 脚注支持")
    func githubAlertsAndFootnotes() {
        let md = """
        > [!WARNING]
        > 部署生产服务器前请先备份配置[^1]。

        [^1]: 参见运维手册第 3 节。
        """
        let doc = MarkdownParser.render(md)
        #expect(doc.interactiveBodyHTML.contains("markdown-alert-warning"))
        #expect(doc.interactiveBodyHTML.contains("footnotes"))
    }

    @Test("同名本地图片更新后缓存自动失效并刷新")
    func imageCacheInvalidatesWhenFileModified() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("mdmaker_img_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let imgURL = tempDir.appendingPathComponent("chart.png")
        let dataV1 = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02])
        try dataV1.write(to: imgURL)

        let rawHTML = "<p><img src='chart.png' alt='t' /></p>"
        let inlinedV1 = MarkdownParser.inlineLocalImages(rawHTML, baseURL: tempDir)
        #expect(inlinedV1.contains(dataV1.base64EncodedString()))

        let dataV2 = Data([0x89, 0x50, 0x4E, 0x47, 0x09, 0x08, 0x07, 0x06])
        try dataV2.write(to: imgURL)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(2)], ofItemAtPath: imgURL.path)

        let inlinedV2 = MarkdownParser.inlineLocalImages(rawHTML, baseURL: tempDir)
        #expect(inlinedV2.contains(dataV2.base64EncodedString()))
    }

    // MARK: - 2. 编辑器智能交互回归测试

    @Test("⌘B 与 ⌘I 对称包裹可连续往返取消且支持粗斜体叠加")
    func toggleWrapBoldAndItalicReversible() {
        let initial = "Hello world"
        let step1 = EditorTextLogic.computeToggleWrap(in: initial, selectedRange: NSRange(location: 0, length: 5), marker: "**")
        let text1 = (initial as NSString).replacingCharacters(in: step1.replacementRange, with: step1.replacementText)
        #expect(text1 == "**Hello** world")
        #expect(step1.newSelectedRange == NSRange(location: 2, length: 5))

        // 连续第二次按 ⌘B：精准取消加粗
        let step2 = EditorTextLogic.computeToggleWrap(in: text1, selectedRange: step1.newSelectedRange, marker: "**")
        let text2 = (text1 as NSString).replacingCharacters(in: step2.replacementRange, with: step2.replacementText)
        #expect(text2 == "Hello world")
        #expect(step2.newSelectedRange == NSRange(location: 0, length: 5))

        // 已加粗文本上按 ⌘I：叠加为 ***Hello***
        let italicOnBold = EditorTextLogic.computeToggleWrap(in: text1, selectedRange: step1.newSelectedRange, marker: "*")
        let text3 = (text1 as NSString).replacingCharacters(in: italicOnBold.replacementRange, with: italicOnBold.replacementText)
        #expect(text3 == "***Hello*** world")

        // 再按 ⌘I：取消斜体恢复 **Hello**
        let removeItalic = EditorTextLogic.computeToggleWrap(in: text3, selectedRange: italicOnBold.newSelectedRange, marker: "*")
        let text4 = (text3 as NSString).replacingCharacters(in: removeItalic.replacementRange, with: removeItalic.replacementText)
        #expect(text4 == "**Hello** world")
    }

    @Test("围栏代码块内的列表语法回车不触发列表续写")
    func listContinuationInsideCodeFenceIsDisabled() {
        let doc = """
        ```yaml
        - item_in_code_fence
        """
        let cursorAtEnd = NSRange(location: (doc as NSString).length, length: 0)
        let disp = EditorTextLogic.computeNewlineDisposition(in: doc, selectedRange: cursorAtEnd)
        #expect(disp == .standard)
    }

    @Test("有序任务列表自动递增且空列表项干净退出不多空行")
    func orderedTaskListIncrementsAndEmptyListExitsCleanly() {
        let orderedTask = "1. [x] 第一步"
        let disp1 = EditorTextLogic.computeNewlineDisposition(
            in: orderedTask,
            selectedRange: NSRange(location: (orderedTask as NSString).length, length: 0)
        )
        #expect(disp1 == .continueList(nextPrefix: "2. [ ] "))

        let emptyTask = "上一段\n- [ ] "
        let disp2 = EditorTextLogic.computeNewlineDisposition(
            in: emptyTask,
            selectedRange: NSRange(location: (emptyTask as NSString).length, length: 0)
        )
        #expect(disp2 == .replaceWithoutNewline(range: NSRange(location: 4, length: 6), replacement: ""))

        let nestedEmpty = "    - "
        let disp3 = EditorTextLogic.computeNewlineDisposition(
            in: nestedEmpty,
            selectedRange: NSRange(location: (nestedEmpty as NSString).length, length: 0)
        )
        #expect(disp3 == .replaceWithoutNewline(range: NSRange(location: 0, length: 6), replacement: "- "))
    }

    // MARK: - 3. 文件树扫描、过滤、编码兼容与安全资源测试

    @Test("目录扫描：文件夹置顶、自然数字排序并跳过 node_modules")
    func directoryScanNaturalSortFoldersFirstAndIgnoreNodeModules() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdmaker_scan_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try "a".write(to: root.appendingPathComponent("chapter10.md"), atomically: true, encoding: .utf8)
        try "b".write(to: root.appendingPathComponent("chapter2.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("docs"), withIntermediateDirectories: true)
        let nm = root.appendingPathComponent("node_modules/pkg")
        try FileManager.default.createDirectory(at: nm, withIntermediateDirectories: true)
        try "ignored".write(to: nm.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let tree = FileService.shared.scanDirectory(at: root)
        #expect(tree.map(\.name) == ["docs", "chapter2.md", "chapter10.md"])

        // 验证空文件夹过滤与关键词搜索自动展开
        let filteredNoEmpty = FileItem.filterTree(tree, query: "", hideEmptyFolders: true)
        #expect(filteredNoEmpty.items.map(\.name) == ["chapter2.md", "chapter10.md"])
    }

    @Test("GB18030 中文编码文档自动兼容读取")
    func gb18030EncodingFallbackRead() throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("gb_doc_\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        let original = "# 中文标题\n这是一份 GB18030 编码的历史文档。"
        let data = try #require(original.data(using: gbEncoding))
        try data.write(to: tempURL)

        let loaded = try FileService.shared.loadFile(at: tempURL)
        #expect(loaded == original)
    }

    @Test("安全资源加载器与微信缓存路径防污染识别")
    func resourceLoaderAndTransientCacheDetection() {
        let js = ResourceLoader.highlightScript()
        #expect(js != nil)
        #expect(js!.contains("hljs"))

        #expect(EditorState.isTransientCachePath("/Users/test/Library/Containers/com.tencent.WeWorkMac/Data/Caches/a"))
        #expect(EditorState.isTransientCachePath("/Users/test/Library/Containers/com.tencent.xinWeChat/Data/xwechat_files/msg"))
        #expect(!EditorState.isTransientCachePath("/Users/test/Documents/Notes"))
    }

    // MARK: - 4. EditorState 状态机与防污染/防死锁测试

    @Test("打开外部微信缓存单文件不覆盖常驻工作区，且外部删除后可重新写回磁盘")
    @MainActor
    func externalSingleFileDoesNotPolluteWorkspaceAndCanRestoreDeletedFile() throws {
        let savedLastFolder = UserDefaults.standard.string(forKey: "lastRootFolderURL")
        let savedRecents = UserDefaults.standard.stringArray(forKey: "recentFolders")
        let savedRecentFiles = UserDefaults.standard.stringArray(forKey: "recentFiles")
        defer {
            UserDefaults.standard.set(savedLastFolder, forKey: "lastRootFolderURL")
            UserDefaults.standard.set(savedRecents, forKey: "recentFolders")
            UserDefaults.standard.set(savedRecentFiles, forKey: "recentFiles")
        }

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("mdmaker_state_\(UUID().uuidString)")
        let workspaceDir = base.appendingPathComponent("MyNotes")
        let externalDir = base.appendingPathComponent("Library/Containers/com.tencent.WeWorkMac/Data/Caches/tmp")
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let noteURL = workspaceDir.appendingPathComponent("note.md")
        try "# Note\n- [ ] task A".write(to: noteURL, atomically: true, encoding: .utf8)

        let weworkFile = externalDir.appendingPathComponent("shared.md")
        try "# Shared Doc\n重要内容".write(to: weworkFile, atomically: true, encoding: .utf8)

        let state = EditorState()
        state.setExplicitWorkspace(workspaceDir)
        #expect(state.rootFolderURL?.standardizedFileURL == workspaceDir.standardizedFileURL)
        #expect(!state.isTemporaryFolderContext)

        // 打开企业微信缓存单文件：常驻工作区 MyNotes 保持不变
        state.openExternalFile(weworkFile)
        #expect(state.selectedFileURL?.standardizedFileURL == weworkFile.standardizedFileURL)
        #expect(state.rootFolderURL?.standardizedFileURL == workspaceDir.standardizedFileURL)
        #expect(!state.recentFolders.contains(where: { $0.path.contains("WeWorkMac") }))

        // 模拟外部删除当前打开的文件，用户点击“重新保存到磁盘”应重建文件
        try FileManager.default.removeItem(at: weworkFile)
        #expect(!FileManager.default.fileExists(atPath: weworkFile.path))
        state.keepLocalVersionAndSave()
        #expect(FileManager.default.fileExists(atPath: weworkFile.path))
        let restored = try String(contentsOf: weworkFile, encoding: .utf8)
        #expect(restored.contains("重要内容"))

        // 验证预览点击任务 checkbox 同步回写源码
        state.selectFile(url: noteURL, force: true)
        state.toggleTaskAtIndex(0)
        #expect(state.editorContent.contains("- [x] task A"))
        #expect(state.isModified)
        #expect(state.saveFile())
        #expect(!state.isModified)
    }
}
