# yWindow

macOS 智能自动分屏工具（Stage Manager 友好）。当前处于 **Phase 02：真机只读验证**。

## 结构
- `Package.swift` — SwiftPM（Swift 6，macOS 14+，仅需 Command Line Tools）
- `Sources/ywprobe` — 只读探针 CLI：`swift build && .build/debug/ywprobe list [--json] [--prompt]`
  - 不移动/缩放/最小化/隐藏/关闭任何窗口；不调用 AXUIElementSetAttributeValue / PerformAction；不修改系统设置
- `docs/phase02-report.md` — Phase 02 报告
- `docs/probe-output/` — 真机运行输出
- `ThirdParty-ref/` — 第三方源码参考（gitignored，不入库）
