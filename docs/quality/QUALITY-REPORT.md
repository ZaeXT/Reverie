# PulseEdge 渲染质量修复报告（1.1.0 / build 7）

> **后续版本**：本报告是 1.1.0 的稳定基线（commit `1ffa3e0`），已通过用户真实桌面人工视觉验收。
> 1.2.0 在其上加入局部亮度自适应、源色感知 Edge Glow、逐模块脉冲与四预设；新的默认
> schema 3 与验证见 [1.2.0-REPORT.md](1.2.0-REPORT.md)。本报告中的 1.1.0 数值保持为历史基线。

本轮暂停新功能，只处理人工验收发现的 4 类画质问题：
整体变暗/灰雾、移动与切换鬼影/错位白边、滚动重影、整体低清模糊。
验证环境仍为 MacBook Pro M1 Pro 16 核 GPU / 32 GB / macOS 27.3 / Xcode 27.3。
所有自动 live 验证继续使用受控 demo canvas，不采集或提交用户窗口内容。

## 1. 结论速览

- **根因不是默认 Overlay 采样/重绘了源帧**：旧 `pulseEdgeOverlayCompositeFragment`
  没有 source 纹理参数，未读取/显示原始捕获帧。真正的问题是旧 overlay 把
  低分辨率派生的 highlight/bloom 光层用 **大面积、非零的 source-over alpha**
  覆盖到真实桌面上；而且 `baseLevel=0.18` 让 pulse=0 时也始终有 alpha，
  再叠加由 tone-mapped 亮度反推的 `coverage` alpha 与偏低亮度的 encoded 光色，
  导致白色/高亮内容被更暗的颜色替换（例：白底高亮在 pulse=0 的模拟结果从 1.0
  降到约 0.905，约 **−9.5%**），肉眼就是“整体变暗、灰蒙蒙、像低分辨率视频”。
- 鬼影/错位白边来自 **30 Hz 采集 + 60 Hz 实时桌面之间的旧帧光晕**：新桌面帧
  已经切换/移动，覆盖层还在展示上一张 feature/bloom 缓存，且没有运动抑制。
- 修复后 **默认纯节拍模式（Ambient Off）在 pulse=0 时 GPU 输出逐字节为 0**；
  真实屏幕 OFF vs ON(pulse=0) 在 9,413,391 个受检像素上 **0 个像素不同**
  （8-bit 完全一致）。pulse=1 时 Scharr 清晰度能量为 OFF 的 **1.25 倍**，
  平均亮度 **+1.39/255**、最小 **−7.21/255**（5.89% 像素改变），没有整体变暗或糊化。
- 默认采集改为 **60 FPS、原生 6016×3384 细节层**（可回到 30 FPS/缩放）；
  Bloom 仍用独立的低分辨率金字塔（3008×1692 → 1504×846 → 752×423）。
  新增逐帧 luma-difference 运动抑制：滚动文字、移动窗口、快速切换时，
  变化区域的光效归零，静态区域继续发光；不累加历史光效，不写回源像素。
- 六模块独立开关（JSON + `--fx-disable`）和逐模块 A/B 已落地；内置
  `--fx-quality-self-test` **12/12** 通过，`--gpu-self-test` 13/13 通过，
  单测 **31/31** 通过，默认配置 live 音频验收 **passed=true**。

## 2. 根因定位与旧行为证据

旧版本证据保存在 Git 提交 `7daeefe` 与当时的 `docs/logs/poc06-gpu-selftest.json`。

