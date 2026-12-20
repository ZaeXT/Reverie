# PulseEdge 视觉配置界面（1.2.1 / build 9）

1.2.1 在菜单栏增加了实时视觉配置界面。入口位于菜单栏波形图标菜单：

```text
Effects: On/Off
Audio Response                    (stage ≥ 4)
Open Screen Recording Settings…   (stage ≥ 2)
Open Visual Settings…             ← 新增，紧随屏幕录制权限项
────────────────────────────────
Quit PulseEdge (⌘Q)
```

也可用 `--open-visual-settings` 在启动时直接打开（仅用于排障/截图）：

```bash
cd /Users/akaze/Pulse
./scripts/build-app.sh
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 6 --duration 30 --open-visual-settings
```

## 界面内容（5 个页面）

窗口 920×700（可缩放，最小 780×540），位于 overlay 上方一层，可点击操作。**每次修改立即应用到
当前运行的渲染器**，不需要重启；窗口本身由 PulseEdge 应用持有，不在屏幕采集内。

| 页面 | 可调内容 |
| --- | --- |
| **预设** | 四内置预设选择器、预设说明、恢复该预设默认、恢复 Balanced 默认、载入 JSON、导出当前 JSON、设为/清除启动默认、诊断视图选择 |
| **模块与氛围** | 六个视觉模块独立开关；Highlight strength / luma 阈值、Exposure overlay EV、Bloom strength 与三级权重；Ambient enabled + level；Overlay edge/glow/maxAlpha/toneScale |
| **局部亮度** | 局部自适应 enabled/strength；dark/mid/bright/whiteLuma、contrast/saturation 软阈值；暗区/亮区/近白三组 edge/bloom/exposure/color/highlight 增益；contrast/saturation 额外暗区加成 |
| **边缘与色彩** | Edge Glow 的 enabled、阈值、sourceMix、saturationBoost、coolAccent、半径、邻居借色；1.2.0 原色增益/背景借色/辅助色色相/强度；Dynamic Color Grading 的光层饱和度/色温/对比度；CA 开关与像素偏移 |
| **脉冲曲线** | edge、bloom、exposure、grading、chromatic 各自的 exponent/threshold/softness/attack/release/ceiling |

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
  `~/Library/Application Support/PulseEdge/visual-settings.json`；
- 「清除启动默认」：删除该文件。
- 普通启动时的配置优先级：

  `--config PATH` > `--preset NAME` > 界面保存的启动默认 > 内置 Balanced。

- `--write-default-config`、`--gpu-self-test`、`--fx-quality-self-test`、`--fx-preset-self-test`、
  `--effects-off` 永不被 UI 启动默认影响。`--ignore-user-settings` 可显式忽略启动默认；
  `scripts/quality-ab-test.sh` 已加 `--preset balanced --ignore-user-settings` 保证可复现。
- 1.1.0 旧配置若保存在别的路径，界面仍可通过「载入 JSON…」或 `--config` 使用。
- 当前启动默认文件不存在时（正常状态），清除按钮为禁用。

### 诊断视图

预设页的下拉菜单在运行中切换 `--debug-view` 的同一组模式：
`luminance / adaptation / edge / bloom / light / motion`。它们以 opaque 诊断图覆盖桌面，
**不是正常光效路径**；窗口底部会提示。选择“关闭（正常光效 overlay）”恢复普通 synced overlay。
不用于零脉冲透明验收。

## 不在这个界面里的设置

- 音频检测/包络调参仍在菜单 `Audio Response`（Sensitivity/Attack/Release 步进与 Reset）或
  `--audio-tuning`；本界面不修改 DSP。
- `--post-process` 独立全帧模式的参数仍为 JSON/CLI（其既有语义未改；不是默认路径）。
- 采集分辨率/帧率（`--capture-fps/--capture-scale`）、运动抑制阈值、
  屏幕录制权限（原 `Open Screen Recording Settings…`）不在这个界面；它们可通过既有 CLI/JSON 使用。
- 没有另做完整的 macOS 偏好设置窗口/登录项/Dock 图标；仍是菜单栏 app。

## 证据与验证

- 界面截图（1.2.1 构建，受控画布 + Balanced 预设）：
  [预设页](quality/evidence/ui/settings-preset.jpg)、
  [局部亮度页](quality/evidence/ui/settings-luminance.jpg)、
  [边缘与色彩页](quality/evidence/ui/settings-edge-color.jpg)。
- 自动编译：`swift build` 通过；`./scripts/build-app.sh` 签名通过；Info.plist 1.2.1 / 9。
- UI 交互烟测（macOS System Events，实际点击非模拟代码）：
  1. `--open-visual-settings` 启动，窗口出现在受控画布/overlay 之上，可读取界面元素。
  2. 点击「模块与氛围」页，点击第 6 个复选框（Chromatic Aberration）→ app 日志出现
     `Applied visual settings from UI: ... modules(h/e/b/g/edge/ca)=1/1/1/1/1/1`；
     退出报告 `fxRender.configuration.chromaticAberration.enabled=true`。
     证据：`docs/logs/ui-settings-toggle-test.{log,json}`。
  3. 写入 dark-neon 到启动默认 JSON，普通启动日志显示
     `Loaded UI-saved startup visual settings`，报告 Bloom strength=1.3；
     `--ignore-user-settings` / `--preset` 则保持 Balanced；测试后清理启动默认文件。
  4. 四个页面用 `PULSEEDGE_SETTINGS_TAB`（QA 环境变量）逐一截图，确认无截断/布局异常。
- 既有 1.2.0 回归仍通过（UI 改动未触及 GPU 着色器）：单测 37/37、GPU 自检 13/13、
  `--fx-quality-self-test` 12/12、`--fx-preset-self-test` 11/11；live A/B 脚本已加可复现的
  `--preset balanced --ignore-user-settings`。
- 注意：设置窗口打开时使用 SwiftUI/AppKit 绘制并占用少量 WindowServer；性能回归/60 FPS 测量
  应在关闭设置窗口后进行（界面使用时帧率略降是预期）。窗口在 overlay 上层，因此调试/调参时
  可以直接看到实时光效变化。

## 已知限制

- 界面只覆盖 overlay 可见性的主要参数；`postProcess*` 全帧参数、音频 tuning、采集参数仍走 CLI/JSON。
- 载入 JSON 不弹预览确认，立即应用当前这次运行；如果误载可恢复预设默认。
- 启动默认只保存一份，不提供多个用户 profile；多套配置请导出 JSON 手动切换。
- 不持久化窗口大小/位置之外的其他 UI 状态；窗口位置由 AppKit 的 frame autosave 保存。
- 1.2.1 UI 与 1.2.0 的渲染算法相同；窗口打开期间的 FPS/GPU 数值不代表关闭窗口后的稳态性能。
