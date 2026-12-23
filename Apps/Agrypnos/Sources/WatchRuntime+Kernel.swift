import AppKit
import Foundation

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

extension WatchRuntime {
    @discardableResult
    func armKernel(allowInstall: Bool = true, grantMissingNote: String = AgrypnosCopy.grantMissing) -> Bool {
        let heldBefore = readKernel() == .held
        var result = setKernel(true)
        if result == .grantMissing, allowInstall, !installingGrant {
            installingGrant = true
            defer { installingGrant = false }
            if installGrant() {
                result = setKernel(true)
            }
        }
        armNeedsGrant = result == .grantMissing
        guard result == .ok, readKernel() == .held else {
            // `.failed` can be a timeout after pmset already applied it. A hold from before stays.
            if result == .ok || (result != .grantMissing && !heldBefore) {
                _ = setKernel(false)
            }
            if case .failed(let message) = result {
                notify("Couldn't turn Keep awake on. \(message)")
            } else if result == .grantMissing {
                notify(grantMissingNote)
            } else {
                notify("pmset ran but the wake hold did not read back as on.")
            }
            WatchDiagnostics.event("kernel arm failed")
            return false
        }
        WatchDiagnostics.event("kernel arm readback held=true")
        store.wakeHoldOwned = true
        return true
    }

    /// Reassert only a hold pmset shows as gone. An unreadable pmset (timeout, odd output) is not a
    /// cleared hold: rewriting it could fail the readback and drop a hold that was still on.
    func reassertWakeHold() -> Bool {
        guard readKernel() == .clear else { return true }
        return armKernel(allowInstall: false)
    }

    @discardableResult
    func disarmKernel() -> Bool {
        _ = setKernel(false)
        let state = readKernel()
        WatchDiagnostics.event("kernel disarm readback=\(state)")
        if state == .clear { failedClearReason = nil; store.wakeHoldOwned = false }
        return state == .clear
    }

    /// Quit must clear actual kernel-held SleepDisabled even if the engine already disengaged for POST.
    func prepareForTermination() {
        questionSourcesTerminated = true
        stopQuestionSources()
        guard ownsWakeHold else { return }
        clearQuestionWatch()
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        stopObservingMacSleepWake()
        inboundPoller.stop()
        discordGateway.stop()
        let kernelHeld = readKernel()
        let plan = idleOutbound.terminatePlan(
            engineEngaged: engine.engaged,
            // `pmset -g` has no SleepDisabled line until it is first set: unknown is only ours if we set it.
            kernelSleepDisabled: kernelHeld == .held || (kernelHeld == .unknown && store.wakeHoldOwned)
        )
        let userOffWillSleep = userOffSleepDecided
        idlePostTask?.cancel()
        idlePostTask = nil
        idleOutbound.cancelInFlight()
        guard plan.cleanupRequired else { return }
        var cleared = true
        if plan.clearKernel {
            cleared = disarmKernel()
            if let message = KernelQuitPolicy.leftoverNotify(kernelCleared: cleared) {
                notify(message)
            }
        }
        if engine.engaged {
            let confirmed = !systemPoweringOff && cleared
                && engine.userOffLidCloseConfirmed(rawClosed: readLid() == true)
            let commands = engine.userSetEngaged(false, now: Date(), lidClosed: confirmed)
            // Nothing runs at wake after a quit: put the panel and keyboard back before sleeping.
            if commands.contains(.requestSleep) { restoreHygiene() }
            let result = apply(commands)
            store.save(engine.preferences)
            if result.sleepnow != nil {
                userOffSleepDecided = false
                return
            }
        }
        if userOffWillSleep, cleared, !systemPoweringOff,
           engine.userOffLidCloseConfirmed(rawClosed: readLid() == true) {
            userOffSleepDecided = false
            restoreHygiene()
            _ = apply([.requestSleep])
            return
        }
        userOffSleepDecided = false
        if KernelQuitPolicy.shouldRestoreHygiene(kernelCleared: cleared) {
            restoreHygiene()
        } else {
            dropSavedHygieneWithoutWrite()
        }
    }

    func reconcileKernel(preferClearLeftover: Bool) {
        let kernel = readKernel()
        guard !engine.engaged else { return }
        // A reboot or the crash helper already cleared it.
        if kernel == .clear { store.wakeHoldOwned = false; return }
        // Human decision 2026-12-10: a hold Agrypnos didn't set is not a leftover to clear or adopt.
        guard store.wakeHoldOwned else { return }
        if kernel == .unknown {
            if preferClearLeftover {
                _ = setKernel(false)
            }
            return
        }
        guard kernel == .held else { return }
        if preferClearLeftover {
            _ = setKernel(false)
        }
        let after = readKernel()
        if after == .clear { store.wakeHoldOwned = false }
        if after == .held {
            let rawClosed = readLid() == true
            if LidCloseConfirm.shouldCaptureBeforeClosedHygiene(rawClosed: rawClosed) {
                recaptureOpenLidHygiene()
            }
            apply(engine.adoptLeftoverKernel(now: Date(), lidClosed: false))
            apply(engine.observeLid(closed: rawClosed, now: Date()))
            if LidCloseConfirm.shouldRecaptureOpenBrightness(
                rawClosed: rawClosed,
                confirmedClosed: engine.lidClosed
            ) {
                recaptureOpenLidHygiene()
            }
            startLidPulse()
            syncDeadlineTimer()
            notify(AgrypnosCopy.leftoverNotify(for: engine.preferences.panelPowerMode))
        }
    }

    func observeMacSleepWake() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            center.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                // On this queue, before the block returns. A later Task lets the in-flight poll ack live.
                MainActor.assumeIsolated {
                    self?.noteMacWillSleep()
                }
            }
        )
        workspaceObservers.append(
            center.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.noteMacDidWake() }
            }
        )
    }

    func stopObservingMacSleepWake() {
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            center.removeObserver(observer)
        }
        workspaceObservers = []
    }
}
