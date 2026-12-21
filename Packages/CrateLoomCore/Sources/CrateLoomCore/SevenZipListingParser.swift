import Darwin
import Foundation

enum SevenZipListingParser {
    static func parse(_ output: String) -> [ArchiveEntry] {
        var entries: [ArchiveEntry] = []
        var sawSeparator = false
        var hourEpochCache: [UInt64: TimeInterval] = [:]

        var rawPath: Substring?
        var folderFlag: Substring?
        var attributes: Substring?
        var sizeStr: Substring?
        var packedSizeStr: Substring?
        var modifiedStr: Substring?
        var encryptedFlag: Substring?
        var hasFields = false

        func flushBlock() {
            guard hasFields else { return }
            defer {
                rawPath = nil
                folderFlag = nil
                attributes = nil
                sizeStr = nil
                packedSizeStr = nil
                modifiedStr = nil
                encryptedFlag = nil
                hasFields = false
            }

            guard let raw = rawPath, !raw.isEmpty else { return }
            let cleanPath = normalizePath(String(raw))
            guard !cleanPath.isEmpty else { return }

            let isDirectory: Bool
            if let folder = folderFlag {
                isDirectory = folder == "+"
            } else if let attrs = attributes {
                isDirectory = attrs.first == "D"
            } else {
                isDirectory = raw.last == "/"
            }

            let uncompressedSize = sizeStr.flatMap { UInt64($0) } ?? 0
            let compressedSize = packedSizeStr.flatMap { $0.isEmpty ? nil : UInt64($0) }
            let modifiedDate = modifiedStr.flatMap { parseDate($0, hourEpochCache: &hourEpochCache) }
            let isEncrypted = encryptedFlag == "+"

            entries.append(ArchiveEntry(
                path: cleanPath,
                name: leafName(of: cleanPath),
                isDirectory: isDirectory,
                uncompressedSize: uncompressedSize,
                compressedSize: compressedSize,
                modifiedDate: modifiedDate,
                isEncrypted: isEncrypted
            ))
        }

        var cursor = output.startIndex
        let end = output.endIndex
        while cursor <= end {
            let lineStart = cursor
            while cursor < end && output[cursor] != "\n" {
                cursor = output.index(after: cursor)
            }
            var lineEnd = cursor
            if lineEnd > lineStart && output[output.index(before: lineEnd)] == "\r" {
                lineEnd = output.index(before: lineEnd)
            }
            let line = output[lineStart..<lineEnd]
            if cursor < end {
                cursor = output.index(after: cursor)
            } else {
                cursor = end
            }

            if !sawSeparator {
                if line == "----------" || line.trimmingCharacters(in: .whitespaces) == "----------" {
                    sawSeparator = true
                }
                if cursor == end { break }
                continue
            }

            if line.isEmpty || line.allSatisfy({ $0 == " " || $0 == "\t" }) {
                flushBlock()
                if cursor == end { break }
                continue
            }

            if let eqIdx = line.firstIndex(of: "=") {
                let keyEnd = (eqIdx > line.startIndex && line[line.index(before: eqIdx)] == " ")
                    ? line.index(before: eqIdx)
                    : eqIdx
                let key = line[line.startIndex..<keyEnd]
                var valStart = line.index(after: eqIdx)
                if valStart < line.endIndex && line[valStart] == " " {
                    valStart = line.index(after: valStart)
                }
                let val = line[valStart..<line.endIndex]
                hasFields = true
                switch key {
                case "Path": rawPath = val
                case "Folder": folderFlag = val
                case "Attributes": attributes = val
                case "Size": sizeStr = val
                case "Packed Size": packedSizeStr = val
                case "Modified": modifiedStr = val
                case "Encrypted": encryptedFlag = val
                default: break
                }
            }

            if cursor == end { break }
        }
        flushBlock()

        return entries
    }