| 现象 | 旧实现中的原因 | 旧证据 |
| --- | --- | --- |
| 零脉冲非零 Alpha | `baseActivity = 0.18 + 0.82×pulse`；旧 overlay 的 alpha 含 `edgeCore×baseActivity` 和 `coverage=1−exp(−mappedLuma×2.2)` | 旧 GPU 自检记录 `overlayEdgeAlphaPulse0 = 52/255`；旧自检甚至把这个非零值当作通过条件 |
| 整体变暗、灰雾 | 光色先经 `1−exp(−light)` 压暗后再按 source-over `encoded×α+(1−α)×desktop` 混到桌面上；亮部/白字被低亮度色替换。旧高亮阈值 (0.76–0.97) 覆盖了大量白底、白字，`coverage` 于是把低分辨率光晕变成大面积半透明遮罩 | 旧自检 `overlayHighlightInteriorAlpha=166` (`pulse=0.75`)；按旧 shader 计算白底高亮 pulse=0：α≈0.135、encoded≈0.292 → 0.135×0.292+0.865×1≈**0.905**（−9.5%）。旧 `pulse=0` 边界 alpha=52/255 同时说明“关闭音乐后”仍有一层常驻雾 |
| 移动/切换鬼影、错位白边 | 默认 30 Hz 采集，60 Hz display link 在两张采集帧之间复用旧 feature/bloom；旧桌面内容已经移动，而边光/高亮还是上一帧位置 | 旧版 live 中卡片的白色描边出现双影；30 Hz 目标下最多约 33 ms 的错位光；POC-04 报告中已记录该限制 |
| 滚动文字重影 | 与上同源：文字行在两次采集之间滚动，旧轮廓被叠加到新文字上；没有逐帧运动检测 | 旧实现没有任何帧间运动/稳定性输入，只有 `CVMetalTextureCache` 最新帧更新；中间 tick 必然显示旧缓存 |
| 整体变糊、低清感 | 默认采集仅 50%（3008×1692）；高亮/bloom 派生光层被 upsampling 到 6016×3384 后，以较大的 `coverage` alpha 覆盖真实桌面。Overlay 虽不采样源纹理，但**低分辨率派生光层的大面积 α 覆盖**等价于把原像素细节替换为模糊色块 | 旧默认 capture size 3008×1692 / detail 3008×1692；旧 overlay 的 `coverage` 不是稀疏边线，而由整块高亮 luma 推出来 |
| 历史纹理疑虑 | 旧管线没有光效时间累积纹理；但 feature/bloom 缓存跨 1–2 个 60 Hz tick 复用（30 Hz 输入时）本身就是“旧轮廓残留” | 旧 `fxSourceUpdates` 约为 `compositeFrames` 的一半（POC-06：source 901 / composites 1879） |

**SCK dirtyRects 的实测结论**：曾尝试用 `SCStreamFrameInfo.dirtyRects` 做运动抑制。
对默认全屏 demo canvas，SCK 返回 **1 个覆盖 3008×1692 全屏的 dirty rect / 帧**
（`averageSckDirtyAreaFraction≈0.999`）。原因是 demo canvas 是一个全屏 layer-backed 窗口，
其子 layer 移动会让整个窗口被标脏。用这种 rect 会全屏抑制特效，不能用于运动自适应；
因此最终改为不依赖 dirtyRects 的像素差分 luma 传感器（dirtyRects 仅保留为诊断字段）。

## 3. 已实施的修复

### 3.1 Overlay 仅输出光效，不存在源帧重绘

- `pulseEdgeOverlayCompositeFragment` 的绑定只有 `feature`、3 级 `bloom`、`motionMask`、
  sampler 与 uniforms；**没有 sourceTexture 参数**。
- `PostFXProcessor.encodeComposite(postProcessMode:false, sourceTexture:nil)` 会成功，
  且只在 `postProcessMode` 分支绑定 source 纹理（texture 4）；overlay 分支将 `motionMask`
  绑定到 texture 4 并从不应答 source。质量自测的 overlay 调用**明确传 `sourceTexture:nil`**
  并成功产出（否则测试直接抛错）。
- 只有用户显式传 `--post-process` 时才走 `pulseEdgePostCompositeFragment` 重画源帧；
  它是独立 opt-in 模式，默认关闭。

### 3.2 默认纯节拍、零脉冲严格透明；Ambient 独立可选

- 配置 schema 升到 2：`ambient.enabled=false` 默认；新增 `ambient.level=0.18`、
  `overlayBlend {edgeOpacity:0.50, glowOpacity:0.30, toneScale:1.8, maxAlpha:0.60}`。
- `activity = pulse`（ambient 关闭时）；`pulseEdgeOverlayCompositeFragment` 在
  `activity ≤ 1e-5` 时**直接返回 `float4(0,0,0,0)`**；因此 pulse=0 时 RGB 与 Alpha 都精确为零。
- Ambient 只在 `--ambient` 或配置 `ambient.enabled=true` 时生效：
  `activity = 0.18 + 0.82×pulse`，保留原有雾化氛围；它是显式可选模式，不影响默认桌面。
- 新 alpha 公式不再用 tone-mapped luma 推 coverage：
  `alpha = min(max(edgeCore×edgeOpacity×activity, luma(tone)×glowOpacity), maxAlpha×activity)`；
  `maxAlpha=0.60` 硬上限，避免任何局部把源桌面完全盖住。
