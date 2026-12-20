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

**实现**

- `ScreenCaptureController` 使用 `SCShareableContent` → `SCContentFilter(display:excludingWindows:)`
  → `SCStream`。`SCStreamConfiguration` 实测参数：`width=3008`、`height=1692`
  （6016×3384 原生模式的 50%）、`minimumFrameInterval=1/30s`、`pixelFormat=BGRA8`、
  `showsCursor=false`、`showMouseClicks=false`、`queueDepth=3`、`scalesToFit=false`、
  `preservesAspectRatio=true`、`captureResolution=.best`、`colorSpaceName=sRGB`、
  `shouldBeOpaque=true`。只选 `displayID=2` 的主显示器，不捕获其它显示器/全部桌面。
- **自身排除的实际坑与修复**：第一次实现时，覆盖层刚显示约 100 ms 就调用
  `SCShareableContent`，返回的窗口列表里尚无 PulseEdge 的自有窗口（30 个窗口中没有本进程），
  导致 `excludingWindows=[]`，实际抓到的帧里出现了覆盖层的青色引导图案（非递归但说明未排除）。
  修复为：若期望排除的 overlay `windowNumber` 尚未出现在 SCK 列表，则间隔 180 ms 重试
  （最多 7 次，实测第 2 次命中，总抓取启动延迟约 0.55 s）；如果仍不存在，则退回到
  `SCContentFilter(display:excludingApplications:exceptingWindows:)` 排除本应用，并允许
  受控 demo canvas 作为例外。本轮实测走的是精确的 `excludingWindows` 路径：
  `ownProcessWindowsSeenInShareableContent=[7779,7780]`（overlay 7779 + demo canvas 7780）、
  `matchingWindowsFound=1`、`includedWindowsContainExcludedOverlay=false`、
  `cgWindowListShowsOverlayOnScreen=true`。
- `--exclusion-probe` 把 overlay 临时画成不透明纯洋红 `(1,0,1,1)`，然后对第一帧捕获的
  BGRA 像素按步长 12 采样，统计接近 `(R>=248,G<=8,B>=248)` 的像素比例。实测
  **0 / 35,391 个采样像素匹配，matchedRatio=0.0**（若 overlay 被捕获，比例会接近 1）。
  这个探针不是依赖 API 声明，而是真正检查了捕获内容。
- `CaptureFrameHandoff`：采集回调队列与 60 Hz 渲染主循环之间的单槽、加锁交接。
  若渲染端还没取走上一帧，新帧覆盖 pending 槽并累加 `replacedPending`；绝不阻塞采集队列，
  也不累积帧队列。实测普通运行 269 帧提交/269 帧消费、`replacedPending=0`；
  `--exclusion-probe` 高负载运行 236 帧提交/234 帧消费、`replacedPending=1`，已如实记录。
- `CaptureTextureBridge`：用 `CVMetalTextureCacheCreate` 与
  `CVMetalTextureCacheCreateTextureFromImage(..., .bgra8Unorm, ...)` 把 CVPixelBuffer
  零拷贝包装成 `MTLTexture`；实测 269 次纹理创建 / 0 次失败 / 0 次像素拷贝，
  然后由渲染循环复用最新纹理；POC-03 会把这张纹理接到边缘检测管线。
- 采集统计由 `ScreenCaptureController` 自己记录：帧状态计数、有效帧宽高、格式、首帧延迟、
  活跃采集时长、实际 FPS、停止是否超时、异常停止错误等。`POC-02` 阶段 overlay 仍显示
  POC-01 的青色引导纹样，以便把「屏幕上的 overlay」与「SCK 返回的帧」直接对照。
- `--capture-dump PATH` 仅用于诊断：把采集端收到的第一张完整帧（3008×1692）经 Core Image /
  ImageIO 保存 PNG，供人工检查方向和是否含覆盖层；实时渲染路径本身不做 CPU 像素回读。

**编译与测试**

- `swift test`：8/8 通过（`docs/logs/poc02-tests.log`）。
- `./scripts/build-app.sh`：通过，release app 重新签名
  （`docs/logs/poc02-build.log`）。
