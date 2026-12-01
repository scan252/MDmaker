# MDmaker

> 原生轻量的 macOS Markdown 阅读器与编辑器，基于 SwiftUI + AppKit + WebKit + 内嵌 cmark-gfm 构建，安装包仅约 1MB，100% 离线零外部依赖。

## 当前版本：v0.5.1

### 核心特性

#### 1. 阅读与实时编辑无缝协同
- **直观图文三态胶囊切换**：顶栏居中常驻大尺寸 **`[ 📖 阅读 | ◫ 双栏编辑 | </> 纯源码 ]`** 切换器（自动记忆偏好）；默认以清爽阅读态浏览，点击「双栏编辑」或按 `⌘E` 即刻进入**左侧编辑源码 + 右侧 60ms 极速实时预览**模式。
- **指哪改哪 & 双向行级同步滚动**：
  - 在「阅读」页面**双击任意段落**，自动平滑展开「双栏编辑」并将左侧光标精准跳到该段源码行直接修改；
  - 基于 AST `data-line` 实现**左右双向精准行级同步滚动**（不受大图或长表格高度差干扰），并在右侧预览柔和指示当前正在编辑的段落；
  - 左侧编辑器内置**原生 Markdown 语法着色**（标题、粗斜体、代码、引用、列表、链接分层着色）与当前光标行微底色高亮。
- **自由拖拽分栏布局**：左侧文件树宽度（180~440pt）与双栏编辑/预览比例（25%~75%）均可自由拖拽调节，双击分栏中线一键恢复 50:50 对半分。
- **文档大纲目录（TOC）**：基于 `cmark` AST 精准提取 H1~H6 标题结构（自动忽略代码块内 `#` 注释），阅读滚动自动高亮当前章节，点击平滑定位；正文标题自动生成 GitHub 兼容 `id` 锚点，文档内 `[目录](#章节)` 链接原生跳转。
- **全模式页内查找 (`⌘F`)**：阅读模式下提供实时高亮搜索栏（显示命中计数、`Enter` / `⇧Enter` 或 `⌘G` / `⇧⌘G` 上下跳转、`Esc` 退出）；编辑模式下启用 macOS 原生内嵌查找替换栏。
- **排版缩放与宽屏版心**：支持 `⌘+` / `⌘-` / `⌘0` 无刷缩放阅读与编辑字号；支持在标准居中阅读版心（800px）与宽屏版心（96%，适合超宽表格）间一键切换。

#### 2. 完整 GFM 与现代排版扩展
- **GFM 全语法 + 细节防误判**：支持表格、自动链接、脚注 (`[^1]`)、双波浪号删除线 `~~text~~`（单波浪号数值区间如 `10~20ms` 不会误触发删除线），内置 `tagfilter` 拦截危险标签。
- **YAML Frontmatter 卡片**：自动识别文档首部 `---` 元数据块并渲染为顶部属性卡片，同时精准补偿正文与大纲行号。
- **GitHub Alerts 提示块**：原生支持 `> [!NOTE]`、`> [!TIP]`、`> [!IMPORTANT]`、`> [!WARNING]`、`> [!CAUTION]` 五种语义提示卡片，深浅色双主题自适应。
- **代码块增强**：内嵌 `highlight.js` 离线语法高亮，悬浮显示语言标签与一键「复制」按钮。
- **可交互任务列表**：兼容紧凑与宽松任务列表，在阅读预览中直接点击复选框即可同步回写 Markdown 源码（自动跳过代码块内的示例文本）。
- **图片灯箱与本地链接直通**：
  - 点击预览图片弹出全屏毛玻璃灯箱（支持滚轮缩放查看细节、`Esc` 关闭）；
  - 宽容解析含空格、中文、圆括号与引号标题的图片/链接路径（如 `![图](assets/arch (v2).png "架构")`）；
  - 本地相对路径 / `file://` 图片自动内联为 Data URI（缓存绑定文件 `mtime` 与大小，外部覆盖同名图片后即时刷新；`.heic` / `.tiff` 自动转码）；
  - 点击相对路径 `.md` 链接（含 `#anchor`）直接在应用内打开目标文档并定位章节。

#### 3. 文件工作区与智能编辑
- **直觉化打开与防工作区污染**：
  - `⌘O` 同时支持选择单个 `.md` 文档或工作区文件夹，支持将文件/文件夹直接拖入窗口打开；
  - 无工作区时按 `⌘N` 可直接创建新文档，欢迎页支持一键打开最近阅读文档与工作区；
  - 从微信 / 企业微信 / Finder 双击打开外部单个 `.md` 时专注阅读，**不覆盖常驻工作区记忆，也不将临时缓存目录写入最近工作区**；
  - 读取文件优先 UTF-8，自动兼容 UTF-16 与 GB18030 中文编码文档。
- **顺滑侧边栏文件树**：点击文件夹**整行任意位置**即可展开/收起；内置文件名实时筛选框；文件夹置顶 + Finder 同款自然数字排序（`chapter2.md` 排在 `chapter10.md` 前）；自动跳过 `node_modules`、`__pycache__`、`DerivedData` 等构建目录，支持一键隐藏无文档空文件夹。
- **Markdown 编辑增强**：
  - `⌘B` 加粗、`⌘I` 斜体、`⌘⇧X` 删除线、`⌘⇧C` 行内代码、`⌘K` 智能链接（均支持二次按键可逆取消包裹与粗斜体叠加）；
  - 回车自动续写无序/有序/任务列表（有序任务自动递增，嵌套空列表回车先退缩进、顶格空列表回车干净退出，代码块内绝不误续写）；
  - **粘贴截图自动落盘**：在编辑器中直接 `⌘V` 粘贴剪贴板截图，自动保存至同目录 `assets/` 并插入相对路径语法。