- Hot-luminance 保护：对高 alpha 的光色向白色提升亮度，
  使 `α×(1−luma(encoded))≤0.035`（最多只允许约 3.5% 的亮度让位），
  不再让彩色光罩把白字/亮部压灰。低 alpha 光晕保留源色色相（色晕仍在）。
- 旧画面中高亮提取在 pulse=0 也有 activity=0.18；现在只有 pulse>0（或 ambient 显式开启）
  才产生光。零脉冲时既无光层也无边缘光。

### 3.3 高精度细节与低分辨率 Bloom 解耦

- 默认 `--capture-fps 60`、`--capture-scale 1.0`：
  - **细节/轮廓层**在原始采集分辨率 **6016×3384** 上运行 Scharr + highlight + source-color glow；
  - **Bloom 金字塔**从 1/2 开始：**3008×1692 → 1504×846 → 752×423**；
  - 运动 luma 传感器：1504×846（detail/4）。
- 边缘检测/高亮特征纹理不再和 Bloom 共用低分辨率基底；低分辨率光晕只是叠加光，
  不再对原始桌面做大面积 alpha 覆盖。可选 `--capture-scale` 0.25–1.0、
  `--capture-fps` 15–60；矩阵见第 4.4 节。

### 3.4 运动自适应抑制（逐帧 luma 差分，无旧轮廓累积）

- 每个新采集帧只在 GPU 上运行两遍低分辨率辅助 pass：
  1. `pulseEdgeMotionLumaFragment`：把源帧降采样到 1504×846 的 r8Unorm luma 快照；
  2. `pulseEdgeMotionMaskFragment`：当前/上一帧 luma 相减，在 9 个方向按
     `dilationTexels=6` 取最大差，`smoothstep(0.015, 0.055)` 得到 0–1 motion mask。
- 两张 luma 快照 ping-pong、每帧覆盖；**从不把旧帧光效或旧颜色累加到当前输出**，
  历史仅用于“检测变化并熄灭变化区的光”。第一帧没有前帧时 mask 清零。
- 合成时 `activity *= 1 − motionMask×motionStrength(默认 1.0)`；变化区域（及 dilation
  边距）alpha→0，不产生错位光；未变化区域维持光效。
- 该逻辑完全在 GPU 上；不增加 CPU 回读。SCK dirtyRects 仅记录为诊断：
  `motionSuppression.lastSckDirtyRectCount/lastSckDirtyAreaFraction`。

### 3.5 最新帧、60 FPS 与延迟

- 默认 `--capture-fps 60`、`SCStreamConfiguration.queueDepth=2`（原 3）；
  `CaptureFrameHandoff` 仍是单槽“取最新、覆盖未消费帧并计数”；
  60 Hz display link 每 tick 取 `takeLatestIfNew()`；不保留帧队列在 app 内。
- 实测默认 live（受控移动画布 + 音频）：
  `total submitted 894 == consumed 894 == complete 894`，`replacedPending=0`，
  capture handoff→render 全部消费，无积压。
- 目标 60 FPS 的 6K 原生采集在 M1 Pro 上实测平均约 **54.5 FPS**（SCK 实际交付），
  render 仍平均 **59.85 FPS**；不把“目标 60”写成“实测 60”。
- “实际显示延迟”仍分三段报告（capture callback→合成提交、源帧显示时间戳→合成提交、
  未计入的 0–16.7 ms 扫描输出），不声称做过高速相机级测量。详见第 4 节。

### 3.6 六模块独立开关

- 每个模块已有 `enabled`（`docs/fx-default.json`），另加 CLI：
  `--fx-disable highlight,exposure,bloom,grading,edge,chromatic`（可重复、支持 `all`）。
  兼容别名见 `--help` / `main.swift`。
- 质量自测（CA 打开以便测试）逐个禁用后与 baseline 的差异像素数：
  highlight **95,914**、exposure **118,992**、bloom **135,014**、
  grading **72,316**、edge **118,584**、chromatic **52,334**（768×384=294,912 像素）。
  每个模块都独立改变输出；且逐个开关后的 pulse=0 仍全部严格为 0。

## 4. 测试证据（1.1.0，最终版本）

### 4.1 编译 / 单测 / 自检

