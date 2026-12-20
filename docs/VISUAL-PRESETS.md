# Reverie 1.2.0 视觉预设与参数指南

四套预设是完整、独立的 `PulseFXConfiguration` JSON，原创参数，不依赖任何外部素材：

| CLI 名称 | 文件 | 定位 |
| --- | --- | --- |
| `balanced`（默认） | [presets/balanced.json](presets/balanced.json) | 混合亮度桌面，温和局部自适应 |
| `dark-neon` | [presets/dark-neon.json](presets/dark-neon.json) | 深色桌面：更强边缘辉光、彩色 Bloom、可选 CA、**RGB 色相 30 秒缓慢循环** |
| `light-adaptive` | [presets/light-adaptive.json](presets/light-adaptive.json) | 浅色网页/文档：克制的光效、细彩色轮廓 |
| `immersive` | [presets/immersive.json](presets/immersive.json) | 丰富色彩渐变与脉冲光晕；默认 Ambient 底雾 |

```bash
# CLI 切换（内置预设）
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 --preset dark-neon --duration 20

# 或在配置文件中切换：直接传预设 JSON
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 \
  --config "$PWD/docs/presets/light-adaptive.json" --duration 20

# 写出某个预设的完整 JSON（可用于编辑）
REVERIE_DIRECT=1 ./scripts/run-app.sh --preset immersive --write-default-config /tmp/immersive.json

# Immersive 关掉 Ambient：回到零脉冲严格透明
REVERIE_DIRECT=1 ./scripts/run-app.sh --preset immersive --no-ambient --duration 20
```

`--preset` 和 `--config` 互斥；`--ambient/--no-ambient`、`--fx-disable`、`--motion-suppression`
仍可在预设上叠加。`docs/fx-default.json` 与 Balanced 完全相同。
`schemaVersion` 为 3；1.1.0 的 schema 2 文件在加载时会自动补齐 1.2.0 新字段（三个新配置块）
并升级到 3，因此旧自定义配置不会失效。

## 参数块说明

一个 1.2.0 配置新增三个顶层块，其余 1.1.0 字段含义不变：

### `localAdaptation`（局部亮度自适应）

GPU 在 detail/16 的低分辨率 stats 图上计算 R=局部平均 luma、G=局部 luma 标准差（对比度）、
B=局部平均饱和度，并用 9-tap 可分离高斯平滑。连续权重：

- `dark = 1 − smoothstep(darkLuma, midLuma, L)`
- `bright = smoothstep(brightLuma, whiteLuma, L)`
- `white = smoothstep(whiteLuma, 1, L)`
- `structure = smoothstep(contrastLow, contrastHigh, G)`
- `colorful = smoothstep(saturationLow, saturationHigh, B)`

`darkEdgeGain / darkBloomGain / darkExposureGain / darkHighlightGain / darkColorGain`、对应的
`light*Gain` 和 `white*Gain` 分别在暗区/亮区/近白区生效；`contrastEdgeBoost`、
`contrastBloomBoost`、`saturationColorBoost` 只在暗区进一步加成；`strength` 0…1 与身份 1 混合。
`enabled=false` 性能/诊断用（输出与 1.1.0 的光效基本一致，仍有新的源色采样与脉冲层次）。

默认阈值：darkLuma .16、midLuma .48、brightLuma .56、whiteLuma .90、contrastLow .035、
contrastHigh .20、saturationLow .10、saturationHigh .55。阈值越近，过渡越窄；阈值增大时，
更广区域被当作暗/亮区；不建议把 darkLuma≥midLuma 或 brightLuma<midLuma，配置构造器会把
各区间限制为有序但不做语义纠错。

白区设计：bloom/highlight/exposure 几乎归零，只保留细 edge rim；`whiteHighlightGain` 默认 0。
亮/白区不能让源像素变暗；`overlayBlend.maxAlpha` 和 hot-luma 保护继续生效。

### `edgeColorStyle`（源色感知边缘）

- `originalColorGain`：乘到既有 `sourceColorAwareEdgeGlow.saturationBoost` 上，增强源色。
- `backgroundInfluence`：0…1，亮背景时提高彩色邻居的借色比例。
- `accentHueDegrees`：辅助冷色 accent 的色相旋转（度），0 为 1.1.0 的蓝青；负值偏紫，
  正值偏暖；Dark Neon −40，Light Adaptive +50，Immersive +35。
- `accentStrength`：乘到既有 `coolAccent` 上。
- `hueCycleEnabled`（1.2.10）：在最终合成时让**生成光层**绕中性轴做 RGB 色相缓慢旋转；
  不对源桌面像素采样/改色（白色经中性轴保持白色）。Dark Neon 预设默认 `true`，
  Balanced / Light Adaptive / Immersive 默认 `false`；Settings → 边缘与色彩可独立开关。
- `hueCyclePeriodSeconds`（1.2.10）：一整轮 360° 的秒数，默认 30，使用范围 5–120（超出 clamp）。
  该循环只作用于默认 overlay 的 light 层；`--post-process` 全帧模式不应用它。
