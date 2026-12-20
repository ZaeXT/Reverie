# PulseEdge

PulseEdge 是一个 macOS 原生技术验证项目（PoC）：实时捕获单个显示器的画面与系统音频，
在 Metal 中检测画面内部的边缘，并通过全屏透明、鼠标穿透的覆盖层把青色发光描边叠加到
原始桌面上；描边强度受低频音频脉冲驱动。

当前状态：**POC-01 已完成**（透明、鼠标穿透的全屏 Metal 覆盖层）。后续阶段正在实施；
逐阶段实测记录见 [docs/POC-REPORT.md](docs/POC-REPORT.md)。

## 快速开始

环境：Apple Silicon Mac，macOS 14 或更新版本，Xcode 15 或更新版本（含 Metal 工具链）。
不依赖第三方包。

```bash
# 构建（Release + Metal 着色器库 + 代码签名 + .app 组装）
./scripts/build-app.sh

# 单元测试
./scripts/test.sh

# 启动（默认经由 LaunchServices；--duration 仅用于自动化验收）
./scripts/run-app.sh --stage 1 --duration 5 \
  --report "$PWD/docs/logs/poc01-selfcheck.json" \
  --log "$PWD/docs/logs/poc01-run.log"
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