    static func leafName(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        let next = path.index(after: slash)
        return next < path.endIndex ? String(path[next...]) : path
    }

    static func normalizePath(_ rawPath: String) -> String {
        var path = rawPath.contains("\\") ? rawPath.replacingOccurrences(of: "\\", with: "/") : rawPath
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

    /// Fast pure-integer parser for `7zz` timestamps (`yyyy-MM-dd HH:mm:ss[.fffffff]`) in local time.
    private static func parseDate(_ raw: Substring, hourEpochCache: inout [UInt64: TimeInterval]) -> Date? {
        let utf8 = raw.utf8
        var i = utf8.startIndex
        let end = utf8.endIndex
        while i < end && (utf8[i] == 0x20 || utf8[i] == 0x09) {
            i = utf8.index(after: i)
        }
        guard utf8.distance(from: i, to: end) >= 19 else { return nil }

        func readDigits(_ count: Int) -> Int? {
            var val = 0
            for _ in 0..<count {
                guard i < end else { return nil }
                let b = utf8[i]
                guard b >= 0x30 && b <= 0x39 else { return nil }
                val = val * 10 + Int(b - 0x30)
                i = utf8.index(after: i)
            }
            return val
        }

        func expectByte(_ expected: UInt8) -> Bool {
            guard i < end, utf8[i] == expected else { return false }
            i = utf8.index(after: i)
            return true
        }

        guard let year = readDigits(4), expectByte(0x2D), // '-'
              let month = readDigits(2), expectByte(0x2D), // '-'
              let day = readDigits(2), expectByte(0x20), // ' '
              let hour = readDigits(2), expectByte(0x3A), // ':'
              let minute = readDigits(2), expectByte(0x3A), // ':'
              let second = readDigits(2),
              (1...12).contains(month), (1...31).contains(day),
              (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second)
        else {
            return nil
        }

        let hourKey = (UInt64(year) << 20) | (UInt64(month) << 12) | (UInt64(day) << 6) | UInt64(hour)
        if let hourBase = hourEpochCache[hourKey] {
            return Date(timeIntervalSince1970: hourBase + TimeInterval(minute * 60 + second))
        }
        guard let hourDate = makeLocalDate(year: year, month: month, day: day, hour: hour, minute: 0, second: 0) else {
            return nil
        }
        let base = hourDate.timeIntervalSince1970
        hourEpochCache[hourKey] = base
        return Date(timeIntervalSince1970: base + TimeInterval(minute * 60 + second))
    }

    static func makeLocalDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) -> Date? {
        guard (1...12).contains(month),
              (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second)
        else {
            return nil
        }
        let maxDay: Int
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            maxDay = isLeap ? 29 : 28
        case 4, 6, 9, 11:
            maxDay = 30
        default:
            maxDay = 31
        }
        guard (1...maxDay).contains(day) else { return nil }

        var timeStruct = tm()
        timeStruct.tm_year = Int32(year - 1900)
        timeStruct.tm_mon = Int32(month - 1)
        timeStruct.tm_mday = Int32(day)
        timeStruct.tm_hour = Int32(hour)
        timeStruct.tm_min = Int32(minute)
        timeStruct.tm_sec = Int32(second)
        timeStruct.tm_isdst = -1
        let epoch = mktime(&timeStruct)
        guard timeStruct.tm_year == Int32(year - 1900),
              timeStruct.tm_mon == Int32(month - 1),
              timeStruct.tm_mday == Int32(day)
        else {
            return nil
        }
        if epoch == -1 {
            // Distinguish genuine 1969-12-31 23:59:59 UTC from mktime failure by checking UTC conversion.
            var check = time_t(-1)
            guard let gm = gmtime(&check), gm.pointee.tm_year == 69, gm.pointee.tm_mon == 11, gm.pointee.tm_mday == 31 else {
                return nil
            }
        }
        return Date(timeIntervalSince1970: TimeInterval(epoch))
    }
}
