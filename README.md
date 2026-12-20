# Reverie

Reverie 是一个 macOS 原生技术验证项目（PoC）：用 **ScreenCaptureKit + Metal + AppKit**
实时捕获单个显示器与系统音频，通过 GPU 提取边缘、高亮和多尺度 Bloom 光层，在**透明、鼠标穿透、
不抢焦点**的全屏覆盖层中叠加到原始桌面上；光晕的强度、曝光与色彩由统一的低频音频脉冲包络驱动。

**当前状态：POC-01 ～ POC-06 完成，视觉优化版 `1.2.12 (build 20)`。**
1.1.0 已通过真实桌面人工验收（质量修复：零脉冲透明、纯光效合成、60 FPS/原生细节采集、
运动自适应抑制）见 [docs/quality/QUALITY-REPORT.md](docs/quality/QUALITY-REPORT.md)。
1.2.0 新增局部亮度自适应、源色感知 Edge Glow、逐模块脉冲曲线、四套视觉预设与调试视图，
见 [docs/quality/1.2.0-REPORT.md](docs/quality/1.2.0-REPORT.md) 与
[docs/VISUAL-PRESETS.md](docs/VISUAL-PRESETS.md)。1.2.1 新增 app 内实时视觉配置界面，
1.2.2 把 **Audio Response** 调参也合并进同一窗口的「音频响应」页，1.2.3 为所有滑块数值增加点击直接输入精确值；
1.2.4 将窗口正式命名为 **Settings…** 并移除旧的菜单栏 Audio Response 子菜单；见
[docs/VISUAL-SETTINGS-UI.md](docs/VISUAL-SETTINGS-UI.md)。1.2.5 在 Settings →「采集」页
加入目标帧率与采集分辨率比例（0.25–1.00× 原生），保存为启动默认后重启生效。
1.2.6 将产品名改为 **Reverie**。1.2.7 彻底清理旧名：Bundle ID 改为 **`com.reverie.Reverie`**，
Swift 包/模块/源码目录/测试目标改为 `Reverie`、`ReverieCore`、`ReverieCoreTests`，
环境变量、进程队列与设置文件名也全部使用 Reverie。
**Bundle ID 改变后 macOS 会把 app 视为新身份，需在「屏幕与系统音频录制」里重新授权 Reverie。**
1.2.8 把帧率上限从 60 提升到 **120 FPS**：`captureFPS` / `--capture-fps` 支持 15–120；
显示链路目标跟随显示器刷新率（最高 120Hz）。当前显示器若是 60Hz，120 设置仍只能以 60Hz 呈现。
1.2.9 **1.2.2 性能与能耗专项**：Idle 透明后跳过全部渲染/源特征计算，GPU static-frame
复用，Ambient 稳态跳过重复 composite，双 drawable（6K 约 −81 MB），并新增独立于视觉预设的
`--performance-mode performance|balanced|quality` 与带滞回的自适应质量。详见
[docs/quality/1.2.2-PERFORMANCE-REPORT.md](docs/quality/1.2.2-PERFORMANCE-REPORT.md)。
1.2.10 **Dark Neon 预设**：生成光层增加可选的 RGB 色相缓慢循环（默认 30 秒一轮，
只旋转光层，不重构桌面；Settings → 边缘与色彩可调开关和周期），其余预设默认关闭。
1.2.11 **HDR 输出（EDR）**：可选将光效层切到 rgba16Float / extendedLinearSRGB +
`wantsExtendedDynamicRangeContent`，用显示器 EDR headroom 呈现更亮的边缘与 Bloom
（`--hdr --hdr-peak-gain 1–4`，默认 2×；Settings →「采集」页 HDR 组，重启生效）。详见
[docs/HDR-OUTPUT.md](docs/HDR-OUTPUT.md)。
1.2.12 修复 HDR 设置“保存再重启未启用”：采集页保存按钮同时写入 capture-settings.json 与
visual-settings.json（含 HDR 开关/峰值），HDR 组也新增“保存全部设置到启动默认”。
第一轮分阶段记录见
[docs/POC-REPORT.md](docs/POC-REPORT.md)。
没有第三方依赖；不关闭 SIP、不装内核扩展/虚拟声卡、不需要 Metal 离线工具链。

## 1. 环境与产物

