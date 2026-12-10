import XCTest
import AgrypnosCore
@testable import AgrypnosMac

@MainActor
final class HookInstallTests: XCTestCase {
    func testQuotedPathReachesShellAsText() throws {
        for path in ["/Applications/Agrypnos.app/Contents/MacOS/Agrypnos", "/Users/a b/It's \"$HOME\" `x`/Agrypnos"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "printf %s " + HookInstall.shellQuoted(path)]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), path)
        }
    }

    func testTranslocatedCopyGetsNoCommand() {
        let translocated = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/Agrypnos.app/Contents/MacOS/Agrypnos")
        XCTAssertNil(HookInstall.command(flag: "--x", executable: translocated))
        XCTAssertEqual(HookInstall.command(flag: "--x", executable: URL(fileURLWithPath: "/Applications/Agrypnos.app/Contents/MacOS/Agrypnos")),
                       "'/Applications/Agrypnos.app/Contents/MacOS/Agrypnos' --x")
    }

    /// The app moved or was updated: the saved hook path is rewritten to the running copy at launch.
    func testLaunchRewritesAStaleClaudeHookPath() throws {
        let f = RuntimeFixture()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stale = try ClaudeHookSettingsMerge.enable(settingsJSON: Data("{}".utf8),
            command: "/Volumes/Agrypnos/Agrypnos.app/Contents/MacOS/Agrypnos \(ClaudeAskUserQuestionPayload.flag)", timeoutSeconds: 600)
        try stale.write(to: url)
        f.runtime.claudeSettingsURLOverride = url
        f.runtime.engine.preferences.claudeQuestionHookEnabled = true
        f.runtime.refreshInstalledHookPaths()
        let saved = ClaudeHookSettingsMerge.installedCommand(settingsJSON: try Data(contentsOf: url))
        XCTAssertEqual(saved, HookInstall.command(flag: ClaudeAskUserQuestionPayload.flag))
    }
}
