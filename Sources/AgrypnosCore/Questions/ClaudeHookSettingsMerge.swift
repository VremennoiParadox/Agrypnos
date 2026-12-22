import Foundation

public enum ClaudeHookSettingsMerge {
    public enum Error: Swift.Error { case unsupportedSettings }

    public static func enable(settingsJSON: Data, command: String, timeoutSeconds: Int) throws -> Data {
        var root = try object(settingsJSON)
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        if root["hooks"] != nil, root["hooks"] is [String: Any] == false { throw Error.unsupportedSettings }
        var pre = HookGroups.strippingAgrypnos(HookGroups.list(hooks["PreToolUse"]), flag: ClaudeAskUserQuestionPayload.flag)
        pre.append([
            "matcher": "AskUserQuestion",
            "hooks": [[
                "type": "command",
                "command": command,
                "timeout": timeoutSeconds
            ]]
        ])
        hooks["PreToolUse"] = pre
        root["hooks"] = hooks
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    public static func disable(settingsJSON: Data) throws -> Data {
        var root = try object(settingsJSON)
        guard var hooks = root["hooks"] as? [String: Any] else { return settingsJSON }
        let pre = HookGroups.strippingAgrypnos(HookGroups.list(hooks["PreToolUse"]), flag: ClaudeAskUserQuestionPayload.flag)
        if pre.isEmpty { hooks.removeValue(forKey: "PreToolUse") } else { hooks["PreToolUse"] = pre }
        root["hooks"] = hooks
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Error.unsupportedSettings
        }
        return parsed
    }

    /// The Agrypnos hook command saved in `settings.json`, to notice a moved app.
    public static func installedCommand(settingsJSON: Data) -> String? {
        guard let root = try? object(settingsJSON), let hooks = root["hooks"] as? [String: Any] else { return nil }
        return HookGroups.agrypnosCommand(in: hooks["PreToolUse"], flag: ClaudeAskUserQuestionPayload.flag)
    }
}
