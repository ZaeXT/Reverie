import AppKit
import PulseEdgeCore

enum AudioTuningAdjustment {
    case sensitivity(Double)
    case attackMs(Double)
    case releaseMs(Double)
    case reset
}

final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let titleItem: NSMenuItem
    private let toggleItem: NSMenuItem
    private let pulseItem: NSMenuItem?
    private let audioInfoItem: NSMenuItem?
    private let onToggle: () -> Bool
    private let onPulse: (() -> Void)?
    private let onAudioAdjust: ((AudioTuningAdjustment) -> Void)?
    private let onOpenSettings: (() -> Void)?
    private let onOpenVisualSettings: (() -> Void)?
    private let onQuit: () -> Void

    init(
        stage: Int,
        includePulseAction: Bool = false,
        includeAudioTuning: Bool = false,
        includeScreenRecordingSettings: Bool = false,
        onToggle: @escaping () -> Bool,
        onPulse: (() -> Void)? = nil,
        onAudioAdjust: ((AudioTuningAdjustment) -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onOpenVisualSettings: (() -> Void)? = nil,
        onQuit: @escaping () -> Void
    ) {
        self.onToggle = onToggle
        self.onPulse = onPulse
        self.onAudioAdjust = onAudioAdjust
        self.onOpenSettings = onOpenSettings
        self.onOpenVisualSettings = onOpenVisualSettings
        self.onQuit = onQuit
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.titleItem = NSMenuItem(title: "PulseEdge · POC-0\(stage)", action: nil, keyEquivalent: "")
        self.toggleItem = NSMenuItem(title: "Effects: On", action: nil, keyEquivalent: "")
        self.pulseItem = includePulseAction ? NSMenuItem(title: "Trigger Test Pulse", action: nil, keyEquivalent: "") : nil
        self.audioInfoItem = includeAudioTuning ? NSMenuItem(title: "Audio Response", action: nil, keyEquivalent: "") : nil

        super.init()

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "PulseEdge")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "PulseEdge POC-0\(stage) — click to toggle or quit"
        }

        let menu = NSMenu(title: "PulseEdge")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        toggleItem.target = self
        toggleItem.action = #selector(toggleEffects)
        menu.addItem(toggleItem)

        if let pulseItem {
            pulseItem.target = self
            pulseItem.action = #selector(triggerPulse)
            menu.addItem(pulseItem)
        }

        if includeAudioTuning, let audioInfoItem {
            audioInfoItem.isEnabled = false
            audioInfoItem.title = "Sens 1.00 · Atk 30 ms · Rel 220 ms"
            let audioMenu = NSMenu(title: "Audio Response")
            audioMenu.addItem(audioInfoItem)
            audioMenu.addItem(.separator())
            addAudioItem("Sensitivity +0.10", tag: 1, to: audioMenu)
            addAudioItem("Sensitivity −0.10", tag: 2, to: audioMenu)
            audioMenu.addItem(.separator())
            addAudioItem("Attack +5 ms", tag: 3, to: audioMenu)
            addAudioItem("Attack −5 ms", tag: 4, to: audioMenu)
            audioMenu.addItem(.separator())
            addAudioItem("Release +20 ms", tag: 5, to: audioMenu)
            addAudioItem("Release −20 ms", tag: 6, to: audioMenu)
            audioMenu.addItem(.separator())
            addAudioItem("Reset Audio Tuning", tag: 7, to: audioMenu)
            let audioParent = NSMenuItem(title: "Audio Response", action: nil, keyEquivalent: "")
            audioParent.submenu = audioMenu
            menu.addItem(audioParent)
        }

        if includeScreenRecordingSettings {
            let settingsItem = NSMenuItem(title: "Open Screen Recording Settings…", action: #selector(openSettings), keyEquivalent: "")
            settingsItem.target = self
            menu.addItem(settingsItem)
        }

        if onOpenVisualSettings != nil {
            let visualSettingsItem = NSMenuItem(title: "Open Visual Settings…", action: #selector(openVisualSettings), keyEquivalent: ",")
            visualSettingsItem.keyEquivalentModifierMask = [.command]
            visualSettingsItem.target = self
            menu.addItem(visualSettingsItem)
        }

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit PulseEdge", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        quitItem.keyEquivalentModifierMask = [.command]
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func addAudioItem(_ title: String, tag: Int, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: #selector(adjustAudio(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        menu.addItem(item)
    }

    func updateEffectsEnabled(_ enabled: Bool) {
        toggleItem.title = enabled ? "Effects: On" : "Effects: Off"
    }

    func updateAudioTuning(_ tuning: AudioResponseTuning) {
        audioInfoItem?.title = String(
            format: "Sens %.2f · Atk %.0f ms · Rel %.0f ms",
            tuning.sensitivity,
            tuning.attackMs,
            tuning.releaseMs
        )
    }

    func remove() {
        statusItem.menu = nil
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    @objc private func toggleEffects() {
        let enabled = onToggle()
        updateEffectsEnabled(enabled)
    }

    @objc private func triggerPulse() {
        onPulse?()
    }

    @objc private func adjustAudio(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: onAudioAdjust?(.sensitivity(0.10))
        case 2: onAudioAdjust?(.sensitivity(-0.10))
        case 3: onAudioAdjust?(.attackMs(5))
        case 4: onAudioAdjust?(.attackMs(-5))
        case 5: onAudioAdjust?(.releaseMs(20))
        case 6: onAudioAdjust?(.releaseMs(-20))
        case 7: onAudioAdjust?(.reset)
        default: break
        }
    }

    @objc private func openSettings() {
        onOpenSettings?()
    }

    @objc private func openVisualSettings() {
        onOpenVisualSettings?()
    }

    func updateStatusTitle(_ title: String) {
        titleItem.title = title
    }

    @objc private func quit() {
        onQuit()
    }
}