- 实测环境：MacBook Pro（M1 Pro，16 核 GPU，32 GB）、**macOS 27.3 (26C62)**、Xcode 27.3 /
  Swift 6.4.4、SDK 27.3；外接 27C3A Pro 6016×3384 原生 / 3008×1692 点 / 60 Hz / 2× Retina。
- 部署目标：macOS 14.0+（实际只在上述 macOS 27.3 机器上验证）。
- 构建产物：`build/Reverie.app`（Bundle ID `com.reverie.Reverie`，约 1.5 MB，
  Apple Development 签名；找不到签名身份时脚本退回 ad-hoc）。
- 着色器以 `Sources/Reverie/Shaders.metal` 随 app 携带，在启动时用
  `MTLDevice.makeLibrary(source:)` 编译（本机 Xcode 没有可选 Metal Toolchain，因此不依赖它）。

## 2. 快速开始

```bash
cd /Users/akaze/Pulse

# Release 构建 → 组装 .app → 签名 → codesign --verify
./scripts/build-app.sh

# 43 个核心单元测试（Swift Testing/XCTest，无第三方依赖）
./scripts/test.sh

# 画质回归自测：零脉冲严格透明、ambient、六模块 A/B、滚动/移动/切换运动抑制
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 --fx-quality-self-test \
  --report "$PWD/docs/logs/my-fx-quality.json"

# 1.2.0：4 预设 × 8 场景 × 3 脉冲矩阵 + 运动/白区/色相检查；可同时导出调试 PNG
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 --fx-preset-self-test \
  --report "$PWD/docs/logs/my-preset-quality.json" --debug-dump-dir "$PWD/docs/tmp/debug"

# 1.2.0 四预设 live 受控画布截图（pulse=.5）；以及选一个预设正常使用
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 --preset dark-neon --duration 20

# 真实屏幕 Effect OFF/ON 对比（受控静态画布；截图 + 数值比较）
./scripts/quality-ab-test.sh "$PWD/docs/quality/final-ab"

# 无窗口 GPU 自测（真实 Metal shader + PostFXProcessor；写 JSON 报告）
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 --gpu-self-test \
  --report "$PWD/docs/logs/my-gpu-selftest.json"

# 正常启动（经 LaunchServices；默认 stage 6 = 完整音频驱动特效）
./scripts/run-app.sh

# 打开实时设置窗口（与菜单栏 Settings… 相同；见设置界面文档）
./scripts/run-app.sh --open-settings --duration 60
```

**权限（首次通过 LaunchServices 运行必须人工完成）**

1. 先运行 `./scripts/run-app.sh`。若没有「屏幕与系统音频录制」权限，app 会调用
   `CGRequestScreenCaptureAccess()` 弹出系统提示；菜单栏标题会变为
   “Screen Recording permission required”。
2. 在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」里启用/添加
   `build/Reverie.app`；如出现系统音频录制提示，请允许「系统音频录制」。
   也可在菜单栏波形图标 → **Open Screen Recording Settings…** 直接打开该设置页。
3. 授权后从菜单栏退出并重新运行 `./scripts/run-app.sh`。**不需要麦克风、辅助功能或网络权限**；
   常规运行不上传任何屏幕/音频数据。
4. 菜单栏图标（LSUIElement，无 Dock 图标）提供：`Effects: On/Off`、
   `Open Screen Recording Settings…`、**`Settings…`（实时设置窗口；含音频响应）**、
   `Quit Reverie (⌘Q)`。
   只有 `--stage 4` 额外提供 `Trigger Test Pulse`。

**自动化/开发启动（本报告中的 live 证据均用此方式）**

```bash
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 --duration 10 --demo-canvas \
  --report "$PWD/docs/logs/my-report.json" --log "$PWD/docs/logs/my-run.log"
```

`REVERIE_DIRECT=1` 直接执行 `.app` 内二进制，让进程继承开发终端已有的屏幕录制授权；
它不等同于双击 `.app` 的 TCC 授权。常规用户启动请用不带该变量的 `./scripts/run-app.sh`。
构建脚本还支持 `REVERIE_CONFIG` / `REVERIE_SIGN_IDENTITY` 环境变量。
`--duration` 到期、`SIGTERM`/`SIGINT` 或菜单 Quit 都走同一 `applicationWillTerminate` 清理路径。

