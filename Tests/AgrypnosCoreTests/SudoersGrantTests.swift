import XCTest
@testable import AgrypnosCore

final class SudoersGrantTests: XCTestCase {
    func testAcceptsNormalMacShortNames() {
        XCTAssertEqual(
            SudoersGrant.line(username: "ada"),
            "ada ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
        )
        XCTAssertNotNil(SudoersGrant.line(username: "Ada.Lovelace_1"))
    }

    func testRejectsInjection() {
        XCTAssertNil(SudoersGrant.line(username: "ada,root"))
        XCTAssertNil(SudoersGrant.line(username: "ada ALL=(root) NOPASSWD: /bin/sh"))
        XCTAssertNil(SudoersGrant.line(username: "ada\nroot"))
        XCTAssertNil(SudoersGrant.line(username: ""))
    }
}

final class GrantLaunchTests: XCTestCase {
    private let script = "#!/usr/bin/env bash\necho \"user=$AGRYPNOS_USER arg=$1 'q' \\\\ done\"\n"

    func testSafeUsernameProducesOsascript() {
        let source = GrantLaunch.osascriptSource(username: "ada", script: script)
        XCTAssertNotNil(source)
        XCTAssertTrue(source?.hasSuffix("with administrator privileges") == true)
    }

    func testUnsafeUsernameDoesNotBuildOsascript() {
        XCTAssertNil(GrantLaunch.osascriptSource(username: "ada; rm -rf /", script: script))
        XCTAssertNil(GrantLaunch.osascriptSource(username: "ada' ; true", script: script))
        XCTAssertNil(GrantLaunch.osascriptSource(username: "ada ALL=(root) NOPASSWD: /bin/sh", script: script))
        XCTAssertNil(GrantLaunch.osascriptSource(username: "", script: script))
    }

    func testScriptThatCouldEndTheHeredocIsRefused() {
        XCTAssertNil(GrantLaunch.osascriptSource(username: "ada", script: "echo\n" + GrantLaunch.heredocEnd + "\nrm -rf /\n"))
    }

    /// The script runs from the text read when Enable was clicked, not from a file root reads later.
    func testShellCommandRunsTheScriptTextWithTheUserAndYes() throws {
        let command = try XCTUnwrap(GrantLaunch.shellCommand(username: "ada", script: script))
        XCTAssertEqual(try run("/bin/sh", ["-c", command]), "user=ada arg=--yes 'q' \\ done\n")
    }

    #if os(macOS) // osascript does not exist on Linux, where CI runs the Core tests too.
    /// AppleScript must hand `do shell script` exactly that command.
    func testAppleScriptStringRoundTripsTheCommand() throws {
        let command = try XCTUnwrap(GrantLaunch.shellCommand(username: "ada", script: script))
        let literal = GrantLaunch.appleScriptString(command)
        XCTAssertEqual(try run("/usr/bin/osascript", ["-e", "return " + literal]), command + "\n")
    }
    #endif

    private func run(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Matches grant.sh: an ASCII short name. "ALL" would grant every user.
    func testSudoersKeywordAndNonASCIINamesAreRefused() {
        XCTAssertFalse(SudoersGrant.isSafeUsername("ALL"))
        XCTAssertFalse(SudoersGrant.isSafeUsername("jöran"))
        XCTAssertTrue(SudoersGrant.isSafeUsername("ada.l-ovelace_2"))
    }
}
