import AppKit
import ServiceManagement

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

/// Popover control actions: each one hands the new value to the runtime.
extension PopoverController {
    @objc func keyboardToggled(_ sender: NSSwitch) {
        stopRecordingIfNeeded()
        runtime?.setHygiene(keyboard: sender.state == .on)
    }

    @objc func floorToggled(_ sender: NSSwitch) {
        stopRecordingIfNeeded()
        runtime?.setHygiene(floor: sender.state == .on)
    }

    /// While a slider is dragged, show the value but don't act on it: a battery threshold dragged past
    /// the current charge would turn Keep awake off mid-drag. The value applies on release (or a key press).
    private var sliderDragging: Bool { NSApp.currentEvent?.type == .leftMouseDragged }

    @objc func batteryChanged(_ sender: NSSlider) {
        stopRecordingIfNeeded()
        batteryValue?.stringValue = "\(Int(sender.doubleValue.rounded()))%"
        guard !sliderDragging else { return }
        runtime?.setBatteryFloor(Int(sender.doubleValue.rounded()))
    }

    @objc func floorPercentChanged(_ sender: NSSlider) {
        stopRecordingIfNeeded()
        let percent = Int(sender.doubleValue.rounded())
        floorPercentValue?.stringValue = "\(percent)%"
        guard !sliderDragging else { return }
        runtime?.setBrightnessFloorPercent(percent)
    }

    @objc func settleChanged(_ sender: NSSlider) {
        stopRecordingIfNeeded()
        let seconds = AgentSettleGraceChrome.seconds(sliderValue: sender.doubleValue)
        settleValue?.stringValue = AgentSettleGraceChrome.valueLabel(seconds: seconds)
        guard !sliderDragging else { return }
        runtime?.setAgentSettleGrace(seconds)
    }

    @objc func rampChanged(_ sender: NSSegmentedControl) {
        stopRecordingIfNeeded()
        guard let seconds = LidOpenRampChrome.seconds(selectingSegment: sender.selectedSegment) else {
            refresh()
            return
        }
        runtime?.setLidOpenRampSeconds(seconds)
        refresh()
    }

    @objc func panelPowerChanged(_ sender: NSSegmentedControl) {
        stopRecordingIfNeeded()
        guard let mode = PanelPowerChrome.mode(selectingSegment: sender.selectedSegment) else {
            refresh()
            return
        }
        runtime?.setPanelPowerMode(mode)
        if currentSection == .power {
            applySection(.power)
        }
        refresh()
    }

    @objc func thermalToggled(_ sender: NSSwitch) {
        stopRecordingIfNeeded()
        runtime?.setThermalAutoOff(sender.state == .on)
        refresh()
    }

    @objc func includeToggled(_ sender: NSSwitch) {
        stopRecordingIfNeeded()
        guard let runtime,
              let index = includeSwitches.firstIndex(where: { $0 === sender }),
              AgentKind.allCases.indices.contains(index)
        else {
            refresh()
            return
        }
        let kind = AgentKind.allCases[index]
        guard let next = AgentIncludeChrome.toggling(kind, in: runtime.preferences.includedAgentKinds) else {
            sender.state = .on
            refresh()
            return
        }
        runtime.setIncludedAgentKinds(next)
        refresh()
    }

    @objc func terminalBusyToggled(_ sender: NSSwitch) {
        stopRecordingIfNeeded()
        runtime?.setCountTerminalSessionsAsBusy(sender.state == .on)
        refresh()
    }

    @objc func loginToggled(_ sender: NSSwitch) {
        stopRecordingIfNeeded()
        do {
            try LaunchAtLoginController.setEnabled(sender.state == .on)
        } catch {
            UserNotify.post("Couldn't update Launch at login.")
        }
        if sender.state == .on, LaunchAtLoginController.needsApproval {
            // Turned off once in Login Items: macOS wants the switch flipped there, not here.
            UserNotify.post("Turn Agrypnos on in System Settings › General › Login Items to finish.")
            SMAppService.openSystemSettingsLoginItems()
        }
        sender.state = LaunchAtLoginController.isEnabled ? .on : .off
    }

    @objc func quitApp() {
        if runtime?.engaged == true {
            runtime?.setEngaged(false)
        }
        NSApp.terminate(nil)
    }
}
