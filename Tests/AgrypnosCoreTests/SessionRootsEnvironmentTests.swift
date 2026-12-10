import XCTest
@testable import AgrypnosCore

/// A menu-bar app doesn't get the shell's exports. The agents' own environments name their folders.
final class SessionRootsEnvironmentTests: XCTestCase {
    func testAgentEnvironmentsAddTheirFoldersToTheDefaults() {
        let home = URL(fileURLWithPath: "/Users/a")
        let roots = SessionFileLayout.roots(home: home, environments: [
            [:],
            ["CLAUDE_CONFIG_DIR": "/Users/a/.claude-work"],
            ["CLAUDE_CONFIG_DIR": "/Users/a/.claude-work", "CODEX_HOME": "/Volumes/x/codex"],
        ])
        XCTAssertEqual(roots[.claudeCode]?.map(\.path), ["/Users/a/.claude/projects", "/Users/a/.claude-work/projects"])
        XCTAssertEqual(roots[.codex]?.map(\.path), ["/Users/a/.codex/sessions", "/Volumes/x/codex/sessions"])
        XCTAssertEqual(roots[.openCode]?.map(\.path), ["/Users/a/.local/share/opencode"])
    }
}
