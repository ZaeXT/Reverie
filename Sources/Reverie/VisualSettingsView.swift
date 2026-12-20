import AppKit
import SwiftUI
import ReverieCore

struct VisualSettingsView: View {
    @ObservedObject var model: VisualSettingsModel
    @State private var tab = 0

    private let tabTitles = ["预设", "采集", "模块与氛围", "局部亮度", "边缘与色彩", "脉冲曲线", "音频响应"]

    init(model: VisualSettingsModel, initialTab: Int = 0) {
        _model = ObservedObject(wrappedValue: model)
        _tab = State(initialValue: max(0, min(6, initialTab)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reverie 设置")
                        .font(.title2.weight(.semibold))
                    Text("本地实时预览 · Overlay 仍只输出光效分量，不重绘桌面")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.presetChoice.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            Picker("配置页面", selection: $tab) {
                ForEach(Array(tabTitles.enumerated()), id: \.offset) { index, title in
                    Text(title).tag(index)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 18)
            .padding(.vertical, 9)

            Divider()

            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text(model.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text("Reverie 1.2.12")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
        }
        .frame(minWidth: 780, minHeight: 540)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case 0: presetTab
        case 1: captureTab
        case 2: moduleTab
        case 3: luminanceTab
        case 4: edgeColorTab
        case 5: pulseTab
        default: audioTab
        }
    }

    // MARK: - generic bindings

    private func b<Value>(_ keyPath: WritableKeyPath<PulseFXConfiguration, Value>) -> Binding<Value> {
        Binding(
            get: { model.configuration[keyPath: keyPath] },
            set: { model.set(keyPath, to: $0) }
        )
    }

    private func audioBinding(_ keyPath: WritableKeyPath<AudioResponseTuning, Double>) -> Binding<Double> {
        Binding(
            get: { model.audioTuning[keyPath: keyPath] },
            set: { model.setAudioDouble(keyPath, to: $0) }
        )
    }

    private var confirmFramesBinding: Binding<Double> {
        Binding(
            get: { Double(model.audioTuning.confirmFrames) },
            set: { model.setAudioConfirmFrames(Int($0.rounded())) }
        )
    }

    private var captureFPSBinding: Binding<Double> {
        Binding(
            get: { Double(model.captureSettings.captureFPS) },
            set: { model.setCaptureFPS($0) }
        )
    }

    private var captureScaleBinding: Binding<Double> {
        Binding(
            get: { model.captureSettings.captureScale },
            set: { model.setCaptureScale($0) }
        )
    }

    private var hdrEnabledBinding: Binding<Bool> {
        Binding(
            get: { model.configuration.hdr.enabled },
            set: { model.setHDREnabled($0) }
        )
    }

    private var hdrPeakGainBinding: Binding<Float> {
        Binding(
            get: { model.configuration.hdr.peakGain },
            set: { model.setHDRPeakGain($0) }
        )
    }

    private var presetBinding: Binding<VisualPresetChoice> {
        Binding(
            get: { model.presetChoice },
            set: { model.selectPreset($0) }
        )
    }

    private var debugBinding: Binding<FXDebugView> {
        Binding(
            get: { model.debugView },
            set: { model.setDebugView($0) }
        )
    }

    private var presetSummary: String {
        switch model.presetChoice {
        case .balanced:
            return "默认。适合混合亮度桌面：暗区略加强 edge/Bloom，亮区压低 Bloom、曝光与高光，保留细彩色边缘。"
        case .darkNeon:
            return "面向深色桌面：更强的暗区边缘辉光与彩色 Bloom、较高的源色饱和、偏紫辅助色与可选色散。"
        case .lightAdaptive:
            return "面向浅色网页和文档：更低的 Bloom/曝光/高光、更严格的白色保护与更强的亮背景借色，突出细彩色轮廓。"
        case .immersive:
            return "更宽、更慢的 Bloom/Grading 与更丰富的色彩。默认 Ambient level 0.10 是可选的脉冲外底雾；--no-ambient 可回到零脉冲严格透明。"
        case .custom:
            return "当前参数是自定义组合，不等于任何内置预设。可用「恢复该预设默认」或「恢复 Balanced 默认」。"
        }
    }

    private func debugLabel(_ view: FXDebugView) -> String {
        switch view {
        case .off: return "关闭（正常光效 overlay）"
        case .luminance: return "luminance · 局部平均亮度灰阶图"
        case .adaptation: return "adaptation · R=暗区 G=对比度 B=亮区"
        case .edge: return "edge · 特征边缘遮罩"
        case .bloom: return "bloom · Bloom 光层遮罩"
        case .light: return "light · feature+Bloom 光效层"
        case .motion: return "motion · 运动抑制 mask"
        }
    }

    // MARK: - tabs

    private var presetTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("视觉预设") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("预设")
                            Picker("预设", selection: presetBinding) {
                                ForEach(VisualPresetChoice.allCases) { choice in
                                    Text(choice.title).tag(choice)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 300)
                            Spacer()
                        }
                        Text(presetSummary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("恢复该预设默认") { model.restoreSelectedPreset() }
                            Button("恢复 Balanced 默认") { model.resetToBalanced() }
                            Spacer()
                            Button("载入 JSON…") { model.loadConfigurationFile() }
                            Button("导出当前 JSON…") { model.exportConfigurationFile() }
                        }
                    }
                    .padding(6)
                }

