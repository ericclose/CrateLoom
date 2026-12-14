import Foundation

public enum FinderHandoffAction: Sendable, Equatable {
    case open(URL)
    case compress([URL])
    case quickCompress([URL], EditableArchiveFormat)
    case extractHere([URL])
    case extractToFolder([URL])
    case extractTo([URL])
}

public enum FinderHandoff {
    public static let scheme = "crateloom"
    public static let openHost = "open"
    public static let compressHost = "compress"
    public static let quickCompressZipHost = "quick-compress-zip"
    public static let quickCompressSevenZipHost = "quick-compress-7z"
    public static let extractHereHost = "extract-here"
    public static let extractToFolderHost = "extract-to-folder"
    public static let extractToHost = "extract-to"
    private static let pathQueryName = "path"

    public static func areAllSupportedArchives(_ urls: [URL]) -> Bool {
        !urls.isEmpty && urls.allSatisfy { !$0.hasDirectoryPath && ArchiveFormat.detect(from: $0) != nil }
    }

    public static func makeOpenURL(for archive: URL) throws -> URL {
        try makeActionURL(host: openHost, urls: [archive])
    }

    public static func makeCompressURL(for sources: [URL]) throws -> URL {
        try makeActionURL(host: compressHost, urls: sources)
    }

    public static func makeQuickCompressURL(
        for sources: [URL],
        format: EditableArchiveFormat
    ) throws -> URL {
        let host = format == .zip ? quickCompressZipHost : quickCompressSevenZipHost
        return try makeActionURL(host: host, urls: sources)
    }

    public static func makeExtractHereURL(for archives: [URL]) throws -> URL {
        try makeActionURL(host: extractHereHost, urls: archives)
    }

    public static func makeExtractToFolderURL(for archives: [URL]) throws -> URL {
        try makeActionURL(host: extractToFolderHost, urls: archives)
    }

    public static func makeExtractToURL(for archives: [URL]) throws -> URL {
        try makeActionURL(host: extractToHost, urls: archives)
    }

    public static func parseAction(from url: URL) -> FinderHandoffAction? {
        guard url.scheme?.lowercased() == scheme,
              let host = url.host?.lowercased(),
              let urls = parsePathQueryItems(from: url)
        else {
            return nil
        }

        switch host {
        case openHost:
            guard let first = urls.first else { return nil }
            return .open(first)
        case compressHost:
            return .compress(urls)
        case quickCompressZipHost:
            return .quickCompress(urls, .zip)
        case quickCompressSevenZipHost:
            return .quickCompress(urls, .sevenZip)
        case extractHereHost:
            return .extractHere(urls)
        case extractToFolderHost:
            return .extractToFolder(urls)
        case extractToHost:
            return .extractTo(urls)
        default:
            return nil
        }
    }

    public static func parseCompressURL(_ url: URL) -> [URL]? {
        guard case .compress(let urls) = parseAction(from: url) else {
            return nil
        }
        return urls
    }

    public static func makeCompressionRequest(
        from url: URL,
        format: EditableArchiveFormat = .zip
    ) throws -> CompressionRequest? {
        guard let sources = parseCompressURL(url) else {
            return nil
        }
        return try CompressionRequest.makeDefault(for: sources, format: format)
    }

    public static func makeQuickCompressionRequest(from url: URL) throws -> CompressionRequest? {
        guard case .quickCompress(let sources, let format) = parseAction(from: url) else {
            return nil
        }
        return try CompressionRequest.makeDefault(
            for: sources,
            format: format,
            compressionLevel: .normal,
            excludeMacOSMetadata: true
        )
    }

    private static func makeActionURL(host: String, urls: [URL]) throws -> URL {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else {
            throw ArchiveEngineError.emptySources
        }

        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = fileURLs.map { url in
            URLQueryItem(name: pathQueryName, value: url.standardizedFileURL.path)
        }

        guard let url = components.url else {
            throw ArchiveEngineError.emptySources
        }
        return url
    }

    private static func parsePathQueryItems(from url: URL) -> [URL]? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems
        else {
            return nil
        }

        let urls = queryItems
            .filter { $0.name == pathQueryName }
            .compactMap(\.value)
            .filter { !$0.isEmpty }
            .map { URL(fileURLWithPath: $0) }

        return urls.isEmpty ? nil : urls
    }
}
