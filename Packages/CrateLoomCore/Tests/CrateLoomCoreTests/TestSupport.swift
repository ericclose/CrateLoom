import Foundation
import zlib

enum TestSupport {
    static func locateSevenZip() throws -> URL {
        var candidates: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["SEVENZIP_SOURCE"], !envPath.isEmpty {
            candidates.append(envPath)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/opt/sevenzip/libexec/7zz",
            "/opt/homebrew/bin/7zz",
            "/usr/local/bin/7zz",
        ])
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        throw NSError(domain: "TestSetup", code: 1, userInfo: [NSLocalizedDescriptionKey: "7zz not found"])
    }

    static func locateZstd() throws -> URL {
        var candidates: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["ZSTD_SOURCE"], !envPath.isEmpty {
            candidates.append(envPath)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/opt/zstd/bin/zstd",
            "/opt/homebrew/bin/zstd",
            "/usr/local/bin/zstd",
        ])
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        throw NSError(domain: "TestSetup", code: 2, userInfo: [NSLocalizedDescriptionKey: "zstd not found"])
    }

    static func makeTempDir(prefix: String = "CrateLoomTests") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func runTool(
        _ executable: String,
        args: [String],
        cwd: URL? = nil,
        env: [String: String]? = nil
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryURL = cwd
        if let env {
            process.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "TestSetup", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: output])
        }
    }

    static func crc32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Bytef.self).baseAddress
            return UInt32(zlib.crc32(0, ptr, uInt(data.count)))
        }
    }

    static func appendLE16(_ data: inout Data, _ value: UInt16) {
        var le = value.littleEndian
        data.append(Data(bytes: &le, count: 2))
    }

    static func appendLE32(_ data: inout Data, _ value: UInt32) {
        var le = value.littleEndian
        data.append(Data(bytes: &le, count: 4))
    }
}