- `enabled=false`：将原色增益/亮背景借色/辅助色偏移复位为 1 / 0 / 0 / 1（用于 A/B）。
  4 对角平滑加权采样仍保留。

邻居采样为 4 个对角方向平滑加权（`sat² × (0.35+0.65×luma separation)`），不做硬 max 跳变。

RGB 色相循环的 live 验证（1.2.10，`docs/logs/release-1210-darkneon-hue-live.{json,log}`）：
`--preset dark-neon --pulse-override 0.5 --demo-canvas-static` 内 `hueCycleEnabled=true`、
`compositeFrames=798`、`compositeRenderSkips=0`（即使画面静止也每帧更新色相）；间隔 6 s 的
两张截图有 23,260 像素（>8/255）发生变化。默认 Balanced 的色相循环关闭，quality A/B
（`quality-ab-test.sh`）仍通过且 mean diff / sharpness 与 1.2.9 相同。

### `modulePulseResponse`（逐模块脉冲曲线）

每个模块（`edge`、`bloom`、`exposure`、`grading`、`chromatic`）有：
`exponent`、`threshold`、`softness`、`attackSeconds`、`releaseSeconds`、`ceiling`。

- 目标值 = `pow(pulse, exponent) × smoothstep(threshold, threshold+softness, pulse) × ceiling`。
- 视觉一阶滤波：上升用 attack、下降用 release；60 Hz 的 `dt` 指数逼近；第一帧直接取目标；
  值衰减到 <0.0005 且目标为 0 时吸附精确 0。
- Highlight Extraction 的光源在 feature light layer 内，随 Edge/feature 的活动门控
  （不另设第六条脉冲；它的光同时进入 Bloom 链）。`enabled` 可独立关闭。
- 默认 Balanced：edge .72/.010/.070，bloom 1.10/.045/.170，exposure 1.80/.018/.060，
  grading 1.00/.140/.360，chromatic threshold .55（仅强瞬态）。四预设的具体数字见 JSON。
- 这些曲线只改变视觉值，不改 `AudioReactiveAnalyzer`、阈值或 `TransientPulseEnvelope`。

## 四预设的关键差异（完整值以 JSON 为准）

| 字段 | Balanced | Dark Neon | Light Adaptive | Immersive |
| --- | --- | --- | --- | --- |
| `ambient.enabled` / `level` | false / .18 | false / .18 | false / .18 | **true / .10** |
| highlight strength | .38 | .42 | .24 | .42 |
| bloom strength | 1.10 | 1.30 | .70 | 1.38 |
| exposure overlayEV | .70 | .90 | .42 | .95 |
| grading base saturation | 1.22 | 1.34 | 1.16 | 1.42 |
| overlay edge/glow/maxAlpha | .50/.30/.60 | .58/.40/.66 | .42/.20/.50 | .56/.42/.68 |
| dark edge / dark bloom gain | 1.25 / 1.25 | 1.45 / 1.30 | 1.16 / 1.18 | 1.42 / 1.30 |
| light edge / light bloom gain | .56 / .24 | .60 / .24 | .44 / .16 | .56 / .22 |
| white edge / white bloom gain | .58 / .02 | .60 / .02 | .48 / .005 | .56 / .02 |
| edgeColor background influence | .55 | .55 | .80 | .65 |
| accent hue degrees / strength | 0 / 1.0 | −40 / 1.45 | +50 / .60 | +35 / 1.50 |
| chromatic aberration | off | on, 3.0px, threshold .50 | off | on, 3.2px, threshold .45 |

## 调试视图

`--debug-view luminance|adaptation|edge|bloom|light|motion`：在正常 overlay 上显示 opaque
诊断图（不是正常特效路径，不用于零脉冲透明判定）。`adaptation` 图例：**R=暗区权重，
G=局部对比度/结构权重，B=亮区/近白权重**；`edge` 为 feature alpha，`bloom`/`light` 是光层
遮罩，`motion` 白=被运动抑制。`off`（默认）恢复正常 overlay。

`--fx-preset-self-test --debug-dump-dir DIR` 写出 768×384 PNG 调试证据；
`--fx-preset-self-test --report PATH` 写出 4 预设 × 8 场景 × 3 脉冲的完整数值矩阵。

## 预设设计意图 / 边界

- 所有预设的 pulse=0（Ambient off）均为严格零透明；Immersive 的 Ambient 是显式可选模式。
- 白/浅色页面不是“把特效简单调低”：局部统计把 Bloom/Highlight/Exposure 压到接近零，
  仍保留局部色相边缘；空块白底不会靠重绘源像素伪装 HDR 辉光。
- Dark Neon/Immersive 在 pulse=1 的高对比度白字上 Scharr 清晰度比会低于 Balanced
  （约 .73/.75 vs .86）——光晕填黑边是预期效果；可读性/观感需人工验收。
- 预设完全由 JSON/CLI 切换；本轮不做 GUI 面板。
