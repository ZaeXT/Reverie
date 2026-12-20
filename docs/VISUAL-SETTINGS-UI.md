# Reverie 设置界面（1.2.12 / build 20）

1.2.1 在菜单栏增加了实时视觉配置界面；1.2.2 把 **Audio Response** 调参也合并进同一窗口。
1.2.3 让每个滑块右侧的数值都可点击直接编辑。1.2.4 将窗口正式命名为 **Settings**，
并移除旧的菜单栏 `Audio Response` 子菜单（音频调整统一到「音频响应」页与 CLI）。
1.2.5 把采集帧率与分辨率比例加入「采集」页（重启后生效）。1.2.6 将产品名改为 Reverie；
1.2.7 彻底改名：Bundle ID 为 **`com.reverie.Reverie`**，Swift 包/模块/源码目录为 `Reverie` / `ReverieCore`，
**Bundle ID 变了，需重新给 Reverie 授权屏幕与系统音频录制。**
1.2.8 将帧率上限从 60 FPS 提升到 **120 FPS**；显示链路目标跟随显示器刷新率（最高 120Hz）。
1.2.9 性能专项（Idle/静态复用/Ambient 跳过/性能模式）不改变此设置界面；详见
[1.2.2 性能报告](quality/1.2.2-PERFORMANCE-REPORT.md)。1.2.10 在「边缘与色彩」→1.2.0 源色样式
增加 RGB 色相循环开关与周期滑块（默认仅 Dark Neon 预设开启，30 秒/轮）。1.2.11 在「采集」页
增加 HDR 输出（EDR，重启生效）开关与 hdrPeakGain 滑块；1.2.12 修复该页保存按钮只写
capture-settings.json、导致 HDR 不持久化的问题（现在同时写 visual-settings.json，另有
“保存全部设置到启动默认（含 HDR）”）；详见 [HDR-OUTPUT.md](HDR-OUTPUT.md)。
入口位于菜单栏波形图标菜单：

```text
Effects: On/Off
Open Screen Recording Settings…   (stage ≥ 2)
Settings…                         ← 紧随屏幕录制权限项
────────────────────────────────
Quit Reverie (⌘Q)
```

也可用 `--open-settings` 在启动时直接打开（仅用于排障/截图）：

```bash
cd /Users/akaze/Pulse
./scripts/build-app.sh
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 --duration 30 --open-settings
```

## 界面内容（7 个页面）

窗口 920×700（可缩放，最小 780×540），位于 overlay 上方一层，可点击操作。**视觉/音频每次修改
立即应用到当前运行的渲染器，不需要重启；采集设置从下次启动生效**（见下）。窗口本身由
Reverie 应用持有，不在屏幕采集内。

| 页面 | 可调内容 |
| --- | --- |
| **预设** | 四内置预设选择器、预设说明、恢复该预设默认、恢复 Balanced 默认、载入 JSON、导出当前 JSON、设为/清除启动默认、诊断视图选择 |
| **采集（1.2.5）** | 目标采集帧率 15–120 FPS、分辨率比例 0.25–1.00× 原生、原生/实际采集像素读数、快速选择、保存/清除捕获启动默认；更改需退出重启生效 |
| **模块与氛围** | 六个视觉模块独立开关；Highlight strength / luma 阈值、Exposure overlay EV、Bloom strength 与三级权重；Ambient enabled + level；Overlay edge/glow/maxAlpha/toneScale |
| **局部亮度** | 局部自适应 enabled/strength；dark/mid/bright/whiteLuma、contrast/saturation 软阈值；暗区/亮区/近白三组 edge/bloom/exposure/color/highlight 增益；contrast/saturation 额外暗区加成 |
| **边缘与色彩** | Edge Glow 的 enabled、阈值、sourceMix、saturationBoost、coolAccent、半径、邻居借色；1.2.0 原色增益/背景借色/辅助色色相/强度；Dynamic Color Grading 的光层饱和度/色温/对比度；CA 开关与像素偏移 |
| **脉冲曲线** | edge、bloom、exposure、grading、chromatic 各自的 exponent/threshold/softness/attack/release/ceiling |
| **音频响应（1.2.2）** | Audio Response 全部运行参数：low/highCutHz、rmsWindowMs、hopMs、attackMs、releaseMs、sensitivity、refractoryMs、peakAlignmentDelayMs、warmupMs、baselineRise/FallMs、noiseFloorRiseDbPerSecond、noiseGateDb、confirmFrames、minimumBandRMS；重置默认；载入/导出 Audio JSON |

### 数值直接编辑（1.2.3）

