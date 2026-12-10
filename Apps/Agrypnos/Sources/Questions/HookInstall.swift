import Foundation

/// Shared by the Claude Code and Codex hook installers.
enum HookInstall {
    static let moveFirst = "move Agrypnos to Applications and open it from there first."

    /// The command the agent runs, or nil when this copy of Agrypnos goes away (a mounted disk image
    /// or a translocated download): every later question would run a missing path.
    static func command(flag: String, executable: URL? = Bundle.main.executableURL) -> String? {
        guard let executable, !isTemporary(executable) else { return nil }
        return shellQuoted(executable.path) + " " + flag
    }

    static func isTemporary(_ url: URL) -> Bool {
        url.path.contains("/AppTranslocation/")
            || (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    /// Single quotes, so a `"`, `$`, or backtick in the path reaches `sh` as text.
    static func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A symlinked file (dotfile managers) is written through, not replaced.
    static func write(_ data: Data, to url: URL) throws {
        let url = url.resolvingSymlinksInPath()
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(".\(url.lastPathComponent).tmp")
        if FileManager.default.fileExists(atPath: temp.path) {
            try FileManager.default.removeItem(at: temp)
        }
        try data.write(to: temp, options: .atomic)
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }
}
