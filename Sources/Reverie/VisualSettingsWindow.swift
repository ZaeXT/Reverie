import AppKit
import Combine
import ReverieCore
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
        // Performance mode is orthogonal to the four visual presets. Ignore
        // it while deciding whether the visual parameters still match a preset.
        var visualConfiguration = configuration
        visualConfiguration.performance = PerformanceSettings()
        for preset in VisualPreset.allCases where preset.configuration() == visualConfiguration {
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
    @Published private(set) var audioTuning: AudioResponseTuning
    @Published private(set) var captureSettings: CaptureSettings
    @Published private(set) var presetChoice: VisualPresetChoice
    @Published private(set) var debugView: FXDebugView
    @Published private(set) var statusMessage: String
    @Published private(set) var startupDefaultExists: Bool
    let nativePixelSize: PixelSize
    let displayRefreshRate: Double
    let appliedCaptureSettings: CaptureSettings

    var onApply: (PulseFXConfiguration) -> Void
    var onDebugViewChanged: (FXDebugView) -> Void
    var onAudioTuningChanged: (AudioResponseTuning) -> Void

    init(
        configuration: PulseFXConfiguration,
        audioTuning: AudioResponseTuning,
        captureSettings: CaptureSettings,
        nativePixelSize: PixelSize,
        displayRefreshRate: Double,
        debugView: FXDebugView,
        onApply: @escaping (PulseFXConfiguration) -> Void,
        onDebugViewChanged: @escaping (FXDebugView) -> Void,
        onAudioTuningChanged: @escaping (AudioResponseTuning) -> Void
    ) {
        self.configuration = configuration
        self.audioTuning = audioTuning.clamped()
        self.captureSettings = captureSettings.clamped()
        self.appliedCaptureSettings = captureSettings.clamped()
        self.nativePixelSize = nativePixelSize
        self.displayRefreshRate = displayRefreshRate
        self.debugView = debugView
        self.onApply = onApply
        self.onDebugViewChanged = onDebugViewChanged
        self.onAudioTuningChanged = onAudioTuningChanged
        self.presetChoice = VisualPresetChoice.match(configuration)
        self.statusMessage = "更改会实时应用到当前运行；导出 JSON 可在下次用 --config 载入。"
        self.startupDefaultExists = VisualSettingsPersistence.exists
            || VisualSettingsPersistence.audioExists
            || VisualSettingsPersistence.captureExists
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

    func setHDREnabled(_ enabled: Bool) {
        guard configuration.hdr.enabled != enabled else { return }
        var next = configuration
        next.hdr.enabled = enabled
        configuration = next
        presetChoice = VisualPresetChoice.match(next)
        statusMessage = "HDR 开关已写入当前配置；EDR 光影层的像素格式/colorspace 在启动时确定，保存为启动默认并重启 Reverie 后生效。"
        onApply(next)
    }

    func setHDRPeakGain(_ value: Float) {
        var next = configuration
        next.hdr.peakGain = value
        guard next != configuration else { return }
        configuration = next
        presetChoice = VisualPresetChoice.match(next)
        statusMessage = "HDR 峰值增益 \(String(format: "%.2f", next.hdr.clampedPeakGain()))× 已写入配置；重启后生效。"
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

    func setAudioDouble(_ keyPath: WritableKeyPath<AudioResponseTuning, Double>, to value: Double) {
        var next = audioTuning
        next[keyPath: keyPath] = value
        next = next.clamped()
        guard next != audioTuning else { return }
        audioTuning = next
        statusMessage = "音频参数已实时应用（不改音频检测结构，只更新运行参数）。"
        onAudioTuningChanged(next)
    }

    func setAudioConfirmFrames(_ value: Int) {
        var next = audioTuning
        next.confirmFrames = value
        next = next.clamped()
        guard next != audioTuning else { return }
        audioTuning = next
        statusMessage = "音频确认帧已实时应用：\(next.confirmFrames)。"
        onAudioTuningChanged(next)
    }

    func resetAudioTuning() {
        let next = AudioResponseTuning()
        audioTuning = next
        statusMessage = "已重置音频响应为默认（60–110 Hz / 30 ms RMS / Attack 30 ms / Release 220 ms / PeakDelay 45 ms）。"
        onAudioTuningChanged(next)
    }

    var capturePixelSize: PixelSize {
        DisplayGeometry.captureSize(
            nativeWidth: nativePixelSize.width,
            nativeHeight: nativePixelSize.height,
            fraction: captureSettings.captureScale
        )
    }

    var captureRestartRequired: Bool {
        captureSettings != appliedCaptureSettings
    }

    func setCaptureFPS(_ value: Double) {
        var next = captureSettings
        next.captureFPS = Int(value.rounded())
        next = next.clamped()
        guard next != captureSettings else { return }
        captureSettings = next
        statusMessage = "捕获目标帧率已改为 \(next.captureFPS) FPS；保存为启动默认并退出重启后生效。"
    }

    func setCaptureScale(_ value: Double) {
        var next = captureSettings
        next.captureScale = value
        next = next.clamped()
        guard next != captureSettings else { return }
        captureSettings = next
        statusMessage = "捕获分辨率已改为 \(String(format: "%.2f", next.captureScale))× 原生；保存为启动默认并退出重启后生效。"
    }

    func resetCaptureSettings() {
        let next = CaptureSettings()
        guard next != captureSettings else { return }
        captureSettings = next
        statusMessage = "捕获设置已恢复为 60 FPS / 1.0× 原生；保存为启动默认并重启后生效。"
    }

    func saveCaptureStartupDefault() {
        do {
            try VisualSettingsPersistence.saveCapture(captureSettings)
            // HDR lives in the visual configuration and the HDR group is on
            // this restart-required page. Persist the visual configuration
            // here too so "save capture settings" cannot silently drop an HDR
            // toggle; otherwise a user sees the capture file written but no
            // visual-settings.json and HDR stays off after restart.
            try VisualSettingsPersistence.save(configuration)
            startupDefaultExists = VisualSettingsPersistence.exists
                || VisualSettingsPersistence.audioExists
                || VisualSettingsPersistence.captureExists
            statusMessage = "已保存采集 + HDR/视觉配置（\(captureSettings.captureFPS) FPS，\(String(format: "%.2f", captureSettings.captureScale))×，HDR=\(configuration.hdr.enabled ? "开" : "关")）。退出并重新打开 Reverie 后生效。"
        } catch {
            statusMessage = "保存捕获设置失败：\(error.localizedDescription)"
        }
    }

    func clearCaptureStartupDefault() {
        VisualSettingsPersistence.clearCapture()
        startupDefaultExists = VisualSettingsPersistence.exists
            || VisualSettingsPersistence.audioExists
            || VisualSettingsPersistence.captureExists
        statusMessage = "已清除捕获启动默认；下次启动使用内置 60 FPS / 1.0×（除非命令行指定）。"
    }

    /// Sync model when another runtime path (e.g. --tuning-probe) adjusts tuning.
    func refreshAudioTuning(_ tuning: AudioResponseTuning) {
        let clamped = tuning.clamped()
        guard clamped != audioTuning else { return }
        audioTuning = clamped
    }

    func loadAudioTuningFile() {
        let panel = NSOpenPanel()
        panel.title = "载入 Reverie Audio Response 配置"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let loaded = try JSONDecoder().decode(AudioResponseTuning.self, from: data).clamped()
            audioTuning = loaded
            statusMessage = "已载入音频配置 \(url.lastPathComponent)，并实时应用。"
            onAudioTuningChanged(loaded)
        } catch {
            statusMessage = "载入音频配置失败：\(error.localizedDescription)"
        }
    }

    func exportAudioTuningFile() {
        let panel = NSSavePanel()
        panel.title = "导出 Reverie Audio Response 配置"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Reverie-audio-tuning.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(audioTuning).write(to: url, options: .atomic)
            statusMessage = "已导出音频响应配置：\(url.path)"
        } catch {
            statusMessage = "导出音频配置失败：\(error.localizedDescription)"
        }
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
        var next = preset.configuration()
        next.performance = configuration.performance
        configuration = next
        presetChoice = VisualPresetChoice.match(next)
        statusMessage = status
        onApply(next)
    }

    func loadConfigurationFile() {
        let panel = NSOpenPanel()
        panel.title = "载入 Reverie 视觉配置"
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
        panel.title = "导出 Reverie 视觉配置"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Reverie-visual-settings.json"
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
            try VisualSettingsPersistence.saveAudio(audioTuning)
            try VisualSettingsPersistence.saveCapture(captureSettings)
            startupDefaultExists = true
            statusMessage = "已设为启动默认（视觉配置 + 音频响应 + 捕获设置）。捕获设置与音频参数在下次启动生效；视觉配置下次未指定 --config/--preset 时生效。"
        } catch {
            statusMessage = "保存启动默认失败：\(error.localizedDescription)"
        }
    }

    func clearStartupDefault() {
        VisualSettingsPersistence.clearAll()
        startupDefaultExists = VisualSettingsPersistence.exists
            || VisualSettingsPersistence.audioExists
            || VisualSettingsPersistence.captureExists
        statusMessage = "已清除启动默认（视觉 + 音频 + 捕获）；下次启动使用内置 Balanced、默认 Audio Response 与 60 FPS / 1.0×。"
    }
}