所有滑块（视觉模块、局部亮度、边缘色彩、脉冲曲线、音频响应）右侧原本只读的数值现在是
可直接点击的输入框（浅色圆角边框，获得焦点时高亮）：

1. 单击数值，输入精确数字（例如 `1.28`、`0.035`、`61`）；支持小数点 `.`，也接受逗号 `,`。
2. 按 **Return** 或点击任意其他位置提交；滑块位置、预设/自定义徽标和渲染器同时更新。
3. 超出该参数范围的值会自动 clamp 到滑块范围（例如 lowCutHz 30–300）；非数字输入或空字符串
   会还原为提交前的有效值。回车后输入框会显示格式化后的有效数值。
4. 使用滑块调整时输入框实时同步；无需先点开任何“高级”对话框。

输入框的辅助功能标签为“参数数值，可直接编辑”，点击后即可键盘输入（也可以 Tab 聚焦）。
提示文字会显示该参数的有效范围。

### 采集页（1.2.5）：帧率与分辨率

Settings → **采集** 页提供：

- **目标帧率 captureFPS**：15–120 FPS 滑块/可直接输入数值，快捷按钮 60 FPS（默认，质量优先）、
  30 FPS（较轻负载）、120 FPS（需 120Hz 显示器）。
- **分辨率比例 captureScale**：0.25–1.00× 原生，快捷按钮 1.00×（默认原生细节）、0.75×、0.50×。
- **尺寸读数**：同一屏的原生像素与将采用的采集纹理尺寸（按屏幕原生像素 × 比例后取偶数），
  例如 6016×3384 @1.00× → 6016×3384；@0.50× → 3008×1692。细节/轮廓层 = 采集尺寸，
  Bloom = 其 1/2、1/4、1/8，局部亮度图 = 其 1/16；Overlay drawable 仍是屏幕原生分辨率。
- **保存捕获设置到启动默认** / **清除捕获启动默认** / **恢复默认 60 FPS / 1.0×**。
- 页面会显示「当前设置与正在运行的采集一致」或「有尚未重启生效的捕获更改」。

**120 FPS 的边界**：显示链路使用 CADisplayLink，目标帧率 = min(120, 显示器刷新率)。
1.2.8 实测这台机器当前显示器报告 **60Hz**，因此在同一块 60Hz 屏上把 captureFPS 设为 120，
render 依然最多 60 FPS（SCK 请求目标 120，实际交付也不保证 120）。换接 120Hz 显示器并重启后，
渲染与采集才会以 120 FPS 为目标；6K 原生下 GPU 负载会显著增加。页面会显示当前显示器刷新率与
将采用的显示链路目标。

**为什么需要重启**：`captureFPS`、`captureScale` 在 `ScreenGeometry`、ScreenCaptureKit stream、
`PostFXProcessor`（feature/Bloom/stats 纹理大小）构造前就参与几何与 GPU 管线分配。
运行时重建整条 6K Metal/SCK 管线不属于这次 UI 的功能，所以界面只把选择保存为**启动默认**，
退出并重新打开 Reverie 后生效；当前运行不会突然重建。

启动规则（每个字段独立）：

`--capture-fps` / `--capture-scale` 显式值 > `~/Library/Application Support/Reverie/capture-settings.json`
保存值 > 内置 60 FPS / 1.0×。`--ignore-user-settings`、自检与质量回归流程忽略保存的捕获设置。
例：保存 30 FPS / 0.5× 后，`--capture-fps 60` 只覆盖 FPS，比例仍采用 0.5×。

界面与 `docs/VISUAL-PRESETS.md` 的字段一一对应。当前配置等于某内置预设时右上角徽标和预设选择器
显示该预设；改动任意参数后变为「自定义（已修改）」。`--fx-disable` 也可在本次运行中与界面叠加。

### 预设 / 自定义与实时应用

- 选择预设会立即替换整份配置；单参数滑块/开关调用 `VisualSettingsModel.set` 并即时推送到
  `OverlayRenderer.fxConfiguration`。只有 `modulePulseResponse` 改变时才会重置 pulse 平滑状态；
  调整模块/亮度/颜色等参数不会让正在衰减的节拍重新打拍（没有 re-attack pop）。
- 「恢复该预设默认」：若当前匹配某个内置预设，恢复它；若当前自定义，恢复 Balanced。
- 状态列会显示“已...”，错误（如载入损坏 JSON）显示在窗口底部状态栏。
- 预设只保存在 app 内置代码与 `docs/presets/*.json`，界面不会改写仓库文件。

### 载入 / 导出 JSON