## 3. 阶段 / 模式与常用命令

| 阶段 | 内容 | 运行示例 |
| --- | --- | --- |
| POC-01 | 透明鼠标穿透的全屏 Metal 覆盖层（自检纹样） | `--stage 1 --demo-canvas --duration 5` |
| POC-02 | ScreenCaptureKit 采集、自身排除、CVMetalTextureCache 桥接 | `--stage 2 --demo-canvas --exclusion-probe --duration 8` |
| POC-03 | 六模块 GPU 后处理（默认透明 overlay 模式） | `--stage 3 --demo-canvas --duration 10` |
| POC-04 | 固定 2 Hz 节拍 + 统一包络（不依赖音频） | `--stage 4 --demo-canvas --duration 10 --pulse-trace "$PWD/pulse.csv"` |
| POC-05 | 真实系统音频低频带通/RMS/瞬态/包络 | `--stage 5 --demo-canvas --duration 18 …` 并播放音频 |
| POC-06 | 完整管线 + 1 Hz 性能采样 | `--stage 6 --demo-canvas --duration 32 …`（默认） |

### 3.1 受控视觉验收（不泄露用户桌面）

`--demo-canvas` 在 overlay 下方（level 2）显示一张 Reverie 自有的受控画布：窗口样式面板、
中英文文字、圆形/方形/三角形、色板、移动卡片。仓库里所有视觉证据均由它或探针产生，
图内无关系统通知已遮盖。`--exclusion-probe` 会临时把 overlay 画成不透明洋红并验证捕获帧中
没有任何洋红像素；`--capture-dump PATH` 可保存第一帧捕获 PNG。

### 3.2 视觉模块（独立 JSON 配置）

`docs/fx-default.json` 是全部默认参数；`--config PATH` 加载自定义文件；
`--write-default-config PATH` 写出默认值。`docs/fx-showcase.json` 打开可选的
Chromatic Aberration 并加强 Bloom/色度，用于验证模块开关。

| 模块 | 初始参数（节选） | 说明 |
| --- | --- | --- |
| Luminance Highlight Extraction | luma 0.76–0.97，strength 0.38 | Rec.709 亮度软阈值提取高亮光层 |
| Audio-reactive Exposure | overlay +0.70 EV / post +0.35 EV at pulse=1 | `exp2(pulse×EV)`；覆盖层用 `1-exp(-x)` 软肩，全帧模式用 0.75 拐点 soft-clip |
| Multi-scale Bloom | 3 级 1/2、1/4、1/8；权重 .45/.33/.22；强度 1.10 | 4-tap downsample + 可分离 9-tap Gaussian；仅新采集帧计算并缓存 |
| Dynamic Color Grading | overlay sat 1.22+pulse×.26、+pulse×.08 暖色；post sat 1.06+pulse×.12… | 覆盖层**只分级生成的光**；`--post-process` 才分级源帧像素 |
| Source-color-aware Edge Glow | 10–14 px 半径、4 对角平滑加权邻色；源色×1.65–2.05 + 可旋转 accent；1.2.0 增原色增益/背景借色 | Scharr 3×3 阈值 .045–.065 / .17–.21；RGBA16F 光层（RGB 光，A 边缘强度）；不使用统一颜色粗线 |
| Optional Chromatic Aberration | 默认关闭；showcase 中 overlay 3.5 px @pulse=1 | R/B 通道径向偏移，随 pulse 缩放；覆盖层只偏移光层，不碰桌面像素 |

**1.1.0 画质修复对默认值的调整**（以下以 `docs/fx-default.json` 为准；上表是模块参数量级）：

- **纯节拍默认**：`ambient.enabled=false`。pulse=0 时 overlay shader 直接返回 RGBA `(0,0,0,0)`，
  旧 `baseLevel=0.18` 已移除；`--ambient` 才启用 0.18 雾化底（`ambient.level`）。
- **有界光效**：`overlayBlend = {edgeOpacity:0.50, glowOpacity:0.30, toneScale:1.8, maxAlpha:0.60}`；
  alpha 不再由 tone-mapped 亮度推 coverage，高 alpha 光色有 hot-luma 保护（最多只让白底让位约 3.5%）。
  Overlay 路径不绑定/不采样 source 纹理；source 只供独立的 `--post-process` 全帧模式使用。
