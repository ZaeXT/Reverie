import AppKit
import Combine
import PulseEdgeCore
import SwiftUI
import UniformTypeIdentifiers

enum VisualPresetChoice: String, CaseIterable, Identifiable {
    case balanced
    case darkNeon = "dark-neon"
    case lightAdaptive = "light-adaptive"
    case immersive
    case custom

    var id: String { rawValue }

    var preset: VisualPreset? {
        switch self {
        case .balanced: return .balanced
        case .darkNeon: return .darkNeon
        case .lightAdaptive: return .lightAdaptive
        case .immersive: return .immersive
        case .custom: return nil
        }
    }

    var title: String {
        switch self {
        case .balanced: return "Balanced · 默认"
        case .darkNeon: return "Dark Neon · 暗色霓虹"
        case .lightAdaptive: return "Light Adaptive · 浅色自适应"
        case .immersive: return "Immersive · 沉浸氛围"
        case .custom: return "自定义（已修改）"
        }
    }

    static func match(_ configuration: PulseFXConfiguration) -> VisualPresetChoice {
        for preset in VisualPreset.allCases where preset.configuration() == configuration {
            switch preset {
            case .balanced: return .balanced
            case .darkNeon: return .darkNeon
            case .lightAdaptive: return .lightAdaptive
            case .immersive: return .immersive
            }
        }
        return .custom
    }
}

/// SwiftUI model behind the visual settings window. Every edit is applied live
/// through the callbacks; edits do not rewrite the built-in preset JSON.
final class VisualSettingsModel: ObservableObject {
    @Published private(set) var configuration: PulseFXConfiguration
    @Published private(set) var presetChoice: VisualPresetChoice
    @Published private(set) var debugView: FXDebugView
    @Published private(set) var statusMessage: String
    @Published private(set) var startupDefaultExists: Bool

    var onApply: (PulseFXConfiguration) -> Void
    var onDebugViewChanged: (FXDebugView) -> Void

    init(
        configuration: PulseFXConfiguration,
        debugView: FXDebugView,
        onApply: @escaping (PulseFXConfiguration) -> Void,
        onDebugViewChanged: @escaping (FXDebugView) -> Void
    ) {
        self.configuration = configuration
        self.debugView = debugView
        self.onApply = onApply
        self.onDebugViewChanged = onDebugViewChanged
        self.presetChoice = VisualPresetChoice.match(configuration)
        self.statusMessage = "更改会实时应用到当前运行；导出 JSON 可在下次用 --config 载入。"
        self.startupDefaultExists = VisualSettingsPersistence.exists
    }

    /// Apply a single leaf edit (from a slider/toggle) and keep the preset
    /// picker honest: if the result equals a built-in preset, show that preset;
    /// otherwise show "自定义".
    func set<Value>(_ keyPath: WritableKeyPath<PulseFXConfiguration, Value>, to value: Value) {
        var next = configuration
        next[keyPath: keyPath] = value
        guard next != configuration else { return }
        configuration = next
        presetChoice = VisualPresetChoice.match(next)
        statusMessage = "已实时应用自定义参数。"
        onApply(next)
    }

    func setDebugView(_ view: FXDebugView) {
        guard view != debugView else { return }
        debugView = view
        onDebugViewChanged(view)
        statusMessage = view == .off
            ? "已关闭调试视图，恢复正常光效 overlay。"
            : "调试视图：\(view.rawValue)（opaque 诊断图；仅用于检查，不是正常观感）。"
    }

    func selectPreset(_ choice: VisualPresetChoice) {
        guard let preset = choice.preset else { return }
        applyPreset(preset, status: "已切换预设：\(choice.title)")
    }

    func restoreSelectedPreset() {
        if let preset = presetChoice.preset {
            applyPreset(preset, status: "已恢复 \(preset.displayName) 预设默认值。")
        } else {
            applyPreset(.balanced, status: "当前为自定义参数；已恢复 Balanced 默认值。")
        }
    }

    func resetToBalanced() {
        applyPreset(.balanced, status: "已恢复出厂默认 Balanced。")
    }

    private func applyPreset(_ preset: VisualPreset, status: String) {
        let next = preset.configuration()
        configuration = next
        presetChoice = VisualPresetChoice.match(next)
        statusMessage = status
        onApply(next)
    }

    func loadConfigurationFile() {
        let panel = NSOpenPanel()
        panel.title = "载入 PulseEdge 视觉配置"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let loaded = try PulseFXConfiguration.load(from: url)
            configuration = loaded
            presetChoice = VisualPresetChoice.match(loaded)
            statusMessage = "已载入 \(url.lastPathComponent)，并实时应用。"
            onApply(loaded)
        } catch {
            statusMessage = "载入失败：\(error.localizedDescription)"
        }
    }

    func exportConfigurationFile() {
        let panel = NSSavePanel()
        panel.title = "导出 PulseEdge 视觉配置"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "PulseEdge-visual-settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try configuration.write(to: url)
            statusMessage = "已导出当前配置：\(url.path)"
        } catch {
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    func saveAsStartupDefault() {
        do {
            try VisualSettingsPersistence.save(configuration)
            startupDefaultExists = true
            statusMessage = "已设为启动默认。下次无 --config/--preset 启动时自动载入；可用下方按钮清除。"
        } catch {
            statusMessage = "保存启动默认失败：\(error.localizedDescription)"
        }
    }

    func clearStartupDefault() {
        VisualSettingsPersistence.clear()
        startupDefaultExists = VisualSettingsPersistence.exists
        statusMessage = "已清除启动默认；下次启动使用内置 Balanced（除非命令行指定预设/配置）。"
    }
}

/// Owns the floating settings window and reuses it across menu openings.
final class VisualSettingsWindowController: NSObject {
    let model: VisualSettingsModel
    private var window: NSWindow?

    init(
        configuration: PulseFXConfiguration,
        debugView: FXDebugView,
        onApply: @escaping (PulseFXConfiguration) -> Void,
        onDebugViewChanged: @escaping (FXDebugView) -> Void
    ) {
        self.model = VisualSettingsModel(
            configuration: configuration,
            debugView: debugView,
            onApply: onApply,
            onDebugViewChanged: onDebugViewChanged
        )
        super.init()
    }

    func showWindow() {
        if window == nil {
            // PULSEEDGE_SETTINGS_TAB is an optional QA hook for screenshot tests;
            // normal launches start on the preset tab.
            let initialTab = Int(ProcessInfo.processInfo.environment["PULSEEDGE_SETTINGS_TAB"] ?? "0") ?? 0
            let hosting = NSHostingController(
                rootView: VisualSettingsView(model: model, initialTab: initialTab)
            )
            let panel = NSWindow(contentViewController: hosting)
            panel.title = "PulseEdge · Visual Settings"
            panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            panel.setContentSize(NSSize(width: 920, height: 700))
            panel.minSize = NSSize(width: 780, height: 540)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            if !panel.setFrameAutosaveName("PulseEdgeVisualSettings") {
                panel.center()
            }
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