- 「载入 JSON…」：NSOpenPanel 选择 schema 2 或 3 的配置文件；经 `PulseFXConfiguration.load`
  校验并自动把 schema 2 升级为新字段默认，然后实时应用。载入失败不会改当前配置，错误显示在底部。
- 「导出当前 JSON…」：把当前配置写成 schema 3 JSON（与 `--write-default-config` 的格式一致），
  可用于备份或以后再 `--config` 载入。
- 1.2.0 的 `--preset` / `--config` / `--write-default-config` 行为保持不变。

### 启动默认（可选持久化）

- 「设为启动默认」：把当前配置写入
  `~/Library/Application Support/Reverie/visual-settings.json`、
  `audio-response.json` **和** `capture-settings.json`（视觉 + 音频 + 采集）；
- 「清除启动默认」：删除这三个文件。采集页另有只保存/清除 `capture-settings.json` 的按钮。
- 普通启动时的视觉配置优先级：

  `--config PATH` > `--preset NAME` > 界面保存的启动默认 > 内置 Balanced。

- 音频响应的优先级：
  `--audio-tuning PATH` > 界面保存的音频启动默认 > 内置 Audio Response；
  `--sensitivity` / `--attack-ms` / `--release-ms` / `--low-hz` / `--high-hz` / `--rms-ms`
  这些覆盖在基础配置（载入文件或启动默认/默认）之上应用。界面保存的音频启动默认不随
  `--config` / `--preset` 视觉选择失效（音频与视觉预设独立）。
- `--write-default-config`、`--gpu-self-test`、`--fx-quality-self-test`、`--fx-preset-self-test`、
  `--effects-off` 永不被 UI 启动默认影响。`--ignore-user-settings` 同时忽略 UI 保存的视觉与
  音频、采集启动默认；`scripts/quality-ab-test.sh` 已加 `--preset balanced --ignore-user-settings`
  保证可复现。
- 1.1.0 旧配置若保存在别的路径，界面仍可通过「载入 JSON…」或 `--config` 使用。
- 当前启动默认文件不存在时（正常状态），清除按钮为禁用。

### 诊断视图

预设页的下拉菜单在运行中切换 `--debug-view` 的同一组模式：
`luminance / adaptation / edge / bloom / light / motion`。它们以 opaque 诊断图覆盖桌面，
**不是正常光效路径**；窗口底部会提示。选择“关闭（正常光效 overlay）”恢复普通 synced overlay。
不用于零脉冲透明验收。

## 不在这个界面里的设置

- **旧的菜单栏 `Audio Response` 子菜单已在 1.2.4 移除**；音频调整统一到 Settings →「音频响应」页。
  原先同一路径的 Sensitivity/Attack/Release 步进入口不再存在；精确数值可直接点击输入。
  音频检测算法/包络结构没有改变，`--audio-tuning` 与既有 CLI 覆盖继续有效；
  `--tuning-probe` 仍走同一 `AudioReactiveAnalyzer.updateTuning` 运行时路径。
- `--post-process` 独立全帧模式的参数仍为 JSON/CLI（其既有语义未改；不是默认路径）。
- 运动抑制阈值、屏幕录制权限（原 `Open Screen Recording Settings…`）不在这个界面；
  它们可通过既有 CLI/JSON 使用。采集帧率/分辨率已在「采集」页（见上，重启生效）。
- 没有另做完整的 macOS 偏好设置窗口/登录项/Dock 图标；仍是菜单栏 app。

## 证据与验证

- 界面截图（1.2.1 构建的 5 个视觉页面，受控画布 + Balanced 预设；1.2.2 新增第 6 个音频页，
  1.2.3 的数值输入框与 1.2.4 的 Settings 命名晚于这些截图；没有保存整屏截图以免带入用户桌面内容）：
  [预设页](quality/evidence/ui/settings-preset.jpg)、
  [局部亮度页](quality/evidence/ui/settings-luminance.jpg)、
  [边缘与色彩页](quality/evidence/ui/settings-edge-color.jpg)。
- 自动编译：`swift build` 通过；`./scripts/build-app.sh` 签名通过；Info.plist 1.2.12 / 20。
- UI 交互烟测（macOS System Events，实际点击非模拟代码）：
  1. `--open-settings` 启动，窗口出现在受控画布/overlay 之上，可读取界面元素。
  2. 点击「模块与氛围」页，点击第 6 个复选框（Chromatic Aberration）→ app 日志出现
     `Applied visual settings from UI: ... modules(h/e/b/g/edge/ca)=1/1/1/1/1/1`；
     退出报告 `fxRender.configuration.chromaticAberration.enabled=true`。
     证据：`docs/logs/ui-settings-toggle-test.{log,json}`。
  3. 写入 dark-neon 到启动默认 JSON，普通启动日志显示
     `Loaded UI-saved startup visual settings`，报告 Bloom strength=1.3；
     `--ignore-user-settings` / `--preset` 则保持 Balanced；测试后清理启动默认文件。
  4. 视觉页面用 `REVERIE_SETTINGS_TAB`（QA 环境变量）逐一截图，确认无截断/布局异常。