- **数据安全与高质量导出**：
  - 停止输入 1s 自动保存；无本地修改时外部程序更新文件自动静默热刷新，有本地未保存修改时弹出冲突裁决横幅（支持外部删除后一键写回磁盘恢复）；
  - 完善退出 (`⌘Q`) 与关窗 (`⌘W`) 未保存保护，支持关窗后点击 Dock 图标重唤醒；
  - 导出自包含 HTML（预渲染静态代码高亮标签，无脚本依赖）与印刷级浅色 PDF（带代码高亮与长代码自动折行，不受系统深色模式干扰）。

---

### 快捷键一览

| 快捷键 | 功能 |
|---|---|
| `⌘O` / `⌘⇧O` | 打开文件或文件夹 / 专门打开工作区文件夹 |
| `⌘N` / `⌘⇧N` | 新建文档（命名创建或选择保存路径）/ 当前目录快速新建 |
| `⌘S` / `⌘R` | 保存当前文档 / 刷新文件树 |
| `⌘1` / `⌘2` / `⌘3` | 切换至 阅读模式 / 双栏编辑（实时预览）/ 纯源码模式 |
| `⌘E` | 在「阅读」与「双栏编辑」间一键切换（阅读页也可直接双击段落进入编辑） |
| `⌘\` / `⌘⇧T` | 切换左侧文件树 / 切换右侧文档大纲（TOC） |
| `⌘F` / `⌘G` / `⇧⌘G` | 页内查找 / 下一个匹配项 / 上一个匹配项 |
| `⌘+` / `⌘-` / `⌘0` | 放大字号 / 缩小字号 / 重置 100% 字号 |
| `⌘B` / `⌘I` / `⌘⇧X` / `⌘⇧C` / `⌘K` | 加粗 / 斜体 / 删除线 / 行内代码 / 插入链接 |
| `Tab` / `⇧Tab` | 单行或跨行块缩进 / 回退缩进 |

---

### 技术栈

| 模块 | 选型 |
|---|---|
| 系统要求 | macOS 14.0+ (Apple Silicon / Intel) |
| UI 框架 | SwiftUI + AppKit (`NSTextView` / `NSScrollView` / `NSWindowDelegate`) |
| 预览与导出 | WebKit (`WKWebView` + 严格 CSP 隔离 + `WKUserScript`) |
| Markdown 引擎 | [cmark-gfm](https://github.com/github/cmark-gfm)（C 源码内嵌，AST 大纲提取 + GFM 全扩展） |
| 代码语法高亮 | [highlight.js](https://highlightjs.org/) 11.9（本地资源内嵌，深浅色双主题） |
| 文件变更监听 | CoreServices `FSEventStream` |

---

### 项目结构

```text
MDmaker/
├── Package.swift                              # SwiftPM 包与测试目标配置
├── Info.plist                                 # 应用配置与 Markdown UTI 声明 (.md/.markdown/.mdown/.mkd)
├── Scripts/
│   ├── build-app.sh                           # 编译、打包资源与 ad-hoc 签名生成 MDmaker.app
│   ├── generate-icon.swift                    # 矢量生成 AppIcon.icns
│   └── package-dmg.sh                         # 生成压缩安装包 DMG
├── Sources/
│   ├── cmark-gfm/                             # 内嵌的 cmark-gfm C 源码 target
│   └── MDmaker/
│       ├── MDmakerApp.swift                   # 应用入口、菜单命令、窗口唤醒与退出生命周期
│       ├── Models/
│       │   ├── EditorState.swift              # 全局状态机（三态视图、工作区防污染、保存与冲突裁决）
│       │   ├── FileItem.swift                 # 文件树节点与递归筛选模型
│       │   └── HeadingItem.swift              # AST 大纲节点与渲染文档产物模型
│       ├── Resources/
│       │   └── highlight.min.js               # 离线语法高亮库
│       ├── Services/
│       │   ├── MarkdownParser.swift           # cmark-gfm 解析、TOC/Frontmatter/Alerts/任务回写与图片内联
│       │   ├── HTMLTemplate.swift             # 阅读器排版 CSS 与 WebView 交互增强运行时
│       │   ├── FileService.swift              # 多编码读取、原子保存、自然排序扫描与粘贴图片落盘
│       │   ├── FileWatcher.swift              # FSEvents 防抖目录监听
│       │   ├── ExportService.swift            # 静态高亮 HTML 与浅色印刷级 PDF 导出
│       │   └── ResourceLoader.swift           # 标准 App Bundle 安全资源加载器
│       └── Views/
│           ├── ContentView.swift              # 常驻顶栏/状态栏、可拖拽分栏、欢迎页与拖拽打开
│           ├── Editor/EditorView.swift        # 增强型 NSTextView 编辑器与纯逻辑辅助
│           ├── Sidebar/FileBrowserView.swift  # 可控展开文件树、实时筛选框与命名弹窗
│           └── Preview/
│               ├── PreviewView.swift          # 阅读预览容器与页内查找栏
│               ├── WebView.swift              # WKWebView 桥接与本地链接/任务/灯箱消息分发
│               └── TableOfContentsView.swift  # 右侧文档大纲导航面板
└── Tests/
    └── MDmakerTests/
        └── MDmakerTests.swift                 # 核心解析、编辑逻辑与状态机回归测试套件
```

---

### 构建、测试与安装

```bash
# 1. 构建 Release 版 MDmaker.app（含资源打包与 ad-hoc 签名）
./Scripts/build-app.sh release

# 2. 安装至应用程序目录
cp -R MDmaker.app /Applications/

# 3. 打包 DMG 分发镜像
./Scripts/package-dmg.sh

# 4. 运行回归测试
swift test
```
