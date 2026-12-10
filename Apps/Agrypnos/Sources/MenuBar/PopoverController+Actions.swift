import AppKit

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

    @objc func batteryChanged(_ sender: NSSlider) {
        stopRecordingIfNeeded()
        runtime?.setBatteryFloor(Int(sender.doubleValue.rounded()))
        batteryValue?.stringValue = "\(Int(sender.doubleValue.rounded()))%"
    }

    @objc func floorPercentChanged(_ sender: NSSlider) {
        stopRecordingIfNeeded()
        let percent = Int(sender.doubleValue.rounded())
        runtime?.setBrightnessFloorPercent(percent)
        floorPercentValue?.stringValue = "\(percent)%"
    }

    @objc func settleChanged(_ sender: NSSlider) {
        stopRecordingIfNeeded()
        let seconds = AgentSettleGraceChrome.seconds(sliderValue: sender.doubleValue)
        runtime?.setAgentSettleGrace(seconds)
        settleValue?.stringValue = AgentSettleGraceChrome.valueLabel(seconds: seconds)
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
        sender.state = LaunchAtLoginController.isEnabled ? .on : .off
    }

    @objc func quitApp() {
        if runtime?.engaged == true {
            runtime?.setEngaged(false)
        }
        NSApp.terminate(nil)
    }
}
