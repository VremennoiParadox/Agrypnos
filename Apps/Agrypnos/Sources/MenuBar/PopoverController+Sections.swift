import AppKit
import QuartzCore

#if canImport(AgrypnosCore)
import AgrypnosCore
#endif

extension PopoverController {
    func applySection(_ section: PopoverSection) {
        sectionMotion += 1
        let token = sectionMotion
        let motion = PopoverSectionResize.make(
            from: currentSection,
            to: section,
            animated: popover.isShown && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            currentHeight: Int((popoverRoot.window?.frame.height ?? popover.contentSize.height).rounded()),
            panelPowerMode: runtime?.preferences.panelPowerMode ?? .default,
            showQuestionNotifications: showQuestionNotifications,
            showsWatchCaption: watchCaptionShown,
            watchCaptionLines: watchCaptionLines,
            expandedHelp: expandedHelp
        )
        if section != .notif { showQuestionNotifications = false }
        currentSection = section
        let layout = PopoverStackLayout.make(
            section: section,
            panelPowerMode: runtime?.preferences.panelPowerMode ?? .default,
            showQuestionNotifications: section == .notif && showQuestionNotifications,
            showsWatchCaption: watchCaptionShown,
            watchCaptionLines: watchCaptionLines,
            expandedHelp: expandedHelp
        )
        let pad = CGFloat(PopoverStackLayout.pad)
        let width = CGFloat(PopoverStackLayout.width)
        let contentW = width - pad * 2
        sectionControl?.selectedSegment = section.rawValue
        sectionControl?.autoresizingMask = []
        sectionControl?.frame = NSRect(
            x: pad,
            y: CGFloat(layout.sectionSwitcher.y),
            width: contentW,
            height: CGFloat(layout.sectionSwitcher.height)
        )
        let preservedOrigin = popoverScroll.contentView.bounds.origin

        // Section switches swap cards now, outside the height ease, so two sections never
        // double-paint and NSAnimationContext cannot interpolate their frames. Within one
        // section (Keep awake on/off) the same cards slide with the ease instead, and the
        // document keeps its taller height until the ease ends so nothing clips.
        let documentHeight = motion.slidesCards
            ? max(popoverDocument.frame.height, CGFloat(motion.documentHeightDuringMotion))
            : CGFloat(motion.documentHeightDuringMotion)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            if !motion.slidesCards {
                self.applyCardSlots(layout, pad: pad, width: contentW)
                self.applyGeneralChrome(layout, pad: pad, contentW: contentW)
            }
            self.popoverDocument.frame.size.height = documentHeight
        }
        applyDocumentScroll(motion.scrollIntent, origin: preservedOrigin)

