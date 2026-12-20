# PulseEdge PoC 技术验证报告

> **历史报告（1.0.0 / build 6）**：本文件保留 POC-01 ～ POC-06 的原始分阶段实测记录，
> 其中的旧默认（30 FPS/0.5×采集、`baseLevel=0.18` 常驻雾化、质量修复之前的 overlay alpha）
> **已被 1.1.0 画质修复取代**。人工验收发现的问题、根因、修复、对比证据与新的默认值见
> [quality/QUALITY-REPORT.md](quality/QUALITY-REPORT.md)。本报告中的“通过”是当时阶段的
> 编译/自动/受控观察结果，不代表旧版本人工视觉验收通过。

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
  实测采集平均 **28.45 FPS**（目标 30 FPS；本机实际交付略低于设定，POC-06 最终稳态实测为
  28.77 FPS）；首帧（启动完成到首个 complete 帧）约 **0.107 s**；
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

**设计调整（按用户新增的视觉特效要求）**

在 3×3 Scharr（Sobel 家族的旋转对称改进版）边缘检测基础上，PulseEdge 增加了
六个相互独立、可单独开关与调参的 GPU 模块。默认仍是**透明覆盖层模式**：不重画原始桌面；
需要改原始像素的色彩分级放在独立的 `--post-process` 全帧模式中。所有动态模块共用同一个
`pulse ∈ [0,1]` 包络输入（POC-04 为固定节拍，POC-05 为系统音频包络）。

| 模块 | GPU 实现与参数（`docs/fx-default.json`） | 音频包络参与方式 |
| --- | --- | --- |
| 1. Luminance Highlight Extraction | Rec.709 luma 的 `smoothstep(0.76, 0.97) × 0.38`，把高亮源颜色写入线性 HDR 光层；可 `enabled=false` | 光层乘以 `baseActivity` 后再经曝光，属于统一包络控制 |
| 2. Audio-reactive Exposure | 覆盖层只对生成的光层应用 `exp2(pulse × 0.70 EV)`；`--post-process` 对整帧应用 `exp2(pulse × 0.35 EV)`；覆盖层有 `1-exp(-x)` 软肩，全帧模式有 0.75 拐点 soft-clip，防止过曝 | 直接由 pulse 驱动 EV |
| 3. Multi-scale Bloom | 从光层建立 3 级金字塔：1504×846 → 752×423 → 376×211；每级 4-tap box downsample + 可分离 9-tap Gaussian（H/V）；权重 0.45/0.33/0.22，强度 1.10；仅在新采集帧到达时计算并缓存 | 光层强度先受 `baseActivity+exposure` 影响；Bloom 混合随 envelope 增强/恢复 |
| 4. Dynamic Color Grading | 覆盖层模式只对**生成的光**应用饱和度/色温/对比度（饱和 1.22 + pulse×0.26，色温偏暖 +pulse×0.08，对比 1.04），绝不改桌面像素；`--post-process` 模式才直接对源帧像素分级（饱和 1.06+pulse×0.12，色温 0.03+pulse×0.05，对比 1.02，附加光强度 0.55） | 额外的 pulse 项驱动饱和度/色温 |
| 5. Source-color-aware Edge Glow | Scharr 梯度阈值 0.055/0.20；在 10 个捕获像素半径内搜索饱和度最高的邻近材质色，85% 邻近色 + 15% 边缘像素色，色度×1.65，混入 0.14 冷色 accent；光层为 RGBA16F（RGB=线性光，A=边缘强度）；非边缘且远离光晕处保持透明 | 核心边缘 alpha 与光层乘以 `baseActivity = 0.18 + 0.82×pulse` |
| 6. Optional Chromatic Aberration | 默认关闭；`docs/fx-showcase.json` 中打开：覆盖层仅对边缘/Bloom 光层做径向 R/B 通道偏移（pulse=1 时 3.5 个输出像素），`--post-process` 对源帧逐通道采样（pulse=1 时 2.8 像素）；偏移随 pulse 缩放 | R/B 通道径向偏移量 × pulse |

**GPU 数据流**

1. ScreenCaptureKit 3008×1692 BGRA 帧（30 Hz）→ `CVMetalTextureCache` → `MTLTexture`。
2. 仅新帧到达时，在同一个 command buffer 内编码：1 个 Feature/Highlight/Edge pass →
   3 个 Bloom 级别各 3 个 pass（downsample、H blur、V blur）→ 总计 10 个源更新 pass。
3. 每个 60 Hz display-link tick 的 Present pass 只采样缓存的 feature 与 3 个 bloom 纹理，
   应用 pulse、曝光、动态分级、CA 与透明度合成；没有新帧时不重跑特征或 Bloom。