- **默认采集**：60 FPS 目标（上限 120 FPS，受显示器刷新率限制）、原生 6016×3384 细节层（`--capture-fps`、`--capture-scale` 可调）；
  Bloom 仍为独立低分辨率金字塔 3008×1692 → 1504×846 → 752×423。
- **运动自适应**：`motionSuppression={enabled:true, differenceLow:0.008, differenceHigh:0.030,
  dilationTexels:8, strength:1.0}`；逐帧低分辨率 luma 差分（两张 luma ping-pong、不累加历史），
  变化区光效归零；`--no-motion-suppression` 可关闭。SCK dirtyRects 对全屏 layer-backed demo
  会退化成全屏，不用于抑制（见质量报告）。
- **六模块开关**：`--fx-disable highlight,exposure,bloom,grading,edge,chromatic`（或 `all`）；
  `--fx-quality-self-test` 逐个禁用并与 baseline 做逐像素 A/B。

默认模式是**透明 overlay**：不重新显示源帧，pulse=0 时整个输出（RGB+Alpha）精确为 0；
纯 GPU private 纹理，无 GPU→CPU 回读（仅诊断自测读回）。默认 60 Hz 目标新帧时：
1 feature + 2 motion（luma/mask）+ 7 bloom（3× downsample + 4 blur）源更新 pass；
每个 display tick 1 个 composite pass，其他 tick 复用光层缓存。

**独立全帧后处理模式**：`--post-process` 是显式 opt-in 的独立模式。它把采集帧重新显示并经
全帧动态色彩分级、CA、Bloom 与曝光。它**不再满足“不重画桌面”的默认约束**，因此延迟与
亮度表现单独记录（见 POC-03 报告）；默认 overlay 不受影响。

### 3.2.1 1.2.0 局部亮度自适应与视觉配置

- **算法**：仅在新采集帧上由 GPU 计算 detail/16（6K 下 376×211）的 RGBA16F 局部统计图
  （R=局部平均 luma、G=局部 luma 标准差、B=局部平均饱和度；9-tap 预筛 + H/V 9-tap Gaussian），
  feature 与 composite 采样同一张图，纯前馈、无历史、不读合成输出，因此不会亮度泵动。
  暗/亮/近白三段连续 smoothstep 权重分别调整 edge、bloom、exposure、highlight、color 增益；
  暗区高对比/高饱和再加成；white 近白区把 bloom/highlight/exposure 压到近零，只留细边光。
- **源色 Edge Glow**：平滑加权 4 对角邻色、背景亮时提高借色比例、`originalColorGain` 原色增强、
  `accentHueDegrees` 可配置辅助色色相偏移；白字/高亮仍走 hot-luma 保护，绝不重绘源像素。
- **脉冲层次**：同一份音频包络经 `ModulePulseMapper` 生成 edge（快）、bloom（柔）、exposure
  （短/峰值偏向）、grading（平滑）、chromatic（强瞬态阈值）各自的活动；六个模块仍独立开关。
- **四预设**：`--preset balanced|dark-neon|light-adaptive|immersive` 或 `--config docs/presets/<name>.json`。
  Balanced 默认；Immersive 默认 Ambient level .10（可选，`--no-ambient` 后零脉冲严格透明）。
  参数表见 [docs/VISUAL-PRESETS.md](docs/VISUAL-PRESETS.md) 与 `docs/presets/*.json`。
- **调试视图**：`--debug-view luminance|adaptation|edge|bloom|light|motion`（opaque 诊断图；
  默认 off；`adaptation` 图例 R=暗区权重、G=局部对比度、B=亮区权重）。`--fx-preset-self-test`
  （可加 `--debug-dump-dir`）输出 4×8×3=96 个受控样本 + 16 个运动样本的完整 JSON 与 PNG。
- **兼容性**：配置 schema 3；1.1.0 的 schema 2 遇到的新字段自动补默认并升级。1.1.0 的
  60 FPS/原生细节/独立 Bloom/运动抑制/鼠标穿透/系统音频 DSP 全部保留。

### 3.3 音频响应与固定节拍

