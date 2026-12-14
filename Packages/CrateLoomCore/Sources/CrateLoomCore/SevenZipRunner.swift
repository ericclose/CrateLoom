import Foundation

struct SevenZipProcessResult: Sendable {
    let exitCode: Int32
    let stdout: Data
    let stderr: Data
}

enum SevenZipRunner {
    static func run(
        executableURL: URL,
        arguments: [String]
    ) async throws -> SevenZipProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ArchiveEngineError.sevenZipNotFound(executableURL)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let stdoutBuffer = LockedDataBox()
            let stderrBuffer = LockedDataBox()
            let readGroup = DispatchGroup()

            drain(pipe: stdoutPipe, into: stdoutBuffer, group: readGroup)
            drain(pipe: stderrPipe, into: stderrBuffer, group: readGroup)

            process.terminationHandler = { proc in
                readGroup.notify(queue: .global(qos: .userInitiated)) {
                    continuation.resume(returning: SevenZipProcessResult(
                        exitCode: proc.terminationStatus,
                        stdout: stdoutBuffer.get(),
                        stderr: stderrBuffer.get()
                    ))
                }
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.closeFile()
                stderrPipe.fileHandleForReading.closeFile()
                continuation.resume(throwing: error)
            }
        }
    }

    private static func drain(pipe: Pipe, into box: LockedDataBox, group: DispatchGroup) {
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            box.set(pipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
    }
}

private final class LockedDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ newData: Data) {
        lock.lock()
        data = newData
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
