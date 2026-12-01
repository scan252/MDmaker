import Foundation

struct FileItem: Identifiable, Hashable {
    /// 用标准化路径作为稳定 id，避免扫描刷新后选中态/展开态丢失
    let id: String
    let name: String
    let url: URL
    let isDirectory: Bool
    var children: [FileItem]?

    init(name: String, url: URL, isDirectory: Bool, children: [FileItem]?) {
        self.id = url.standardizedFileURL.path
        self.name = name
        self.url = url
        self.isDirectory = isDirectory
        self.children = children
    }

    /// 该节点是否为 Markdown 文件，或子孙节点中包含至少一个 Markdown 文件
    var containsMarkdown: Bool {
        if !isDirectory { return true }
        guard let children else { return false }
        return children.contains { $0.containsMarkdown }
    }

    /// 按搜索词与空目录开关递归过滤文件树，并返回需要自动展开的目录 ID 集合
    static func filterTree(
        _ items: [FileItem],
        query: String,
        hideEmptyFolders: Bool
    ) -> (items: [FileItem], autoExpandIDs: Set<String>) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var expandIDs = Set<String>()

        func filterNode(_ item: FileItem) -> FileItem? {
            if !item.isDirectory {
                if trimmed.isEmpty || item.name.lowercased().contains(trimmed) {
                    return item
                }
                return nil
            }

            let rawChildren = item.children ?? []
            // 若目录名自身命中搜索词，保留其下符合空目录规则的全部子项
            let selfMatches = !trimmed.isEmpty && item.name.lowercased().contains(trimmed)
            let filteredChildren: [FileItem]
            if selfMatches {
                filteredChildren = hideEmptyFolders
                    ? rawChildren.filter { $0.containsMarkdown }
                    : rawChildren
            } else {
                filteredChildren = rawChildren.compactMap { filterNode($0) }
            }

            if !trimmed.isEmpty {
                if selfMatches || !filteredChildren.isEmpty {
                    if !filteredChildren.isEmpty {
                        expandIDs.insert(item.id)
                    }
                    return FileItem(name: item.name, url: item.url, isDirectory: true, children: filteredChildren)
                }
                return nil
            } else {
                if hideEmptyFolders && filteredChildren.isEmpty {
                    return nil
                }
                return FileItem(name: item.name, url: item.url, isDirectory: true, children: filteredChildren)
            }
        }

        let result = items.compactMap { filterNode($0) }
        return (result, expandIDs)
    }
}