4. 覆盖层 fragment 输出预乘 alpha 的 `bgra8Unorm`，中间光层均为 GPU private 的
   `rgba16Float`；完整实时路径不做 GPU→CPU 回读。只有诊断探针/GPU 自测做读回。
5. 所有中间纹理合计约 65 MB（feature 40.7 MB + 3 级 final/scratch 约 24 MB）。

**调参与实时配置**

- `--write-default-config docs/fx-default.json` 写出完整默认 JSON；`--config PATH` 在启动时读取。
  每个模块有独立的 `enabled` 与数值参数，见 `docs/fx-default.json` 与
  `Sources/PulseEdgeCore/PulseFXConfiguration.swift`。
- `docs/fx-showcase.json` 是示例配置：打开 CA（3.5 px）、Bloom 1.25、Edge 色度 1.90、
  Highlight 0.42。它用于验证模块开关/参数不是写死的。
- `--post-process` 是用户要求的独立后处理模式：它把采集帧重新显示（整帧 alpha=1），
  因而不再满足「仅叠加、不重画桌面」的默认约束；默认模式仍是 overlay。

**编译与自动测试**

- `swift test`：**15/15 通过**（新增 EdgeMath 5 个、FX 配置往返/独立开关 2 个；原有 8 个）；
  日志 `docs/logs/poc03-tests.log`。
- `./scripts/build-app.sh`：通过；日志 `docs/logs/poc03-build.log`。
- `--gpu-self-test`（`docs/logs/poc03-gpu-selftest.json`）：使用**真实 Metal shader 与真实
  `PostFXProcessor`** 在 256×128 合成 BGRA 图上跑完整管线，**12/12 检查通过**：
  边界 Scharr alpha=1、平坦内部/远端 alpha=0、高亮线性光和≈0.82（白块）/≈0（暗角）、
  Bloom 三级尺寸为 128×64→64×32→32×16 对应缩放、覆盖层边界 BGRA 在 pulse 0→0.75→1 时
  alpha=52→203→255、远角 alpha=0、全帧 post 模式 alpha=255、`MTLCommandBuffer.error=nil`。
- 默认透明覆盖层 live（`--stage 3 --duration 10 --demo-canvas`，direct）：
  `docs/logs/poc03-selfcheck.json` `passed=true`；source updates **266**、
  composite **567** 帧、其中 **301** 帧复用缓存（无新帧不重跑特征/Bloom）；
  `gpuCommandErrors=0`；渲染 **59.77 FPS**；采集 **28.20 FPS**（266 complete 帧）。
  延迟：capture 回调→合成提交 平均 **9.33 ms**（max 19.80 ms，n=266）；
  源帧 WindowServer 显示时间戳→合成提交 平均 **13.23 ms**（max 28.44 ms，n=265）。
- 独立全帧后处理 live（`--stage 3 --duration 8 --demo-canvas --post-process`）：
  `docs/logs/poc03-postprocess.json` `passed=true`；source updates 208、composites 439、
  cached reuse 231；`gpuCommandErrors=0`；渲染 60.02 FPS、采集 28.40 FPS。
  延迟：capture 回调→合成提交 平均 **8.78 ms**（max 16.61，n=208）；
  源帧显示时间戳→合成提交 平均 **13.26 ms**（max 24.91，n=201）。
  说明：以上是「源帧显示时间 → 新合成命令提交」的管线延迟，**不含**最终扫描输出
  （60 Hz 下再加 0–16.7 ms，平均约 8.3 ms），也不是用高速相机测到的光子级延迟；
  两者都已记录，避免把命令提交时间说成完整显示延迟。
- 配置 showcase live（`--config docs/fx-showcase.json`，8 s）：
  `docs/logs/poc03-showcase.json` `passed=true`；CA 与调参配置实际加载；
  source updates 199、composites 445、cached reuse 246、errors 0、渲染 59.72 FPS。

**视觉观察（受控画布，已由开发者查看）**

- `docs/evidence/poc03-fx-overlay-demo.jpg`：默认透明覆盖层。大面积背景/面板内部保持原样，
  文字和边界只增加柔和的多尺度光晕，没有整屏统一青色粗线，也没有不透明遮挡；
  彩色图案周围的光晕带有源色倾向。
- `docs/evidence/poc03-fx-overlay-detail.jpg`：局部放大，可看到边缘/高亮光晕与彩色材质。
- `docs/evidence/poc03-fx-showcase-demo.jpg`：打开 CA 和更强 Bloom/色度后的 showcase；
  边缘出现轻微 R/B 色散彩边，仍保持透明覆盖层（没有重画整帧）。
- `docs/evidence/poc03-fx-postprocess-demo.jpg`：`--post-process` 独立模式；全帧源像素经
  颜色分级后再叠光，亮部经 soft-clip 处理，但明显比默认 overlay 更亮、更不属于纯叠加模式。
  它是显式 opt-in 的对照模式，不用于默认运行。