- 1.2.2 音频页通过 System Events 打开并操作滑块（见 `docs/logs/ui-settings-audio-test.*`），
  AX 树读到 16 个 Audio Response 滑块；对 first slider 执行 `AXIncrement`，lowCutHz 60→61，
  日志出现 `Audio tuning updated from UI: ... band=61-110Hz ...`，退出报告
  `audioAnalyzer.tuning.lowCutHz=61`。用新版界面打开音频页、滑块真实鼠标拖动仍需你主观确认。
  另外写入一个部分 audio-response.json 启动默认，普通启动日志出现
  `Loaded UI-saved startup audio tuning`（band=65-110Hz、sensitivity=1.50），
  `--ignore-user-settings` 回到默认；测试后已清理。1.2.4 移除菜单后音频页仍保留，未改调参逻辑。
- 1.2.3 数值直接编辑通过 System Events 找到模块页的 13 个 `AXTextField`；把第一个
  Highlight strength 从 `0.38` 改为 `0.55` 并发送 Return，日志出现
  `Applied visual settings from UI`，退出报告 `highlightExtraction.strength=0.55`。
  证据：`docs/logs/ui-settings-numeric-test.*`。滑块与输入框共享 binding，故滑块变动会
  同步数值；越界 clamp / 非数字还原逻辑由 `EditableNumberField.commit()` 实现。
- 1.2.5 捕获设置：写入 `capture-settings.json` 30 FPS / 0.5× 后普通启动日志
  `Loaded UI-saved startup capture settings: captureFPS=30 captureScale=0.5`，几何日志
  `capture=3008x1692`；`--capture-fps 60` 只覆盖 FPS（60 FPS / 0.5×）；
  `--ignore-user-settings` 回到 60 FPS / 6016×3384。测试后清理了测试文件。
  采集页作为第 7 个 Tab 的布局由 SwiftUI 编译及 `REVERIE_SETTINGS_TAB=1` 启动验证。
- 1.2.8 帧率：当前显示器报告 `refresh=60.0Hz`，`--capture-fps 120` 被接受并启动
  `output=6016x3384@120`、`minimumFrameIntervalSeconds=1/120`；但同一段 10 s 实测
  `render.targetFPS=60`、`render.averageFPS=59.72`、`capture.measuredFPS=60.08`（请求 120）。
  证据：`docs/logs/release-128-120fps-live.{log,json}`（该测量 run 的 passed=false，不作为验收通过报告）。
  因此 120 的支持范围是「配置上限 120 + 120Hz 显示器时显示链路目标 120」；60Hz 屏上不会凭空产生 120 FPS。
- 既有 1.2.0 回归仍通过（UI 改动未触及 GPU 着色器）：单测 38/38、GPU 自检 13/13、
  `--fx-quality-self-test` 12/12、`--fx-preset-self-test` 11/11；live A/B 脚本已加可复现的
  `--preset balanced --ignore-user-settings`。
- 注意：设置窗口打开时使用 SwiftUI/AppKit 绘制并占用少量 WindowServer；性能回归/60 FPS 测量
  应在关闭设置窗口后进行（界面使用时帧率略降是预期）。窗口在 overlay 上层，因此调试/调参时
  可以直接看到实时光效变化。

## 已知限制

- 界面覆盖 overlay 可见性主要参数 + Audio Response + 采集帧率/分辨率（重启生效）；
  `postProcess*` 全帧参数、运动抑制阈值仍走 CLI/JSON。
- 载入 JSON 不弹预览确认，立即应用当前这次运行；如果误载可恢复预设默认。
- 启动默认只保存一份，不提供多个用户 profile；多套配置请导出 JSON 手动切换。
- 不持久化窗口大小/位置之外的其他 UI 状态；窗口位置由 AppKit 的 frame autosave 保存。
- 1.2.1～1.2.8 UI 与 1.2.0 的渲染算法相同；窗口打开期间的 FPS/GPU 数值不代表关闭窗口后的稳态性能。
- 120 FPS 需要 120 Hz 显示器与足够 GPU 性能；6K 原生下 120 FPS 负载显著高于 60 FPS。
