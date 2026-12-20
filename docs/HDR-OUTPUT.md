# HDR 输出（EDR 光效模式，1.2.11）

1.2.11 为 Overlay 增加可选的 HDR/EDR 输出。它让生成的光层使用显示器的
Extended Dynamic Range headroom（例如本机 27C3A Pro 报告 max EDR 14.05×），
而不是被限制在 SDR 白以内。桌面像素仍完全不采样/不重绘/不改色。

## 启用

```bash
# 本次启动启用 HDR；峰值默认 2.0× SDR 白
REVERIE_DIRECT=1 ./scripts/run-app.sh --stage 6 --preset dark-neon --hdr --hdr-peak-gain 2.0

# 或者写入配置 JSON（PulseFXConfiguration.hdr）
"hdr" : { "enabled" : true, "peakGain" : 2.0 }

# 显式关闭（覆盖配置里的 hdr.enabled）
--no-hdr
```

Settings → **采集** 页的「HDR 输出（EDR，重启生效）」组也可切换并设置
`hdrPeakGain`（1–4×）。EDR 光影层需要 `rgba16Float` 输出像素格式和独立的
extendedLinearSRGB colorspace / pipeline state，在启动时确定，因此修改后必须
保存为启动默认并重启（与采集帧率/分辨率一样）；当前 run 不会中途重建层格式。

> 1.2.12 修复：原来「保存捕获设置到启动默认」只写 capture-settings.json，会把 HDR
> 设置留在内存里丢掉，重启后仍未启用。现在该按钮同时写 capture-settings.json 与
> visual-settings.json（含 `hdr.enabled/peakGain` 及全部视觉配置），HDR 组另有
> 「保存全部设置到启动默认（含 HDR）」按钮。正常无 `--config`/`--preset` 启动会读取
> `~/Library/Application Support/Reverie/visual-settings.json` 的 HDR 配置。

## 管线

仅当 `hdr.enabled == true` 且启动为正常 overlay（stage ≥ 3、非 `--post-process`、
非 `--debug-view`、非 `--exclusion-probe`）时生效；不满足时日志明确提示并回退 SDR。

- CAMetalLayer：`pixelFormat = .rgba16Float`、`colorspace = extendedLinearSRGB`、
  `wantsExtendedDynamicRangeContent = true`；仍为 2 个 drawable（6K 下每个
  rgba16Float drawable 约 163 MB，HDR 是显式 opt-in 的显存成本）。
- Overlay composite fragment shader 在 HDR 模式下输出**线性** EDR 预乘光：
  `pow(encoded, 2.2) × hdrPeakGain × alpha`；alpha 计算、maxAlpha、运动抑制、
  local adaptation、源色 Edge Glow、Bloom、动态分级与 RGB hue cycle 全部沿用。
  gain=1 时与 SDR 颜色一致；>1 时峰值进入显示器 EDR headroom。
- 不修改 ScreenCaptureKit 的 SDR 采集格式；不把桌面全帧写入 EDR 层。
- 默认关闭、默认 `peakGain=2.0`（clamp 到 1–4）；旧配置缺 `hdr` 字段按关/default 解码。

## 验证

- `swift test` 45/45；GPU 自检、1.2 视觉质量回归、预设矩阵和 live A/B 均通过。
- 本机 27C3A Pro：`NSScreen.maximumPotentialExtendedDynamicRangeColorComponentValue`
  14.05×；启动 HDR run 后同一时刻 `maximumExtendedDynamicRangeColorComponentValue`
  从 1.20 提升到 2.81（说明 EDR layer 已让 WindowServer 分配 headroom）。
- HDR smoke run：`hdrEnabled=true`, `hdrPeakGain=2.0`, `gpuCommandErrors=0`，
  `drawableSize=6016×3384` 仍原生；8 s HDR 且 pulse=0.5 稳定性 run 未出现 Metal error。
  注意 HDR rgba16Float drawable 的 footprint 比 SDR 高（实测约 801 MB average / 822 MB peak，
  SDR 同场景约 623 MB），因此默认不启用；需要 HDR 时再打开。
- 日志证据：`docs/logs/release-1211-hdr-live.{log,json}`。

## 边界

- 这是“生成光层的 HDR 输出”，不是 HDR 视频/桌面内容的全帧 HDR 重制；源桌面仍由
  WindowServer 原样显示。`--post-process`、debug view 会回退 SDR。
- 实际可感知峰值由显示器当前 HDR/EDR 状态、系统亮度设置决定；无 HDR headroom 的
  显示器上 >1 的值会被系统裁剪回 SDR 范围，不会增加亮度。
- `peakGain` 只放大光层的线性值，不改变 SDR 桌面/文字；零脉冲且 Ambient 关时仍
  RGBA=(0,0,0,0)（HDR path 的 alpha 仍为 0，不呈现透明层）。
