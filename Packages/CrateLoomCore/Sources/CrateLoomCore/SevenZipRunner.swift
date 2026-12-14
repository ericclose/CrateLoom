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

    static func runPiped(
        executableURL: URL,
        firstArguments: [String],
        secondArguments: [String]
    ) async throws -> SevenZipProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ArchiveEngineError.sevenZipNotFound(executableURL)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let first = Process()
            first.executableURL = executableURL
            first.arguments = firstArguments

            let second = Process()
            second.executableURL = executableURL
            second.arguments = secondArguments

            let bridgePipe = Pipe()
            let firstStderrPipe = Pipe()
            let secondStdoutPipe = Pipe()
            let secondStderrPipe = Pipe()

            first.standardOutput = bridgePipe
            first.standardError = firstStderrPipe
            second.standardInput = bridgePipe
            second.standardOutput = secondStdoutPipe
            second.standardError = secondStderrPipe

            let firstStderrBox = LockedDataBox()
            let secondStdoutBox = LockedDataBox()
            let secondStderrBox = LockedDataBox()

            let readGroup = DispatchGroup()
            drain(pipe: firstStderrPipe, into: firstStderrBox, group: readGroup)
            drain(pipe: secondStdoutPipe, into: secondStdoutBox, group: readGroup)
            drain(pipe: secondStderrPipe, into: secondStderrBox, group: readGroup)

            let processGroup = DispatchGroup()
            processGroup.enter()
            first.terminationHandler = { _ in processGroup.leave() }
            processGroup.enter()
            second.terminationHandler = { _ in processGroup.leave() }

            do {
                try first.run()
                try second.run()
                // Close parent's copies of bridge pipe handles so EOF propagates cleanly
                try? bridgePipe.fileHandleForWriting.close()
                try? bridgePipe.fileHandleForReading.close()
            } catch {
                if first.isRunning { first.terminate() }
                if second.isRunning { second.terminate() }
                try? bridgePipe.fileHandleForWriting.close()
                try? bridgePipe.fileHandleForReading.close()
                continuation.resume(throwing: error)
                return
            }

            processGroup.notify(queue: .global(qos: .userInitiated)) {
                readGroup.notify(queue: .global(qos: .userInitiated)) {
                    let exitCode = first.terminationStatus != 0 ? first.terminationStatus : second.terminationStatus
                    var combinedStderr = firstStderrBox.get()
                    combinedStderr.append(secondStderrBox.get())
                    continuation.resume(returning: SevenZipProcessResult(
                        exitCode: exitCode,
                        stdout: secondStdoutBox.get(),
                        stderr: combinedStderr
                    ))
                }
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
