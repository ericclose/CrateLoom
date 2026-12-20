import Foundation

enum SevenZipListingParser {
    static func parse(_ output: String) -> [ArchiveEntry] {
        let normalized = output.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        guard let separatorIndex = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "----------" }) else {
            return []
        }

        var entries: [ArchiveEntry] = []
        var currentBlock: [String: String] = [:]

        func flushBlock() {
            guard !currentBlock.isEmpty else { return }
            defer { currentBlock.removeAll(keepingCapacity: true) }

            guard let rawPath = currentBlock["Path"], !rawPath.isEmpty else { return }
            let cleanPath = normalizePath(rawPath)
            guard !cleanPath.isEmpty else { return }

            let isDirectory: Bool
            if let folderFlag = currentBlock["Folder"] {
                isDirectory = folderFlag == "+"
            } else if let attrs = currentBlock["Attributes"] {
                isDirectory = attrs.hasPrefix("D")
            } else {
                isDirectory = rawPath.hasSuffix("/")
            }

            let uncompressedSize = currentBlock["Size"].flatMap(UInt64.init) ?? 0
            let compressedSize = currentBlock["Packed Size"].flatMap { value in
                value.isEmpty ? nil : UInt64(value)
            }
            let modifiedDate = currentBlock["Modified"].flatMap(parseDate)
            let isEncrypted = currentBlock["Encrypted"] == "+"

            let name = (cleanPath as NSString).lastPathComponent
            entries.append(ArchiveEntry(
                path: cleanPath,
                name: name,
                isDirectory: isDirectory,
                uncompressedSize: uncompressedSize,
                compressedSize: compressedSize,
                modifiedDate: modifiedDate,
                isEncrypted: isEncrypted
            ))
        }

        for line in lines[(separatorIndex + 1)...] {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flushBlock()
                continue
            }
            if let range = line.range(of: " = ") {
                let key = String(line[..<range.lowerBound])
                let value = String(line[range.upperBound...])
                currentBlock[key] = value
            } else if line.hasSuffix(" =") {
                let key = String(line.dropLast(2))
                currentBlock[key] = ""
            }
        }
        flushBlock()

        return entries
    }

    static func normalizePath(_ rawPath: String) -> String {
        var path = rawPath.replacingOccurrences(of: "\\", with: "/")
        while true {
            if path.hasPrefix("./") {
                path.removeFirst(2)
            } else if path.hasPrefix("/") {
                path.removeFirst()
            } else {
                break
            }
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return path == "." ? "" : path
    }

    private static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        // 7zz outputs "yyyy-MM-dd HH:mm:ss" or "yyyy-MM-dd HH:mm:ss.fffffff"
        let baseString: String
        if let dotIndex = trimmed.firstIndex(of: ".") {
            baseString = String(trimmed[..<dotIndex])
        } else {
            baseString = trimmed
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: baseString)
    }
}
