import XCTest
@testable import AgrypnosCore

/// Idle Claude Code sessions spike past 5% CPU for a moment about every 25 seconds (Mac-observed
/// 2026-12-10), never at two checks in a row. A CPU reading counts only when the same process was
/// hot at the previous check, so those blips cannot restart the wait after agent signals stop.
final class SustainedCPUTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let agent = "/Users/u/Library/Application Support/Claude/claude-code/2.1.321/abc/claude.app/Contents/MacOS/claude --output-format stream-json"

    private func check(_ processes: [ProcessRecord], writes: [SessionFileSignal] = []) -> AgentSnapshot {
        AgentHeuristicEngine().evaluate(processes: processes, sessionWrites: writes, now: now)
    }

    func testOneHotReadingIsABlipNotBusy() {
        let blip = check([ProcessRecord(pid: 100, cpuPercent: 40, name: agent, parentPID: 1)])
        XCTAssertEqual(blip.cpuHotPIDs, [100])
        XCTAssertFalse(blip.requiringSustainedCPU(hotBefore: []).anyBusy(included: [.claudeCode]))
    }

    func testSameProcessHotAtTwoChecksIsBusy() {
        let second = check([ProcessRecord(pid: 100, cpuPercent: 40, name: agent, parentPID: 1)])
        let sustained = second.requiringSustainedCPU(hotBefore: [100])
        XCTAssertTrue(sustained.anyBusy(included: [.claudeCode]))
        XCTAssertTrue(sustained.busyCPU(included: [.claudeCode]))
    }

    func testDifferentSessionsBlippingInTurnAreNotBusy() {
        let second = check([
            ProcessRecord(pid: 100, cpuPercent: 0.3, name: agent, parentPID: 1),
            ProcessRecord(pid: 200, cpuPercent: 12, name: agent, parentPID: 1),
        ])
        XCTAssertFalse(second.requiringSustainedCPU(hotBefore: [100]).anyBusy(included: [.claudeCode]))
    }

    func testLongTestRunUnderTheAgentStaysBusy() {
        let run = check([
            ProcessRecord(pid: 100, cpuPercent: 0.2, name: agent, parentPID: 1),
            ProcessRecord(pid: 200, cpuPercent: 0, name: "/bin/zsh -c swift test", parentPID: 100),
            ProcessRecord(pid: 300, cpuPercent: 95, name: "swift-test", parentPID: 200),
        ])
        XCTAssertEqual(run.cpuHotPIDs, [100])
        XCTAssertTrue(run.requiringSustainedCPU(hotBefore: run.cpuHotPIDs).anyBusy(included: [.claudeCode]))
    }

    func testFreshSessionWriteStillCountsWithoutCPUHistory() {
        let write = SessionFileSignal(url: URL(fileURLWithPath: "/Users/u/.claude/projects/p/s.jsonl"),
                                      modified: now.addingTimeInterval(-3), kind: .claudeCode)
        let snap = check([ProcessRecord(pid: 100, cpuPercent: 0, name: agent, parentPID: 1)], writes: [write])
        XCTAssertTrue(snap.requiringSustainedCPU(hotBefore: []).anyBusy(included: [.claudeCode]))
    }

    func testCacheHandsOverHotProcessesOnlyFromARecentCheck() {
        var cache = AgentSnapshotCache()
        XCTAssertEqual(cache.cpuHotPIDs(at: now), [])
        let hot = check([ProcessRecord(pid: 100, cpuPercent: 40, name: agent, parentPID: 1)])
        cache.store(hot, included: [.claudeCode], at: now)
        XCTAssertEqual(cache.cpuHotPIDs(at: now.addingTimeInterval(10)), [100])
        XCTAssertEqual(cache.cpuHotPIDs(at: now.addingTimeInterval(16)), [])
        XCTAssertEqual(cache.cpuHotPIDs(at: now.addingTimeInterval(-1)), [])
    }
}
