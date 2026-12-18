//
//  ProcessRunner.swift
//  Trident
//

import Foundation

nonisolated struct ProcessResult: Sendable {
    let status: Int32
    let reason: Process.TerminationReason
    /// Combined stdout and stderr.
    let output: String

    var succeeded: Bool { reason == .exit && status == 0 }
}

/// The tool did not finish within the time given to `ProcessRunner.run` and was terminated.
nonisolated struct ProcessTimeoutError: LocalizedError, Sendable {
    let command: String
    let seconds: TimeInterval

    var errorDescription: String? { "\(command) did not finish within \(Int(seconds)) s and was stopped." }
}

/// Runs an external tool off the main thread, streams its output and
/// terminates it when the calling Task is cancelled.
nonisolated enum ProcessRunner {
    /// - Parameter timeout: for tools without a timeout of their own (simctl): after this many
    ///   seconds the process is terminated and `ProcessTimeoutError` is thrown right away.
    static func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval? = nil,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe

        let buffer = OutputBuffer()
        let handle = pipe.fileHandleForReading

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                let once = ResumeOnce(continuation)
                handle.readabilityHandler = { h in
                    let data = h.availableData
                    guard !data.isEmpty else { return }
                    if let text = buffer.append(data) { onOutput?(text) }
                }
                process.terminationHandler = { proc in
                    handle.readabilityHandler = nil
                    let rest = handle.readDataToEndOfFile()
                    if let text = buffer.append(rest) { onOutput?(text) }
                    once.resume(with: .success(ProcessResult(
                        status: proc.terminationStatus,
                        reason: proc.terminationReason,
                        output: buffer.text
                    )))
                }
                do {
                    try process.run()
                    if Task.isCancelled { process.terminate() }
                    if let timeout {
                        let command = ([executable.lastPathComponent] + arguments).joined(separator: " ")
                        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                            guard process.isRunning else { return }
                            process.terminate()
                            // Not waiting for the exit: a hung tool must not hold up the caller.
                            once.resume(with: .failure(ProcessTimeoutError(command: command, seconds: timeout)))
                        }
                    }
                } catch {
                    handle.readabilityHandler = nil
                    process.terminationHandler = nil
                    once.resume(with: .failure(error))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}

/// Thread-safe accumulator for process output.
private nonisolated final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    /// Appends data and returns it as text, or nil when empty.
    func append(_ chunk: Data) -> String? {
        guard !chunk.isEmpty else { return nil }
        lock.lock(); data.append(chunk); lock.unlock()
        let text = String(decoding: chunk, as: UTF8.self).trimmingCharacters(in: .newlines)
        return text.isEmpty ? nil : text
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Resumes a continuation once: the process's exit and its timeout can both try.
private nonisolated final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ProcessResult, Error>?

    init(_ continuation: CheckedContinuation<ProcessResult, Error>) { self.continuation = continuation }

    func resume(with result: Result<ProcessResult, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}
