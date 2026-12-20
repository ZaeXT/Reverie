# PulseEdge

PulseEdge 是一个 macOS 原生技术验证项目（PoC）：实时捕获单个显示器的画面与系统音频，
在 Metal 中提取边缘、高亮和多尺度 Bloom 光层，通过全屏透明、鼠标穿透的覆盖层叠加到
原始桌面上；亮度、曝光和色彩动态由统一的低频音频脉冲包络驱动。

当前状态：**POC-01 ～ POC-05 已完成**（覆盖层、屏幕捕获/自身排除、模块化 GPU 特效、
固定节拍统一包络、真实系统音频带通/RMS/自适应瞬态响应）；POC-06 性能测量与最终验收进行中。
逐阶段实测记录见 [docs/POC-REPORT.md](docs/POC-REPORT.md)。

## 快速开始

环境：Apple Silicon Mac，macOS 14 或更新版本，Xcode 15 或更新版本。
不依赖第三方包。此工程不要求离线 Metal Toolchain：着色器 MSL 源码随 app 携带，
启动时用 `MTLDevice.makeLibrary(source:)` 编译。

```bash
# 构建（Release + Metal 着色器库 + 代码签名 + .app 组装）
./scripts/build-app.sh

# 单元测试
./scripts/test.sh

# 默认启动（经 LaunchServices；首次运行需在系统设置里授予屏幕录制权限）
./scripts/run-app.sh

# 可重复自动验收示例（直接执行以继承开发终端的屏幕录制权限）
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 3 --duration 10 --demo-canvas \
  --report "$PWD/docs/logs/poc03-selfcheck.json" \
  --log "$PWD/docs/logs/poc03-run.log"

# 写出/加载独立 FX 模块配置；--post-process 是 opt-in 的全帧后处理模式
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --write-default-config "$PWD/docs/fx-default.json"
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 3 --config "$PWD/docs/fx-showcase.json"

# 无窗口的 Metal 特效管线自测（读回仅用于断言）
PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 3 --gpu-self-test \
  --report "$PWD/docs/logs/poc03-gpu-selftest.json"
```

产物位于 `build/PulseEdge.app`，Bundle Identifier 为 `com.pulseedge.PulseEdge`。
应用以 `LSUIElement` 菜单栏辅助应用运行：点击菜单栏的波形图标可以关闭/重新开启特效或退出。
自动化脚本可以发送 `SIGTERM`，应用会走统一清理路径。

## 权限

各阶段的权限要求、人工验收步骤和实测结果见 `docs/POC-REPORT.md`（随阶段更新）。

## 目录

- `Sources/PulseEdgeCore`：纯 Swift 核心算法（显示尺寸、脉冲包络等），可独立单测。
- `Sources/PulseEdge`：AppKit 覆盖层、Metal 渲染、ScreenCaptureKit 与状态栏。
- `Sources/PulseEdge/Shaders.metal`：Metal 着色器源码。
- `Tests/PulseEdgeCoreTests`：核心单元测试。
- `scripts/`：构建、启动与测试脚本。
- `docs/`：分阶段验证报告、JSON 日志与截屏证据。
