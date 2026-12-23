import XCTest
@testable import AgrypnosCore

final class AgentKindClassifierTests: XCTestCase {
    func testCursorMainAndHelpersClassifyAsCursor() {
        XCTAssertEqual(AgentKindClassifier.classify(processName: "Cursor"), .cursor)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "Cursor Helper"), .cursor)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "Cursor Helper (GPU)"), .cursor)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "Cursor Helper (Plugin)"), .cursor)
    }

    func testClaudeAndCodexNames() {
        XCTAssertEqual(AgentKindClassifier.classify(processName: "claude"), .claudeCode)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "codex"), .codex)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "codex-exec"), .codex)
    }

    func testClaudeCodeCLIAndDesktopMainClassifyButHelpersDoNot() {
        XCTAssertEqual(AgentKindClassifier.classify(processName: "claude"), .claudeCode)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "/opt/homebrew/bin/claude"), .claudeCode)
        XCTAssertEqual(
            AgentKindClassifier.classify(
                processName: "node /usr/local/lib/node_modules/@anthropic-ai/claude-code/cli.js"
            ),
            .claudeCode
        )
        // The desktop app hosts the Code tab, so its main process stands in for Claude Code.
        XCTAssertEqual(
            AgentKindClassifier.classify(processName: "/Applications/Claude.app/Contents/MacOS/Claude"),
            .claudeCode
        )
        XCTAssertEqual(
            AgentKindClassifier.classify(processName: "/Users/a/Apps/Claude.app/Contents/MacOS/Claude --flag"),
            .claudeCode
        )
        XCTAssertNil(AgentKindClassifier.classify(processName: "Claude Helper"))
        XCTAssertNil(AgentKindClassifier.classify(processName: "Claude Helper (Renderer)"))
        XCTAssertNil(AgentKindClassifier.classify(
            processName: "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper --type=renderer"
        ))
        XCTAssertNil(AgentKindClassifier.classify(
            processName: "/Applications/Claude.app/Contents/Frameworks/Electron Framework.framework/Helpers/chrome_crashpad_handler"
        ))
        XCTAssertNil(AgentKindClassifier.classify(processName: "/Applications/Claude.app/Contents/Frameworks/Squirrel.framework/Resources/ShipIt"))
    }

    func testClaudeDesktopCPUDoesNotCountTowardBusy() {
        XCTAssertFalse(AgentKindClassifier.cpuCountsTowardBusy(processName: "/Applications/Claude.app/Contents/MacOS/Claude"))
        XCTAssertTrue(AgentKindClassifier.cpuCountsTowardBusy(processName: "claude"))
    }

    /// The Code tab launches this binary for each session. It is the real agent process, so CPU counts.
    func testClaudeCodeBinaryBundledWithTheDesktopAppIsTheCLI() {
        let bundled = "/Users/a/Library/Application Support/Claude/claude-code/2.1.295/9d6405864fdc/claude.app/Contents/MacOS/claude"
        XCTAssertEqual(AgentKindClassifier.classify(processName: bundled), .claudeCode)
        XCTAssertEqual(AgentKindClassifier.classify(processName: bundled + " --output-format stream-json"), .claudeCode)
        XCTAssertTrue(AgentKindClassifier.cpuCountsTowardBusy(processName: bundled))
    }

    func testCodexCLIAndNodeWrapper() {
        XCTAssertEqual(AgentKindClassifier.classify(processName: "codex"), .codex)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "codex-exec"), .codex)
        XCTAssertEqual(
            AgentKindClassifier.classify(processName: "node /Users/ada/.npm/_npx/codex/bin/codex"),
            .codex
        )
    }

    func testNodeArgContainingCodexSubstringIsNotCodex() {
        XCTAssertNil(
            AgentKindClassifier.classify(processName: "node /Users/ada/src/codex-docs/build.js")
        )
        XCTAssertFalse(
            AgentKindClassifier.cpuCountsTowardBusy(
                processName: "node /Users/ada/src/codex-docs/build.js"
            )
        )
    }

    func testBareNodeStillIgnored() {
        XCTAssertNil(AgentKindClassifier.classify(processName: "node"))
        XCTAssertNil(AgentKindClassifier.classify(processName: "/usr/local/bin/node"))
    }

    func testUnrelatedProcessesAreIgnored() {
        XCTAssertNil(AgentKindClassifier.classify(processName: "Safari"))
        XCTAssertNil(AgentKindClassifier.classify(processName: "node"))
        XCTAssertNil(AgentKindClassifier.classify(processName: "WindowServer"))
    }

    func testClassifiesBasenameOfPathAndTruncatedComm() {
        XCTAssertEqual(AgentKindClassifier.classify(processName: "/opt/homebrew/bin/claude"), .claudeCode)
        XCTAssertEqual(
            AgentKindClassifier.classify(processName: "/Applications/Cursor.app/Contents/MacOS/Cursor"),
            .cursor
        )
        XCTAssertEqual(AgentKindClassifier.classify(processName: "Cursor Helper (G"), .cursor)
    }

    func testCursorWinsWhenArgsContainClaudePath() {
        XCTAssertEqual(
            AgentKindClassifier.classify(
                processName: "/Applications/Cursor.app/Contents/MacOS/Cursor /Users/a/claude/notes.md"
            ),
            .cursor
        )
        XCTAssertEqual(
            AgentKindClassifier.classify(processName: "cursor-agent --workspace /Users/a/claude"),
            .cursor
        )
    }

    func testCursorCPUIsNeverABusySignal() {
        XCTAssertFalse(AgentKindClassifier.cpuCountsTowardBusy(processName: "Cursor"))
        XCTAssertFalse(AgentKindClassifier.cpuCountsTowardBusy(processName: "Cursor Helper (GPU)"))
        XCTAssertTrue(AgentKindClassifier.cpuCountsTowardBusy(processName: "claude"))
        XCTAssertTrue(AgentKindClassifier.cpuCountsTowardBusy(processName: "codex"))
        XCTAssertFalse(AgentKindClassifier.cpuCountsTowardBusy(processName: "opencode"))
        XCTAssertFalse(AgentKindClassifier.cpuCountsTowardBusy(processName: "OpenCode Helper"))
    }

    func testOpenCodeCLIClassifiesAndDesktopAppDoesNot() {
        XCTAssertEqual(AgentKindClassifier.classify(processName: "opencode"), .openCode)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "/opt/homebrew/bin/opencode"), .openCode)
        XCTAssertEqual(AgentKindClassifier.classify(processName: "opencode-cli"), .openCode)
        XCTAssertEqual(
            AgentKindClassifier.classify(processName: "bun /Users/ada/.bun/bin/opencode run"),
            .openCode
        )
        XCTAssertEqual(
            AgentKindClassifier.classify(processName: "node /usr/local/lib/node_modules/opencode/bin/opencode"),
            .openCode
        )
        XCTAssertNil(AgentKindClassifier.classify(processName: "/Applications/OpenCode.app/Contents/MacOS/OpenCode"))
        XCTAssertNil(AgentKindClassifier.classify(processName: "OpenCode Helper"))
        XCTAssertEqual(
            AgentKindClassifier.classify(processName: "/Applications/OpenCode.app/Contents/MacOS/opencode-cli"),
            .openCode
        )
    }

    func testNodeArgContainingOpenCodeSubstringIsNotOpenCode() {
        XCTAssertNil(
            AgentKindClassifier.classify(processName: "node /Users/ada/src/opencode-tools/index.js")
        )
        XCTAssertNil(
            AgentKindClassifier.classify(processName: "bun /Users/ada/src/opencode-tools/build.ts")
        )
    }
    /// Desktop and helper checks read argv[0] only. A prompt or path argument naming a bundle
    /// must not hide the CLI (review 2026-12-10).
    func testBundlePathInArgumentsDoesNotHideTheCLI() {
        XCTAssertEqual(AgentKindClassifier.classify(
            processName: "claude -p fix the crash in dist/Agrypnos.app/Contents/MacOS/Agrypnos", executable: "claude"
        ), .claudeCode)
        XCTAssertEqual(AgentKindClassifier.classify(
            processName: "/opt/homebrew/bin/claude --add-dir /Users/a/Dev/Foo.app/", executable: "/opt/homebrew/bin/claude"
        ), .claudeCode)
        XCTAssertTrue(AgentKindClassifier.cpuCountsTowardBusy(
            processName: "claude -p look at /Applications/Claude.app/Contents/MacOS/Claude", executable: "claude"
        ))
        XCTAssertEqual(AgentKindClassifier.classify(
            processName: "claude -p write a claude helper", executable: "claude"
        ), .claudeCode)
        XCTAssertEqual(AgentKindClassifier.classify(
            processName: "opencode run fix build/OpenCode.app/x", executable: "opencode"
        ), .openCode)
    }

    func testDesktopProcessesStillClassifyByExecutable() {
        let helper = "/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)"
        XCTAssertNil(AgentKindClassifier.classify(processName: helper + " --type=renderer", executable: helper))
        let wrapper = "/Applications/Claude.app/Contents/Helpers/disclaimer"
        XCTAssertNil(AgentKindClassifier.classify(processName: wrapper + " -- /opt/homebrew/bin/python3 -m http.server",
                                                  executable: wrapper))
        let bundled = "/Users/a/Library/Application Support/Claude/claude-code/2.1.321/e67/claude.app/Contents/MacOS/claude"
        XCTAssertEqual(AgentKindClassifier.classify(processName: bundled + " --output-format stream-json",
                                                    executable: bundled), .claudeCode)
        XCTAssertTrue(AgentKindClassifier.cpuCountsTowardBusy(processName: bundled, executable: bundled))
        let desktop = "/Applications/Claude.app/Contents/MacOS/Claude"
        XCTAssertEqual(AgentKindClassifier.classify(processName: desktop, executable: desktop), .claudeCode)
        XCTAssertFalse(AgentKindClassifier.cpuCountsTowardBusy(processName: desktop, executable: desktop))
        XCTAssertNil(AgentKindClassifier.classify(processName: "/Applications/OpenCode.app/Contents/MacOS/OpenCode",
                                                  executable: "/Applications/OpenCode.app/Contents/MacOS/OpenCode"))
    }

    /// An install path with a space keeps its real name, so its CPU and commands count.
    func testExecutableWithASpaceInItsPathKeepsItsName() {
        let codex = "/Users/a/Library/Application Support/fnm/node-versions/v22/installation/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/codex/codex"
        XCTAssertEqual(AgentKindClassifier.classify(processName: codex + " exec", executable: codex), .codex)
        XCTAssertTrue(AgentKindClassifier.cpuCountsTowardBusy(processName: codex + " exec", executable: codex))
    }

    /// The desktop app also runs its Code-tab agents from `claude-code-fixed` (seen 2026-12-22).
    func testBundledAgentCountsWhateverItsFolderIsCalled() {
        for folder in ["Claude/claude-code/2.1.354", "Claude/claude-code-fixed/b", "Claude-3p/claude-code/2.1.354"] {
            let agent = "/Users/a/Library/Application Support/\(folder)/claude.app/Contents/MacOS/claude"
            XCTAssertEqual(AgentKindClassifier.classify(processName: agent, executable: agent), .claudeCode)
            XCTAssertTrue(AgentKindClassifier.cpuCountsTowardBusy(processName: agent, executable: agent), folder)
            XCTAssertTrue(AgentKindClassifier.commandsCountTowardBusy(processName: agent, executable: agent), folder)
        }
    }

    /// Cursor's CLI installs as both `cursor-agent` and `agent`. The launcher keeps the typed name.
    func testCursorCLIRunAsAgentIsCursor() {
        let agent = "/Users/a/.local/bin/agent"
        XCTAssertEqual(AgentKindClassifier.classify(
            processName: agent + " --use-system-ca /Users/a/.local/share/cursor-agent/versions/2026.10.01/index.js",
            executable: agent), .cursor)
        XCTAssertNil(AgentKindClassifier.classify(processName: agent + " --port 80", executable: agent))
    }

    /// macOS runs CursorUIViewService on every Mac. It is not Cursor.
    func testSystemCursorUIViewServiceIsNotCursor() {
        let service = "/System/Library/PrivateFrameworks/TextInputUIMacHelper.framework/Versions/A/XPCServices/CursorUIViewService.xpc/Contents/MacOS/CursorUIViewService"
        XCTAssertNil(AgentKindClassifier.classify(processName: service))
        XCTAssertNil(AgentKindClassifier.classify(processName: service, executable: service))
        let cursorHelper = "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (GPU).app/Contents/MacOS/Cursor Helper (GPU)"
        XCTAssertEqual(AgentKindClassifier.classify(processName: cursorHelper + " --type=gpu", executable: cursorHelper), .cursor)
    }
}
