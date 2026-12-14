import Foundation

enum EntryTreeBuilder {
    private final class MutableNode {
        let path: String
        let name: String
        var isDirectory: Bool
        var uncompressedSize: UInt64
        var compressedSize: UInt64?
        var modifiedDate: Date?
        var children: [String: MutableNode] = [:]

        init(
            path: String,
            name: String,
            isDirectory: Bool,
            uncompressedSize: UInt64 = 0,
            compressedSize: UInt64? = nil,
            modifiedDate: Date? = nil
        ) {
            self.path = path
            self.name = name
            self.isDirectory = isDirectory
            self.uncompressedSize = uncompressedSize
            self.compressedSize = compressedSize
            self.modifiedDate = modifiedDate
        }

        func freeze() -> EntryTreeNode {
            let frozenChildren: [EntryTreeNode]?
            if isDirectory {
                frozenChildren = children.values
                    .map { $0.freeze() }
                    .sorted(by: EntryTreeBuilder.sortNodes)
            } else {
                frozenChildren = nil
            }

            return EntryTreeNode(
                path: path,
                name: name,
                isDirectory: isDirectory,
                uncompressedSize: uncompressedSize,
                compressedSize: compressedSize,
                modifiedDate: modifiedDate,
                children: frozenChildren
            )
        }
    }

    static func build(from entries: [ArchiveEntry]) -> [EntryTreeNode] {
        var roots: [String: MutableNode] = [:]

        for entry in entries {
            let components = entry.path.split(separator: "/").map(String.init)
            guard !components.isEmpty else { continue }

            var currentLevel = roots
            var parentNode: MutableNode?
            var runningPath = ""

            for (index, component) in components.enumerated() {
                runningPath = runningPath.isEmpty ? component : "\(runningPath)/\(component)"
                let isLast = index == components.count - 1

                let existing = parentNode?.children[component] ?? currentLevel[component]
                let node: MutableNode

                if let existing {
                    node = existing
                    if isLast {
                        node.isDirectory = entry.isDirectory || !node.children.isEmpty
                        node.uncompressedSize = entry.uncompressedSize
                        node.compressedSize = entry.compressedSize
                        node.modifiedDate = entry.modifiedDate
                    } else {
                        node.isDirectory = true
                    }
                } else {
                    node = MutableNode(
                        path: runningPath,
                        name: component,
                        isDirectory: isLast ? entry.isDirectory : true,
                        uncompressedSize: isLast ? entry.uncompressedSize : 0,
                        compressedSize: isLast ? entry.compressedSize : nil,
                        modifiedDate: isLast ? entry.modifiedDate : nil
                    )
                    if let parentNode {
                        parentNode.children[component] = node
                    } else {
                        roots[component] = node
                        currentLevel = roots
                    }
                }

                parentNode = node
                currentLevel = node.children
            }
        }

        return roots.values
            .map { $0.freeze() }
            .sorted(by: sortNodes)
    }

    private static func sortNodes(_ lhs: EntryTreeNode, _ rhs: EntryTreeNode) -> Bool {
        if lhs.isDirectory != rhs.isDirectory {
            return lhs.isDirectory && !rhs.isDirectory
        }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}
