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
    func enableClaudeQuestionHook() async -> Bool {
        if let reason = claudeSetupPrerequisite { return claudeSetupFailed(reason) }
        do {
            guard let command = HookInstall.command(flag: ClaudeAskUserQuestionPayload.flag) else {
                return claudeSetupFailed("Claude Code: " + HookInstall.moveFirst)
            }
            let url = claudeSettingsURLOverride ?? claudeSettingsURL
            let existing = (try? Data(contentsOf: url)) ?? Data("{}".utf8)
            let merged = try ClaudeHookSettingsMerge.enable(settingsJSON: existing, command: command,
                timeoutSeconds: ClaudeAskUserQuestionPayload.commandTimeoutSeconds)
            try HookInstall.write(merged, to: url)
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
    /// A moved or updated app leaves the saved hook path stale. Rewrite it only when it differs.
    func refreshClaudeHookPath() {
        let url = claudeSettingsURLOverride ?? claudeSettingsURL
        guard preferences.claudeQuestionHookEnabled,
              let command = HookInstall.command(flag: ClaudeAskUserQuestionPayload.flag),
              let data = try? Data(contentsOf: url),
              let saved = ClaudeHookSettingsMerge.installedCommand(settingsJSON: data), saved != command,
              let merged = try? ClaudeHookSettingsMerge.enable(settingsJSON: data, command: command,
                  timeoutSeconds: ClaudeAskUserQuestionPayload.commandTimeoutSeconds) else { return }
        try? HookInstall.write(merged, to: url)
    }
    func disableClaudeQuestionHook() {
        let url = claudeSettingsURLOverride ?? claudeSettingsURL
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                let existing = try Data(contentsOf: url)
                let stripped = try ClaudeHookSettingsMerge.disable(settingsJSON: existing)
                try HookInstall.write(stripped, to: url)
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
            lost: { [weak self] key in self?.questionRelay.cancel(key: key) },
            unforwardable: { [weak self] in self?.noticeUnforwardableQuestion(from: .claudeCode) })
        do { try source.start(); claudeQuestionHookSource = source }
        catch { claudeSetupFailure = "Claude Code: couldn't listen for the question hook." }
    }
}
