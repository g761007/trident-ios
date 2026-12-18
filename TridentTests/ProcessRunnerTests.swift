import Foundation
import Testing
@testable import Trident

/// The timeout for tools without one of their own (simctl): a hung tool must not hold up a refresh.
struct ProcessRunnerTests {
    @Test func aToolThatDoesNotFinishInTimeIsStoppedAndReported() async throws {
        let start = Date()
        await #expect(throws: ProcessTimeoutError.self) {
            _ = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], timeout: 0.3)
        }
        #expect(Date().timeIntervalSince(start) < 5)
        let error = ProcessTimeoutError(command: "xcrun simctl list devices booted --json", seconds: 15)
        #expect(error.localizedDescription == "xcrun simctl list devices booted --json did not finish within 15 s and was stopped.")
    }

    @Test func aToolThatFinishesInTimeReturnsItsOutput() async throws {
        let result = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/echo"), arguments: ["hello"], timeout: 5)
        #expect(result.succeeded)
        #expect(result.output == "hello\n")
    }
}
