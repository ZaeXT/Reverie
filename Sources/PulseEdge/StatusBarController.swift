import AppKit

/// Used by `--tuning-probe` to exercise the same runtime audio-tuning path as
/// manual editing in Settings → 音频响应.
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
    private let onToggle: () -> Bool
    private let onPulse: (() -> Void)?
    private let onOpenSettings: (() -> Void)?
    private let onOpenSettingsWindow: (() -> Void)?
    private let onQuit: () -> Void

    init(
        stage: Int,
        includePulseAction: Bool = false,
        includeScreenRecordingSettings: Bool = false,
        onToggle: @escaping () -> Bool,
        onPulse: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onOpenSettingsWindow: (() -> Void)? = nil,
        onQuit: @escaping () -> Void
    ) {
        self.onToggle = onToggle
        self.onPulse = onPulse
        self.onOpenSettings = onOpenSettings
        self.onOpenSettingsWindow = onOpenSettingsWindow
        self.onQuit = onQuit
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.titleItem = NSMenuItem(title: "PulseEdge · POC-0\(stage)", action: nil, keyEquivalent: "")
        self.toggleItem = NSMenuItem(title: "Effects: On", action: nil, keyEquivalent: "")
        self.pulseItem = includePulseAction ? NSMenuItem(title: "Trigger Test Pulse", action: nil, keyEquivalent: "") : nil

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

        if includeScreenRecordingSettings {
            let settingsItem = NSMenuItem(title: "Open Screen Recording Settings…", action: #selector(openSettings), keyEquivalent: "")
            settingsItem.target = self
            menu.addItem(settingsItem)
        }

        if onOpenSettingsWindow != nil {
            let settingsWindowItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsWindow), keyEquivalent: ",")
            settingsWindowItem.keyEquivalentModifierMask = [.command]
            settingsWindowItem.target = self
            menu.addItem(settingsWindowItem)
        }

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit PulseEdge", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        quitItem.keyEquivalentModifierMask = [.command]
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    func updateEffectsEnabled(_ enabled: Bool) {
        toggleItem.title = enabled ? "Effects: On" : "Effects: Off"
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

    @objc private func openSettings() {
        onOpenSettings?()
    }

    @objc private func openSettingsWindow() {
        onOpenSettingsWindow?()
    }

    func updateStatusTitle(_ title: String) {
        titleItem.title = title
    }

    @objc private func quit() {
        onQuit()
    }
}
