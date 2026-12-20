import Darwin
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
        try await runStreaming(
            executableURL: executableURL,
            arguments: arguments,
            onOutputChunk: nil
        )
    }

    static func runPiped(
        executableURL: URL,
        firstArguments: [String],
        secondExecutableURL: URL? = nil,
        secondArguments: [String],
        onOutputChunk: (@Sendable (String) -> Void)? = nil,
        onFirstStderrChunk: (@Sendable (String) -> Void)? = nil
    ) async throws -> SevenZipProcessResult {
        let resolvedSecondURL = secondExecutableURL ?? executableURL
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ArchiveEngineError.sevenZipNotFound(executableURL)
        }
        guard FileManager.default.isExecutableFile(atPath: resolvedSecondURL.path) else {
            throw ArchiveEngineError.zstdNotFound(resolvedSecondURL)
        }

        let pauseController = OperationPauseController.current
        if let pauseController {
            await pauseController.waitIfPaused()
        }
        try Task.checkCancellation()

        let firstBox = Locked<ProcessSlot>(.init())
        let secondBox = Locked<ProcessSlot>(.init())

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let first = Process()
                first.executableURL = executableURL
                first.arguments = firstArguments

                let second = Process()
                second.executableURL = resolvedSecondURL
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

                let firstStderrBox = Locked(Data())
                let secondStdoutBox = Locked(Data())
                let secondStderrBox = Locked(Data())

                let readGroup = DispatchGroup()
                if let onFirstStderrChunk {
                    readGroup.enter()
                    firstStderrPipe.fileHandleForReading.readabilityHandler = { handle in
                        let chunk = handle.availableData
                        if chunk.isEmpty {
                            handle.readabilityHandler = nil
                            readGroup.leave()
                            return
                        }
                        firstStderrBox.withLock { $0.append(chunk) }
                        onFirstStderrChunk(String(decoding: chunk, as: UTF8.self))
                    }
                } else {
                    drain(pipe: firstStderrPipe, into: firstStderrBox, group: readGroup)
                }
                drain(pipe: secondStderrPipe, into: secondStderrBox, group: readGroup)

                readGroup.enter()
                secondStdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        readGroup.leave()
                        return
                    }
                    secondStdoutBox.withLock { $0.append(chunk) }
                    if let onOutputChunk {
                        onOutputChunk(String(decoding: chunk, as: UTF8.self))
                    }
                }

                let processGroup = DispatchGroup()
                processGroup.enter()
                first.terminationHandler = { _ in processGroup.leave() }
                processGroup.enter()
                second.terminationHandler = { _ in processGroup.leave() }

                do {
                    if setProcessAndCheckCancelled(first, in: firstBox) || setProcessAndCheckCancelled(second, in: secondBox) {
                        firstStderrPipe.fileHandleForReading.readabilityHandler = nil
                        secondStdoutPipe.fileHandleForReading.readabilityHandler = nil
                        try? bridgePipe.fileHandleForWriting.close()
                        try? bridgePipe.fileHandleForReading.close()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    try first.run()
                    pauseController?.register(first)
                    try second.run()
                    pauseController?.register(second)
                    try? bridgePipe.fileHandleForWriting.close()
                    try? bridgePipe.fileHandleForReading.close()
                    if firstBox.value.cancelled {
                        cancelAndTerminate(firstBox)
                        cancelAndTerminate(secondBox)
                    }
                } catch {
                    pauseController?.unregister(first)
                    pauseController?.unregister(second)
                    firstStderrPipe.fileHandleForReading.readabilityHandler = nil
                    secondStdoutPipe.fileHandleForReading.readabilityHandler = nil
                    if first.isRunning {
                        let pid = first.processIdentifier
                        if pid > 0 { kill(pid, SIGCONT) }
                        first.terminate()
                    }
                    if second.isRunning {
                        let pid = second.processIdentifier
                        if pid > 0 { kill(pid, SIGCONT) }
                        second.terminate()
                    }
                    try? bridgePipe.fileHandleForWriting.close()
                    try? bridgePipe.fileHandleForReading.close()
                    continuation.resume(throwing: error)
                    return
                }

                processGroup.notify(queue: .global(qos: .userInitiated)) {
                    pauseController?.unregister(first)
                    pauseController?.unregister(second)
                    readGroup.notify(queue: .global(qos: .userInitiated)) {
                        if firstBox.value.cancelled || secondBox.value.cancelled {
                            continuation.resume(throwing: CancellationError())
                            return
                        }
                        let exitCode = first.terminationStatus != 0 ? first.terminationStatus : second.terminationStatus
                        var combinedStderr = firstStderrBox.value
                        combinedStderr.append(secondStderrBox.value)
                        continuation.resume(returning: SevenZipProcessResult(
                            exitCode: exitCode,
                            stdout: secondStdoutBox.value,
                            stderr: combinedStderr
                        ))
                    }
                }
            }
        } onCancel: {
            cancelAndTerminate(firstBox)
            cancelAndTerminate(secondBox)
        }
    }

    static func runStreaming(
        executableURL: URL,
        arguments: [String],
        currentDirectoryURL: URL? = nil,
        onOutputChunk: (@Sendable (String) -> Void)?,
        onStderrChunk: (@Sendable (String) -> Void)? = nil
    ) async throws -> SevenZipProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ArchiveEngineError.sevenZipNotFound(executableURL)
        }

        let pauseController = OperationPauseController.current
        if let pauseController {
            await pauseController.waitIfPaused()
        }
        try Task.checkCancellation()

        let processBox = Locked<ProcessSlot>(.init())

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = Process()
                process.executableURL = executableURL
                process.arguments = arguments
                process.currentDirectoryURL = currentDirectoryURL

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let stdoutBox = Locked(Data())
                let stderrBox = Locked(Data())
                let readGroup = DispatchGroup()

                readGroup.enter()
                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        readGroup.leave()
                        return
                    }
                    stdoutBox.withLock { $0.append(chunk) }
                    if let onOutputChunk {
                        onOutputChunk(String(decoding: chunk, as: UTF8.self))
                    }
                }

                if let onStderrChunk {
                    readGroup.enter()
                    stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                        let chunk = handle.availableData
                        if chunk.isEmpty {
                            handle.readabilityHandler = nil
                            readGroup.leave()
                            return
                        }
                        stderrBox.withLock { $0.append(chunk) }
                        onStderrChunk(String(decoding: chunk, as: UTF8.self))
                    }
                } else {
                    drain(pipe: stderrPipe, into: stderrBox, group: readGroup)
                }

                process.terminationHandler = { proc in
                    pauseController?.unregister(proc)
                    readGroup.notify(queue: .global(qos: .userInitiated)) {
                        if processBox.value.cancelled {
                            continuation.resume(throwing: CancellationError())
                        } else {
                            continuation.resume(returning: SevenZipProcessResult(
                                exitCode: proc.terminationStatus,
                                stdout: stdoutBox.value,
                                stderr: stderrBox.value
                            ))
                        }
                    }
                }

                func teardownPipes() {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    try? stdoutPipe.fileHandleForReading.close()
                    try? stderrPipe.fileHandleForReading.close()
                }

                do {
                    if setProcessAndCheckCancelled(process, in: processBox) {
                        teardownPipes()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    try process.run()
                    pauseController?.register(process)
                    // Handle cancellation that raced between setProcessAndCheckCancelled and process.run()
                    if processBox.value.cancelled, process.isRunning {
                        let pid = process.processIdentifier
                        if pid > 0 { kill(pid, SIGCONT) }
                        process.terminate()
                    }
                } catch {
                    pauseController?.unregister(process)
                    teardownPipes()
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            cancelAndTerminate(processBox)
        }
    }

    private struct ProcessSlot {
        var process: Process?
        var cancelled = false
    }

    private static func setProcessAndCheckCancelled(_ process: Process, in box: Locked<ProcessSlot>) -> Bool {
        box.withLock { slot in
            if slot.cancelled { return true }
            slot.process = process
            return false
        }
    }

    private static func cancelAndTerminate(_ box: Locked<ProcessSlot>) {
        let running: Process? = box.withLock { slot in
            slot.cancelled = true
            return slot.process
        }
        if let running, running.isRunning {
            let pid = running.processIdentifier
            if pid > 0 {
                kill(pid, SIGCONT)
            }
            running.terminate()
        }
    }

    private static func drain(pipe: Pipe, into box: Locked<Data>, group: DispatchGroup) {
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            box.value = pipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
    }
}
