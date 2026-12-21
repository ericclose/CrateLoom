import Foundation

public extension ArchiveContents {
    /// Searches all Entries in this Archive by filename and relative path (case-insensitive)
    /// using the pre-lowercased flat search index built when the Archive was opened.
    func searchEntries(matching query: String, sorted: Bool = true) -> [ArchiveEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let needle = trimmed.lowercased()
        var matches: [ArchiveEntry] = []
        for item in flatSearchIndex where item.lowercasedPath.contains(needle) {
            matches.append(item.entry)
        }
        guard sorted else { return matches }
        return matches.sorted { lhs, rhs in
            lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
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
