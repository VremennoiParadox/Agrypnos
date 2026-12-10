import Foundation

/// Hook groups as Claude Code and Codex store them: `[{"matcher": …, "hooks": [{"command": …}]}]`.
/// Agrypnos owns only hooks whose command carries its flag. Everything else is kept as it was.
enum HookGroups {
    static func list(_ value: Any?) -> [Any] { value as? [Any] ?? [] }

    /// Removes Agrypnos's hooks. Drops a group only when they were all it held.
    static func strippingAgrypnos(_ groups: [Any], flag: String) -> [Any] {
        groups.compactMap { element in
            guard var group = element as? [String: Any], let hooks = group["hooks"] as? [Any] else { return element }
            let kept = hooks.filter { !isAgrypnos(($0 as? [String: Any])?["command"] as? String, flag: flag) }
            if kept.isEmpty, !hooks.isEmpty { return nil }
            group["hooks"] = kept
            return group
        }
    }

    static func agrypnosCommand(in groups: Any?, flag: String) -> String? {
        for case let group as [String: Any] in list(groups) {
            for case let hook as [String: Any] in list(group["hooks"]) {
                if let command = hook["command"] as? String, isAgrypnos(command, flag: flag) { return command }
            }
        }
        return nil
    }

    static func isAgrypnos(_ command: String?, flag: String) -> Bool {
        guard let command else { return false }
        return command.split(whereSeparator: \.isWhitespace).contains { $0 == flag }
    }
}