                GroupBox("启动默认") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Button("设为启动默认") { model.saveAsStartupDefault() }
                            Button("清除启动默认") { model.clearStartupDefault() }
                                .disabled(!model.startupDefaultExists)
                            Spacer()
                            Text(model.startupDefaultExists ? "已设置启动默认" : "未设置启动默认（启动使用 Balanced 或 CLI 预设）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("设为启动默认后，仅在无 --config / --preset 的普通启动时自动载入；文件位于 ~/Library/Application Support/Reverie/visual-settings.json。自检/质量测试与 --write-default-config 不会读取它。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("当前配置文件：\(model.configuration.schemaVersion) schema · 更改实时生效；预设 JSON 可在 docs/presets/ 查看。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                GroupBox("诊断视图（仅检查用）") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("调试视图", selection: debugBinding) {
                            ForEach(FXDebugView.allCases, id: \.self) { view in
                                Text(debugLabel(view)).tag(view)
                            }
                        }
                        .labelsHidden()
                        Text("诊断视图是 opaque 的，会覆盖桌面用于检查局部亮度图/特效遮罩；不是正常光效，也不用于零脉冲透明验收。关闭后恢复正常 overlay。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }
            }
            .padding(18)
        }
    }

    private var moduleTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("六模块独立开关") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                        Toggle("Highlight Extraction（高亮）", isOn: b(\.highlightExtraction.enabled))
                        Toggle("Audio-reactive Exposure（曝光）", isOn: b(\.audioReactiveExposure.enabled))
                        Toggle("Multi-scale Bloom", isOn: b(\.multiScaleBloom.enabled))
                        Toggle("Dynamic Color Grading", isOn: b(\.dynamicColorGrading.enabled))
                        Toggle("Source-color-aware Edge Glow", isOn: b(\.sourceColorAwareEdgeGlow.enabled))
                        Toggle("Chromatic Aberration（CA）", isOn: b(\.chromaticAberration.enabled))
                    }
                    .padding(6)
                }

                GroupBox("光效强度") {
                    VStack(spacing: 7) {
                        FloatSliderRow(title: "Highlight strength", value: b(\.highlightExtraction.strength), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "Highlight lumaLow", value: b(\.highlightExtraction.lumaLow), range: 0.4...0.98, format: "%.3f")
                        FloatSliderRow(title: "Highlight lumaHigh", value: b(\.highlightExtraction.lumaHigh), range: 0.5...1.0, format: "%.3f")
                        FloatSliderRow(title: "Exposure overlay EV @pulse=1", value: b(\.audioReactiveExposure.overlayEV), range: 0...1.5, format: "%.2f")
                        FloatSliderRow(title: "Bloom strength", value: b(\.multiScaleBloom.strength), range: 0...2.5, format: "%.2f")
                        FloatSliderRow(title: "Bloom weight fine", value: b(\.multiScaleBloom.weightFine), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "Bloom weight mid", value: b(\.multiScaleBloom.weightMid), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "Bloom weight wide", value: b(\.multiScaleBloom.weightWide), range: 0...1, format: "%.2f")
                    }
                    .padding(6)
                }

                GroupBox("Ambient（可选底雾）") {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle("Ambient enabled（关闭时 pulse=0 完全透明）", isOn: b(\.ambient.enabled))
                        FloatSliderRow(title: "Ambient level @pulse=0", value: b(\.ambient.level), range: 0...0.5, format: "%.3f")
                        Text("Ambient 开启时 pulse=0 也有很轻的底雾；这是 Immersive 的可选氛围。若需零脉冲严格透明，请关闭它。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                GroupBox("Overlay 合成边界（透明 source-over 光效）") {
                    VStack(spacing: 7) {
                        FloatSliderRow(title: "Edge opacity @pulse=1", value: b(\.overlayBlend.edgeOpacity), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "Glow opacity @pulse=1", value: b(\.overlayBlend.glowOpacity), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "Max alpha（硬上限）", value: b(\.overlayBlend.maxAlpha), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "Tone scale（光层软肩）", value: b(\.overlayBlend.toneScale), range: 0.5...3.0, format: "%.2f")
                    }
                    .padding(6)
                }

                Text("提示：Highlight 是光源模块，其光随 feature（Edge）活动门控并进入 Bloom；它没有单独的第六条脉冲曲线。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
        }
    }

    private var captureTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("采集帧率与分辨率（下次启动生效）") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("这组参数决定 ScreenCaptureKit 的目标帧率、采集纹理尺寸以及 GPU 细节/局部亮度统计图的分辨率。它们必须在几何/采集/Metal 管线初始化之前生效，因此修改后需要保存为启动默认并退出重启 Reverie；当前运行不会中途重建 6K Metal 管线。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if model.captureRestartRequired {
                            Label("当前有尚未重启生效的捕获更改。", systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.orange)
                        } else {
                            Label("当前设置与正在运行的采集一致。", systemImage: "checkmark.circle")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(6)
                }

                GroupBox("当前显示器 / 将采用的采集尺寸") {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("原生像素：\(model.nativePixelSize.width) × \(model.nativePixelSize.height)")
                            .monospacedDigit()
                        Text("采集纹理：\(model.capturePixelSize.width) × \(model.capturePixelSize.height)（\(String(format: "%.2f", model.captureSettings.captureScale))× 原生）")
                            .monospacedDigit()
                            .font(.callout.weight(.semibold))
                        Text("细节/轮廓层 = 采集纹理尺寸；Bloom 金字塔 = 采集尺寸的 1/2、1/4、1/8；局部亮度统计图 = 采集尺寸 / 16。Overlay 输出 drawable 仍为屏幕原生分辨率。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("当前显示器刷新率：\(String(format: "%.0f", model.displayRefreshRate)) Hz；显示链路渲染目标：\(ReverieConstants.renderTargetFPS(displayRefreshRate: model.displayRefreshRate)) FPS（上限 120 FPS，超过刷新率无效）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }

                GroupBox("帧率（15–120 FPS 目标）") {
                    VStack(alignment: .leading, spacing: 7) {
                        DoubleSliderRow(title: "captureFPS（目标帧率）", value: captureFPSBinding, range: Double(CaptureSettings.minimumFPS)...Double(CaptureSettings.maximumFPS), step: 1, format: "%.0f")
                        HStack {
                            Text("常用值")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("60 FPS（默认 / 质量优先）") { model.setCaptureFPS(60) }
                            Button("30 FPS（较轻负载）") { model.setCaptureFPS(30) }
                            Button("120 FPS（需 120 Hz 显示器）") { model.setCaptureFPS(120) }
                        }
                        Text("captureFPS 是 SCK 的请求目标，不保证实际交付达到目标；显示链路目标跟随显示器刷新率（最高 120 FPS）。当前显示器为 \(String(format: "%.0f", model.displayRefreshRate)) Hz，因此在本屏选 120 也只能以当前刷新率呈现；换接 120 Hz 显示器并重启后，采集与显示链路才会向 120 FPS 迈进。6K 原生 120 FPS 的 GPU 负载会显著增加。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }

                GroupBox("分辨率比例（0.25–1.00× 原生）") {
                    VStack(alignment: .leading, spacing: 7) {
                        DoubleSliderRow(title: "captureScale（原生比例）", value: captureScaleBinding, range: 0.25...1.0, step: 0.05, format: "%.2f")
                        HStack {
                            Text("快速选择")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("1.00× 原生细节（默认）") { model.setCaptureScale(1.0) }
                            Button("0.75×") { model.setCaptureScale(0.75) }
                            Button("0.50× 轻量") { model.setCaptureScale(0.5) }
                        }
                        Text("默认 1.00× 把轮廓细节放在 6016×3384 原生采集上，Bloom 仍使用独立的低分辨率金字塔。更低的采集比例减少 GPU/内存开销，但也会按比例降低轮廓与局部统计的像素精度。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }

                GroupBox("保存 / 清除捕获启动默认") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Button("保存采集 / HDR / 视觉到启动默认") { model.saveCaptureStartupDefault() }
                            Button("清除捕获启动默认") { model.clearCaptureStartupDefault() }
                            Button("恢复默认 60 FPS / 1.0×") { model.resetCaptureSettings() }
                        }
                        Text("保存位置：~/Library/Application Support/Reverie/capture-settings.json。启动规则：每个字段独立判断——显式 --capture-fps / --capture-scale 优先于保存值；未显式指定的字段使用保存值（若无保存则 60 / 1.0）。--ignore-user-settings 与自检模式忽略保存捕获设置。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("这个按钮现在会同时写入 capture-settings.json 与 visual-settings.json（包含 HDR 开关/峰值与所有视觉参数）；预设页的「设为启动默认」也会一并保存当前捕获设置、视觉配置与 Audio Response。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }

                GroupBox("HDR 输出（EDR，重启生效）") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("启用 HDR EDR 光效输出", isOn: hdrEnabledBinding)
                        FloatSliderRow(title: "hdrPeakGain（SDR 白以上的峰值倍数）", value: hdrPeakGainBinding, range: 1...4, format: "%.2f")
                        Button("保存全部设置到启动默认（含 HDR）") { model.saveAsStartupDefault() }
                        Text("启用后启动时会把 Overlay 的光效层切换为 rgba16Float / extendedLinearSRGB + wantsExtendedDynamicRangeContent，让边缘与 Bloom 光效使用显示器 EDR headroom（峰值 = SDR 白 × hdrPeakGain，1–4×）。不采样、不重绘桌面像素；零脉冲 + Ambient 关仍完全透明。需要 GPU 输出像素格式/管线在启动时确定，所以保存为启动默认并重启后生效；--post-process 与 debug view 下自动回退 SDR。当前显示器最大 EDR headroom: \(String(format: "%.2f", NSScreen.main?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0))×。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }

                Text("上一次没保存修改就退出时，不会改变下次启动；请点「保存采集 / HDR / 视觉到启动默认」或 HDR 组的「保存全部设置到启动默认」，然后从菜单 Quit Reverie 并重新打开。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
        }
    }

    private var luminanceTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("局部亮度自适应") {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle("启用 Local Luminance Adaptation", isOn: b(\.localAdaptation.enabled))
                        FloatSliderRow(title: "Strength（0=关闭，1=全量）", value: b(\.localAdaptation.strength), range: 0...1, format: "%.2f")
                        Text("GPU 每个新源帧在 detail/16（6K 下 376×211）计算局部平均亮度 R、luma 标准差 G、平均饱和度 B 并做可分离高斯平滑；只用源帧统计，不读合成输出，无历史累积，因此不会亮度反馈泵动。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }

                GroupBox("亮度/对比度/饱和度分区阈值") {
                    VStack(spacing: 7) {
                        FloatSliderRow(title: "darkLuma（≤ 为暗区）", value: b(\.localAdaptation.darkLuma), range: 0...0.45, format: "%.3f")
                        FloatSliderRow(title: "midLuma（暗区过渡终点）", value: b(\.localAdaptation.midLuma), range: 0.05...0.8, format: "%.3f")
                        FloatSliderRow(title: "brightLuma（亮区起点）", value: b(\.localAdaptation.brightLuma), range: 0.1...0.99, format: "%.3f")
                        FloatSliderRow(title: "whiteLuma（近白起点）", value: b(\.localAdaptation.whiteLuma), range: 0.5...1.0, format: "%.3f")
                        FloatSliderRow(title: "contrastLow（对比度下限）", value: b(\.localAdaptation.contrastLow), range: 0...0.2, format: "%.3f")
                        FloatSliderRow(title: "contrastHigh（对比度上限）", value: b(\.localAdaptation.contrastHigh), range: 0.02...0.5, format: "%.3f")
                        FloatSliderRow(title: "saturationLow（饱和下限）", value: b(\.localAdaptation.saturationLow), range: 0...0.5, format: "%.3f")
                        FloatSliderRow(title: "saturationHigh（饱和上限）", value: b(\.localAdaptation.saturationHigh), range: 0.05...1.0, format: "%.3f")
                    }
                    .padding(6)
                }

                GroupBox("暗区增益（smoothstep dark 权重）") {
                    VStack(spacing: 7) {
                        FloatSliderRow(title: "darkEdgeGain", value: b(\.localAdaptation.darkEdgeGain), range: 0.2...2, format: "%.2f")
                        FloatSliderRow(title: "darkBloomGain", value: b(\.localAdaptation.darkBloomGain), range: 0.2...2, format: "%.2f")
                        FloatSliderRow(title: "darkExposureGain", value: b(\.localAdaptation.darkExposureGain), range: 0.2...1.5, format: "%.2f")
                        FloatSliderRow(title: "darkColorGain", value: b(\.localAdaptation.darkColorGain), range: 0.2...1.5, format: "%.2f")
                        FloatSliderRow(title: "darkHighlightGain", value: b(\.localAdaptation.darkHighlightGain), range: 0.2...1.5, format: "%.2f")
                        FloatSliderRow(title: "contrastEdgeBoost（仅暗区）", value: b(\.localAdaptation.contrastEdgeBoost), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "contrastBloomBoost（仅暗区）", value: b(\.localAdaptation.contrastBloomBoost), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "saturationColorBoost（仅暗区）", value: b(\.localAdaptation.saturationColorBoost), range: 0...1, format: "%.2f")
                    }
                    .padding(6)
                }

                GroupBox("亮区增益（smoothstep bright 权重）") {
                    VStack(spacing: 7) {
                        FloatSliderRow(title: "lightEdgeGain", value: b(\.localAdaptation.lightEdgeGain), range: 0...1.5, format: "%.2f")
                        FloatSliderRow(title: "lightBloomGain", value: b(\.localAdaptation.lightBloomGain), range: 0...1.5, format: "%.2f")
                        FloatSliderRow(title: "lightExposureGain", value: b(\.localAdaptation.lightExposureGain), range: 0...1.5, format: "%.2f")
                        FloatSliderRow(title: "lightColorGain", value: b(\.localAdaptation.lightColorGain), range: 0...1.5, format: "%.2f")
                        FloatSliderRow(title: "lightHighlightGain", value: b(\.localAdaptation.lightHighlightGain), range: 0...1.5, format: "%.2f")
                    }
                    .padding(6)
                }

                GroupBox("近白 SDR 余量保护（smoothstep white 权重）") {
                    VStack(alignment: .leading, spacing: 7) {
                        FloatSliderRow(title: "whiteEdgeGain", value: b(\.localAdaptation.whiteEdgeGain), range: 0...1.5, format: "%.2f")
                        FloatSliderRow(title: "whiteBloomGain", value: b(\.localAdaptation.whiteBloomGain), range: 0...0.5, format: "%.3f")
                        FloatSliderRow(title: "whiteExposureGain", value: b(\.localAdaptation.whiteExposureGain), range: 0...0.5, format: "%.3f")
                        FloatSliderRow(title: "whiteColorGain", value: b(\.localAdaptation.whiteColorGain), range: 0...1.5, format: "%.2f")
                        FloatSliderRow(title: "whiteHighlightGain", value: b(\.localAdaptation.whiteHighlightGain), range: 0...0.5, format: "%.3f")
                        Text("近白区把 Bloom/Highlight/Exposure 压向 0（默认 Highlight=0），只保留有界细边光；hot-luma 保护仍限制高 alpha 光色压暗白像素。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }
            }
            .padding(18)
        }
    }

    private var edgeColorTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("Source-color-aware Edge Glow") {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle("启用 Edge Glow", isOn: b(\.sourceColorAwareEdgeGlow.enabled))
                        FloatSliderRow(title: "lowThreshold", value: b(\.sourceColorAwareEdgeGlow.lowThreshold), range: 0.02...0.2, format: "%.3f")
                        FloatSliderRow(title: "highThreshold", value: b(\.sourceColorAwareEdgeGlow.highThreshold), range: 0.05...0.6, format: "%.3f")
                        FloatSliderRow(title: "sourceMix（保留源色比例）", value: b(\.sourceColorAwareEdgeGlow.sourceMix), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "saturationBoost（色度增强）", value: b(\.sourceColorAwareEdgeGlow.saturationBoost), range: 0.5...3, format: "%.2f")
                        FloatSliderRow(title: "coolAccent（冷色辅助量）", value: b(\.sourceColorAwareEdgeGlow.coolAccent), range: 0...0.6, format: "%.2f")
                        FloatSliderRow(title: "colorSampleRadiusPixels", value: b(\.sourceColorAwareEdgeGlow.colorSampleRadiusPixels), range: 2...32, format: "%.0f")
                        FloatSliderRow(title: "neighborColorMix（邻居借色）", value: b(\.sourceColorAwareEdgeGlow.neighborColorMix), range: 0...1, format: "%.2f")
                    }
                    .padding(6)
                }

                GroupBox("1.2.0 源色样式（平滑加权四对角邻色）") {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle("启用源色样式增强", isOn: b(\.edgeColorStyle.enabled))
                        FloatSliderRow(title: "originalColorGain（原色增强）", value: b(\.edgeColorStyle.originalColorGain), range: 0.2...2, format: "%.2f")
                        FloatSliderRow(title: "backgroundInfluence（亮背景借色）", value: b(\.edgeColorStyle.backgroundInfluence), range: 0...1, format: "%.2f")
                        FloatSliderRow(title: "accentHueDegrees（辅助色偏移，度）", value: b(\.edgeColorStyle.accentHueDegrees), range: -180...180, format: "%.0f")
                        FloatSliderRow(title: "accentStrength（辅助色强度）", value: b(\.edgeColorStyle.accentStrength), range: 0...2.5, format: "%.2f")
                        Toggle("启用 RGB 色相缓慢循环（仅旋转生成光层）", isOn: b(\.edgeColorStyle.hueCycleEnabled))
                        FloatSliderRow(title: "hueCyclePeriodSeconds（RGB 一周秒数）", value: b(\.edgeColorStyle.hueCyclePeriodSeconds), range: 5...120, format: "%.0f")
                        Text("Dark Neon 预设默认开启：生成光层绕中性轴缓慢旋转色相，30 秒完成一轮 RGB 循环；不采样/不修改桌面像素，白色保持白色。周期 5–120 秒（超出会 clamp）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }

                GroupBox("Dynamic Color Grading（只分级光层）") {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle("启用 Dynamic Color Grading", isOn: b(\.dynamicColorGrading.enabled))
                        FloatSliderRow(title: "overlaySaturation", value: b(\.dynamicColorGrading.overlaySaturation), range: 0.8...2, format: "%.2f")
                        FloatSliderRow(title: "overlayPulseSaturation", value: b(\.dynamicColorGrading.overlayPulseSaturation), range: 0...0.8, format: "%.2f")
                        FloatSliderRow(title: "overlayTemperature", value: b(\.dynamicColorGrading.overlayTemperature), range: -0.2...0.2, format: "%.2f")
                        FloatSliderRow(title: "overlayPulseWarmth", value: b(\.dynamicColorGrading.overlayPulseWarmth), range: 0...0.3, format: "%.2f")
                        FloatSliderRow(title: "overlayContrast", value: b(\.dynamicColorGrading.overlayContrast), range: 0.9...1.3, format: "%.2f")
                    }
                    .padding(6)
                }

                GroupBox("Chromatic Aberration") {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle("启用 Chromatic Aberration", isOn: b(\.chromaticAberration.enabled))
                        FloatSliderRow(title: "overlayPixelsAtFullPulse", value: b(\.chromaticAberration.overlayPixelsAtFullPulse), range: 0...8, format: "%.1f")
                        Text("CA 只在强瞬态（默认 pulse threshold .55，四像素阈值随预设变化）开启，并随局部 colorGain 在亮区减弱。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                }
            }
            .padding(18)
        }
    }

    private var pulseTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("同一份音频包络经每个模块自己的曲线得到活动量。exponent 越小越早响应；exposure 的 exponent 越大越偏向峰值；CA 的 threshold 表示仅强瞬态启用。曲线只影响视觉值，不改音频检测/DSP。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                PulseCurveEditor(title: "Edge Glow · 快速响应", curve: b(\.modulePulseResponse.edge))
                PulseCurveEditor(title: "Bloom · 较柔响应", curve: b(\.modulePulseResponse.bloom))
                PulseCurveEditor(title: "Exposure · 短暂克制", curve: b(\.modulePulseResponse.exposure))
                PulseCurveEditor(title: "Grading · 平滑渐暖", curve: b(\.modulePulseResponse.grading))
                PulseCurveEditor(title: "Chromatic · 强瞬态门控", curve: b(\.modulePulseResponse.chromatic))
                Text("Highlight Extraction 的光在 feature 层中随 Edge 活动门控，并进入 Bloom 链；它仍可通过模块开关独立关闭。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
        }
    }

    private var audioTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("Audio Response（实时）") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("这里的滑块直接调用 AudioReactiveAnalyzer.updateTuning 运行路径；只更新参数，不重构音频检测/包络。默认：60–110 Hz、30 ms RMS、Attack 30 ms、Release 220 ms、PeakDelay 45 ms、Sensitivity 1.0。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("重置音频默认值") { model.resetAudioTuning() }
                            Spacer()
                            Button("载入 Audio JSON…") { model.loadAudioTuningFile() }
                            Button("导出 Audio JSON…") { model.exportAudioTuningFile() }
                        }
                    }
                    .padding(6)
                }

                GroupBox("检测频段与 RMS 窗口") {
                    VStack(spacing: 7) {
                        DoubleSliderRow(title: "lowCutHz（带通下限）", value: audioBinding(\.lowCutHz), range: 30...300, step: 1, format: "%.0f")
                        DoubleSliderRow(title: "highCutHz（带通上限）", value: audioBinding(\.highCutHz), range: 40...600, step: 1, format: "%.0f")
                        DoubleSliderRow(title: "rmsWindowMs（短时 RMS）", value: audioBinding(\.rmsWindowMs), range: 20...40, step: 0.5, format: "%.1f")
                        DoubleSliderRow(title: "hopMs（RMS hop）", value: audioBinding(\.hopMs), range: 2...20, step: 0.5, format: "%.1f")
                    }
                    .padding(6)
                }

                GroupBox("视觉包络时序") {
                    VStack(spacing: 7) {
                        DoubleSliderRow(title: "attackMs（Attack）", value: audioBinding(\.attackMs), range: 5...150, step: 1, format: "%.0f")
                        DoubleSliderRow(title: "releaseMs（Release）", value: audioBinding(\.releaseMs), range: 60...1200, step: 1, format: "%.0f")
                        DoubleSliderRow(title: "peakAlignmentDelayMs（峰对齐延迟）", value: audioBinding(\.peakAlignmentDelayMs), range: 0...150, step: 1, format: "%.0f")
                    }
                    .padding(6)
                }

                GroupBox("触发灵敏度与去抖") {
                    VStack(spacing: 7) {
                        DoubleSliderRow(title: "sensitivity（灵敏度）", value: audioBinding(\.sensitivity), range: 0.25...3, step: 0.05, format: "%.2f")
                        DoubleSliderRow(title: "refractoryMs（不应期）", value: audioBinding(\.refractoryMs), range: 40...600, step: 1, format: "%.0f")
                        DoubleSliderRow(title: "confirmFrames（确认帧 1–8）", value: confirmFramesBinding, range: 1...8, step: 1, format: "%.0f")
                        DoubleSliderRow(title: "minimumBandRMS（绝对门限）", value: audioBinding(\.minimumBandRMS), range: 0...0.25, step: 0.001, format: "%.3f")
                    }
                    .padding(6)
                }

                GroupBox("自适应噪声基线") {
                    VStack(spacing: 7) {
                        DoubleSliderRow(title: "warmupMs（启动预热）", value: audioBinding(\.warmupMs), range: 50...1000, step: 5, format: "%.0f")
                        DoubleSliderRow(title: "baselineRiseMs", value: audioBinding(\.baselineRiseMs), range: 20...3000, step: 10, format: "%.0f")
                        DoubleSliderRow(title: "baselineFallMs", value: audioBinding(\.baselineFallMs), range: 20...2000, step: 10, format: "%.0f")
                        DoubleSliderRow(title: "noiseFloorRiseDbPerSecond", value: audioBinding(\.noiseFloorRiseDbPerSecond), range: 0...20, step: 0.05, format: "%.2f")
                        DoubleSliderRow(title: "noiseGateDb（噪声门限差）", value: audioBinding(\.noiseGateDb), range: 0...40, step: 0.5, format: "%.1f")
                    }
                    .padding(6)
                }

                Text("修改即时生效并作用于当前运行的 SCK 音频输入。启动默认保存（预设页）同时包含视觉配置与 Audio Response；--audio-tuning 和 --sensitivity/--attack-ms/--release-ms 等 CLI 覆盖仍优先。原菜单栏的 Audio Response 子菜单已移除，音频调整统一在此页与 CLI。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
        }
    }
}

private struct FloatSliderRow: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let format: String

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.callout)
                .frame(width: 238, alignment: .leading)
                .lineLimit(1)
            Slider(value: $value, in: range)
            EditableNumberField(value: $value, range: range, format: format)
        }
    }
}

