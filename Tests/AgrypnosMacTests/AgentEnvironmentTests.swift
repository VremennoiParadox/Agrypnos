import XCTest
import AgrypnosCore
@testable import AgrypnosMac

final class AgentEnvironmentTests: XCTestCase {
    func testParsesTheEnvironmentAfterTheArguments() {
        var argc = Int32(2).littleEndian
        var buffer = withUnsafeBytes(of: &argc) { Array($0) }
        for part in ["/usr/local/bin/claude", "", "", "claude", "CLAUDE_CONFIG_DIR=/arg/not/env",
                     "HOME=/Users/a", "CLAUDE_CONFIG_DIR=/Users/a/.claude-work", "CODEX_HOME="] {
            buffer += Array(part.utf8) + [0]
        }
        XCTAssertEqual(AgentEnvironment.variables(procargs: buffer, keys: SessionFileLayout.environmentKeys),
                       ["CLAUDE_CONFIG_DIR": "/Users/a/.claude-work"])
    }

    /// `process.title = "claude"` (npm installs) blanks the argument area in front of the environment.
    func testReadsPastTheBlanksARenamedProcessLeaves() {
        var argc = Int32(2).littleEndian
        var buffer = withUnsafeBytes(of: &argc) { Array($0) }
        for part in ["/usr/local/bin/node", "", "claude", "", "", "", "", "HOME=/Users/a", "CLAUDE_CONFIG_DIR=/Users/a/work"] {
            buffer += Array(part.utf8) + [0]
        }
        XCTAssertEqual(AgentEnvironment.variables(procargs: buffer, keys: SessionFileLayout.environmentKeys),
                       ["CLAUDE_CONFIG_DIR": "/Users/a/work"])
    }

    /// Live: the variable is read from the agent process itself, as its shell set it.
    func testReadsTheVariableAChildWasStartedWith() throws {
        // Apple's own binaries hide their environment; an agent-like one (node) shows it.
        let node = "/opt/homebrew/bin/node"
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: node), "needs Homebrew node")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: node)
        child.arguments = ["-e", "setTimeout(() => {}, 5000)"]
        child.environment = ["CLAUDE_CONFIG_DIR": "/tmp/claude-work", "OTHER": "x"]
        try child.run()
        defer { child.terminate() }
        Thread.sleep(forTimeInterval: 0.3)
        let env = AgentEnvironment.variables(pid: child.processIdentifier, keys: SessionFileLayout.environmentKeys)
        XCTAssertEqual(env, ["CLAUDE_CONFIG_DIR": "/tmp/claude-work"])
    }

    func testOnlyAgentsAreRead() {
        let records = [ProcessRecord(pid: Int(getpid()), cpuPercent: 0, name: "Safari")]
        XCTAssertTrue(AgentEnvironment.environments(for: records).isEmpty)
    }
}
