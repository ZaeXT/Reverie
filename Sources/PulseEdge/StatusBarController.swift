import AppKit

final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let titleItem: NSMenuItem
    private let toggleItem: NSMenuItem
    private let pulseItem: NSMenuItem?
    private let onToggle: () -> Bool
    private let onPulse: (() -> Void)?
    private let onQuit: () -> Void

    init(
        stage: Int,
        includePulseAction: Bool = false,
        onToggle: @escaping () -> Bool,
        onPulse: (() -> Void)? = nil,
        onQuit: @escaping () -> Void
    ) {
        self.onToggle = onToggle
        self.onPulse = onPulse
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

    @objc private func quit() {
        onQuit()
    }
}
