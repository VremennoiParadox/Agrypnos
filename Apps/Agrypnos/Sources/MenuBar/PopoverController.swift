import AppKit

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

enum PopoverMetrics {
    static var width: CGFloat { CGFloat(PopoverStackLayout.width) }
    static var pad: CGFloat { CGFloat(PopoverStackLayout.pad) }
    static var inset: CGFloat { CGFloat(PopoverStackLayout.inset) }
    static var captionHeight: CGFloat { CGFloat(PopoverCopyLayout.captionHeightPoints) }
    static var durationHintHeight: CGFloat { CGFloat(PopoverCopyLayout.durationHintHeightPoints) }
}

@MainActor
final class PopoverController: NSObject, NSTextFieldDelegate, NSPopoverDelegate {
    let popover = NSPopover()
    weak var runtime: WatchRuntime?
    private var clickMonitor: Any?

    var watchSwitch: NSSwitch!
    var caption: NSTextField!
    var mainCard: CardView!
    var headerMark: NSImageView!
    var sectionControl: NSSegmentedControl!
    var durationControl: NSSegmentedControl!
    var applyingDurationChrome = false
    /// The user typed in the minutes field since it was last filled in. Only typed digits ever commit.
    var minutesTyped = false
    /// Secret rows the user typed in since they were loaded. Only those may be cleared by emptying them.
    var editedSecretRows = Set<ObjectIdentifier>()
    var minutesField: NSTextField!
    var durationHint: NSTextField!
    var countdownLabel: NSTextField!
    var countdownTimer: Timer?
    var keyboardSwitch: NSSwitch!
    var floorChrome: NSView!
    var floorSwitch: NSSwitch!
    var floorPercentSlider: NSSlider!
    var floorPercentValue: NSTextField!
    var batterySlider: NSSlider!
    var batteryValue: NSTextField!
    var settleSlider: NSSlider!
    var settleValue: NSTextField!
    var includeSwitches: [NSSwitch] = []
    var terminalBusySwitch: NSSwitch!
    var autoArmSwitch: NSSwitch!
    var rampControl: NSSegmentedControl!
    var thermalSwitch: NSSwitch!
    var notifSwitch: NSSwitch!
    var telegramInboundSwitch: NSSwitch!
    var discordInboundSwitch: NSSwitch!
    var discordInboundTokenSecrets: SecretRevealRow!
    var discordInboundChannelSecrets: SecretRevealRow!
    var discordUserSecrets: SecretRevealRow!
    var telegramTokenSecrets: SecretRevealRow!
    var telegramChatSecrets: SecretRevealRow!
    var telegramUserSecrets: SecretRevealRow!
    var loginSwitch: NSSwitch!
    var hotkeyHint: NSTextField!
    let recorder = HotkeyRecorderControl()
    var hotkeyButtonY: CGFloat = 0
    var contentWidth: CGFloat = 0
    var popoverScroll: NSScrollView!
    var popoverRoot: NSView!
    var popoverDocument: NSView!
    var watchCard: CardView!
    var durationCard: CardView!
    var autoArmCard: CardView!
    var lastWatchEndCard: CardView!
    var lastWatchEndLabel: NSTextField!
    var panelPowerCard: CardView!
    var panelPowerControl: NSSegmentedControl!
    var panelPowerCaption: NSTextField!
    var panelPowerHelp: NSTextField!
    var hygieneCard: CardView!
    var batteryCard: CardView!
    var agentIncludeCard: CardView!
    var settleCard: CardView!
    var terminalBusyCard: CardView!
    var rampCard: CardView!
    var thermalCard: CardView!
    var notifEnableCard: CardView!
    var notifDiscordCard: CardView!
    var notifTelegramCard: CardView!
    var questionRelayCard: CardView!
    var openCodePluginCard: CardView!
    var openCodeEnableButton: NSButton!
    var openCodeDisableButton: NSButton!
    var openCodeRemoveButton: NSButton!
    var claudeHookCard: CardView!
    var claudeEnableButton: NSButton!
    var claudeDisableButton: NSButton!
    var claudeHookStatus: NSTextField!
    var codexAlertCard: CardView!
    var codexEnableButton: NSButton!
    var codexDisableButton: NSButton!
    var codexAlertStatus: NSTextField!
    var cursorQuestionNoteCard: CardView!
    var showQuestionNotifications = false
    var questionNotificationsCard: CardView!
    var questionNotificationsButton: NSButton!
    var questionNotificationsBeta: NSTextField!
    var forwardQuestionsSwitch: NSSwitch!
    var questionConnectionStatus: NSTextField!
    var notifSetupCard: CardView!
    var notifClearCard: CardView!
    var notifClearButton: NSButton!
    lazy var botGuide = BotGuideWindow(family: .bots)
    lazy var toolGuide = BotGuideWindow(family: .tools)
    var loginCard: CardView!
    var shortcutLabel: NSTextField!
    var quitButton: NSButton!
    var donateButton: NSButton!
    var currentSection: PopoverSection = .default
    var sectionMotion = 0
    var watchCaptionShown = false
    var watchCaptionLines = PopoverCopyLayout.captionMaxLines
    /// True while `open` paints the popover before it is shown.
    private var opening = false
    var expandedHelp = PopoverController.loadExpandedHelp()
    var helpViews: [PopoverCard: (label: NSTextField, chevron: NSButton)] = [:]

