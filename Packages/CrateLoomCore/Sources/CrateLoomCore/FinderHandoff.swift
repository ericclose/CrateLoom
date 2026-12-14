import Foundation

public enum FinderHandoff {
    public static let scheme = "crateloom"
    public static let compressHost = "compress"
    private static let pathQueryName = "path"

    public static func makeCompressURL(for sources: [URL]) throws -> URL {
        let fileURLs = sources.filter(\.isFileURL)
        guard !fileURLs.isEmpty else {
            throw ArchiveEngineError.emptySources
        }

        var components = URLComponents()
        components.scheme = scheme
        components.host = compressHost
        components.queryItems = fileURLs.map { url in
            URLQueryItem(name: pathQueryName, value: url.standardizedFileURL.path)
        }

        guard let url = components.url else {
            throw ArchiveEngineError.emptySources
        }
        return url
    }

    public static func parseCompressURL(_ url: URL) -> [URL]? {
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == compressHost,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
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

    public static func makeCompressionRequest(
        from url: URL,
        format: EditableArchiveFormat = .zip
    ) throws -> CompressionRequest? {
        guard let sources = parseCompressURL(url) else {
            return nil
        }
        return try CompressionRequest.makeDefault(for: sources, format: format)
    }
}
