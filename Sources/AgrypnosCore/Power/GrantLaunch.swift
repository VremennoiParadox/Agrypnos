public enum GrantLaunch: Sendable {
    public static let heredocEnd = "AGRYPNOS_GRANT_EOF"

    /// The root shell command: the grant script's text, read when Enable was clicked, run with the user
    /// and `--yes`. Root never reads a file that could be swapped while the password prompt is up.
    /// Nil if the username could widen the grant or the script could end the heredoc early.
    public static func shellCommand(username: String, script: String) -> String? {
        guard SudoersGrant.isSafeUsername(username) else { return nil }
        guard !script.split(separator: "\n", omittingEmptySubsequences: false).contains(where: { $0 == heredocEnd })
        else { return nil }
        return "AGRYPNOS_USER='\(username)' /bin/bash -s -- --yes <<'\(heredocEnd)'\n\(script)\n\(heredocEnd)"
    }

    /// Admin osascript for the sudoers grant.
    public static func osascriptSource(username: String, script: String) -> String? {
        guard let shell = shellCommand(username: username, script: script) else { return nil }
        return "do shell script \(appleScriptString(shell)) with administrator privileges"
    }

    /// An AppleScript string literal holding `text` exactly.
    public static func appleScriptString(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}
