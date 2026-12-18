import Foundation

actor SentenceProcess {
    enum Failure: Error { case timeout, failed }

    private var process: Process?
    private var stopped = false

    static func run(_ executable: URL, arguments: [String], input: Data = Data(), timeout: Duration, exitCodes: [Int32] = [0]) async throws -> Data {
        let runner = SentenceProcess()
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask { try await runner.launch(executable, arguments: arguments, input: input, exitCodes: exitCodes) }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw Failure.timeout
                }
                defer { group.cancelAll() }
                do { return try await group.next()! }
                catch {
                    await runner.stop()
                    throw error
                }
            }
        } onCancel: {
            Task { await runner.stop() }
        }
    }

    private func launch(_ executable: URL, arguments: [String], input: Data, exitCodes: [Int32]) async throws -> Data {
        guard !stopped else { throw CancellationError() }
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let env = ProcessInfo.processInfo.environment
        var environment = env.filter {
            ["HOME", "USER", "LOGNAME", "SHELL", "PATH", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE"].contains($0.key)
        }
        environment["PATH"] = (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin") + ":/opt/homebrew/bin:/usr/local/bin"
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        // Let the parent report a pipe write failure if Claude exits before consuming its input.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let result = AsyncStream<Int32>.makeStream()
        process.terminationHandler = { process in
            result.continuation.yield(process.terminationStatus)
            result.continuation.finish()
        }
        try process.run()
        self.process = process
        let writer = Task.detached {
            defer { try? stdin.fileHandleForWriting.close() }
            try stdin.fileHandleForWriting.write(contentsOf: input)
        }
        let reader = Task.detached {
            defer { try? stdout.fileHandleForReading.close() }
            return try stdout.fileHandleForReading.readToEnd() ?? Data()
        }
        var status = result.stream.makeAsyncIterator()
        let exit = await status.next()
        guard let exit, exitCodes.contains(exit) else {
            stop()
            throw Failure.failed
        }
        try await writer.value
        return try await reader.value
    }

    private func stop() {
        stopped = true
        if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}
