import Foundation

public extension ArchiveContents {
    /// Recursively searches all Entries in this Archive by filename and relative path (case-insensitive).
    func searchEntries(matching query: String) -> [ArchiveEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var matches: [ArchiveEntry] = []
        collectMatchingEntries(from: rootEntries, query: trimmed, into: &matches)
        return matches.sorted { lhs, rhs in
            lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
    }

    private func collectMatchingEntries(
        from entries: [ArchiveEntry],
        query: String,
        into matches: inout [ArchiveEntry]
    ) {
        for entry in entries {
            if entry.name.localizedCaseInsensitiveContains(query)
                || entry.path.localizedCaseInsensitiveContains(query)
            {
                matches.append(entry)
            }
            if let children = entry.children, !children.isEmpty {
                collectMatchingEntries(from: children, query: query, into: &matches)
            }
        }
    }
}

public extension LocalDirectoryListing {
    /// Non-recursively filters direct children of a local directory by item name (case-insensitive).
    static func filterItems(_ items: [LocalFileItem], matching query: String) -> [LocalFileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }
}
