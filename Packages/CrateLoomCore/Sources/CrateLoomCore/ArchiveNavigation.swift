import Foundation

public struct BreadcrumbSegment: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let title: String

    public init(path: String, title: String) {
        self.path = path
        self.title = title
    }
}

public extension ArchiveContents {
    static func normalizeDirectoryPath(_ rawPath: String) -> String {
        let normalizedSlashes = rawPath
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedSlashes.isEmpty || normalizedSlashes == "." {
            return ""
        }

        var stack: [String] = []
        for component in normalizedSlashes.split(separator: "/") {
            let segment = String(component)
            if segment.isEmpty || segment == "." {
                continue
            }
            if segment == ".." {
                if !stack.isEmpty {
                    stack.removeLast()
                }
            } else {
                stack.append(segment)
            }
        }
        return stack.joined(separator: "/")
    }

    static func parentDirectory(of directoryPath: String) -> String? {
        let normalized = normalizeDirectoryPath(directoryPath)
        guard !normalized.isEmpty else { return nil }
        let components = normalized.split(separator: "/")
        if components.count <= 1 {
            return ""
        }
        return components.dropLast().joined(separator: "/")
    }

    func entries(inDirectory directoryPath: String) -> [ArchiveEntry] {
        let normalized = Self.normalizeDirectoryPath(directoryPath)
        if normalized.isEmpty {
            return rootEntries
        }
        guard let directory = entry(for: normalized), directory.isDirectory else {
            return []
        }
        return directory.children ?? []
    }

    func breadcrumbSegments(for directoryPath: String) -> [BreadcrumbSegment] {
        var segments = [BreadcrumbSegment(path: "", title: url.lastPathComponent)]
        let normalized = Self.normalizeDirectoryPath(directoryPath)
        guard !normalized.isEmpty else { return segments }

        var accumulated: [String] = []
        for component in normalized.split(separator: "/") {
            let name = String(component)
            accumulated.append(name)
            segments.append(BreadcrumbSegment(path: accumulated.joined(separator: "/"), title: name))
        }
        return segments
    }

    func validatedDirectoryPath(_ directoryPath: String) -> String {
        var candidate = Self.normalizeDirectoryPath(directoryPath)
        while !candidate.isEmpty {
            if let dir = entry(for: candidate), dir.isDirectory {
                return candidate
            }
            candidate = Self.parentDirectory(of: candidate) ?? ""
        }
        return ""
    }
}
