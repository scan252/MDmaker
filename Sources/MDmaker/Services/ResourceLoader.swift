import Foundation

/// 安全的本地资源加载器。
/// 刻意不引用 SwiftPM 自动生成的 `Bundle.module`：
/// 因为 macOS `.app` 标准资源目录位于 `Contents/Resources/`，而 `Bundle.module` 只检查
/// `.app/` 根目录与编译机器的硬编码 `.build/` 路径，清理 `.build` 或分发到其他机器会触发 `fatalError` 崩溃。
enum ResourceLoader {
    private static let cachedHighlightJS: String? = loadTextResource(named: "highlight.min", withExtension: "js")

    /// 读取内嵌的 highlight.min.js 脚本源码
    static func highlightScript() -> String? {
        cachedHighlightJS
    }

    /// 按优先级在合法 Bundle 位置与开发路径中查找文本资源，失败返回 nil，绝不崩溃
    static func loadTextResource(named name: String, withExtension ext: String) -> String? {
        for url in candidateURLs(named: name, withExtension: ext) {
            if let content = try? String(contentsOf: url, encoding: .utf8), !content.isEmpty {
                return content
            }
        }
        return nil
    }

    private static func candidateURLs(named name: String, withExtension ext: String) -> [URL] {
        var urls: [URL] = []
        let fileName = "\(name).\(ext)"

        // 1. 标准 macOS App Bundle: Contents/Resources/highlight.min.js 或 Contents/Resources/Resources/highlight.min.js
        if let resURL = Bundle.main.resourceURL {
            urls.append(resURL.appendingPathComponent(fileName))
            urls.append(resURL.appendingPathComponent("Resources").appendingPathComponent(fileName))
            // Contents/Resources/MDmaker_MDmaker.bundle/...
            let nestedBundleURL = resURL.appendingPathComponent("MDmaker_MDmaker.bundle")
            if let nestedBundle = Bundle(url: nestedBundleURL) {
                if let u = nestedBundle.url(forResource: name, withExtension: ext) { urls.append(u) }
                if let u = nestedBundle.url(forResource: name, withExtension: ext, subdirectory: "Resources") { urls.append(u) }
            }
            urls.append(nestedBundleURL.appendingPathComponent("Contents/Resources/Resources").appendingPathComponent(fileName))
            urls.append(nestedBundleURL.appendingPathComponent("Resources").appendingPathComponent(fileName))
        }

        // 2. Bundle.main 直接查找
        if let u = Bundle.main.url(forResource: name, withExtension: ext) {
            urls.append(u)
        }

        // 3. swift build / swift test 开发期：可执行文件同级目录的 MDmaker_MDmaker.bundle
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let siblingBundle = execDir.appendingPathComponent("MDmaker_MDmaker.bundle")
            urls.append(siblingBundle.appendingPathComponent("Contents/Resources/Resources").appendingPathComponent(fileName))
            urls.append(siblingBundle.appendingPathComponent("Resources").appendingPathComponent(fileName))
        }

        // 4. 单元测试与源码相对路径兜底（#filePath 编译期仅用于本地测试兜底，文件不存在时静默跳过）
        let sourceDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Services
            .deletingLastPathComponent() // MDmaker
            .appendingPathComponent("Resources")
            .appendingPathComponent(fileName)
        urls.append(sourceDir)

        return urls
    }
}