| 测试 | 结果 | 文件 |
| --- | --- | --- |
| `./scripts/test.sh` | **31/31**（新增 schema2/ambient 默认/overlayBlend 上限测试） | `docs/logs/quality-tests.log` |
| `--fx-quality-self-test` | **12/12 通过** | `docs/logs/quality-ab-fx-quality-selftest.json`、`quality-selftest.json` |
| `--gpu-self-test` | **13/13 通过**（zeroPulseAmbientOffFullyTransparent 等） | `docs/logs/quality-gpu-selftest.json` |
| 默认 stage6 live（60 FPS/1.0x + 20 拍受控 WAV） | `passed=true` | `docs/logs/quality-live-final.json` |
| 默认构建/签名 | `codesign --verify --deep --strict` 通过，`1.1.0 (7)` | `docs/logs/quality-build.log` |

`--fx-quality-self-test` 的核心断言（全部 PASS）：

| 检查 | 实测 |
| --- | --- |
| zeroPulse_ambientOff_alphaExactlyZero | 0 个非零 alpha（294,912 像素） |
| zeroPulse_ambientOff_rgbExactlyZero | 0 个非零 RGB 像素 |
| zeroPulse_sourceOverEqualsEffectOFF | 与 Effect OFF 逐字节相同 |
| ambientModeIsOptInAndNonZeroAtPulseZero | ambient ON pulse0 maxAlpha=25/255 |
| pulseOne_hasEffectAndRespectsMaxAlpha | maxAlpha=128/255（上限 154），meanAlpha=14.03 |
| pulseOne_doesNotDarkenDesktop | meanLumaDelta **+0.01502**，minLumaDelta **−0.02994**（0–1 标度） |
| pulseOne_preservesSharpness | Scharr 能量 ON/OFF **1.0062** |
| allSixModulesIndependentlySwitchable | 六模块差异像素：见 3.6 |
| motionSuppression_windowMove | 变化区 alpha: OFF=128 → ON=0；静态文字 alpha=128 |
| motionSuppression_scrollingText | 变化区 alpha: OFF=128 → ON=0；静态文字 alpha=128 |
| motionSuppression_windowSwitch | 变化区 alpha: OFF=128 → ON=0；静态文字 alpha=128 |
| everyModuleSwitchKeepsZeroPulseTransparent | 六个模块分别禁用时，pulse=0 全部为零 |

### 4.2 真实屏幕 Effect OFF vs ON（`scripts/quality-ab-test.sh`）

三次 live 运行都用受控 `--demo-canvas-static`，关闭一切音乐/提示干扰（比较区域裁掉 menus
和右上角通知区域；比较像素 **9,413,391**）。截图 6016×3384，默认 60 FPS/1.0x 采集。

| 比较 | 分辨率/帧率 | 结果 |
| --- | --- | --- |
| OFF vs ON，pulse=0（ambient off） | 6016×3384 / 60 目标 | **0 个像素不同**（maxChannelDifference=0，meanAbsDiff=0，Scharr ratio=1.0000）→ 视觉上原桌面完全不被触动 |
| OFF vs ON，pulse=1（pulse override） | 同上 | **通过**：mean luma **+1.394/255**、min luma **−7.209/255**（−2.8%）、Scharr 能量比 **1.2536**、改变像素 5.89%（554,445/9,413,391）。只增加局部光，不变暗、不糊化 |

- 证据图：[effect-off.jpg](evidence/effect-off.jpg)、[effect-on-zero.jpg](evidence/effect-on-zero.jpg)、
  [effect-on-pulse.jpg](evidence/effect-on-pulse.jpg)。
- 结果：`docs/logs/quality-ab-zero-pulse-comparison.json`、`quality-ab-pulse-comparison.json`。
- 说明：两张 `pulse=0` 静帧在比较区域内完全一致；在完整屏幕原图中只有菜单栏时钟/状态图标差异
  （时间在两次运行间变化）。A/B 的 `on-zero/on-pulse` stage6 报告 `passed=false` 是预期的：
  这些诊断运行故意不播放音频，不满足 stage6 的“音频触发”自检条件；画质比较以专门的比较器为准。

### 4.3 live 运动抑制（移动卡片；A/B 截图）

`docs/quality/evidence/motion-off-rightpanel.jpg` 与 `motion-on-rightpanel.jpg` 是同一受控
画布、固定 pulse=1，在卡片移动速度较高时抓取的右侧面板局部：