    init(runtime: WatchRuntime) {
        self.runtime = runtime
        super.init()
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self
        // Switching apps by keyboard (⌘Tab, Spotlight) sends no click to the monitor below.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.popover.isShown == true { self?.close() } }
        }
        let layout = PopoverStackLayout.make()
        popover.contentSize = NSSize(
            width: CGFloat(PopoverStackLayout.width),
            height: CGFloat(layout.popoverHeight)
        )
        recorder.onChord = { [weak self] chord in
            self?.runtime?.setHotkey(chord)
            self?.refresh()
        }
        recorder.onSessionChanged = { [weak self] in
            guard let self else { return }
            if self.recorder.isRecording {
                self.minutesField?.window?.makeFirstResponder(nil)
                self.runtime?.prepareHotkeyRemap()
            } else {
                self.runtime?.restoreSuspendedHotkey()
            }
            self.refresh()
        }
        popover.contentViewController = makeController()
        for help in expandedHelp { applyHelpText(help) }
    }

    func toggle(relativeTo button: NSView) {
        if popover.isShown {
            close()
        } else {
            open(relativeTo: button)
        }
    }

    func refresh() {
        // Closed: nothing to paint. `open` refreshes before it shows.
        guard let runtime, popover.isShown || opening else { return }
        let on = runtime.engaged
        watchSwitch?.state = on ? .on : .off
        mainCard?.active = on
        headerMark?.contentTintColor = on ? AgrypnosPalette.armed(runtime.preferences.duration) : .labelColor
        let watchCaption = AgrypnosCopy.watchCaption(
            engaged: on,
            leftover: runtime.adoptedLeftover,
            floor: runtime.preferences.batteryFloorPercent,
            lidClosed: runtime.engine.lidClosed,
            panelPowerMode: runtime.preferences.panelPowerMode,
            autoArmed: runtime.engine.autoArmed,
            keyboardOff: runtime.preferences.keyboardBacklightOff,
            brightnessFloor: runtime.preferences.applyBrightnessFloor
        )
        caption?.stringValue = watchCaption
        let showWatchCaption = !watchCaption.isEmpty
        let captionLines = measuredCaptionLines()
        let captionChanged = caption != nil && (showWatchCaption != watchCaptionShown
            || (showWatchCaption && captionLines != watchCaptionLines))
        if !captionChanged { caption?.isHidden = !showWatchCaption }
        lastWatchEndLabel?.stringValue = AgrypnosCopy.lastWatchEndCaption(
            event: runtime.preferences.lastWatchEnd, now: Date()
        )
        applyDuration(
            DurationPickerChrome.make(
                duration: runtime.preferences.duration,
                minutesDraft: DurationPickerChrome.minutesDraft(
                    isEditing: minutesField?.currentEditor() != nil,
                    fieldText: minutesField?.stringValue ?? "",
                    editorText: minutesField?.currentEditor()?.string
                )
            )
        )
        refreshCountdown()
        refreshAutoArm(runtime)
        keyboardSwitch?.state = runtime.preferences.keyboardBacklightOff ? .on : .off
        floorSwitch?.state = runtime.preferences.applyBrightnessFloor ? .on : .off
        let floorRange = UserPreferences.brightnessFloorPercentRange
        floorPercentSlider?.minValue = Double(floorRange.lowerBound)
        floorPercentSlider?.maxValue = Double(floorRange.upperBound)
        floorPercentSlider?.doubleValue = Double(runtime.preferences.brightnessFloorPercent)
        floorPercentValue?.stringValue = "\(runtime.preferences.brightnessFloorPercent)%"
        let settleRange = UserPreferences.agentSettleGraceRange
        settleSlider?.minValue = Double(settleRange.lowerBound)
        settleSlider?.maxValue = Double(settleRange.upperBound)
        settleSlider?.doubleValue = runtime.preferences.agentSettleGrace
        settleValue?.stringValue = AgentSettleGraceChrome.valueLabel(
            seconds: runtime.preferences.agentSettleGrace
        )
        for (toggle, kind) in zip(includeSwitches, AgentKind.allCases) {
            toggle.state = runtime.preferences.includedAgentKinds.contains(kind) ? .on : .off
        }
        terminalBusySwitch?.state = runtime.preferences.countTerminalSessionsAsBusy ? .on : .off
        rampControl?.selectedSegment = LidOpenRampChrome.selectedSegment(
            seconds: runtime.preferences.lidOpenRampSeconds
        )
        let panelMode = runtime.preferences.panelPowerMode
        panelPowerControl?.selectedSegment = PanelPowerChrome.selectedSegment(mode: panelMode)
        panelPowerCaption?.stringValue = PanelPowerChrome.caption(panelMode)
        panelPowerHelp?.stringValue = PanelPowerChrome.help(panelMode)
        panelPowerHelp?.isHidden = true
        panelPowerControl?.setAccessibilityHelp(PanelPowerChrome.caption(panelMode))
        thermalSwitch?.state = runtime.preferences.thermalAutoOff ? .on : .off
        refreshNotifChrome(runtime: runtime)
        let batteryRange = UserPreferences.batteryFloorRange
        batterySlider?.minValue = Double(batteryRange.lowerBound)
        batterySlider?.maxValue = Double(batteryRange.upperBound)
        batterySlider?.doubleValue = Double(runtime.preferences.batteryFloorPercent)
        batteryValue?.stringValue = "\(runtime.preferences.batteryFloorPercent)%"
        loginSwitch?.state = LaunchAtLoginController.isEnabled ? .on : .off
        let hotkey = HotkeyRecorderChrome.make(
            liveChord: runtime.preferences.hotkey,
            registered: runtime.hotkeyRegistered,
            isRecording: recorder.isRecording,
            failedAttempt: runtime.lastFailedHotkey
        )
        recorder.apply(title: hotkey.buttonTitle)
        layoutHotkeyButton()
        hotkeyHint?.stringValue = hotkey.hint
        let bindFailed = !hotkey.isRecording && (runtime.lastFailedHotkey != nil || !runtime.hotkeyRegistered)
        hotkeyHint?.textColor = bindFailed ? .labelColor : .tertiaryLabelColor
        // Resize last, once nothing else in this pass can hold up the 0.25s ease.
        if captionChanged {
            let fade = showWatchCaption != watchCaptionShown
            watchCaptionShown = showWatchCaption
            watchCaptionLines = captionLines
            if fade { fadeWatchCaption(in: showWatchCaption) }
            applySection(currentSection)
        }
    }

    /// Lines the caption really wraps to, so the Watch card holds no blank band under it.
    private func measuredCaptionLines() -> Int {
        guard let caption, let cell = caption.cell else { return PopoverCopyLayout.captionMaxLines }
        let bounds = NSRect(x: 0, y: 0, width: caption.frame.width, height: .greatestFiniteMagnitude)
        return Int((cell.cellSize(forBounds: bounds).height / CGFloat(PopoverCopyLayout.lineHeightPoints)).rounded(.up))
    }

    /// The Watch card clips, so the caption opens and closes with it; the fade keeps it soft.
    private func fadeWatchCaption(in show: Bool) {
        guard let caption else { return }
        let animated = popover.isShown && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animated else {
            caption.alphaValue = 1
            caption.isHidden = !show
            return
        }
        if show, caption.isHidden {
            caption.alphaValue = 0
            caption.isHidden = false
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = show ? PopoverSectionResize.standardDurationSeconds : 0.12
            caption.animator().alphaValue = show ? 1 : 0
        }, completionHandler: { [weak self] in
            guard let self, !self.watchCaptionShown else { return }
            caption.isHidden = true
            caption.alphaValue = 1
        })
    }

    func open(relativeTo button: NSView) {
        opening = true
        defer { opening = false }
        showQuestionNotifications = false
        applySection(.watch)
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        countdownTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshCountdown() }
        }
        countdownTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        let window = popover.contentViewController?.view.window
        window?.makeKey()
        // Watch's Minutes field is the first NSTextField; AppKit focuses it on
        // makeKey and that used to look like a custom-duration change.
        window?.makeFirstResponder(nil)
        refresh()
        popoverScroll?.documentView?.scroll(.zero)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.close()
        }
    }

    func close() {
        finishClose()
        popover.performClose(nil)
    }

    /// AppKit can close the popover itself (a display change). Run the same cleanup then.
    func popoverDidClose(_ notification: Notification) {
        finishClose()
    }

    /// Safe to run twice: each step does nothing the second time.
    private func finishClose() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        commitMinutesIfChanged(onLeaveWatch: true)
        if currentSection == .notif {
            commitNotifFields()
        }
        recorder.stop()
        runtime?.restoreSuspendedHotkey()
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }

    func applyDuration(_ chrome: DurationPickerChrome) {
        guard let durationControl else { return }
        applyingDurationChrome = true
        defer { applyingDurationChrome = false }
        for (index, title) in chrome.segmentTitles.enumerated() where index < durationControl.segmentCount {
            durationControl.setLabel(title, forSegment: index)
        }
        let selected = DurationPickerChrome.segmentSelection(
            selectedSegment: chrome.selectedSegment,
            count: durationControl.segmentCount
        )
        for (index, on) in selected.enumerated() {
            durationControl.setSelected(on, forSegment: index)
        }
        if chrome.selectedSegment >= 0 || minutesField?.currentEditor() == nil {
            minutesField?.stringValue = chrome.minutesText
        }
        minutesField?.placeholderString = chrome.selectedSegment >= 0
            ? ""
            : AgrypnosCopy.minutesPlaceholder
    }

    func layoutHotkeyButton() {
        let pad = PopoverMetrics.pad
        recorder.button.sizeToFit()
        let width = min(max(recorder.button.frame.width + 12, 96), contentWidth - 100)
        recorder.button.frame = NSRect(
            x: pad + contentWidth - width,
            y: hotkeyButtonY,
            width: width,
            height: 24
        )
    }

    func refreshCountdown() {
        guard let runtime else { return }
        let hint = hintCopy(for: runtime)
        durationHint?.stringValue = hint
        // VoiceOver reads the full hint even while the card shows only its short line.
        durationControl?.setAccessibilityHelp(AgrypnosCopy.durationHint(
            option: runtime.preferences.duration, engaged: runtime.engaged, remainingSeconds: nil,
            thermalAutoOff: runtime.preferences.thermalAutoOff))
        let lines = PopoverHelp.lines(hint)
        durationHint?.frame.size.height = CGFloat(lines * PopoverCopyLayout.lineHeightPoints)
        if let durationHint, let countdownLabel {
            countdownLabel.frame.origin.y = durationHint.frame.maxY + 4
        }
        let remaining = runtime.engine.statusItemRemainingSeconds(now: Date())
            ?? (runtime.engine.holdingForIdlePost ? 0 : nil)
        let text = AgrypnosCopy.durationCountdown(option: runtime.preferences.duration,
                                                  engaged: runtime.engaged, remainingSeconds: remaining)
        countdownLabel?.stringValue = text ?? ""
        countdownLabel?.isHidden = text == nil
    }

    private func hintCopy(for runtime: WatchRuntime) -> String {
        guard expandedHelp.contains(.duration) else { return PopoverHelp.durationShort(runtime.preferences.duration) }
        return AgrypnosCopy.durationHint(
            option: runtime.preferences.duration,
            engaged: runtime.engaged,
            remainingSeconds: runtime.engine.statusItemRemainingSeconds(now: Date()),
            thermalAutoOff: runtime.preferences.thermalAutoOff
        )
    }

    func stopRecordingIfNeeded() {
        if recorder.isRecording {
            recorder.stop()
            runtime?.restoreSuspendedHotkey()
        }
    }

    private func commitMinutesIfChanged(onLeaveWatch: Bool = false) {
        guard let runtime else { return }
        let typed = minutesTyped
        minutesTyped = false
        guard let minutes = DurationPickerChrome.parseMinutes(minutesField?.stringValue ?? "") else { return }
        // Digits typed just now count; leftover digits never turn a preset into a custom duration.
        let should = onLeaveWatch && !typed
            ? DurationPickerChrome.shouldCommitOnLeaveWatch(
                minutes: minutes,
                current: runtime.preferences.duration
            )
            : DurationPickerChrome.shouldCommit(minutes: minutes, current: runtime.preferences.duration)
        guard should else { return }
        runtime.setCustomMinutes(minutes)
    }

    @objc func sectionChanged(_ sender: NSSegmentedControl) {
        guard let section = PopoverSection(rawValue: sender.selectedSegment) else {
            sender.selectedSegment = currentSection.rawValue
            return
        }
        if currentSection == .watch, section != .watch {
            commitMinutesIfChanged(onLeaveWatch: true)
        }
        if currentSection == .notif, section != .notif {
            commitNotifFields()
        }
        stopRecordingIfNeeded()
        applySection(section)
        if section == .notif {
            loadNotifSecretFields()
        }
        refresh()
    }

    @objc func watchToggled(_ sender: NSSwitch) {
        stopRecordingIfNeeded()
        // Typed minutes then Keep awake: arm with those minutes, not the How long shown before typing.
        if sender.state == .on, minutesTyped { commitMinutesIfChanged() }
        runtime?.setEngaged(sender.state == .on)
        refresh()
    }

    @objc func durationChanged(_ sender: NSSegmentedControl) {
        guard !applyingDurationChrome else { return }
        stopRecordingIfNeeded()
        let on = (0..<sender.segmentCount).filter { sender.isSelected(forSegment: $0) }
        let previous = DurationPickerChrome.make(
            duration: runtime?.preferences.duration ?? .indefinite
        ).selectedSegment
        guard let index = DurationPickerChrome.exclusiveSelectedIndex(nowOn: on, previous: previous),
              let option = DurationPickerChrome.duration(selectingSegment: index)
        else {
            refresh()
            return
        }
        minutesTyped = false  // the preset wins over digits typed before it
        minutesField?.window?.makeFirstResponder(nil)
        minutesField?.stringValue = ""
        runtime?.setDuration(option)
        refresh()
    }

    @objc func minutesCommitted(_ sender: NSTextField) {
        stopRecordingIfNeeded()
        commitMinutesIfChanged()
        refresh()
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        stopRecordingIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        (obj.object as? NSView)?.window?.makeKey()
        if obj.object as? NSTextField === minutesField {
            refresh()
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        guard field === minutesField else {
            editedSecretRows.insert(ObjectIdentifier(field.superview ?? field))
            return
        }
        minutesTyped = true
        refresh()
    }

    /// Tab or a click elsewhere keeps what was typed, like Return. Untouched digits stay uncommitted.
    func controlTextDidEndEditing(_ obj: Notification) {
        guard obj.object as? NSTextField === minutesField, minutesTyped else { return }
        commitMinutesIfChanged()
        refresh()
    }

    func control(_ control: NSControl, textShouldEndEditing fieldEditor: NSText) -> Bool {
        if let field = control as? NSTextField {
            field.stringValue = fieldEditor.string
        }
        return true
    }
}
