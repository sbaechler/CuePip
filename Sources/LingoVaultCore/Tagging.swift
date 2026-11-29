import Foundation

public enum TagPath {
    public static func normalize(_ path: String) -> String {
        path
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "/")
    }

    public static func root(of path: String) -> String? {
        let normalized = normalize(path)
        return normalized.split(separator: "/").first.map(String.init)
    }

    public static func immediateChildName(of path: String, under root: String) -> String? {
        let normalizedPath = normalize(path)
        let normalizedRoot = normalize(root)
        let parts = normalizedPath.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts.first == normalizedRoot else { return nil }
        return parts[1]
    }

    public static func matches(selected: String, candidate: String) -> Bool {
        return matchesNormalized(selected: normalize(selected), candidate: normalize(candidate))
    }

    static func matchesNormalized(selected: String, candidate: String) -> Bool {
        !selected.isEmpty && !candidate.isEmpty && (candidate == selected || candidate.hasPrefix(selected + "/"))
    }
}

/// Compile once per scope, normalize each candidate once (including decoded or
/// externally mutated snapshots). Never normalize again inside the nested comparison.
public struct TagSelection {
    private let paths: [String]
    private let mode: TagMatchMode
    public var isEmpty: Bool { paths.isEmpty }

    public init(_ paths: [String], mode: TagMatchMode) {
        self.paths = paths.map(TagPath.normalize).filter { !$0.isEmpty }
        self.mode = mode
    }

    public func includes(_ rawTags: [String]) -> Bool {
        guard !isEmpty else { return true }
        let tags = rawTags.map(TagPath.normalize)
        func present(_ path: String) -> Bool { tags.contains { TagPath.matchesNormalized(selected: path, candidate: $0) } }
        return mode == .all ? paths.allSatisfy(present) : paths.contains(where: present)
    }
}

public enum TagFilter {
    public static func filter(_ items: [MemoryItemSnapshot], selectedTagPaths: [String], matchMode: TagMatchMode) -> [MemoryItemSnapshot] {
        let selection = TagSelection(selectedTagPaths, mode: matchMode)
        return selection.isEmpty ? items : items.filter { selection.includes($0.tagPaths) }
    }
}

public struct TagTreeNode: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public var path: String
    public var name: String
    public var children: [TagTreeNode]

    public init(path: String, name: String, children: [TagTreeNode] = []) {
        self.path = path
        self.name = name
        self.children = children
    }
}

public enum TagTreeBuilder {
    public static func build(from paths: [String]) -> [TagTreeNode] {
        let normalized = Array(Set(paths.map(TagPath.normalize).filter { !$0.isEmpty }))
        let tree = normalized.reduce(into: MutableTagNode()) { node, path in
            let parts = path.split(separator: "/").map(String.init)
            node.insert(parts)
        }
        return tree.children.values
            .map { $0.makeImmutable() }
            .sorted(by: compareNodes)
    }

    private static func compareNodes(_ lhs: TagTreeNode, _ rhs: TagTreeNode) -> Bool {
        lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
    }
}

private struct MutableTagNode {
    var path: String = ""
    var name: String = ""
    var children: [String: MutableTagNode] = [:]

    mutating func insert(_ parts: [String], index: Int = 0, parentPath: String = "") {
        guard index < parts.count else { return }
        let part = parts[index]
        let currentPath = parentPath.isEmpty ? part : parentPath + "/" + part
        if children[part] == nil {
            children[part] = MutableTagNode(path: currentPath, name: part, children: [:])
        }
        children[part]?.insert(parts, index: index + 1, parentPath: currentPath)
    }

    func makeImmutable() -> TagTreeNode {
        TagTreeNode(
            path: path,
            name: name,
            children: children.values
                .map { $0.makeImmutable() }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        )
    }
}
