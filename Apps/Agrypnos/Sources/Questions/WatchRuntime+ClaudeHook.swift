import Foundation
#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

extension WatchRuntime {
    var claudeSettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }
    var claudeQuestionCaption: String {
        if let failure = claudeSetupFailure { return failure }
        if !preferences.forwardAgentQuestions { return "Claude Code: forwarding off." }
        if !preferences.includedAgentKinds.contains(.claudeCode) { return "Claude Code: select it in Agents first." }
        let relay = questionRelaySettings()
        if relay.telegram?.isComplete != true && relay.discord?.isComplete != true {
            return "Claude Code: " + QuestionSetupChrome.needsBot
        }
        if preferences.claudeQuestionHookEnabled {
            return "Claude Code: hook installed. Interactive sessions hold hooks until you trust the folder."
        }
        return "Claude Code: click Enable Claude Code forwarding."
    }
    private var claudeSetupPrerequisite: String? {
        if questionSourcesTerminated || questionSourcesSuspended { return "Claude Code: forwarding is paused." }
        if !preferences.includedAgentKinds.contains(.claudeCode) { return "Claude Code: select it in Agents first." }
        let relay = questionRelaySettings()
        if relay.telegram?.isComplete != true && relay.discord?.isComplete != true {
            return "Claude Code: " + QuestionSetupChrome.needsBot
        }
        return nil
    }
    private func claudeSetupFailed(_ text: String) -> Bool {
        claudeSetupFailure = text; notify(text); delegate?.watchRuntimeDidChange(self); return false
    }
    private func writeClaudeSettings(_ data: Data, to url: URL) throws {
        // A symlinked file (dotfile managers) is written through, not replaced.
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
    func enableClaudeQuestionHook() async -> Bool {
        if let reason = claudeSetupPrerequisite { return claudeSetupFailed(reason) }
        do {
            let executable = Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
            let quoted = executable.contains(" ") ? "\"\(executable)\"" : executable
            let command = quoted + " " + ClaudeAskUserQuestionPayload.flag
            let url = claudeSettingsURLOverride ?? claudeSettingsURL
            let existing = (try? Data(contentsOf: url)) ?? Data("{}".utf8)
            let merged = try ClaudeHookSettingsMerge.enable(settingsJSON: existing, command: command,
                timeoutSeconds: ClaudeAskUserQuestionPayload.commandTimeoutSeconds)
            try writeClaudeSettings(merged, to: url)
            engine.preferences.claudeQuestionHookEnabled = true
            engine.preferences.forwardAgentQuestions = true
            claudeSetupFailure = nil
            store.save(engine.preferences)
            questionRelay.refreshSettings()
            syncQuestionSources()
            delegate?.watchRuntimeDidChange(self)
            return true
        } catch {
            return claudeSetupFailed("Claude Code: couldn't merge ~/.claude/settings.json. Existing hooks were left as they were.")
        }
    }
    func disableClaudeQuestionHook() {
        let url = claudeSettingsURLOverride ?? claudeSettingsURL
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                let existing = try Data(contentsOf: url)
                let stripped = try ClaudeHookSettingsMerge.disable(settingsJSON: existing)
                try writeClaudeSettings(stripped, to: url)
            }
            stopClaudeQuestionHook()
            engine.preferences.claudeQuestionHookEnabled = false
            claudeSetupFailure = nil
            store.save(engine.preferences)
            questionRelay.refreshSettings()
            syncQuestionSources()
            delegate?.watchRuntimeDidChange(self)
        } catch {
            _ = claudeSetupFailed("Claude Code: couldn't update ~/.claude/settings.json. Existing hooks were left as they were.")
        }
    }
    func stopClaudeQuestionHook() {
        claudeQuestionHookSource?.stop()
        claudeQuestionHookSource = nil
    }
    func syncClaudeQuestionHook() {
        let relay = questionRelaySettings()
        let want = !questionSourcesSuspended && !questionSourcesTerminated
            && relay.enabled
            && preferences.claudeQuestionHookEnabled
            && relay.includedKinds.contains(.claudeCode)
            && (relay.telegram?.isComplete == true || relay.discord?.isComplete == true)
        if !want {
            stopClaudeQuestionHook()
            return
        }
        if claudeQuestionHookSource != nil { return }
        let source = ClaudeQuestionHookSource(
            socketURL: claudeHookSocketURLOverride ?? ClaudeAskUserQuestionPayload.defaultSocketURL(),
            uptime: { [weak self] in self?.questionUptime() ?? 0 },
            receive: { [weak self] batch, submit, local in
                self?.questionRelay.receive(batch, submit: submit, returnLocal: local) ?? false
            },
            lost: { [weak self] key in self?.questionRelay.cancel(key: key) })
        do { try source.start(); claudeQuestionHookSource = source }
        catch { claudeSetupFailure = "Claude Code: couldn't listen for the question hook." }
    }
}