- 默认初始：**60–110 Hz**、30 ms 短时 RMS（5 ms hop）、30 ms Attack、220 ms Release、
  45 ms 峰值对齐延迟、160 ms refractory、2 hop 确认、2% 带内 RMS 绝对门限、灵敏度 1.0。
- 信号链：SCK 48 kHz/2 声道 Float32（排除本进程音频）→ mono → 4 阶带通（2×HP+2×LP biquad）
  → 30 ms 滑动 RMS → 自适应 baseline/noise floor + 动态阈值 + 确认/refractory/re-arm
  → `TransientPulseEnvelope`（delay→Attack 至 95%→Release 指数衰减，dt 按秒，采样率无关）。
- 音频路径不使用全频段音量，不硬编码 BPM；BPM 只出现在测试 WAV/固定节拍模拟器的输入里。
- 固定节拍模拟保留：`--stage 4` 用 2 Hz 确定性触发走同一个 `TransientPulseEnvelope`，
  用于独立 GPU/包络/延迟测试。
- 实时调音：Settings →「音频响应」页，或 API `AudioReactiveAnalyzer.updateTuning(_:)`；
  原菜单栏 Audio Response 子菜单已在 1.2.4 移除。CLI 可 `--sensitivity N --attack-ms N --release-ms N --low-hz N --high-hz N --rms-ms N`
  或 `--audio-tuning docs/audio-tuning-default.json`。
- 音频静默保护：超过 80 ms 没收到 SCK PCM 时，60 Hz 静音 feeder 继续推进分析器与 envelope，
  避免脉冲卡在最后一帧。
- 受控测试素材：`docs/fixtures/pulse_120bpm_80hz_12s.wav`（20 个 120 BPM 80 Hz kick，
  加上 30/300/420/1000/1200 Hz 带外内容；10 s 后 2.5 s 静音），
  默认 tuning JSON：`docs/audio-tuning-default.json`。
- 若测试时用户正用 Apple Music 或其他应用播放音频，默认系统音频捕获会把它与测试 WAV 混合。
  定量验证时可用 `--exclude-audio-app com.apple.Music`（或其它应用名/bundle ID，可重复）做
  **测试隔离**：用 `SCContentFilter(display:excludingApplications:exceptingWindows:)` 同时排除
  Reverie 的 overlay 和指定应用，并保留 demo canvas。默认运行仍然捕获全部系统音频。

完整受控音频验收（在 `docs/logs/` 之外自行运行）：

```bash
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 5 --duration 18 --demo-canvas \
  --exclude-audio-app com.apple.Music --pulse-trace "$PWD/pulse.csv" \
  --report "$PWD/report.json" --log "$PWD/run.log" &
# 等 run.log 出现 "Capture ready" 后：
afplay -v 1 "$PWD/docs/fixtures/pulse_120bpm_80hz_12s.wav"
# 结束后查看 report.json 的 passed / audioAnalyzer.triggerCount / pulseDynamics
```

### 3.4 其他 CLI

`--help` 列出全部选项。其它有用项：`--report PATH`、`--log PATH`、`--duration SEC`、
`--input-probe`（合成点击穿过 overlay 的 Accessibility 探针，仅 direct 启动可用）、
`--pulse-trace PATH`（60 Hz CSV）、`--tuning-probe`（运行 3 s 后走与 Settings 音频响应相同的运行时路径调整
Sensitivity +0.10 / Attack −5 ms / Release −20 ms）、`--gpu-self-test`（无窗口 GPU 断言）。
1.1.0 新增：`--capture-fps N`（1.2.8 起 15–120，默认 60）、`--capture-scale F`（0.25–1.0，默认 1.0）、
`--fx-disable LIST`、`--ambient` / `--no-ambient`、`--motion-suppression` /
`--no-motion-suppression`、`--fx-quality-self-test`、`--effects-off`、
`--demo-canvas-static`、`--pulse-override F`（画质 A/B 诊断用固定 pulse）。
1.2.0 新增：`--preset NAME`（balanced / dark-neon / light-adaptive / immersive）、
`--debug-view MODE`（luminance / adaptation / edge / bloom / light / motion，off 为默认）、
`--fx-preset-self-test`、`--debug-dump-dir DIR`（配合 preset self-test 导出 PNG 调试视图）。
1.2.1 新增（1.2.4 起为 `--open-settings`）：
`--open-settings`（启动时打开 Settings 窗口）、`--ignore-user-settings`
（忽略界面保存的启动默认）；配置界面写出的启动默认在
`~/Library/Application Support/Reverie/visual-settings.json`，普通启动时在无
`--config` / `--preset` 的情况下自动载入（见 [docs/VISUAL-SETTINGS-UI.md](docs/VISUAL-SETTINGS-UI.md)）。

