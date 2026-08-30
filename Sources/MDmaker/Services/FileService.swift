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
        case .createFailed(let url, _):
            return "创建文件「\(url.lastPathComponent)」失败，可能已存在同名文件。"
        case .deleteFailed(let url, _):
            return "删除「\(url.lastPathComponent)」失败。"
        case .renameFailed(let url, _):
            return "重命名「\(url.lastPathComponent)」失败。"
        }
    }
}

class FileService {
    static let shared = FileService()

    private init() {}

    /// 支持的 Markdown 扩展名
    static let supportedExtensions: Set<String> = ["md", "markdown"]

    /// 文件树最大递归深度，防止符号链接成环或过深目录拖垮扫描
    static let maxScanDepth = 8

    /// 判断 URL 是否为 Markdown 文件
    static func isMarkdownFile(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// 读取文件内容，失败时抛错
    func loadFile(at url: URL) throws -> String {
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw FileServiceError.readFailed(url, error)
        }
    }

    /// 保存文件内容，失败时抛错
    func saveFile(content: String, to url: URL) throws {
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw FileServiceError.writeFailed(url, error)
        }
    }

    /// 读取文件当前修改时间；文件不存在时返回 nil。
    /// 用 attributesOfItem 直接 stat，避免 URL resourceValues 的元数据缓存读到旧值。
    func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// 校验用户输入的文件/文件夹名：拒绝路径分隔符与相对路径片段，防止路径逃逸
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

    /// 新建 Markdown 文件，返回新建文件的 URL
    func createFile(in directory: URL, named fileName: String) throws -> URL {
        var name = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "未命名" }
        guard FileService.isValidFileName(name) else {
            throw FileServiceError.createFailed(directory, NSError(domain: "MDmaker", code: 2, userInfo: [NSLocalizedDescriptionKey: "文件名不能包含 / : 或以 . 开头"]))
        }
        if !FileService.isMarkdownFile(URL(fileURLWithPath: name)) {
            name += ".md"
        }
        let fileURL = directory.appendingPathComponent(name)
        do {
            try "".write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL
        } catch {
            throw FileServiceError.createFailed(fileURL, error)
        }
    }

    /// 新建文件夹
    func createFolder(in directory: URL, named folderName: String) throws {
        var name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "新建文件夹" }
        guard FileService.isValidFileName(name) else {
            throw FileServiceError.createFailed(directory, NSError(domain: "MDmaker", code: 2, userInfo: [NSLocalizedDescriptionKey: "文件夹名不能包含 / : 或以 . 开头"]))
        }
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent(name),
            withIntermediateDirectories: false
        )
    }

    /// 删除文件：移入废纸篓（可恢复），失败时抛错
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
        if name.isEmpty { name = "未命名" }
        guard FileService.isValidFileName(name) else {
            throw FileServiceError.renameFailed(url, NSError(domain: "MDmaker", code: 2, userInfo: [NSLocalizedDescriptionKey: "名称不能包含 / : 或以 . 开头"]))
        }
        // 对 Markdown 文件补 .md 扩展名（文件夹不加）
        if FileService.isMarkdownFile(url) && !FileService.isMarkdownFile(URL(fileURLWithPath: name)) {
            name += ".md"
        }
        let newURL = url.deletingLastPathComponent().appendingPathComponent(name)
        // 仅大小写变化：大小写不敏感文件系统上目标“已存在”就是自己，直接跳过检查
        let caseOnlyRename = newURL.path.caseInsensitiveCompare(url.path) == .orderedSame
        guard newURL != url else { return url }
        if !caseOnlyRename && FileManager.default.fileExists(atPath: newURL.path) {
            throw FileServiceError.renameFailed(url, NSError(domain: "MDmaker", code: 1, userInfo: [NSLocalizedDescriptionKey: "已存在同名文件「\(name)」"]))
        }
        do {
            try FileManager.default.moveItem(at: url, to: newURL)
            return newURL
        } catch {
            throw FileServiceError.renameFailed(url, error)
        }
    }

    // MARK: - 目录扫描（后台线程调用）

    /// 扫描目录，构建文件树（仅 .md/.markdown 与含它们的子文件夹）。
    /// 必须在后台线程调用；跳过符号链接，深度超过 maxScanDepth 截断。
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

        for fileURL in contents.sorted(by: { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }) {
            let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            // 符号链接一律跳过，防止指向父目录导致递归成环
            if values?.isSymbolicLink == true { continue }
            let isDir = values?.isDirectory ?? false

            if isDir {
                // 空文件夹也显示，保证用户可在其中新建文件
                let children = scanDirectory(at: fileURL, depth: depth + 1)
                items.append(FileItem(
                    name: fileURL.lastPathComponent,
                    url: fileURL,
                    isDirectory: true,
                    children: children
                ))
            } else if FileService.isMarkdownFile(fileURL) {
                items.append(FileItem(
                    name: fileURL.lastPathComponent,
                    url: fileURL,
                    isDirectory: false,
                    children: nil
                ))
            }
        }

        return items
    }
}