**已知视觉限制（如实记录）**

- 30 Hz 采集相对 60 Hz 的桌面存在最多一个采集周期的滞后：在开发过程中的较快移动卡片上
  可见高亮残影。已把受控画布的移动速度放慢，最终证据静帧不再出现双影；
  真实快速拖动窗口仍会有捕捉节奏带来的光晕滞后，POC-06 再给延迟测量与优化结论。
- 白字/白色细线本身的高亮和冷色 accent 仍会偏白；彩色填充旁的光晕才明显带色。
  这是「保留原图材质」与「统一青色描边」之间的折中；源色半径 10 px 的参数可继续调。
- 当前是单显示器、固定主屏；没有设置 UI（用 JSON 配置文件替代），没有 BPM 检测。
- 本轮没有拿到参考视频/音轨文件本体，只能按用户消息给出的量化特征（120 BPM、60–110 Hz、
  ~100 ms 峰值延迟等）设计；POC-05 会明确区分「用户提供的分析」与「本机实测」。

**阶段结论**：编译通过；15 个单测通过；GPU 自测 12/12 通过；默认 overlay、独立 post-process
与自定义配置三次 live 集成运行 `passed=true`；无 Metal command buffer 错误；受控画布视觉
观察通过。`--post-process` 的整帧重画是独立 opt-in 模式，不改变默认 overlay 的原始桌面保留语义。

### POC-04 — 内部定时信号驱动描边脉冲

**实现（已按新音频响应要求升级）**

- 新增 `TransientPulseEnvelope`：与采样率无关的包络，只接受秒为单位的 `deltaTime`。
  `trigger` 后可配置 **peak-alignment delay（默认 45 ms）→ Attack（默认 30 ms，到峰值的 95%）→
  Release（默认 220 ms 指数时间常数）**；数值按 exp 的解析步进，1 ms 步进两步与 2 ms 一步结果一致。
- `FixedBeatPulseSource`：确定性 **2 Hz / 500 ms** 固定节拍模拟器（可选立即触发一次），
  用于独立验证 GPU 渲染、包络形状与响应延迟，不依赖音频采集；**音频路径本身不硬编码 BPM**。
  同一 `AudioResponseTuning` 同时供固定节拍模拟与 POC-05 音频链使用（灵敏度/Attack/Release 可调）。
- `OverlayController` 的脉冲源在 POC-04 切换为 `.fixedBeat`；POC-01/02 的测试纹样仍使用原有
  `InternalPulseClock`，POC-03 仍用固定 0.8 的静态值。脉冲统一传入现有 `PostFXProcessor`：
  `baseActivity`、Exposure EV、动态 Color Grading 的饱和度/色温、CA 径向偏移全部按同一个 pulse 缩放。
- 菜单栏在 POC-04 增加 **Trigger Test Pulse**，可不等节拍手动触发一次同形状脉冲；
  `--pulse-trace PATH` 输出 60 Hz 的 `time_seconds,pulse` CSV，便于量化验证衰减。

**编译与自动测试**

- `swift test`：**21/21 通过**（新增 `TransientPulseEnvelopeTests` 6 个：
  delay+attack 95% 时点、release=e^-1、时间步长可加性、峰值在 75 ms 附近、
  5.2 s 内 10 次 500 ms 触发且每次峰值约 +75 ms、参数安全限幅；原有 15 个继续通过）；
  日志 `docs/logs/poc04-tests.log`。
- `./scripts/build-app.sh`：通过；日志 `docs/logs/poc04-build.log`。
- POC-04 live 验收：`--stage 4 --duration 10 --demo-canvas --pulse-trace ...`
  （direct 启动；`docs/logs/poc04-selfcheck.json`）**`passed=true`**：
  - `sourceMode=fixedBeat`，触发 **20** 次，平均触发间隔 **499.77 ms**；
  - 60 Hz 采样 **590** 帧脉冲轨迹，`renderedPulseMaximum=0.9284`、`renderedPulseMinimum=0.0`；
  - FX source updates 265、composites 564、`gpuCommandErrors=0`；渲染 **59.53 FPS**，
    采集 **28.08 FPS**；停止干净。
  - 日志 `docs/logs/poc04-run.log`，报告 `docs/logs/poc04-selfcheck.json`，
    轨迹 `docs/logs/poc04-pulse-trace.csv`。
- 心电波形图 `docs/evidence/poc04-pulse-envelope.png`（由上面的真实 CSV 绘制）：
  每个触发点后约 75 ms 达到峰值，然后按 220 ms 时间常数衰减，到下一次节拍前回落到约 0.1。