private struct PulseCurveEditor: View {
    let title: String
    @Binding var curve: PulseCurve

    var body: some View {
        GroupBox(title) {
            VStack(spacing: 7) {
                FloatSliderRow(title: "exponent", value: $curve.exponent, range: 0.3...2.5, format: "%.2f")
                FloatSliderRow(title: "threshold", value: $curve.threshold, range: 0...0.9, format: "%.2f")
                FloatSliderRow(title: "softness", value: $curve.softness, range: 0.02...0.5, format: "%.2f")
                FloatSliderRow(title: "attackSeconds", value: $curve.attackSeconds, range: 0.002...0.3, format: "%.3f")
                FloatSliderRow(title: "releaseSeconds", value: $curve.releaseSeconds, range: 0.01...0.9, format: "%.3f")
                FloatSliderRow(title: "ceiling", value: $curve.ceiling, range: 0.05...1, format: "%.2f")
            }
            .padding(6)
        }
    }
}

private struct DoubleSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: String

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.callout)
                .frame(width: 238, alignment: .leading)
                .lineLimit(1)
            Slider(value: $value, in: range, step: step)
            EditableNumberField(value: $value, range: range, format: format)
        }
    }
}

/// Slider-adjacent numeric entry: click the value, type an exact number, then
/// press Return or click elsewhere to apply. Out-of-range values are clamped;
/// malformed input is reverted. The slider and text field share the binding.
private struct EditableNumberField<Value: BinaryFloatingPoint>: View {
    @Binding var value: Value
    let range: ClosedRange<Value>
    let format: String
    @State private var text: String
    @FocusState private var focused: Bool