        let popH = CGFloat(layout.popoverHeight)
        if motion.animatesHeight {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = motion.durationSeconds
                context.allowsImplicitAnimation = motion.allowsImplicitAnimation
                if motion.timing == .easeInEaseOut {
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                }
                if motion.slidesCards {
                    self.applyCardSlots(layout, pad: pad, width: contentW)
                    self.applyGeneralChrome(layout, pad: pad, contentW: contentW)
                }
                // Popover owns the window so the menu-bar edge stays put.
                // One section only — outgoing cards are already hidden.
                // Root tracks the window via autoresizing; do not set the window frame.
                self.popover.contentSize = NSSize(width: width, height: popH)
            }, completionHandler: { [weak self] in
                guard let self, self.sectionMotion == token else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    context.allowsImplicitAnimation = false
                    self.applyCardSlots(layout, pad: pad, width: contentW)
                    self.applyGeneralChrome(layout, pad: pad, contentW: contentW)
                    self.syncPopoverWindowHeight(layout.popoverHeight, width: width)
                    self.popoverDocument.frame.size.height = CGFloat(layout.contentHeight)
                }
                self.applyDocumentScroll(motion.scrollIntent, origin: preservedOrigin)
            })
        } else {
            syncPopoverWindowHeight(layout.popoverHeight, width: width)
            applyDocumentScroll(motion.scrollIntent, origin: preservedOrigin)
        }
    }

    /// Instant size only. Never call this inside the 0.25s height ease —
    /// animating `NSScrollView.frame` desyncs the clip from the document.
    private func syncPopoverWindowHeight(_ height: Int, width: CGFloat) {
        let popH = CGFloat(height)
        popoverRoot.frame.size.height = popH
        popoverScroll.frame = popoverRoot.bounds
        // NSPopover animates contentSize changes while `animates` is on; this one must be instant
        // (Reduce Motion relies on it).
        let animates = popover.animates
        popover.animates = false
        popover.contentSize = NSSize(width: width, height: popH)
        popover.animates = animates
    }

    private func applyDocumentScroll(_ intent: PopoverScrollIntent, origin: NSPoint) {
        guard let document = popoverScroll.documentView else { return }
        switch intent {
        case .resetToTop:
            document.scroll(.zero)
        case .preserve:
            let clipH = popoverScroll.contentView.bounds.height
            let maxY = max(0, document.frame.height - clipH)
            let y = min(max(origin.y, 0), maxY)
            document.scroll(NSPoint(x: 0, y: y))
        }
    }

    private func applyCardSlots(
        _ layout: PopoverStackLayout,
        pad: CGFloat,
        width: CGFloat
    ) {
        PopoverForm.apply(watchCard, slot: layout.watch, pad: pad, width: width)
        PopoverForm.apply(durationCard, slot: layout.duration, pad: pad, width: width)
        PopoverForm.apply(autoArmCard, slot: layout.autoArm, pad: pad, width: width)
        PopoverForm.apply(lastWatchEndCard, slot: layout.lastWatchEnd, pad: pad, width: width)
        PopoverForm.apply(panelPowerCard, slot: layout.panelPower, pad: pad, width: width)
        PopoverForm.apply(hygieneCard, slot: layout.hygiene, pad: pad, width: width)
        floorChrome?.isHidden = !(runtime?.preferences.panelPowerMode.writesBrightnessFloor ?? true)
        PopoverForm.apply(batteryCard, slot: layout.battery, pad: pad, width: width)
        PopoverForm.apply(agentIncludeCard, slot: layout.agentInclude, pad: pad, width: width)
        PopoverForm.apply(settleCard, slot: layout.settle, pad: pad, width: width)
        PopoverForm.apply(terminalBusyCard, slot: layout.terminalBusy, pad: pad, width: width)
        PopoverForm.apply(rampCard, slot: layout.ramp, pad: pad, width: width)
        PopoverForm.apply(thermalCard, slot: layout.thermal, pad: pad, width: width)
        PopoverForm.apply(notifEnableCard, slot: layout.notifEnable, pad: pad, width: width)
        PopoverForm.apply(notifDiscordCard, slot: layout.notifDiscord, pad: pad, width: width)
        PopoverForm.apply(notifTelegramCard, slot: layout.notifTelegram, pad: pad, width: width)
        PopoverForm.apply(questionNotificationsCard, slot: layout.questionNotifications, pad: pad, width: width)
        PopoverForm.apply(questionRelayCard, slot: layout.questionRelay, pad: pad, width: width)
        PopoverForm.apply(openCodePluginCard, slot: layout.pluginConnection, pad: pad, width: width)
        PopoverForm.apply(claudeHookCard, slot: layout.claudeHook, pad: pad, width: width)
        PopoverForm.apply(codexAlertCard, slot: layout.codexAlert, pad: pad, width: width)
        PopoverForm.apply(cursorQuestionNoteCard, slot: layout.cursorQuestionNote, pad: pad, width: width)
        PopoverForm.apply(notifSetupCard, slot: layout.notifSetup, pad: pad, width: width)
        PopoverForm.apply(notifClearCard, slot: layout.notifClear, pad: pad, width: width)
        PopoverForm.apply(loginCard, slot: layout.login, pad: pad, width: width)
    }

    private func applyGeneralChrome(
        _ layout: PopoverStackLayout,
        pad: CGFloat,
        contentW: CGFloat
    ) {
        shortcutLabel.autoresizingMask = []
        recorder.button.autoresizingMask = []
        hotkeyHint.autoresizingMask = []
        quitButton.autoresizingMask = []
        donateButton.autoresizingMask = []
        if let y = layout.shortcutY, let hint = layout.hotkeyHint {
            shortcutLabel.isHidden = false
            shortcutLabel.frame.origin.y = CGFloat(y)
            recorder.button.isHidden = false
            hotkeyButtonY = CGFloat(y)
            layoutHotkeyButton()
            hotkeyHint.isHidden = false
            hotkeyHint.frame = NSRect(
                x: pad,
                y: CGFloat(hint.y),
                width: contentW,
                height: CGFloat(hint.height)
            )
        } else {
            shortcutLabel.isHidden = true
            recorder.button.isHidden = true
            hotkeyHint.isHidden = true
        }

        if let y = layout.quitY {
            quitButton.isHidden = false
            quitButton.frame.origin.y = CGFloat(y)
            donateButton.isHidden = false
            donateButton.frame.origin.y = CGFloat(y)
        } else {
            quitButton.isHidden = true
            donateButton.isHidden = true
        }
    }
}
