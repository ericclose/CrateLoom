import Foundation

/// Resolved action for incoming URLs delivered via Finder handoff, app launch, Services,
/// or drag-and-drop onto the **Unified File Browser**.
public enum IncomingURLRoute: Sendable, Equatable {
    case openArchive(URL)
    case compressOptions(CompressionRequest)
    case quickCompress(CompressionRequest)
    case extractHere([URL])
    case extractToFolder([URL])
    case extractTo([URL])
    case testArchives([URL])
    case checksum([URL], ChecksumAlgorithm)
}

/// Pure router resolving incoming Finder handoff URLs and direct file URLs into a single
/// `IncomingURLRoute` shared by app launch handling and **Unified File Browser** drop routing.
public enum IncomingURLRouter {
    /// Resolves a mixed batch of incoming URLs (Finder handoff actions and/or direct file URLs).
    /// The first valid Finder handoff action wins; otherwise direct file URLs fall back to
    /// `resolveDirectFiles(urls:)`.
    public static func resolve(urls: [URL]) -> IncomingURLRoute? {
        var handoffRoute: IncomingURLRoute?
        var directURLs: [URL] = []

        for url in urls {
            if let action = FinderHandoff.parseAction(from: url) {
                guard handoffRoute == nil else { continue }
                handoffRoute = route(for: action, handoffURL: url)
            } else if url.isFileURL {
                directURLs.append(url)
            }
        }

        if let handoffRoute {
            return handoffRoute
        }
        return resolveDirectFiles(urls: directURLs)
    }

    /// Resolves direct local file/folder URLs: a single supported non-directory **Archive**
    /// opens in the **Unified File Browser**, while any other non-empty selection opens a
    /// **Compression Request**.
    public static func resolveDirectFiles(urls: [URL]) -> IncomingURLRoute? {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return nil }
        if fileURLs.count == 1,
           let onlyURL = fileURLs.first,
           !onlyURL.hasDirectoryPath,
           ArchiveFormat.detect(from: onlyURL) != nil {
            return .openArchive(onlyURL)
        }
        guard let request = try? CompressionRequest.makeDefault(for: fileURLs) else {
            return nil
        }
        return .compressOptions(request)
    }

    private static func route(for action: FinderHandoffAction, handoffURL: URL) -> IncomingURLRoute? {
        switch action {
        case .open(let archiveURL):
            return .openArchive(archiveURL)
        case .compress(let sources):
            guard let request = try? CompressionRequest.makeDefault(for: sources) else {
                return nil
            }
            return .compressOptions(request)
        case .quickCompress:
            guard let request = try? FinderHandoff.makeQuickCompressionRequest(from: handoffURL) else {
                return nil
            }
            return .quickCompress(request)
        case .extractHere(let archives):
            return .extractHere(archives)
        case .extractToFolder(let archives):
            return .extractToFolder(archives)
        case .extractTo(let archives):
            return .extractTo(archives)
        case .testArchives(let archives):
            return .testArchives(archives)
        case .checksum(let targetURLs, let algorithm):
            return .checksum(targetURLs, algorithm)
        }
    }
}