/// Owns the floating settings window and reuses it across menu openings.
final class VisualSettingsWindowController: NSObject {
    let model: VisualSettingsModel
    private var window: NSWindow?

    init(
        configuration: PulseFXConfiguration,
        audioTuning: AudioResponseTuning,
        captureSettings: CaptureSettings,
        nativePixelSize: PixelSize,
        displayRefreshRate: Double,
        debugView: FXDebugView,
        onApply: @escaping (PulseFXConfiguration) -> Void,
        onDebugViewChanged: @escaping (FXDebugView) -> Void,
        onAudioTuningChanged: @escaping (AudioResponseTuning) -> Void
    ) {
        self.model = VisualSettingsModel(
            configuration: configuration,
            audioTuning: audioTuning,
            captureSettings: captureSettings,
            nativePixelSize: nativePixelSize,
            displayRefreshRate: displayRefreshRate,
            debugView: debugView,
            onApply: onApply,
            onDebugViewChanged: onDebugViewChanged,
            onAudioTuningChanged: onAudioTuningChanged
        )
        super.init()
    }

    func showWindow() {
        if window == nil {
            // REVERIE_SETTINGS_TAB is an optional QA hook for screenshot tests;
            // normal launches start on the preset tab.
            let environment = ProcessInfo.processInfo.environment
            let initialTab = Int(environment["REVERIE_SETTINGS_TAB"] ?? "0") ?? 0
            let hosting = NSHostingController(
                rootView: VisualSettingsView(model: model, initialTab: initialTab)
            )
            let panel = NSWindow(contentViewController: hosting)
            panel.title = "Reverie · Settings"
            panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            panel.setContentSize(NSSize(width: 920, height: 700))
            panel.minSize = NSSize(width: 780, height: 540)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            if !panel.setFrameAutosaveName("ReverieVisualSettings") {
                panel.center()
            }
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func refreshAudioTuning(_ tuning: AudioResponseTuning) {
        model.refreshAudioTuning(tuning)
    }
}