- motion suppression OFF：卡片边框/文字外出现明显上一帧的错位白色描边（“MOVING CARD”
  顶部重影、圆角双线）。
- motion suppression ON：变化区（卡片当前/上一位置及 dilation）光效被熄灭，文字/边框
  恢复单一清晰轮廓，无错位白边；左侧与中间静态面板边缘光仍保留。
- 两帧截图的差异只落在卡片运动附近（bbox 约 x=4247–4814, y=1659–2026，
  80,281 个像素 >2/255；内部平均绝对差 0.449/255），呈局部变化而非全屏变暗/关闭。
- 注意：运动抑制是阈值式 (luma 差 0.015–0.055)；极缓慢的亚像素漂移低于阈值时不会触发
  （此时上一帧错位本身也远小于像素），可调 `motionSuppression.differenceLow/High` 与
  `dilationTexels`。滚动文字/窗口切换的确定性 GPU 测试见 4.1。

### 4.4 分辨率 × 帧率性能矩阵（6K 显示器，持续动态画布 + 120 BPM 音频）

每格运行 15 s（首批 1 s 启动样本剔除，统计后 14 个稳态 1 s 样本；
`--demo-canvas --exclude-audio-app com.apple.Music` + WAV）：

| 采集目标 | 采集尺度/实际尺寸 | Render FPS | 实测 Capture FPS | CPU（单核%） | Footprint MB | App Metal ms/帧 | 系统 GPU % |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 30 | 0.50 / 3008×1692 | 59.92 | 28.64 | 18.24 | 515.8 | 4.59 | 64.8 |
| 30 | 0.75 / 4512×2538 | 60.00 | 28.93 | 20.74 | 621.5 | 5.48 | 69.9 |
| 30 | 1.00 / 6016×3384 | 60.02 | 28.94 | 20.84 | 716.2 | 6.79 | 67.6 |
| 60 | 0.50 / 3008×1692 | 60.00 | 54.86 | 21.25 | 515.3 | 5.47 | 70.5 |
| 60 | 0.75 / 4512×2538（复跑） | 60.00 | 51.93 | 20.38 | 600.4 | 6.11 | 70.8 |
| **60（默认）** | **1.00 / 6016×3384** | **60.00** | **54.93** | **21.50** | **734.3** | **8.74** | **72.1** |

- 结论：本机 M1 Pro 上 60 Hz 采集 + 原生细节仍能保持 60 FPS overlay；实测 capture 目标 60
  时 SCK 交付约 52–55 FPS（不是 60）。默认选 **60 FPS / 1.00×** 以优先轮廓精度和低延迟；
  资源敏感时可 `--capture-scale 0.5` 把 Footprint 从约 735 MB 降到约 515 MB、App Metal
  8.74→5.47 ms，同时保持 60 FPS overlay 与约 54.9 FPS capture。
- 系统 GPU 是 `IOAccelerator Device Utilization %` 系统范围值（含 WindowServer 与其他 app），
  不是 PulseEdge 独占；App Metal 时间是 `MTLCommandBuffer.gpuEndTime−gpuStartTime`。
- 60×0.75 首轮曾出现 render 57.3/capture 47.7 FPS 的瞬时下降，复跑为 60.0/51.9 FPS；
  本机后台负载（Apple Music 用户进程仍开启等）有波动，表中使用复跑值；初跑未纳入正式表。
  所有正式采用的原始 JSON 在 `docs/logs/quality-perf-*.json`。
- 默认 live 验收（`docs/logs/quality-live-final.json`，17 s，含 20 拍音频）：
  `passed=true`；capture 6016×3384、目标 60、**实测 54.50 FPS**；render 全程 59.85 FPS；
  handoff 894 提交 = 894 消费（replaced 0）；App Metal 6.83 ms/帧（约 40.9% 60 Hz 预算）；
  CPU 20.42% of one core；Footprint 平均 713.9 MB；系统 GPU 平均 71.1%；
  source display→submit 12.64 ms、capture callback→submit 5.29 ms（不含扫描输出）；
  audio 20 次触发、均间隔 499.15 ms、pulse max 0.934、末值 5.7e-12、GPU 错误 0。

### 4.5 旧/新默认对比

