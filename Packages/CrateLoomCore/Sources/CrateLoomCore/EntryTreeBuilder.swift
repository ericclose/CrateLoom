import Foundation

enum EntryTreeBuilder {
    private final class MutableEntry {
        var entry: ArchiveEntry
        var children: [String: MutableEntry] = [:]

        init(entry: ArchiveEntry) {
            self.entry = entry
        }

        func freeze() -> ArchiveEntry {
            let frozenChildren: [ArchiveEntry]?
            if entry.isDirectory {
                frozenChildren = children.values
                    .map { $0.freeze() }
                    .sorted(by: EntryTreeBuilder.sortEntries)
            } else {
                frozenChildren = nil
            }

            return ArchiveEntry(
                path: entry.path,
                name: entry.name,
                isDirectory: entry.isDirectory,
                uncompressedSize: entry.uncompressedSize,
                compressedSize: entry.compressedSize,
                modifiedDate: entry.modifiedDate,
                isEncrypted: entry.isEncrypted,
                children: frozenChildren
            )
        }
    }

    static func build(from entries: [ArchiveEntry]) -> [ArchiveEntry] {
        var roots: [String: MutableEntry] = [:]

        for entry in entries {
            let components = entry.path.split(separator: "/").map(String.init)
            guard !components.isEmpty else { continue }

            var parentEntry: MutableEntry?
            var runningPath = ""

            for (index, component) in components.enumerated() {
                runningPath = runningPath.isEmpty ? component : "\(runningPath)/\(component)"
                let isLast = index == components.count - 1

                let existing = parentEntry?.children[component] ?? roots[component]
                let current: MutableEntry

                if let existing {
                    current = existing
                    if isLast {
                        let isDir = entry.isDirectory || !current.children.isEmpty
                        current.entry = ArchiveEntry(
                            path: runningPath,
                            name: component,
                            isDirectory: isDir,
                            uncompressedSize: entry.uncompressedSize,
                            compressedSize: entry.compressedSize,
                            modifiedDate: entry.modifiedDate,
                            isEncrypted: entry.isEncrypted
                        )
                    } else if !current.entry.isDirectory {
                        current.entry = ArchiveEntry(
                            path: current.entry.path,
                            name: current.entry.name,
                            isDirectory: true,
                            uncompressedSize: current.entry.uncompressedSize,
                            compressedSize: current.entry.compressedSize,
                            modifiedDate: current.entry.modifiedDate,
                            isEncrypted: current.entry.isEncrypted
                        )
                    }
                } else {
                    let initial = isLast
                        ? entry
                        : ArchiveEntry(
                            path: runningPath,
                            name: component,
                            isDirectory: true,
                            uncompressedSize: 0,
                            compressedSize: nil,
                            modifiedDate: nil
                        )
                    current = MutableEntry(entry: initial)
                    if let parentEntry {
                        parentEntry.children[component] = current
                    } else {
                        roots[component] = current
                    }
                }

                parentEntry = current
            }
        }

        return roots.values
            .map { $0.freeze() }
            .sorted(by: sortEntries)
    }

    private static func sortEntries(_ lhs: ArchiveEntry, _ rhs: ArchiveEntry) -> Bool {
        if lhs.isDirectory != rhs.isDirectory {
            return lhs.isDirectory && !rhs.isDirectory
        }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}