1.2.9 新增：`--performance-mode MODE`（`performance` / `balanced` 默认 / `quality`，独立于
`--preset`，亦可写入 config 的 `performance` 对象）；`--start-effects-off`（测量用：启动后
立即关闭 Effect，保留 capture/audio）。Idle/静态/Ambient 跳过默认开启，不需要 CLI。

1.2.11 新增：`--hdr` / `--no-hdr`、`--hdr-peak-gain F`（1–4，默认 2）与 config 的
`hdr {enabled, peakGain}`。HDR 是显式 opt-in；默认关闭，`--post-process`/debug view 自动回退 SDR。

## 4. 目录结构

```text
Package.swift                         SwiftPM 包（ReverieCore + Reverie + 测试）
Sources/ReverieCore/               纯算法核心（可单测）
  AppConstants.swift                 稳定 Bundle ID / 版本 / 初始值
  DisplayGeometry.swift              原生→采集偶数尺寸
  CaptureSettings.swift             采集 FPS/比例设置（1.2.8 起 15–120，0.25–1.0×）
  PerformancePolicy.swift           1.2.9 性能模式、自适应质量状态机（hysteresis/hold/recovery）
  PulseFXConfiguration.swift         六个 FX 模块独立 JSON 参数
  EdgeMath.swift                     Scharr / 阈值 / alpha 参考数学
  PulseEnvelope.swift                旧版包络/内部定时（POC-01/02 纹样）
  TransientPulseEnvelope.swift       统一 delay→attack→release 包络 + FixedBeatPulseSource
  AudioResponseTuning.swift          音频 tuning JSON（支持 partial decode + clamp）
  BiquadFilter.swift                 4 阶可配置带通（Double 精度）
  AudioReactiveAnalyzer.swift        带通→RMS→自适应瞬态→envelope，线程安全实时更新
  LocalLuminanceAdaptation.swift     1.2.0 局部亮度/对比度/饱和度自适应配置
  VisualPulseResponse.swift          PulseCurve / ModulePulseState / ModulePulseMapper
  FXPresets.swift                    Balanced/Dark Neon/Light Adaptive/Immersive 内置预设
Sources/Reverie/                    AppKit / Metal / SCK 可执行目标
  main.swift, CLIOptions.swift, AppDelegate.swift, StatusBarController.swift
  OverlayWindow.swift, OverlayMetalView.swift, OverlayController.swift
  OverlayRenderer.swift              handoff/呈现/GPU 时间统计
  PostFXProcessor.swift              全部 GPU 特效 pass 与纹理
  EdgeMetal.swift                    Metal pipeline 工厂（运行时编译 MSL）
  Shaders.metal                      全部 MSL
  ScreenCaptureController.swift      SCK 采集、overlay 排除、音频流
  CaptureFrameHandoff.swift          采集→显示 tick 的单槽最新帧交接
  CaptureTextureBridge.swift         CVMetalTextureCache 零拷贝桥
  AudioSampleDecoder.swift           CMSampleBuffer LPCM → mono Float32
  CaptureDiagnostics.swift           POC-02 排除探针/首帧 dump
  DemoCanvas.swift                   受控视觉画布
  ClickThroughProbe.swift            overlay 鼠标穿透合成点击探针
  PerformanceMonitor.swift           CPU/内存/GPU/FPS 采样
  GPUEdgeSelfTest.swift              无窗口 Metal 管线自检
  FXQualitySelfTest.swift            画质回归：零脉冲/ambient/模块 A/B/运动抑制
  FXPresetQualityTest.swift          1.2.0 4 预设 × 8 场景 × 3 pulse + 运动矩阵
  VisualSettingsWindow.swift        设置窗口 controller / SwiftUI model / 预设/音频/文件/持久化
  VisualSettingsView.swift          七页实时配置界面（预设/采集/模块/亮度/边缘色彩/脉冲/音频响应）
  VisualSettingsPersistence.swift   UI 启动默认（visual-settings.json + audio-response.json）
  Resources/Info.plist, Reverie.entitlements
Tests/ReverieCoreTests/             43 个 XCTest
scripts/build-app.sh, run-app.sh, test.sh
scripts/quality-ab-test.sh, image-quality-compare.swift  live OFF/ON 画质对比
scripts/preset-live-capture.sh       1.2.0 四预设 live 受控画布截图
docs/POC-REPORT.md                    分阶段技术验证报告（本文件是摘要）
docs/quality/QUALITY-REPORT.md        1.1.0 画质根因/证据/修复/对比报告
docs/quality/1.2.0-REPORT.md          1.2.0 自适应算法/预设/测试/性能回归报告
docs/VISUAL-PRESETS.md                四预设与全部新参数的视觉配置指南
docs/VISUAL-SETTINGS-UI.md            1.2.1/1.2.2 实时配置界面（含 Audio Response）说明与验证
docs/quality/1.2.2-PERFORMANCE-REPORT.md  1.2.9 性能/能耗专项报告（基线、优化、回归、边界）
docs/presets/*.json                   四个完整 schema3 预设配置
docs/quality/evidence/                画质证据图（OFF/ON、运动、预设 contact sheet、debug/）
docs/quality/evidence/ui/             1.2.1 设置窗口截图（预设/局部亮度/边缘与色彩）
docs/fx-default.json, fx-showcase.json, audio-tuning-default.json
docs/fixtures/pulse_120bpm_80hz_12s.wav
docs/evidence/                        受控画布截图、波形图、对照图
docs/logs/                            每阶段 JSON / 日志 / CSV / 性能采样
```