- 视觉对照（同一受控画布、同一次运行的相邻节拍采样）：
  `docs/evidence/poc04-pulse-low.jpg`（触发后约 0.33 s，处于释放尾段）与
  `docs/evidence/poc04-pulse-high.jpg`（触发后约 55 ms，接近峰值）。高脉冲帧的圆形轮廓区域平均
  亮度 **64.14**，低脉冲帧 **63.48**（同一区域 +0.66/255；全图 YAVG +0.21），
  人眼可见光晕/亮度增强，原始桌面内容仍完整保留。图中无关的系统音乐通知已遮盖。
- **阶段结论**：编译、21 个单测、live 自检、轨迹分析与受控视觉对照均通过；
  脉冲确实经统一 envelope 驱动了 GPU 的 Edge Glow/Bloom/Exposure/Grading，衰减形状可重复。

### POC-05 — 真实系统音频低频驱动

**实现（按参考素材分析与追加音频响应要求）**

- `AudioSampleDecoder`：ScreenCaptureKit 音频 `CMSampleBuffer` → mono Float32。实测 SCK 返回
  **48 kHz、2 声道、32-bit float、Non-interleaved（formatFlags=41）**，解码器也支持 interleaved
  Float32/64 与 16-bit PCM；`capturesAudio=true`、`excludesCurrentProcessAudio=true`。
- `BandPassFilter`：**可配置 4 阶带通**（两级 high-pass biquad 级联 + 两级 low-pass biquad 级联，
  每侧 24 dB/oct，Double 精度 Transposed DF-II，系数随采样率计算）。初始 **60–110 Hz**。
  单元测试用 80 Hz 正弦通过，30 Hz 与 300 Hz 稳态 RMS 均被衰减到 in-band 的 1/10 以下。
- 短时 RMS：**30 ms 滑动窗**，默认 **5 ms hop**（200 帧/秒），`sqrt(mean(x²))` 更新。
- 自适应瞬态检测：`AudioReactiveAnalyzer` 维护
  - 启动 220 ms warmup（基线快速适应，避免持续音开头单次误触发）；
  - 快速上升/慢下降的自适应 baseline（默认 rise 380 ms / fall 180 ms）；
  - 自适应 noise floor（下降快、上升 0.75 dB/s，+8 dB gate）；
  - **动态阈值** `max(baseline × max(1.22, 1.85 − 0.45×sensitivity), gate)`；
  - 连续 2 个 hop（10 ms）确认、绝对 `minimumBandRMS=0.012` 防底噪；
  - **重复触发保护**：160 ms refractory（期间拒绝并计数）、触发后 re-arm 需要 RMS 跌到
    lastPeak×0.55 以下或超时 1.2 s；
  - 触发强度由超阈值比例与 sensitivity 自适应，之后送入与 POC-04 相同的
    `TransientPulseEnvelope`（45 ms 对齐延迟、30 ms Attack 到 95%、Release 指数时间常数
    220 ms）。全部按秒/dt 计算，**不依赖采样率**，且音频路径不硬编码 BPM、不使用全频段音量。
- **实时调音**：菜单栏 `Audio Response` 子菜单提供 Sensitivity ±0.10、Attack ±5 ms、
  Release ±20 ms、Reset；也支持 CLI `--sensitivity/--attack-ms/--release-ms/--low-hz/--high-hz/--rms-ms`
  与 `--audio-tuning PATH`（partial JSON）。`AudioReactiveAnalyzer.updateTuning` 线程安全；
  菜单修改立即作用于正在运行的音频分析器并更新菜单读数。
- **音频停止保护**：SCK 在所有应用静音时可能不再交付 PCM buffer。若超过 80 ms 没收到
  audio callback，`feedSilenceIfAudioStopped` 以 60 Hz 向分析器送入对应时长的数字静音，
  让 envelope 继续走完 Release，避免脉冲冻结在最后值。
- **测试隔离说明**：本机用户正在用 Apple Music 播放音乐（系统显示名「音乐」，
  `com.apple.Music`），默认全系统音频捕获会把 Music 与测试 WAV 混合，导致额外的低频触发
  （最初 live 测试出现 30 次触发而不是 20 次，这是混合系统音频的预期行为）。为避免暂停/改动
  用户 Music，定量验收使用额外的 **test-isolation** 选项
  `--exclude-audio-app com.apple.Music`：`SCContentFilter(display:excludingApplications:exceptingWindows:)`
  同时排除 PulseEdge（覆盖层）和 Music，并把受控 demo canvas 作为例外窗口保留在画面里。
  干净验收运行报告了 `excludedApplicationsMatched=["音乐"]`、`strategy=excludingApplications`。
  **默认运行仍然捕获全部系统音频**，此选项仅用于可重复验证。

