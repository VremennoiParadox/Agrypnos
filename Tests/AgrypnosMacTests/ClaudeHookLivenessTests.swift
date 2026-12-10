import XCTest
import Darwin
import AgrypnosCore
@testable import AgrypnosMac

@MainActor
final class ClaudeHookLivenessTests: XCTestCase {
    private let request = Data(#"""
    {"session_id":"s","cwd":"/p","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_use_id":"t","tool_input":{"questions":[{"question":"Q?","header":"Q","options":[{"label":"A","description":"a"},{"label":"B","description":"b"}],"multiSelect":false}]}}
    """#.utf8)

    private func socketURL() -> (URL, URL) {
        let dir = URL(fileURLWithPath: "/private/tmp/ag-claude-live-" + UUID().uuidString, isDirectory: true)
        return (dir, dir.appendingPathComponent("hook.sock"))
    }

    /// Claude Code killed the hook with nobody at the Mac. The question must leave the bot.
    func testHookThatDiesWhileWaitingIsReportedLost() async throws {
        let (dir, sock) = socketURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        let received = expectation(description: "received")
        let lost = expectation(description: "lost")
        let source = ClaudeQuestionHookSource(socketURL: sock, uptime: { 1000 }, receive: { _, _, _ in
            received.fulfill(); return true
        }, lost: { key in
            XCTAssertEqual(key.provider, .claudeCode); lost.fulfill()
        })
        try source.start()
        defer { source.stop() }
        let fd = try LocalHookSocket.connect(url: sock, timeout: 2)
        try LocalHookSocket.writeAll(fd, request)
        shutdown(fd, SHUT_WR)
        await fulfillment(of: [received], timeout: 5)
        close(fd)
        await fulfillment(of: [lost], timeout: 6)
    }

    /// A client that never finishes its request must not stall the main thread (safety checks run there).
    func testStalledClientDoesNotBlockTheMainActor() async throws {
        let (dir, sock) = socketURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = ClaudeQuestionHookSource(socketURL: sock, uptime: { 1000 }, receive: { _, _, _ in true })
        try source.start()
        defer { source.stop() }
        let fd = try LocalHookSocket.connect(url: sock, timeout: 2)
        defer { close(fd) }
        try LocalHookSocket.writeAll(fd, Data(request.prefix(20)))
        var ticks = 0
        for _ in 0..<20 {
            try await Task.sleep(nanoseconds: 50_000_000)
            ticks += 1
        }
        XCTAssertEqual(ticks, 20)
    }

    /// A question the bot can't show stays on the Mac. The bot hears about it, so nobody waits there.
    func testQuestionTooBigForTheBotIsReportedUnforwardable() async throws {
        let (dir, sock) = socketURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        let reported = expectation(description: "unforwardable")
        let source = ClaudeQuestionHookSource(socketURL: sock, uptime: { 1000 }, receive: { _, _, _ in true },
                                              unforwardable: { reported.fulfill() })
        try source.start()
        defer { source.stop() }
        let options = (1...25).map { #"{"label":"O\#($0)","description":"d"}"# }.joined(separator: ",")
        let big = Data(#"{"session_id":"s","cwd":"/p","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_use_id":"t","tool_input":{"questions":[{"question":"Q?","header":"Q","options":[\#(options)],"multiSelect":false}]}}"#.utf8)
        let reply = try await Task.detached {
            try ClaudeQuestionHookProcess.exchange(big, socketURL: sock, connectTimeout: 2)
        }.value
        XCTAssertEqual(reply, ClaudeAskUserQuestionPayload.nativeFallback)
        await fulfillment(of: [reported], timeout: 5)
    }
}
