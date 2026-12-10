import XCTest
@testable import AgrypnosCore

/// Enabling or disabling forwarding must leave everything it doesn't own exactly in place.
final class HookGroupsTests: XCTestCase {
    private func json(_ text: String) -> Data { Data(text.utf8) }
    private func root(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testClaudeMergeKeepsEntriesItDoesNotUnderstand() throws {
        let settings = json(#"{"hooks":{"PreToolUse":["odd", {"matcher":"Y"}, {"matcher":"Bash","hooks":[{"type":"command","command":"mine.sh"}]}]}}"#)
        let merged = try ClaudeHookSettingsMerge.enable(settingsJSON: settings, command: "'/A/Agrypnos' \(ClaudeAskUserQuestionPayload.flag)", timeoutSeconds: 600)
        let pre = try XCTUnwrap((try root(merged)["hooks"] as? [String: Any])?["PreToolUse"] as? [Any])
        XCTAssertEqual(pre.count, 4)
        XCTAssertEqual(pre.first as? String, "odd")
        XCTAssertEqual((pre[1] as? [String: Any])?["matcher"] as? String, "Y")

        let off = try ClaudeHookSettingsMerge.disable(settingsJSON: merged)
        let kept = try XCTUnwrap((try root(off)["hooks"] as? [String: Any])?["PreToolUse"] as? [Any])
        XCTAssertEqual(kept.count, 3)
    }

    func testInstalledCommandsAreReadBack() throws {
        let command = "'/Applications/Agrypnos.app/Contents/MacOS/Agrypnos' \(ClaudeAskUserQuestionPayload.flag)"
        let merged = try ClaudeHookSettingsMerge.enable(settingsJSON: json("{}"), command: command, timeoutSeconds: 600)
        XCTAssertEqual(ClaudeHookSettingsMerge.installedCommand(settingsJSON: merged), command)
        XCTAssertNil(ClaudeHookSettingsMerge.installedCommand(settingsJSON: json("{}")))

        let codex = "'/Applications/Agrypnos.app/Contents/MacOS/Agrypnos' \(CodexAlertHook.flag)"
        let hooks = try CodexAlertHook.enable(hooksJSON: Data(), command: codex)
        XCTAssertEqual(CodexAlertHook.installedCommand(hooksJSON: hooks), codex)
    }

    func testCodexMergeKeepsTheUsersHooksAndRefusesAnOddHooksValue() throws {
        let hooks = json(#"{"hooks":{"PreToolUse":[{"matcher":"x","hooks":[{"command":"mine.sh"},{"command":"/old/Agrypnos --codex-alert-hook"}]}]}}"#)
        let merged = try CodexAlertHook.enable(hooksJSON: hooks, command: "'/A/Agrypnos' --codex-alert-hook")
        let pre = try XCTUnwrap((try root(merged)["hooks"] as? [String: Any])?["PreToolUse"] as? [[String: Any]])
        XCTAssertEqual((pre.first?["hooks"] as? [[String: Any]])?.compactMap { $0["command"] as? String }, ["mine.sh"])
        XCTAssertThrowsError(try CodexAlertHook.enable(hooksJSON: json(#"{"hooks":["not an object"]}"#), command: "x"))
    }
}