**编译与自动测试**

- `swift test`：**30/30 通过**。新增 `AudioReactiveAnalyzerTests` 9 个：4 阶带通选择性、
  sliding RMS、120 BPM 8 拍触发且不被 30/300/1000/1200 Hz 等 off-band 内容触发、
  持续纯音/静音不触发（稳态、无硬编码 BPM）、400 ms refractory 阻止连击并正确 re-arm、
  sensitivity 提高弱拍响应、运行中更新 Attack/Release/Sensitivity、
  44.1k vs 48k 采样率一致性、partial tuning JSON 默认值。日志 `docs/logs/poc05-tests.log`。
  其中 120 BPM 仿真记录：trigger→pulsePeak = **75 ms**，band RMS peak→pulsePeak = **40–45 ms**。
- `./scripts/build-app.sh`：通过；日志 `docs/logs/poc05-build.log`。
- **受控系统音频 live（干净验收）**：
  `--stage 5 --duration 18 --demo-canvas --exclude-audio-app com.apple.Music --pulse-trace ...`
  （direct 启动；`docs/logs/poc05-selfcheck.json`，**passed=true**）：
  - SCK audio：**867 callbacks / 867 decoded buffers / 0 decode failures / 832,320 samples**，
    48 kHz、2 ch、32-bit float non-interleaved，首包 latency 约 0.2 s；
  - `AudioReactiveAnalyzer`：3576 个分析帧，处理 859,633 samples（包含音频停止后的静音推进），
    **20 次触发**，`maxBandRMS=0.1897`，`maxPulse=0.9556`，退出前 `lastPulse≈6.7e-14`；
  - 用 `docs/fixtures/pulse_120bpm_80hz_12s.wav`（20 个 120 BPM 的 80 Hz kick，+30 Hz sub、
    300/420/1000/1200 Hz 的 off-band 持续音/hats；10.0 s 后 2.5 s 静音）：音频分析器 20 次
    触发间隔平均 **500.000 ms**（min/max 499.999999/500.000000 ms）；overlay 记录的触发
    间隔平均 500.22 ms；`pulseDynamics.triggerCount=20`；
  - 从 overlay 记录到的音频触发时刻到 GPU 输出脉冲峰值的 20 次平均 **94.1 ms**
    （min 85.6 ms，max 103.2 ms）——接近参考视频观察的约 100 ms；该数值是 live 轨迹统计，
    并未声称与参考素材做过逐帧同步；
  - FX source updates 504、composites 1045、`gpuCommandErrors=0`；渲染 59.85 FPS、
    采集 28.96 FPS；源显示时间戳→合成提交 13.29 ms（不含扫描输出）。
  - 音频在 12.5 s 结束、2.5 s 静音后，pulse trace 最后 3 s 的最大值为 0.0；
    `poc05-audio-pulse-envelope.png` 由真实 CSV 绘制，可见 20 个等间隔脉冲与尾部平滑归零。
- **实时调音 live 探针**：`--tuning-probe` 在运行 3 s 后通过与菜单相同的
  `adjustAudioTuning` 路径依次调整 Sensitivity +0.10、Attack −5 ms、Release −20 ms：
  `docs/logs/poc05-tuning-probe.json` **passed=true**；退出时
  `sensitivity=1.10, attackMs=25, releaseMs=200`；仍检测到 20 次触发，overlay 平均触发间隔
  500.76 ms，`maxPulse≈0.956`，`lastPulse≈8.9e-11`。说明运行中更新无需重启音频管线。
- **视觉证据（audio-driven）**：`docs/evidence/poc05-audio-pulse-demo.jpg` 是在干净运行中
  第 8 个音频触发后约 55 ms 抓取的屏幕帧：受控画布正常显示，边缘/Bloom 光晕处于高脉冲；
  右上角系统通知已遮盖。`docs/evidence/poc05-audio-pulse-envelope.png` 为同一运行的
  60 Hz pulse CSV 曲线（20 个周期、尾部衰减为零）。

**阶段结论**：编译通过；30 个单测通过；真实 ScreenCaptureKit 系统音频端到端验收通过
（20/20 拍、500 ms 间隔、低通带外抑制由单测/离线和 live 数据相互印证）；
运行中调参路径通过；停止后平滑衰减到 0 通过。仍需人工确认：关闭隔离选项、在普通桌面
音乐播放时 Apple Music 单独驱动的主观效果（自动化测试时 Music 与测试音轨叠加，无法单独归因）。

### POC-06 — 性能测量与优化

**测量方法**

