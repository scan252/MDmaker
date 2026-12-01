import Foundation

enum FileServiceError: LocalizedError {
    case readFailed(URL, Error)
    case writeFailed(URL, Error)
    case createFailed(URL, Error)
    case deleteFailed(URL, Error)
    case renameFailed(URL, Error)

    var errorDescription: String? {
        switch self {
        case .readFailed(let url, let err):
            return "读取「\(url.lastPathComponent)」失败：\(err.localizedDescription)"
        case .writeFailed(let url, let err):
            return "保存「\(url.lastPathComponent)」失败：\(err.localizedDescription)"
        case .createFailed(let url, let err):
            let detail = (err as NSError).domain == "MDmaker" ? err.localizedDescription : "可能已存在同名项或无写入权限（\(err.localizedDescription)）"
            return "创建「\(url.lastPathComponent)」失败：\(detail)"
        case .deleteFailed(let url, let err):
            return "移入废纸篓「\(url.lastPathComponent)」失败：\(err.localizedDescription)"
        case .renameFailed(let url, let err):
            return "重命名「\(url.lastPathComponent)」失败：\(err.localizedDescription)"
        }
    }
}

final class FileService {
    static let shared = FileService()

    private init() {}

    /// 支持的 Markdown 扩展名
    static let supportedExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]

    /// 文件树最大递归深度，防止过深目录拖慢扫描
    static let maxScanDepth = 8

    /// 默认跳过的构建产物与依赖缓存目录，避免打开代码仓库时扫出数千个依赖包目录
    static let ignoredDirectoryNames: Set<String> = [
        "node_modules", "__pycache__", "venv", ".venv", "env",
        "DerivedData", "Pods", "Carthage",
        "target", "dist", "build", "out", "vendor",
        ".next", ".nuxt", ".turbo", ".gradle", ".idea"
    ]

    /// 判断 URL 是否为 Markdown 文件
    static func isMarkdownFile(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// 读取文件内容，优先 UTF-8，自动兼容 UTF-16 与 GB18030 中文编码文档
    func loadFile(at url: URL) throws -> String {
        do {
            let data = try Data(contentsOf: url)
            if data.isEmpty { return "" }
            if let utf8 = String(data: data, encoding: .utf8) {
                return utf8
            }
            // UTF-16 BOM 或常规 UTF-16
            if let utf16 = String(data: data, encoding: .utf16) {
                return utf16
            }
            // GB18030（兼容 GBK / GB2312）
            let gbEncoding = String.Encoding(
                rawValue: CFStringConvertEncodingToNSStringEncoding(
                    CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
                )
            )
            if let gb = String(data: data, encoding: gbEncoding) {
                return gb
            }
            if let latin = String(data: data, encoding: .isoLatin1) {
                return latin
            }
            throw NSError(domain: "MDmaker", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法识别该文件的文本编码"])
        } catch {
            throw FileServiceError.readFailed(url, error)
        }
    }

    /// 保存文件内容（统一使用 UTF-8 原子写入）
    func saveFile(content: String, to url: URL) throws {
        do {
            let parent = url.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parent.path) {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw FileServiceError.writeFailed(url, error)
        }
    }

    /// 读取文件当前修改时间；文件不存在时返回 nil。
    func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// 校验用户输入的文件/文件夹名：拒绝路径分隔符、相对路径片段与隐藏前缀
    static func isValidFileName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("."),
              trimmed != "..",
              !trimmed.contains("/"),
              !trimmed.contains(":") else {
            return false
        }
        return true
    }

    /// 生成指定目录下不重名的建议 Markdown 文件名
    func suggestedNewFileName(in directory: URL, baseName: String = "未命名") -> String {
        var name = "\(baseName).md"
        var counter = 1
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = "\(baseName) \(counter).md"
            counter += 1
        }
        return name
    }

    /// 生成指定目录下不重名的建议文件夹名
    func suggestedNewFolderName(in directory: URL, baseName: String = "新建文件夹") -> String {
        var name = baseName
        var counter = 1
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = "\(baseName) \(counter)"
            counter += 1
        }
        return name
    }

    /// 新建 Markdown 文件，返回新建文件的 URL
    func createFile(in directory: URL, named fileName: String, initialContent: String = "") throws -> URL {
        var name = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "未命名" }
        guard FileService.isValidFileName(name) else {
            throw FileServiceError.createFailed(
                directory.appendingPathComponent(name),
                NSError(domain: "MDmaker", code: 2, userInfo: [NSLocalizedDescriptionKey: "文件名不能包含 / : 或以 . 开头"])
            )
        }
        if !FileService.isMarkdownFile(URL(fileURLWithPath: name)) {
            name += ".md"
        }
        let fileURL = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            throw FileServiceError.createFailed(
                fileURL,
                NSError(domain: "MDmaker", code: 1, userInfo: [NSLocalizedDescriptionKey: "已存在同名文件「\(name)」"])
            )
        }
        do {
            try initialContent.write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL
        } catch {
            throw FileServiceError.createFailed(fileURL, error)
        }
    }

    /// 新建文件夹，返回新建文件夹的 URL
    @discardableResult
    func createFolder(in directory: URL, named folderName: String) throws -> URL {
        var name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "新建文件夹" }
        let folderURL = directory.appendingPathComponent(name)
        guard FileService.isValidFileName(name) else {
            throw FileServiceError.createFailed(
                folderURL,
                NSError(domain: "MDmaker", code: 2, userInfo: [NSLocalizedDescriptionKey: "文件夹名不能包含 / : 或以 . 开头"])
            )
        }
        if FileManager.default.fileExists(atPath: folderURL.path) {
            throw FileServiceError.createFailed(
                folderURL,
                NSError(domain: "MDmaker", code: 1, userInfo: [NSLocalizedDescriptionKey: "已存在同名文件夹「\(name)」"])
            )
        }
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: false)
            return folderURL
        } catch {
            throw FileServiceError.createFailed(folderURL, error)
        }
    }

    /// 删除文件/文件夹：移入废纸篓（可恢复）
    func deleteFile(at url: URL) throws {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            throw FileServiceError.deleteFailed(url, error)
        }
    }

    /// 重命名文件/文件夹，返回新 URL
    func renameFile(at url: URL, to newName: String) throws -> URL {
        var name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return url }
        guard FileService.isValidFileName(name) else {
            throw FileServiceError.renameFailed(
                url,
                NSError(domain: "MDmaker", code: 2, userInfo: [NSLocalizedDescriptionKey: "名称不能包含 / : 或以 . 开头"])
            )
        }
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if !isDir.boolValue && FileService.isMarkdownFile(url) && !FileService.isMarkdownFile(URL(fileURLWithPath: name)) {
            let originalExt = url.pathExtension.isEmpty ? "md" : url.pathExtension
            name += ".\(originalExt)"
        }
        let newURL = url.deletingLastPathComponent().appendingPathComponent(name)
        let caseOnlyRename = newURL.path.caseInsensitiveCompare(url.path) == .orderedSame
        guard newURL.path != url.path else { return url }
        if !caseOnlyRename && FileManager.default.fileExists(atPath: newURL.path) {
            throw FileServiceError.renameFailed(
                url,
                NSError(domain: "MDmaker", code: 1, userInfo: [NSLocalizedDescriptionKey: "已存在同名项「\(name)」"])
            )
        }
        do {
            try FileManager.default.moveItem(at: url, to: newURL)
            return newURL
        } catch {
            throw FileServiceError.renameFailed(url, error)
        }
    }

    /// 将粘贴的图片保存到当前 Markdown 同级的 `assets/` 目录，返回相对路径（如 `assets/image-20261130-190500.png`）
    func savePastedImage(_ data: Data, fileExtension: String = "png", alongside markdownFileURL: URL) throws -> String {
        let baseDir = markdownFileURL.deletingLastPathComponent()
        let assetsDir = baseDir.appendingPathComponent("assets", isDirectory: true)
        if !FileManager.default.fileExists(atPath: assetsDir.path) {
            try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        var fileName = "image-\(stamp).\(fileExtension)"
        var counter = 1
        while FileManager.default.fileExists(atPath: assetsDir.appendingPathComponent(fileName).path) {
            fileName = "image-\(stamp)-\(counter).\(fileExtension)"
            counter += 1
        }
        let targetURL = assetsDir.appendingPathComponent(fileName)
        try data.write(to: targetURL, options: .atomic)
        return "assets/\(fileName)"
    }

    // MARK: - 目录扫描（文件夹置顶 + 自然排序 + 忽略构建产物目录）

    func scanDirectory(at url: URL) -> [FileItem] {
        scanDirectory(at: url, depth: 0)
    }

    private func scanDirectory(at url: URL, depth: Int) -> [FileItem] {
        guard depth <= FileService.maxScanDepth else { return [] }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [FileItem] = []

        for fileURL in contents {
            let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            let isDir = values?.isDirectory ?? false
            let name = fileURL.lastPathComponent

            if isDir {
                if FileService.ignoredDirectoryNames.contains(name) {
                    continue
                }
                let children = scanDirectory(at: fileURL, depth: depth + 1)
                items.append(FileItem(
                    name: name,
                    url: fileURL,
                    isDirectory: true,
                    children: children
                ))
            } else if FileService.isMarkdownFile(fileURL) {
                items.append(FileItem(
                    name: name,
                    url: fileURL,
                    isDirectory: false,
                    children: nil
                ))
            }
        }

        // 文件夹置顶，同类型按 Finder 同款自然顺序排序（如 2 排在 10 前）
        items.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        return items
    }
}
