# PulseEdge PoC 技术验证报告

> 本报告只记录已实际执行的命令与观察结果；每个阶段分为「编译」「自动测试」
> 「已观察到的运行结果」和「仍需人工确认」几类，不把编译通过当作视觉或音频验收通过。
> 测试机器同时有用户的日常窗口在运行；为保护隐私，仓库内的视觉证据使用
> `--demo-canvas` 提供的内置受控画布，而不是用户桌面截图。

## 1. 实际环境

| 项目 | 实测值 |
| --- | --- |
| 机器 | MacBook Pro (MacBookPro18,1)，Apple M1 Pro，32 GB，16 核 GPU |
| 操作系统 | **macOS 27.3 (26C62)**，不是任务描述中的 26.5.2 |
| Xcode / Swift | Xcode 27.3 (27C47)，Swift 6.4.4，MacOSX SDK 27.3 |
| 默认显示模式 | 外接 27C3A Pro；6016×3384 原生像素，3008×1692 点，60 Hz，2× backing scale |
| 镜像显示 | 内建 Liquid Retina XDR 与外接屏镜像；ScreenCaptureKit 当前只列出 1 个可捕获显示器 |
| 输入设备 | DTC 480 USB 为默认输出；系统另有 MacBook Pro Speakers、BlackHole 等设备，PoC 不依赖虚拟声卡 |
| Shell / 工具 | 本会话命令由 `/bin/zsh` 执行；构建脚本显式使用 `#!/bin/bash`，不依赖 fish 语法 |
| 可选组件 | 此 Xcode 未安装离线 Metal Toolchain，`xcrun metal` 报缺失；因此着色器随 app 携带 MSL 源码，在启动时用 `MTLDevice.makeLibrary(source:)` 编译（仍完全使用 Apple Metal 框架） |
| 代码签名 | 本机有 Apple Development 身份；`scripts/build-app.sh` 自动选用并签名，未找到时退回 ad-hoc |

环境检查命令：`sw_vers`、`sysctl`、`system_profiler`、`swift --version`、
`xcodebuild -version`、`xcrun --show-sdk-path`、`CGDisplayCopyDisplayMode`、
NSScreen 枚举、`SCShareableContent` 探测。

## 2. 构建与运行

```bash
cd /Users/akaze/Pulse

# 1) 构建 release 二进制、组装并签名 build/PulseEdge.app
./scripts/build-app.sh

# 2) 核心单元测试
./scripts/test.sh

# 3) 默认启动（通过 LaunchServices；TCC 看到稳定 bundle id）
./scripts/run-app.sh

# 4) 自动验收示例：运行 4 秒后退出并写 JSON 报告
./scripts/run-app.sh --stage 1 --duration 4 \
  --report "$PWD/docs/logs/poc01-selfcheck.json" \
  --log "$PWD/docs/logs/poc01-run.log"

# 5) 需要 stdout/stderr 或合成点击探针时可直接执行 .app 内二进制
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 1 --duration 3 --input-probe \
  --report "$PWD/docs/logs/poc01-input-probe.json" \
  --log "$PWD/docs/logs/poc01-input-probe.log"
```

默认模式不带 `--duration`，会持续运行直到在菜单栏选择 **Quit PulseEdge** 或收到
`SIGTERM`/`SIGINT`；`applicationWillTerminate` 统一停止并释放资源。

## 3. 分阶段结果

### POC-01 — 透明、鼠标穿透、不抢焦点的全屏 Metal 覆盖层

**实现**

- `OverlayWindow`：无边框、`isOpaque=false`、`backgroundColor=.clear`、`hasShadow=false`、
  `ignoresMouseEvents=true`、`canBecomeKey=false`、`canBecomeMain=false`；
  `level=.floating`（3，位于普通应用窗口之上、系统菜单栏/Dock/权限弹窗之下），
  `collectionBehavior=[.canJoinAllSpaces,.stationary,.fullScreenAuxiliary,.ignoresCycle]`。
  用 `orderFrontRegardless()` 显示，不调用 `makeKeyAndOrderFront`，不激活应用。
- `OverlayMetalView`：根 layer 为 `CAMetalLayer`，`bgra8Unorm`、sRGB、非不透明，
  drawable 为 6016×3384（由 `convertToBacking(bounds)` 得到，与原生模式一致），
  `contentsScale=2.0`；由挂到主 RunLoop `.common` 模式的 `CADisplayLink` 以显示器刷新率驱动。
- `OverlayRenderer`：每帧 `nextDrawable()` → 清屏为 (0,0,0,0) → 全屏三角形 →
  `commandBuffer.present(drawable)`；输出预乘 alpha。POC-01 的着色器绘制青色引导圆角框、
  中心圆环和低透明度扫描带，内部保持透明，用来验证是叠加层而不是重画桌面。