## 5. 实测结果摘要（详见报告）

- **视觉优化版 1.2.0 默认 Balanced（同机 1.1.0 worktree 交替 live，15 s + 受控 WAV）**：
  `--fx-preset-self-test` **11/11**（4 预设×8 场景×3 pulse=96 样本 + 16 运动样本）；
  live OFF/ON：pulse=0 平均通道差 **0.00172/255**、>2/255 像素 0.0106%；pulse=1
  Scharr 清晰度 **1.289×**、平均亮度 **+1.522/255**、min −7.358/255。性能两轮
  render **59.74 / 60.00 FPS**、capture 53.17 / 51.79 FPS、CPU 19.26 / 20.49% 单核、
  Footprint 718.5 / 719.2 MB、App Metal 9.09 / 10.49 ms/帧；1.1.0 对照 59.89 / 59.38、
  54.38 / 52.09、20.08 / 18.79、713.9 / 735.7、9.04 / 7.71 → App Metal 平均增加
  **+1.41 ms（约 +17%）**，60 FPS 目标保持。一次外部性异常轮 50.25 FPS（见报告 6.6）。
  **1.2.0 尚未经过真实桌面人工验收**；详情 [1.2.0-REPORT](docs/quality/1.2.0-REPORT.md)。
- **质量修复版 1.1.0 默认（17 s live，60 FPS 目标 / 1.0× 原生细节）**：
  `passed=true`；capture 6016×3384、实测 **54.50 FPS**；render 59.85 FPS；
  handoff 894 提交 = 894 消费（replaced 0）；App Metal 6.83 ms/帧（≈40.9% 60 Hz 预算）；
  CPU 20.42% of one core；Footprint 平均 713.9 MB；系统 GPU 平均 71.1%；
  capture→submit 5.29 ms、source display→submit 12.64 ms（不含扫描输出）。
  20 次受控音频触发均间隔 499.15 ms，pulse max 0.934，最终 →5.7e-12，GPU 错误 0。
  **零脉冲 OFF/ON 在 9,413,391 个像素上 0 像素不同；pulse=1 的 Scharr 清晰度比 1.25、
  平均亮度 +1.39/255、无变暗/糊化。** 60×1.0 默认稳态：render 60.00 / capture 54.93 FPS；
  全矩阵与逐模块 A/B 见 [QUALITY-REPORT](docs/quality/QUALITY-REPORT.md)。
- **单测**：43/43 通过；`--fx-quality-self-test` 12/12；`--fx-preset-self-test` 11/11；
  1.2.0 GPU 自检 13/13；1.1.0 GPU 自检 13/13；
  POC-01 overlay 合成点击 1/1 命中下方窗口。