- 新增 `PerformanceMonitor`（每秒采样，主 RunLoop）：
  - CPU：`proc_pid_rusage` 的 user+system delta / 墙钟时间（`ri_*_time` 是 Mach ticks，
    已用 `mach_timebase_info` 转成秒——初版曾误当纳秒导致 CPU 读数只有 0.4% of one core，
    发现后修正为约 16%，并重新跑了最终 benchmark；旧 CPU 字段不用于结论）；
  - 内存：`proc_pid_rusage.ri_phys_footprint`（类 Activity Monitor 的 Physical Footprint）与 RSS；
  - GPU：IOKit `IOAccelerator.PerformanceStatistics` 的 Device/Renderer/Tiler Utilization %
    和 In use system memory（**系统范围**，包含 WindowServer 与其他运行中应用）；
  - App GPU 时间：每个完成的 `MTLCommandBuffer` 的 `gpuEndTime−gpuStartTime`；
  - FPS：每秒 present、capture handoff submit、FX composite 的增量。
- 负载：`--stage 6 --duration 32 --demo-canvas --exclude-audio-app com.apple.Music`，
  受控画布持续更新（最坏情况持续 30 Hz 新帧），并通过 afplay 连续播放两遍 12.5 s
  120 BPM 测试 WAV（25 s 音频 + 静音尾段）；32 个 1 秒样本；没有同时做屏幕截图。
  direct 启动，最终版本 `1.0.0 (build 6)`。

**最终结果（`docs/logs/poc06-performance.json`、`poc06-run.log`）**

| 指标 | 实测 |
| --- | --- |
| 样本 / 时长 | 32 个 / 32 s（其后几秒为音频静音尾段） |
| Render present FPS | 全程平均 59.68；稳态（第 2–32 秒）平均 **59.995**，min 59.855，max 60.098；第 1 秒启动样本 49.95 |
| 采集 FPS（handoff 提交） | 全程平均 28.15 / 稳态 **28.77**（目标 30 的 95.9%）；min 27.01（稳态），max 29.02；第一秒 8.99 是启动填充 |
| Composite FPS | 稳态 **59.995** |
| App CPU（单核百分比） | 稳态平均 **16.16%** of one core（6.26–21.97%）；全程平均 16.43%，峰值 24.87% |
| App CPU（全部逻辑核） | 稳态平均约 **1.62%**（10 逻辑核 M1 Pro；`activeProcessorCount=10`） |
| 内存 | 平均 Physical Footprint **510.6 MB**、峰值 **517.9 MB**；平均 RSS 215.2 MB |
| App Metal GPU 时间 | 最终 **3.97 ms / command buffer**（稳态平均 4.04，max 5.26）；折算约 60 Hz GPU 预算的 **23.9%**（仅 app 的 Metal 命令，不含 WindowServer 合成） |
| 系统 GPU 利用率（Device %） | 运行 app 时平均 **64.7%**、峰值 73%；**无 PulseEdge 的 10 s 基线**平均 **53.6%**、峰值 61% |
| 系统 GPU 内存占用 | 运行中平均 2,206 MB（系统范围；基线约 2,990 MB，因其它应用变化，仅供背景） |
| 延迟 | capture callback→合成提交平均 **7.60 ms**；源帧显示时间戳→合成提交平均 **13.31 ms**；均不含 0–16.7 ms 扫描输出 |
| 错误 | 40 次音频触发（两遍 WAV 各 20 次）、`gpuCommandErrors=0`、解码失败 0 |

关于系统 GPU：`poc06-system-gpu-baseline.json` 是另外 10 秒、PulseEdge 未运行时的采样
（Apple Music 等用户应用保持开启）。因此它只是**背景参考**，不是严格的 A/B 对照；
能更直接归因的是 app Metal 命令时间（3.97 ms/帧，约 23.9% 的 60 Hz 预算），
以及系统 GPU 在运行 app 时相对基线高约 11 个百分点。不能把系统 GPU 的 64.7% 全部归给 PulseEdge。

**POC-06 实际优化**

1. 对照优化前同一 32 s 工作负载（`poc06-performance-before-optimization.json`；其 CPU 字段
   因上述单位错误无效，未采用）：`metalGPUTime.averageMs` **4.79 ms → 3.97 ms**（约 **−17%**），
   在同一目标 FPS 下将 app GPU 预算占比从约 28.8% 降到 23.9%。
2. 默认 overlay composite 中，feature 纹理中心采样原本被重复采样两次（RGB + A）；现在关闭 CA 的
   常见路径只采样一次，并复用 `float4` 的 RGB/A；开启 CA 时才做额外 R/B 通道采样。