- `StatusBarController`：LSUIElement 菜单栏波形图标；菜单包含 `Effects: On/Off` 和
  `Quit PulseEdge (⌘Q)`；`SIGTERM`/`SIGINT` 也走统一退出路径。
- `DemoCanvas`（仅 `--demo-canvas` 使用）：位于 level 2（overlay 之下）的受控画布，
  含窗口样式卡片、中文/英文文字、圆形/方形/三角形和一个移动卡片，用于可重复、无隐私内容的截屏。

**编译与测试**

- `swift test`：8/8 通过（显示尺寸计算 4 个，脉冲包络/内部定时源 4 个）；日志
  `docs/logs/poc01-tests.log`。
- `./scripts/build-app.sh`：通过；`codesign --verify --deep --strict` 通过，bundle id
  `com.pulseedge.PulseEdge`；日志 `docs/logs/poc01-build.log`。
- LaunchServices 正常启动运行 4 秒（`--stage 1 --duration 4`）：
  `poc01-selfcheck.json` 中 `passed=true`，`framesPresented=240`，
  活跃渲染期平均 **59.96 FPS**，`drawablesUnavailable=0`，drawable 6016×3384；
  window frame 与显示器 frame 完全一致；所有透明/无焦点/鼠标穿透属性为预期值。
  日志 `docs/logs/poc01-run.log`、报告 `docs/logs/poc01-selfcheck.json`。
- 鼠标穿透自动探针：`--input-probe` 在 overlay 下方 level 2 建一个属于 PulseEdge
  的点击目标窗口，用 `CGEvent.post(tap: .cghidEventTap)` 向其中点投递一次真实窗口服务器
  点击。直接执行（继承终端的 Accessibility 授权）时：
  `accessibilityTrusted=true`、`clicksPosted=1`、`clicksDeliveredToUnderlyingWindow=1`、
  `passed=true`（`docs/logs/poc01-input-probe.json`）。
  通过 LaunchServices 启动时 app 自身未获 Accessibility 授权，合成事件无法投递，
  该探针会如实报告 `passed=false`；这不是默认运行方式，默认运行只编译/测试声明的窗口属性。
  机器可读的通过结果见 `poc01-input-probe.json`。
- **视觉观察（已由开发者查看受控画布截屏）**：
  `docs/evidence/poc01-overlay-demo.jpg` 中可见青色圆角框、圆环和低透明度扫描带；
  画布中的文字、色块、移动卡片在框内清晰可见，说明原始画面由 macOS 正常渲染且透明区未被遮挡。
  这张图由 `screencapture` 在 `--demo-canvas` 运行时捕获后裁去菜单栏并缩放。

**阶段结论**：编译通过、自动检查通过、鼠标穿透实际点击通过（direct 路径）、受控视觉观察通过。
仍需人工在真实桌面确认的只有主观观感（覆盖层不抢焦点、正常切换/使用桌面应用）；
用户可按第 5 节步骤快速验收。

### POC-02 — 实时屏幕捕获与自身窗口排除

尚未实施（下一阶段）。

### POC-03 — GPU 边缘检测与透明高亮描边

尚未实施。

### POC-04 — 内部定时信号驱动描边脉冲

尚未实施。

### POC-05 — 真实系统音频低频驱动

尚未实施。

### POC-06 — 性能测量与优化

尚未实施。

## 4. 已知限制（持续更新）

- 本机系统实际版本为 macOS 27.3；由于未安装离线 Metal Toolchain，着色器在 app 启动时编译，
  首次启动多几十毫秒，当前不将着色器编译放到后台。
- 覆盖层 level 为 3（`.floating`）：位于普通窗口之上，但系统菜单栏、Dock、
  系统权限/安全弹窗位于其上。这是有意选择，避免挡住用户操作与权限确认。
- PoC 只针对主显示器；不实现多显示器管理、设置界面、BPM 检测、Bloom。
- POC-01 的 `--input-probe` 依赖 Accessibility 授权的合成事件；正式运行路径不需要该授权。

## 5. 人工验收清单（POC-01）

1. 运行 `./scripts/run-app.sh`，屏幕出现一圈青色引导框、中心圆环和缓慢移动的扫描带；
   框内桌面仍可正常阅读、点击、拖动。
2. 点击菜单栏的波形图标，确认菜单显示 `Effects: On`；点它可让描边消失/恢复；
   `Quit PulseEdge` 可立即退出且不含 Dock 图标残留。
3. 在覆盖层显示时切换应用、点击桌面图标、拖动普通窗口，确认前台应用不变、点击落在原应用上，
   覆盖层不会进入键盘焦点。
4. 自动运行带 `--input-probe` 的目标窗口点击已作为机器探针；人工只需重复上面的实际使用观察。

