import Foundation

public enum SessionFileLayout: Sendable {
    /// The variables that move an agent's session folders. A menu-bar app doesn't get the shell's
    /// exports, so the agents' own environments are read for these too.
    public static let environmentKeys = ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME"]

    /// Every folder any of these environments points at, first ones first, without repeats.
    public static func roots(
        home: URL,
        environments: [[String: String]],
        included: Set<AgentKind> = Set(AgentKind.allCases)
    ) -> [AgentKind: [URL]] {
        var merged: [AgentKind: [URL]] = [:]
        for env in environments.isEmpty ? [[:]] : environments {
            for (kind, urls) in roots(home: home, env: env, included: included) {
                for url in urls where !(merged[kind] ?? []).contains(where: { $0.path == url.path }) {
                    merged[kind, default: []].append(url)
                }
            }
        }
        return merged
    }

    public static func roots(
        home: URL,
        env: [String: String] = [:],
        included: Set<AgentKind> = Set(AgentKind.allCases)
    ) -> [AgentKind: [URL]] {
        let claudeHome = path(env["CLAUDE_CONFIG_DIR"]) ?? home.appendingPathComponent(".claude")
        let codexHome = path(env["CODEX_HOME"]) ?? home.appendingPathComponent(".codex")
        let dataHome = path(env["XDG_DATA_HOME"]) ?? home.appendingPathComponent(".local/share")
        let openCodeHome = dataHome.appendingPathComponent("opencode")

        var cursorRoots = [
            home.appendingPathComponent(".cursor/projects"),
            home.appendingPathComponent(".cursor/chats"),
            home.appendingPathComponent(".cursor/acp-sessions"),
        ]
        if let xdg = env["XDG_CONFIG_HOME"], !xdg.isEmpty {
            let base = URL(fileURLWithPath: xdg).appendingPathComponent("cursor")
            cursorRoots.append(contentsOf: [
                base.appendingPathComponent("chats"),
                base.appendingPathComponent("projects"),
                base.appendingPathComponent("acp-sessions"),
            ])
        }

        let all: [AgentKind: [URL]] = [
            .claudeCode: [claudeHome.appendingPathComponent("projects")],
            .codex: [codexHome.appendingPathComponent("sessions")],
            .cursor: cursorRoots,
            .openCode: [
                // Official docs: ~/.local/share/opencode (XDG_DATA_HOME). Sessions live under
                // project/<slug>/storage, legacy storage/, and a data-root .db. Prove on a Mac.
                openCodeHome,
            ],
        ]
        return all.filter { included.contains($0.key) }
    }

    public static func classify(_ url: URL) -> AgentKind? {
        let p = url.path
        if p.contains("/.claude/") { return .claudeCode }
        if p.contains("/.codex/") { return .codex }
        if p.contains("/.cursor/") || p.contains("/cursor/chats") || p.contains("/cursor/projects") {
            return .cursor
        }
        if p.contains("/.config/opencode/") { return nil }
        if p.contains("/opencode/") { return .openCode }
        return nil
    }

    public static func isRelevantFile(_ url: URL, kind: AgentKind) -> Bool {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        switch kind {
        case .claudeCode:
            return ext == "jsonl"
        case .codex:
            return ext == "jsonl" && name.hasPrefix("rollout-")
        case .cursor:
            if name == "store.db" || name == "meta.json" { return true }
            let path = url.path
            let inAgentTree =
                path.contains("agent-transcripts")
                || path.contains("/chats/")
                || path.contains("acp-sessions")
                || path.contains("/terminals/")
            return inAgentTree && (ext == "jsonl" || ext == "json" || ext == "txt" || ext == "db")
        case .openCode:
            return isOpenCodeSessionFile(url)
        }
    }

    static func isOpenCodeSessionFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent.lowercased()
        let path = url.path
        if name == "auth.json" { return false }
        if path.contains("/log/") || name.hasSuffix(".log") { return false }
        if path.contains("/.config/opencode/") { return false }
        guard path.contains("/opencode/") else { return false }
        return ext == "json" || ext == "jsonl" || ext == "db" || name == "opencode.db-wal"
    }

    public static func isSubagentSessionPath(_ url: URL) -> Bool {
        url.path.contains("/subagents/")
    }

    /// Any walked agent tree, not Cursor-only. Nested `/subagents` is not this.
    /// A `terminals` folder this layout walks — including files nested under it.
    /// A project named `terminals` that holds `agent-transcripts` is not this.
    public static func isTerminalSessionPath(_ url: URL) -> Bool {
        let parts = url.pathComponents
        guard parts.count >= 2 else { return false }
        for i in 0..<(parts.count - 1) {
            guard parts[i] == "terminals" else { continue }
            if parts[i + 1] == "agent-transcripts" { continue }
            return true
        }
        return false
    }

    public static func countsTowardBusy(_ url: URL, countTerminalSessions: Bool) -> Bool {
        if isTerminalSessionPath(url) { return countTerminalSessions }
        return true
    }

    public static let cursorSubtreeNames = ["agent-transcripts", "terminals"]

    public static func shouldSkipDirectory(_ name: String, countTerminalSessions: Bool = true) -> Bool {
        let n = name.lowercased()
        if n == "node_modules" || n == ".git" || n == "log" { return true }
        if n.hasPrefix(".") && n != ".cursor" { return true }
        if n == "terminals" && !countTerminalSessions { return true }
        return false
    }

    public static func cursorWalkRoots(
        projectsRoot: URL,
        projectNames: [String],
        includeTerminals: Bool = false
    ) -> [URL] {
        let subtrees = includeTerminals ? cursorSubtreeNames : ["agent-transcripts"]
        return projectNames.flatMap { name in
            subtrees.map { projectsRoot.appendingPathComponent(name).appendingPathComponent($0) }
        }
    }

    /// Data-root SQLite lives next to `project/` / `storage/`, not inside them.
    public static func openCodeDataRootFiles(dataHome: URL) -> [URL] {
        ["opencode.db", "opencode.db-wal"].map { dataHome.appendingPathComponent($0) }
    }

    /// Walk session trees only — not the whole data home (logs, auth, plugins).
    public static func openCodeWalkRoots(dataHome: URL, projectNames: [String]) -> [URL] {
        [dataHome.appendingPathComponent("storage")] + projectNames.map {
            dataHome.appendingPathComponent("project").appendingPathComponent($0).appendingPathComponent("storage")
        }
    }

    private static func path(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: raw)
    }
}