3. 每个 composite 的 Bloom 权重归一化不再创建临时数组（改为标量三元组），降低 60 Hz 主线程分配。
4. 前几阶段已有的结构性优化继续生效：feature + 9 个 Bloom pass 只在 30 Hz 新采集帧到达时运行
   （60 Hz 帧复用缓存）；无新帧时不重跑 Scharr/Bloom；Bloom 关闭时不执行 Bloom pass；
   display-link 用 `preferredFrameRateRange=60` 限制在 60 Hz，避免 70 Hz 空转；
   演示画布把静态背景与移动卡片分层，不再每帧重画整张 6K 字图。
   优化后重新跑 `--gpu-self-test`（`docs/logs/poc06-gpu-selftest.json`）：仍有 **12/12** 检查通过
   （overlay/pulse/透明/高光/无 GPU 错误均保持），说明优化没有牺牲正确性。

**结果解读 / 限制**

- 在 6K 原生（3008×1692 采集 × 30 Hz → 6016×3384 overlay × 60 Hz）持续动画负载下，
  overlay 稳态接近 60 FPS；采集实际约 28.8 FPS（目标 30，低于目标约 4%），
  这是 SCK/合成器实际交付，不是报告为 30。
- CPU/内存/GPU 只代表本机 M1 Pro 32GB、macOS 27.3、本显示器与当前后台应用环境；
  未做热节流/长时间 soak、未测多显示器、未测 4K 以下分辨率。
- “显示延迟”未用外部高速相机验证；本报告明确区分了 capture callback→提交、
  源帧显示时间戳→提交以及未计入的扫描输出。
- 独立 `--post-process` 模式仍可用，默认不是它；它的额外延迟/亮度已在 POC-03 记录。
- 32 s 测试里前 1 秒是启动瞬态（FPS 较低、CPU 峰值 24.87%），稳态数据剔除该秒后单列。

**9 条最终验收对照**

| # | 验收项 | 结果与证据 |
| --- | --- | --- |
| 1 | 原始桌面正常显示与交互 | **通过（自动 + 受控视觉）**：overlay 无背景/非不透明；`ignoresMouseEvents=true`、`canBecomeKey/Main=false`；POC-01 `--input-probe` 实际合成点击被 overlay 下方窗口收到（1/1）；截图显示画布内容完整。LaunchServices 首次 TCC 授权后的默认路径仍需用户按第 5 节确认。 |
| 2 | 整个屏幕内部轮廓实时高亮 | **通过（自动 + 受控视觉）**：full-display 3008×1692 特征提取、六个 GPU 模块；`--gpu-self-test` 12/12；默认 overlay/高脉冲截图中窗口、文字、图形均出现光晕。 |
| 3 | 移动窗口时描边跟随 | **通过（受控画布跟随，有限验证）**：画布有移动卡片，源更新与 overlay 光晕随每帧新位置重算；live 运行持续 sourceUpdates>0。快速运动存在最多一个 30 Hz 采集周期滞后（曾观察到双影，已降速供静帧）；未做亚帧位移误差测量。 |
| 4 | 无递归捕获、闪屏、反馈 | **通过**：SCK filter 实际排除 overlay（`excludingWindows` 或应用隔离），洋红探针 0/35,391；捕获帧 dump 不含覆盖层纹样；overlay 画面未被重新送入 feature（GPU 路径无回读/回灌）；`gpuCommandErrors=0`。 |
| 5 | 播放音乐时低频节奏驱动脉冲 | **通过（受控 120 BPM 系统音频 + 隔离）**：SCK 真实采集 48 kHz 系统音频 867 包；60–110 Hz 带通 → 20/20 触发、500 ms 间隔、overlay 平均触发→峰值 94.1 ms；无硬编码 BPM、无全频段音量。默认系统混音下的 Apple Music 单独驱动需人工确认（测试时它与验证音频并存，未暂停它）。 |
| 6 | 音乐停止后亮度平滑衰减 | **通过**：Release 220 ms 指数尾；pulse CSV 尾部 3 s max=0.0；SCK 停止送 PCM 时有 60 Hz 静音 feeder 继续推进 envelope；`lastPulse≈6.7e-14`；单测验证 200 ms 衰减到 e^-1。 |
| 7 | 正常启动和退出 | **通过（direct）**：各阶段 duration 自动退出；SIGTERM/SIGINT 与菜单 Quit 共用 `applicationWillTerminate`。LaunchServices 首次启动的 TCC 情形仍需人工授权后复核。 |
| 8 | 退出后释放资源 | **通过（日志验证）**：`stopCapture` 在超时前 cleanly 停止、移除 screen/audio outputs、display link invalidated、定时器取消、窗口 orderOut/close、renderer idle 后资源释放；进程正常返回 exit 0，未留 PulseEdge 进程。 |
| 9 | 实际帧率、CPU/GPU/内存测试 | **通过**：见上表（稳态 overlay 59.995 FPS、capture 28.77 FPS、CPU 16.16% one core、footprint 510MB、app Metal GPU 3.97ms/帧）。 |