    init(value: Binding<Value>, range: ClosedRange<Value>, format: String) {
        self._value = value
        self.range = range
        self.format = format
        self._text = State(initialValue: EditableNumberField.display(value.wrappedValue, format: format))
    }

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(.callout.monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(width: 64)
            .padding(.vertical, 2)
            .padding(.horizontal, 5)
            .background(
                Color.secondary.opacity(focused ? 0.22 : 0.10),
                in: RoundedRectangle(cornerRadius: 5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(focused ? Color.accentColor : Color.secondary.opacity(0.28), lineWidth: 0.8)
            )
            .focused($focused)
            .onSubmit { commit() }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onChange(of: value) { _, newValue in
                if !focused { text = Self.display(newValue, format: format) }
            }
            .help("点击直接输入数值；回车或点击别处应用。有效范围 \(Self.display(range.lowerBound, format: format))–\(Self.display(range.upperBound, format: format))")
            .accessibilityLabel("参数数值，可直接编辑")
    }

    private static func display(_ value: Value, format: String) -> String {
        String(format: format, Double(value))
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let parsed = Double(trimmed), parsed.isFinite else {
            text = Self.display(value, format: format)
            return
        }
        let lower = Double(range.lowerBound)
        let upper = Double(range.upperBound)
        let clamped = min(max(parsed, lower), upper)
        value = Value(clamped)
        text = Self.display(value, format: format)
    }
}
