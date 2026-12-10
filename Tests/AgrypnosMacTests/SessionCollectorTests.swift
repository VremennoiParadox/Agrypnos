import XCTest
import SQLite3
import AgrypnosCore
@testable import AgrypnosMac

final class SessionCollectorTests: XCTestCase {
    func testWALCommitCountsWhenMainDatabaseIsStale() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = home.appendingPathComponent(".local/share/opencode")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let dbURL = data.appendingPathComponent("opencode.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode=WAL; CREATE TABLE event (id INTEGER); PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil), SQLITE_OK)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-300)], ofItemAtPath: dbURL.path)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO event VALUES (1);", nil, nil, nil), SQLITE_OK)
        let now = Date()
        let files = SessionFileWalker.signals(home: home, env: [:], countTerminalSessions: false,
            included: [.openCode], now: now, freshness: 45)
        let snapshot = AgentHeuristicEngine().evaluate(
            processes: [ProcessRecord(pid: 1, cpuPercent: 0, name: "opencode")],
            sessionWrites: files.values, now: now)
        XCTAssertTrue(snapshot.anyBusy(included: [.openCode]))
        XCTAssertTrue(files.values.contains { $0.url.lastPathComponent == "opencode.db-wal" })
    }

    /// A month of sessions is thousands of files. An idle tree that size must still read as idle,
    /// or the wait after agent signals stop never completes and Keep awake stays on.
    func testLargeIdleSessionTreeIsACompleteIdleObservation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = Date().addingTimeInterval(-3600)
        for session in 0..<25 {
            let dir = root.appendingPathComponent("session-\(session)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for file in 0..<200 {
                FileManager.default.createFile(atPath: dir.appendingPathComponent("\(file).jsonl").path,
                                               contents: nil, attributes: [.modificationDate: old])
            }
        }
        let now = Date()
        let files = SessionFileWalker.walk(root: root, kind: .claudeCode, now: now, freshness: 45, countTerminalSessions: false)
        XCTAssertTrue(files.complete)
        let snapshot = AgentHeuristicEngine().evaluate(
            processes: [ProcessRecord(pid: 1, cpuPercent: 0, name: "claude")], sessionWrites: files.values, now: now)
        let observation = AgentProbeObservation(snapshot: snapshot, startedAt: now, completedAt: now, complete: files.complete)
        XCTAssertEqual(observation.settleBusy(included: [.claudeCode], now: now), false)
    }

    func testFutureFileCannotEstablishACompleteIdleObservation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = root.appendingPathComponent("agent-transcripts/session.jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: file.path)
        let now = Date()
        let files = SessionFileWalker.walk(root: root, kind: .cursor, now: now, freshness: 45, countTerminalSessions: false)
        XCTAssertFalse(files.complete)
        let snapshot = AgentHeuristicEngine().evaluate(
            processes: [ProcessRecord(pid: 1, cpuPercent: 0, name: "Cursor")], sessionWrites: files.values, now: now)
        let observation = AgentProbeObservation(snapshot: snapshot, startedAt: now, completedAt: now, complete: files.complete)
        XCTAssertNil(observation.settleBusy(included: [.cursor], now: now))
    }

    private func tree() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func file(_ url: URL, age: TimeInterval) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    private func walk(_ root: URL) -> ProbeCollection<SessionFileSignal> {
        SessionFileWalker.walk(root: root, kind: .claudeCode, now: Date(), freshness: 45, countTerminalSessions: false)
    }

    /// Dotfile managers and other disks: a symlinked root or project folder is still read.
    func testSymlinkedRootAndProjectFolderAreFollowed() throws {
        let base = try tree()
        defer { try? FileManager.default.removeItem(at: base) }
        try file(base.appendingPathComponent("real/projects/p/old.jsonl"), age: 3600)
        let root = base.appendingPathComponent("projects-link")
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: base.appendingPathComponent("real/projects"))
        XCTAssertTrue(walk(root).complete, "an idle symlinked root is a complete idle read")

        try file(base.appendingPathComponent("elsewhere/fresh.jsonl"), age: 0)
        try FileManager.default.createSymbolicLink(at: base.appendingPathComponent("real/projects/linked"),
                                                   withDestinationURL: base.appendingPathComponent("elsewhere"))
        XCTAssertTrue(walk(root).values.contains { $0.url.lastPathComponent == "fresh.jsonl" })
    }

    func testDanglingLinkAndUnreadableFolderDoNotBlockIdle() throws {
        let root = try tree()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("locked").path)
            try? FileManager.default.removeItem(at: root)
        }
        try file(root.appendingPathComponent("p/old.jsonl"), age: 3600)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("p/gone.jsonl"),
                                                   withDestinationURL: root.appendingPathComponent("missing.jsonl"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("locked"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.appendingPathComponent("locked").path)
        XCTAssertTrue(walk(root).complete)
    }

    /// A file dated days ahead (a restore, a bad sync) is not a write from now and must not block idle forever.
    func testFarFutureFileDoesNotBlockIdle() throws {
        let root = try tree()
        defer { try? FileManager.default.removeItem(at: root) }
        try file(root.appendingPathComponent("p/restored.jsonl"), age: -3 * 86_400)
        let files = walk(root)
        XCTAssertTrue(files.complete)
        XCTAssertFalse(files.values.contains { $0.isFresh(now: Date(), freshness: 45) })
    }

    func testDeeperSessionNestingStaysReadable() throws {
        let root = try tree()
        defer { try? FileManager.default.removeItem(at: root) }
        try file(root.appendingPathComponent("p/s/subagents/workflows/wf_1/agents/a/old.jsonl"), age: 3600)
        XCTAssertTrue(walk(root).complete)
    }
}