**总评**：核心目标（透明叠加、实时边缘/高亮/Bloom、统一音频包络、六个独立 GPU 特效模块、
独立全帧后处理、系统音频驱动、可重复自动测试）均已实现并实测。未完成的严格人工项/边界项：
LaunchServices 首次屏幕/系统音频录制权限授予后的实际桌面验收、音乐停止瞬间真实现场观感、
真实 Apple Music 单独驱动（非隔离）以及高帧率高速移动窗口的逐帧精度——均已明确标注，未当作自动通过。

## 4. 已知限制（持续更新）

- 本机系统实际版本为 macOS 27.3；由于未安装离线 Metal Toolchain，着色器在 app 启动时编译，
  首次启动多几十毫秒，当前不将着色器编译放到后台。
- 覆盖层 level 为 3（`.floating`）：位于普通窗口之上，但系统菜单栏、Dock、
  系统权限/安全弹窗位于其上。这是有意选择，避免挡住用户操作与权限确认。
- PoC 只针对主显示器；不实现多显示器管理、复杂设置界面、BPM 检测。
- POC-01 的 `--input-probe` 依赖 Accessibility 授权的合成事件；正式运行路径不需要该授权。
- 默认系统音频捕获会混合机器上所有非 PulseEdge 应用的声音（例如用户正在播放的 Apple Music
  会和验证 WAV 叠加）。`--exclude-audio-app` 是测试隔离选项，不是默认音量/应用过滤功能。
- 参考视频/音轨本体未随任务提供；音频参数按消息中的定量描述（120 BPM、60–110 Hz、
  RMS/Attack/Release 范围、约 100 ms 峰值延迟）设置，延迟结论以本机轨迹为准。
- 颜色/曝光等视觉参数是 PoC 初值；原始画布白色文字本身的冷色 accent 仍偏白，源色感知光晕
  在有色物体旁最明显。所有模块参数在 `docs/fx-default.json` 中可独立调整。
- 长时间运行、多显示器、不同刷新率、热节流、系统休眠唤醒未验证；没有设置窗口；
  `--post-process` 是唯一重画源像素的可选模式，不用于默认 overlay。
- 通过本仓库的 LaunchServices 默认启动时，当前机器上的 PulseEdge.app 尚未被用户授予
  Screen & System Audio Recording TCC；自动化验收使用 direct 启动继承开发终端的授权。

## 5. 首次权限授予与人工验收（最终版本）

**必须由用户完成的系统权限**

1. 在终端执行 `./scripts/run-app.sh`（真实用户路径，经 LaunchServices）。如果尚未授权，
   app 会通过 `CGRequestScreenCaptureAccess()` 弹出系统提示，并把菜单栏标题改为
   “PulseEdge · Screen Recording permission required”。
2. 打开「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」（也可点菜单栏波形图标 →
   **Open Screen Recording Settings…**），启用/添加 `build/PulseEdge.app`；
   如系统提示需要，允许「系统音频录制」。无需麦克风权限；常规运行无需辅助功能权限。
   授权后请从菜单栏 Quit PulseEdge 并重新运行 `./scripts/run-app.sh`。
3. 验证默认启动：菜单栏应出现波形图标，桌面出现柔和的多尺度光晕（而非统一的粗线框）；
   点击 `Effects: On` 切换开关；`Quit PulseEdge (⌘Q)` 可退出，进程/Dock 无残留。
   在覆盖层显示时点击、拖动普通窗口和切换前台应用，确认鼠标穿透、不抢焦点。
4. 播放 Apple Music（或任意带明显低频节奏的音乐）时观察光晕随节拍增强、平滑回落；
   点 `Audio Response` 子菜单试 Sensitivity/Attack/Release 的实时增减；
   退出后确认没有 PulseEdge 进程、屏幕录制指示消失。
5. 想在没有用户音乐干扰时复现 120 BPM 受控音频验收（需要保持 app 运行）：
   ```bash
   PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 6 --duration 18 --demo-canvas \
     --exclude-audio-app com.apple.Music --tuning-probe \
     --pulse-trace "$PWD/docs/logs/manual-pulse.csv" \
     --report "$PWD/docs/logs/manual-report.json" --log "$PWD/docs/logs/manual.log" &
   # 等日志出现 Capture ready 后：
   afplay -v 1 "$PWD/docs/fixtures/pulse_120bpm_80hz_12s.wav"
   ```
   期望：20 次触发、约 500 ms 间隔、末段 pulse 平滑归零、report `passed=true`。

人工验收标准：默认 overlay 下桌面颜色/内容/交互不变；光晕跟随内容并保留局部材质色；
节拍增强与 Release 衰减肉眼连续；停止音乐后数秒内回到静息水平，无冻结、闪屏或递归反馈。