- **权限实测（重要）**：通过 LaunchServices 启动 `PulseEdge.app` 时，新 bundle 的
  「屏幕与系统音频录制」尚未被用户授权，`CGPreflightScreenCaptureAccess()=false`，
  `SCShareableContent` 返回 `SCStreamErrorDomain -3801`（user declined TCCs），应用按设计关闭
  overlay 并把错误写入 log/report（未崩溃）。在本次自动化验收中，我们使用
  `PULSEEDGE_DIRECT=1` 直接启动 `.app` 内二进制，让进程继承当前开发终端的屏幕录制授权
  （`screenCapturePreflight=true`），从而完成端到端验证；**这不等于双击 .app 所需的
  LaunchServices TCC 授权已经完成**。用户自行双击/脚本默认启动前，必须在
  「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中为 `PulseEdge.app` 打开权限（或重新
  添加 `build/PulseEdge.app`），随后重新启动；具体步骤见第 5 节。
- 正常运行 10 秒（`--stage 2 --duration 10 --demo-canvas`，direct）：
  `poc02-selfcheck.json` 中 `passed=true`；SCK 完成帧 **269**、活跃采集 **9.454 s**、
  实测采集平均 **28.45 FPS**（目标 30 FPS；本机 captureResolution 开启时实际交付略低于
  设定，POC-06 会继续测量和优化）；首帧（启动完成到首个 complete 帧）约 **0.107 s**；
  269 帧全部经 handoff 被渲染端消费（replaced=0）；CVMetalTextureCache 创建 **269** 次、
  失败 **0**；overlay 渲染 **595 帧 / 9.921 s = 59.98 FPS**（60 Hz CADisplayLink 上限）。
  关闭时 `stopCapture` 在超时前成功（`stoppedCleanly=true, stopTimedOut=false`）。
  日志与报告：`docs/logs/poc02-run.log`、`docs/logs/poc02-selfcheck.json`。
- 排除探针 9 秒（`--stage 2 --duration 9 --demo-canvas --exclusion-probe`，direct）：
  `poc02-exclusion-probe.json` 中 `passed=true`；洋红匹配 **0/35,391**；
  SCK 完成帧 236、实测 27.97 FPS；首次窗口列表重试 2 次后命中 overlay；
  `stoppedCleanly=true`；渲染 58.85 FPS。详见
  `docs/logs/poc02-exclusion-probe.log`、`docs/logs/poc02-exclusion-probe.json`。
- **视觉观察（已由开发者查看三张受控画布证据图）**：
  1. `docs/evidence/poc02-onscreen-overlay-demo.jpg`：屏幕上由 macOS 合成的画面，能看到
     青色引导框/中心细圆环和受控 demo canvas（说明 overlay 确实在显示，画布未被重画）。
  2. `docs/evidence/poc02-captured-frame-demo.jpg`：SCK 实际返回的第一帧，**没有**青色引导框、
     没有中心圆环，只有 demo canvas 自身内容（说明 overlay 从捕获中排除，方向正确、分辨率
     3008×1692）。
  3. `docs/evidence/poc02-exclusion-probe-overlay.jpg`：探针运行时屏幕被不透明洋红完全覆盖
     （状态菜单展开时截图，可见 Effects: On / Quit PulseEdge），而同一轮捕获帧的洋红匹配数为 0。
  这三张图均由 `--demo-canvas`/探针模式产生，不包含用户其它窗口的内容；菜单栏/底部 Dock
  在裁图时已去除。

**阶段结论**：编译通过、已有 8 个单测通过、集成自检 JSON `passed=true`（两次，含排除探针）、
屏幕采集与 0 像素拷贝纹理桥接实测通过、覆盖层排除由实际捕获像素验证通过、方向/缩放经 dump
与截屏对照通过。仍需人工确认的是在 LaunchServices 正常路径首次授予屏幕录制权限后的效果。

**本阶段尚未做**：真实边缘检测（POC-03）。POC-02 的 overlay 画面仍是合成测试纹样，
不是最终桌面描边；此时实测采集 FPS 28.45（目标 30）也如实保留，POC-06 再分析瓶颈。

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