- **排除**：洋红探针 0/35,391 匹配；SCK 枚举自身窗口后显式 `excludingWindows`，捕获 dump 无 overlay。
- **视觉**：质量修复见上；历史 POC-03 的“始终带 baseLevel 雾化”已由纯节拍默认取代，
  `--ambient` 才恢复雾化。
- **音频（隔离 120 BPM 受控 WAV）**：SCK 音频 867 包 / 832,320 样本 / 0 解码失败；
  20 次触发间隔 **500.00 ms**；统一包络 20 次脉冲；最后一个脉冲衰减至 0；
  live 触发→脉冲峰值平均约 **94 ms**。运行时调参 probe 通过（1.10 / 25 ms / 200 ms）。
- **历史性能（POC-06，修复前 1.0.0 默认 30 FPS/0.5×；已被 1.1.0 默认取代）**：
  overlay 稳态 **59.995 FPS**、采集稳态 **28.77 FPS**（目标 30）；CPU 稳态
  **16.16% of one core**（全部 10 逻辑核约 1.62%）；Physical Footprint 平均 **510.6 MB**；
  App Metal 命令 **3.97 ms / 帧（约 23.9% 的 60 Hz 预算）**；系统范围 GPU 平均 64.7%
  （无 app 背景基线 53.6%，非严格 A/B）；capture→submit 平均 7.6 ms、
  source display→submit 13.3 ms（不含扫描输出）。优化去掉重复 feature 采样和每帧数组分配后
  GPU 命令时间 4.79→3.97 ms（−17%）。

## 6. 已知限制 / 人工待确认

- 自动验收使用 direct 启动继承终端 TCC；**LaunchServices 首次「屏幕与系统音频录制」授权后**
  的默认路径需要用户按第 2 节授予并确认。
- 旧 30 Hz 采集的错位光晕已改为默认 60 FPS 目标 + 逐帧 luma 差分运动抑制（滚动/移动/切换
  的逐像素 GPU 测试通过）；实际 6K 原生 capture 仍约 52–55 FPS（目标 60）。极慢亚像素
  移动可能低于 motion 阈值而不触发抑制；阈值可调。没有做高速相机级延迟测量。
- 测试时用户正在播放 Apple Music；定量音频验收对测试 WAV 做了应用隔离，**没有暂停或改动用户音乐**。
  默认全系统混音下 Apple Music 单独驱动的现场观感需人工确认（本机捕获/分析/GPU 路径已验证）。
- 参考视频/音轨文件本体未提供；音频 tuning 来自任务消息中的量化描述（120 BPM、60–110 Hz、
  RMS/Attack/Release 与约 100 ms 峰值延迟），延迟数据以本机轨迹为准。
- 单显示器、单一分辨率/刷新率；未验证长时间 soak、热节流、系统休眠唤醒、多显示器。
- 没有完整设置 UI（用 JSON + 菜单实时调参）；没有 BPM 检测；`--post-process` 是显式独立模式。
- **1.2.0 仍待真实桌面人工验收**；局部亮度自适应当前依赖 detail/16 的平滑统计图，
  更细窄的深浅区域可能得到较宽的中间增益。高对比度白字在 pulse=1 时 Scharr 比会随预设
  降至约 .73–.93（Bloom 填黑边是预期效果）；亮白页面仍有有界的细边光变暗（平均 <1/255，
  white 区 bloom/highlight/exposure 已压到近零）。1.2 的 App Metal 成本平均比 1.1.0 高
  +1.41 ms/帧（约 +17%），仍以 60 FPS 为目标；一次 50.25 FPS 外部性异常已记录。
  1.2 默认 Immersive 带 Ambient .10（可选 `--no-ambient`），不是零脉冲全透明预设。
- 不把编译通过/自动测试通过当作人工视觉验收通过；最终人工验收清单与标准在
  [docs/POC-REPORT.md](docs/POC-REPORT.md) 第 5 节与
  [docs/quality/QUALITY-REPORT.md](docs/quality/QUALITY-REPORT.md) 第 5 节，
  以及 [docs/quality/1.2.0-REPORT.md](docs/quality/1.2.0-REPORT.md) 第 7 节。
