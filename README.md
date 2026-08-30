# MDmaker

> 一个原生的 macOS Markdown 编辑器，SwiftUI + cmark-gfm 构建。

## 当前版本：v0.4.0

### ✅ 已实现功能

- **三栏布局**：侧边栏文件浏览器 + 编辑器 + 实时预览，各面板切换不销毁状态
- **文件夹工作区**：打开文件夹，侧边栏显示 `.md` / `.markdown` 文件树（含空文件夹）
- **实时预览**：编辑时 300ms 防抖自动渲染；编辑器 → 预览滚动同步
- **GFM 全量渲染**：表格、删除线、任务列表、自动链接（内嵌 cmark-gfm，tagfilter 过滤危险标签）
- **代码高亮**：highlight.js 离线内嵌，深浅色双主题
- **图片预览**：相对路径图片自动内联（支持中文/空格文件名），预览与导出自包含
- **文件管理**：新建文件/文件夹、删除（移入废纸篓）、重命名，右键菜单操作
- **文件监听**：FSEvents 自动刷新文件树；文件被外部修改时提示（重新加载 / 保留我的版本），保存前二次校验，不静默覆盖
- **自动保存**：停止输入 1 秒落盘（菜单可关），切换文件/退出前强制落盘
- **未保存保护**：切换文件或退出前提示保存；外部重载清空 undo 栈
- **编辑增强**：Tab / Shift+Tab 块缩进、回车自动续写列表（无序/有序/任务，空项退出）、⌘B 加粗、⌘I 斜体、⌘K 链接、⌘F 查找条（系统菜单）、多行块缩进
- **导出**：HTML（自包含）/ PDF（A4 宽度，内容高度自适应）
- **窗口标题**：文件名 + 未保存标记；状态栏显示字数/行数/光标行列/保存状态
- **深浅色跟随**：编辑器、预览、全部 UI 跟随系统外观即时切换
- **双击打开**：Finder 双击 `.md` / `.markdown` 文件直接打开
- **记忆工作区**：自动恢复上次文件夹，「打开最近使用」菜单

### 快捷键

| 快捷键 | 功能 |
|---|---|
| `⌘O` | 打开文件夹 |
| `⌘⇧N` | 新建文件 |
| `⌘S` | 手动保存（自动保存开启时通常不需要） |
| `⌘R` | 刷新文件树 |
| `⌘B` / `⌘I` / `⌘K` | 加粗 / 斜体 / 插入链接 |
| `⌘F` | 查找（系统编辑菜单） |
| `⌘\` | 切换侧边栏 |
| `⌘⇧P` | 切换预览 |
| `⌘⌥P` | 仅预览模式 |

### ⚠️ 当前版本限制

- **纯文本编辑**：编辑器为纯文本模式，无 Markdown 语法高亮、无行号、无当前行高亮
- **单向滚动同步**：编辑器同步预览，预览滚动不回写编辑器
- **任务列表勾选**：预览中 checkbox 仅展示（pointer-events 关闭），勾选请编辑源码 `[ ]` / `[x]`
- **单窗口单文件**：不支持多标签页/多窗口独立文档
- **无全局搜索**：不支持跨文件搜索（⌘F 在当前文件内查找）
- **无粘贴图片落盘**：图片语法 `![](path)` 可渲染，编辑器内不提供图片操作

### 技术栈

| 层 | 选型 |
|---|---|
| UI | SwiftUI (macOS 14+) + AppKit (NSTextView / WKWebView) |
| Markdown 渲染 | [cmark-gfm](https://github.com/github/cmark-gfm)（源码内嵌，含 GFM 扩展 + tagfilter） |
| 代码高亮 | [highlight.js](https://highlightjs.org/) 11.9（bundle 内嵌） |
| 文件监听 | FSEventStream |
| 打包 | Shell 脚本 + `hdiutil` + `iconutil` + `codesign` |

## 项目结构

```
MDmaker/
├── Package.swift              # Swift Package Manager 配置
├── Info.plist                 # 统一维护的 App 配置
├── Sources/
│   ├── cmark-gfm/             # 内嵌的 cmark-gfm C 源码（本地 target）
│   └── MDmaker/
│       ├── MDmakerApp.swift       # App 入口 + 菜单/快捷键 + onOpenURL
│       ├── Models/
│       │   ├── EditorState.swift  # 核心状态管理（保存/自动保存/外部修改检测）
│       │   └── FileItem.swift     # 文件树节点模型
│       ├── Services/
│       │   ├── MarkdownParser.swift  # cmark-gfm 绑定 + 图片内联
│       │   ├── HTMLTemplate.swift    # 预览/导出 CSS 与文档模板
│       │   ├── FileService.swift     # 文件读写/扫描
│       │   ├── FileWatcher.swift     # FSEvents 监听
│       │   └── ExportService.swift   # 导出 HTML/PDF
│       └── Views/
│           ├── ContentView.swift       # 三栏布局 + 提示条
│           ├── Editor/EditorView.swift # 编辑器（NSTextView 增强）
│           ├── Sidebar/FileBrowserView.swift # 文件树
│           └── Preview/                # WKWebView 预览
└── MDmaker.app/               # 可直接运行的 app 包
```

## 构建与运行

```bash
swift build -c release
# 将 .build/release/MDmaker 复制进 MDmaker.app/Contents/MacOS/ 后 ad-hoc 签名
```

直接打开归档目录中的 `MDmaker.app` 即可使用。
