public enum AgentKindClassifier: Sendable {
    /// `executable` is argv[0] from `ps -o comm=`. Bundle and helper checks read only that, so an
    /// argument naming `Foo.app/` can't hide a CLI. Without it they read the whole command line.
    public static func classify(processName: String, executable: String? = nil) -> AgentKind? {
        let lowered = processName.lowercased()
        let exe = executable?.lowercased() ?? lowered
        let n = executable.map { String($0.split(separator: "/").last ?? "").lowercased() } ?? basename(processName)
        if n.hasPrefix("cursor-agent") { return .cursor }
        // The same CLI installed as `agent`; its script still lives in the cursor-agent folder.
        if n == "agent", lowered.contains("/cursor-agent/") { return .cursor }
        // Cursor and its helpers. Not macOS's own CursorUIViewService.
        if n == "cursor" || n.hasPrefix("cursor ") { return .cursor }

        if isClaudeBundledAgent(exe) || isClaudeDesktopMain(exe) { return .claudeCode }
        if isClaudeDesktop(exe) { return nil }

        if isClaudeCodeCLI(basename: n, loweredCommand: lowered, executable: exe) { return .claudeCode }
        if n == "codex" || n.hasPrefix("codex") { return .codex }
        if isCodexNodeWrapper(basename: n, loweredCommand: lowered) { return .codex }

        if isOpenCodeDesktop(basename: n, loweredCommand: exe) { return nil }
        if isOpenCodeCLI(basename: n, loweredCommand: lowered) { return .openCode }
        return nil
    }

    static func basename(_ processName: String) -> String {
        let trimmed = processName.trimmingCharacters(in: .whitespaces)
        let first = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? trimmed
        let slash = first.lastIndex(of: "/")
        let name = slash.map { String(first[$0...].dropFirst()) } ?? first
        return name.lowercased()
    }

    public static func cpuCountsTowardBusy(processName: String, executable: String? = nil) -> Bool {
        let exe = (executable ?? processName).lowercased()
        switch classify(processName: processName, executable: executable) {
        case .claudeCode:
            return !isClaudeDesktopMain(exe)
        case .codex:
            return !isCodexDesktop(exe)
        case .cursor, .openCode, .none:
            return false
        }
    }

    /// Commands this agent process runs count toward busy. OpenCode's own CPU does not count,
    /// but its commands do. Cursor's editor tree and the desktop apps' main processes do not.
    public static func commandsCountTowardBusy(processName: String, executable: String? = nil) -> Bool {
        cpuCountsTowardBusy(processName: processName, executable: executable)
            || classify(processName: processName, executable: executable) == .openCode
    }

    /// Require a desktop executable path: bare CLI prompts can contain helper names.
    static func isCodexDesktop(_ lowered: String) -> Bool {
        let command = lowered.trimmingCharacters(in: .whitespaces)
        let first = command.split(whereSeparator: \.isWhitespace).first ?? ""
        guard first.contains(".app/"),
              let executable = command.range(of: ".app/contents/macos/") else { return false }
        let app = command[..<executable.lowerBound]
        let name = command[executable.upperBound...]
        return (app.hasSuffix("/codex") && name.hasPrefix("codex"))
            || name.hasPrefix("codex (") || name.hasPrefix("codex helper")
    }

    /// `<something>.app/Contents/MacOS/claude` with the app named `claude`. The desktop app's own
    /// binary and the Claude Code binary it bundles both have this shape.
    static func isClaudeAppBinary(_ lowered: String) -> Bool {
        let command = lowered.trimmingCharacters(in: .whitespaces)
        guard let executable = command.range(of: ".app/contents/macos/") else { return false }
        let app = command[..<executable.lowerBound]
        let name = command[executable.upperBound...].split(whereSeparator: \.isWhitespace).first ?? ""
        return app.hasSuffix("/claude") && name == "claude"
    }

    /// The Claude Code binary the desktop app launches for each Code-tab session. A real agent process.
    /// The folder under the app's data changes (`claude-code/2.1.354`, `claude-code-fixed/b`), so match the parent.
    static func isClaudeBundledAgent(_ lowered: String) -> Bool {
        isClaudeAppBinary(lowered) && lowered.contains("/application support/claude")
    }

    /// The Claude desktop app's main process. It hosts the Code tab, so it stands in for the
    /// `claude` CLI when no bundled agent shows up. Helpers and updater processes do not match.
    static func isClaudeDesktopMain(_ lowered: String) -> Bool {
        isClaudeAppBinary(lowered) && !isClaudeBundledAgent(lowered)
    }

    static func isClaudeDesktop(_ lowered: String) -> Bool {
        if lowered.contains("claude helper") { return true }
        if lowered.contains(".app/") && lowered.contains("claude") { return true }
        return false
    }

    static func isClaudeCodeCLI(basename n: String, loweredCommand: String, executable: String) -> Bool {
        if executable.contains("claude helper") { return false }
        if n == "claude" { return true }
        if n.hasPrefix("claude") { return true }
        if n == "node" || n == "nodejs" {
            return loweredCommand.contains("@anthropic-ai/claude")
                || loweredCommand.contains("claude-code")
        }
        return false
    }

    static func isCodexNodeWrapper(basename n: String, loweredCommand: String) -> Bool {
        guard n == "node" || n == "nodejs" else { return false }
        return invokesCLI(loweredCommand, name: "codex")
    }

    static func isOpenCodeDesktop(basename n: String, loweredCommand: String) -> Bool {
        if n == "opencode-cli" || n.hasPrefix("opencode-cli") { return false }
        if loweredCommand.contains("opencode helper") { return true }
        if loweredCommand.contains(".app/") && loweredCommand.contains("opencode") { return true }
        return false
    }

    static func isOpenCodeCLI(basename n: String, loweredCommand: String) -> Bool {
        if n == "opencode" || n.hasPrefix("opencode") { return true }
        if n == "node" || n == "nodejs" || n == "bun" {
            return invokesCLI(loweredCommand, name: "opencode")
        }
        return false
    }

    /// CLI install path or a token whose basename is exactly `name`. Not a longer segment.
    static func invokesCLI(_ loweredCommand: String, name: String) -> Bool {
        let tokens = loweredCommand.split(whereSeparator: \.isWhitespace)
        for token in tokens {
            let parts = token.split(separator: "/").map(String.init)
            if parts.last == name { return true }
            if let i = parts.firstIndex(of: name), i + 1 < parts.count, parts[i + 1] == "bin" {
                return true
            }
        }
        return false
    }
}