| 项目 | 旧默认 (1.0.0) | 新默认 (1.1.0) |
| --- | --- | --- |
| 覆盖层 pulse=0 alpha | 非零（边界 52/255 + coverage） | **精确 0/255，所有像素 RGBA 0** |
| 采集 | 3008×1692 @30 FPS | **6016×3384 @60 目标**（实测约 54.5） |
| 光效覆盖 | coverage alpha 可能覆盖亮部，encoded 光可能更暗 | 光效 activity 由 pulse 门控；alpha≤0.60；hot-luma 防变暗 |
| 细节/Bloom 分辨率 | 3008×1692 / 1504×846… | **6016×3384 / 3008×1692 → 1504×846 → 752×423** |
| 运动/重影 | 无运动检测，旧光晕保留 1–2 tick | 逐帧 luma 差分 + dilation 运动抑制 |
| 帧积压 | 单槽但仍 30 Hz | 单槽 + 60 Hz + queueDepth=2；replaced=0 |
| 模块开关 | JSON enabled | JSON enabled + `--fx-disable`，逐模块 A/B 自测 |
| Ambient | 始终 baseLevel 0.18 | 默认关闭；`--ambient` 时保留雾化（0.18） |

## 5. 复现命令

```bash
cd /Users/akaze/Pulse
./scripts/build-app.sh
./scripts/test.sh

# 画质自测（零脉冲/Ambient/模块切换/A-B/滚动/移动/切换运动）
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 6 --fx-quality-self-test \
  --report "$PWD/docs/logs/quality-selftest.json"

# live OFF/ON 对比（固定画布、截图 + 数值比较；会生成 PNG 与 JSON 到 -- 输出目录）
./scripts/quality-ab-test.sh "$PWD/docs/quality/final-ab"

# 自定义模块 A/B（例：关掉 bloom / highlight；或全部关闭做 Effect-OFF）
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 4 --demo-canvas \
  --fx-disable bloom,highlight --duration 8
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 4 --demo-canvas \
  --fx-disable all --duration 8

# 可选 Ambient（旧雾化氛围）
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 4 --demo-canvas --ambient --duration 8

# 资源敏感配置 / 帧率分辨率
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 6 --capture-fps 60 --capture-scale 0.5
```

人工验收（最终用户路径仍需在「系统设置 → 屏幕与系统音频录制」授权 `PulseEdge.app` 后重跑
`./scripts/run-app.sh`）：
1. 不播放音乐时，开关 `Effects: On/Off`：默认桌面应看起来完全一样（无灰雾/变暗/模糊）。
2. 播放节拍音乐：光晕只在节拍时出现并衰减，白字保持锐利；`--ambient` 才出现旧雾化。
3. 拖动窗口、滚动文字、快速切窗口：不出现上一帧轮廓/错位白边；静态区域仍有节拍光效。
4. 菜单 `Audio Response` 实时调 Sensitivity/Attack/Release。
5. 如仍有主观画质问题，用 `--fx-disable` 逐项关闭六模块定位并附上 `--pulse-trace` 与
   `--report`（本报告的 `--fx-quality-self-test` 能直接区分每一模块的贡献）。

## 6. 限制与未验证项

- 本报告的 live 截图比较采用受控静态画布 + `screencapture`；系统通知/菜单栏时钟不在比较区域内。
  用户实际桌面（不同壁纸/动态视频/多显示器）的最终主观验收仍应由用户按第 5 节完成。
- 默认 60/1.0x 下 Footprint 约 715–735 MB、App Metal 约 6.8–8.7 ms/帧（40–50% 的 60 Hz
  GPU 预算）。如需要更低资源占用，用 `--capture-scale 0.5`。性能数字会随后台 app 波动。
- 运动抑制依赖帧间变化；极慢亚像素移动可能低于阈值，不触发抑制，此时也不会形成明显错位。
  阈值/dilation/strength 均在配置中可调。
- `--post-process` 仍是显式 opt-in 的独立全帧模式，本轮没有把它设为默认，也未改变它的
  全帧再显示语义与额外延迟。
- 参考视频/音频文件本体仍未提供；本报告不宣称与参考素材逐帧对齐。旧 POC-03 的
  原始视觉效果被本轮的“纯节拍模式”取代；旧雾化仅通过 `--ambient` 保留。
- 版本控制/签名/TCC 说明同主报告；最终 `build/PulseEdge.app` 已重建为 1.1.0 build 7，
  仍需用户授予 LaunchServices 的屏幕与系统音频录制权限。
