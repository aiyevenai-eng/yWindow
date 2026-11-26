# yWindow Phase 02 报告 — 只读真机验证

> 运行时间：2026-11-27 01:05（UTC+8）。本阶段**未移动/缩放任何窗口**，未调用 AXUIElementSetAttributeValue / AXUIElementPerformAction，未修改台前调度分组或系统设置，未触发权限弹窗（未使用 `--prompt`）。

## 1. 环境
- MacBook Pro（Apple Silicon M4），macOS 26.4 (25E246) arm64
- Swift 6.3.3，git 2.50.1，Command Line Tools（/Library/Developer/CommandLineTools），**未安装 Xcode，CLT 足够编译**
- 台前调度偏好（只读）：GloballyEnabled=1, AutoHide=0, HideDesktop=1, AppWindowGroupingBehavior=1, Dock 位于底部（条在左侧）
- 当前仅内置显示器 1 台

## 2. 开源项目许可证核查（2026-11-27，从 GitHub 对应 tag 读取）
| 项目 | 版本 / commit | 许可证 | 结论 |
|---|---|---|---|
| Rectangle | v2.0.5 / 1a48978e7d3a5a83d1a0c2aa20d94c8ab7ff5dc1（2026-11-20） | MIT："Copyright (c) 2019-2026 Ryan Hanson"；"Based on the Spectacle app, Copyright (c) 2017 Eric Czarny" | 可复用，须保留版权与许可声明 |
| Amethyst | v0.25.1 / 0d20cf1 | MIT："Copyright (c) 2015 Ian Ynda-Hummel" | 可复用，须保留声明 |
| Loop | 1.4.2 / 742f321 | GPL-3.0 | 不复制代码，仅参考交互 |
| AltTab | v11.10.2 / 2a9cbbb（文件名 LICENCE.md） | GPL-3.0 | 不复制代码，仅参考思路 |

Rectangle v2.0.5 相关文件：
- `Rectangle/General/AccessibilityElement.swift`（AX 封装、鼠标下窗口识别、StageWindowAccessibilityElement）
- `Rectangle/Managers/WindowManager.swift`（执行窗口动作）
- `Rectangle/General/ScreenDetection.swift`（目标屏幕；约 477 行起按 `stageSize` 从可用区左侧扣除台前调度条，默认 190pt，见 `Config/Defaults.swift`）
- `Rectangle/WindowAction/WindowHistory.swift`（`restoreRects` / `lastRectangleActions`，撤销基础）
- `Rectangle/WindowCalculation/GapCalculation.swift`（间距）
- `Rectangle/Utilities/StageUtil.swift`（台前调度检测与 AXWindowsIDs 读取）
- 注意：Rectangle 通过 bridging header 使用**私有函数** `_AXUIElementGetWindow`；yWindow 不使用。

## 3. 关于 AXWindowsIDs（三者严格区分）
- (a) **使用的公开 API**：`AXUIElementCreateApplication`（目标为 com.apple.WindowManager 进程）、`AXUIElementCopyAttributeValue`（读取 AXChildren / AXRole / AXPosition / AXSize 等）、`AXUIElementSetMessagingTimeout`（仅客户端超时）。这些都是公开、文档化的 Accessibility API。
- (b) **AXWindowsIDs 本身是未公开属性名**：Apple 未文档化，不在 SDK 常量中，是 Rectangle 实测得出的 WindowManager 内部 AX 属性。**不是长期稳定的官方接口**，任何 macOS 更新都可能改名、改结构或移除。只能作为“增强信号”，必须有降级方案。
- (c) **本机实际结果**：**未能测试**。当前进程未获辅助功能权限（AXIsProcessTrusted=false），WindowManager AX 树读取被跳过，得到 0 个节点、0 个 ID。是否可用需授权后重跑确认。

## 4. 构建
- 第一次 `swift build`：失败，Swift 6 严格并发错误 —— `main actor-isolated var 'stagedIDs' / 'stripNodes' can not be mutated from a nonisolated context`（顶层全局变量在 main.swift 中隶属 MainActor，全局函数 `walk` 默认非隔离）。
- 修复：为 `walk`、`screenIndex`、`toWin`、`cocoaToCG` 标注 `@MainActor`。
- 第二次：`Build complete!`，无警告。

## 5. 权限状态与进程链（需要授权的应用）
- `AXIsProcessTrusted = false`，`CGPreflightScreenCaptureAccess = false`
- 进程链（实测）：`ywprobe` → `/bin/zsh` → `Grok Bot Helper`（/Applications/Grok Bot.app/Contents/Frameworks/Grok Bot Helper.app）→ `Grok Bot`（/Applications/Grok Bot.app，pid 50572，父进程 launchd）
- macOS 以“负责进程”（responsible process）判定权限，此处为 **Grok Bot.app**。授权路径：**系统设置 → 隐私与安全性 → 辅助功能 → 打开 “Grok Bot”**（若列表没有，点 “+” 选择 /Applications/Grok Bot.app），授权后需完全退出并重新打开 Grok Bot。
- 屏幕录制权限**不是必需**：窗口标题（kCGWindowName）目前全为空，正是因为没有屏幕录制权限；授予辅助功能后可改用 AXTitle 读标题。是否授予屏幕录制由用户决定，本工具不需要。
- 若希望最小授权范围，可改为在“终端”中手动运行 ywprobe，并只给“终端”授予辅助功能。

## 6. 屏幕与鼠标识别（实测）
- 屏幕[0] Built-in Retina Display，displayID=1，backingScale=2.0，Cocoa frame (0,0 1512x982)，visibleFrame (0,70 1512x879)；CG bounds (0,0 1512x982)，CG 可用区 (0,33 1512x879)（顶部 33pt 菜单栏，底部 70pt Dock）
- 鼠标：Cocoa (730,334) ↔ CG (730,648)，换算 y_cg = 982 − y_cocoa 正确，判定位于屏幕 0 ✅
- 多显示器隔离：当前只有 1 台显示器，**未测试**。

## 7. 窗口识别结果（仅 CoreGraphics，无 AX）
有意义的窗口（已省略 160 余个 1512x33 菜单栏类 / 64x64 / 1x1 辅助窗口，它们被正确判为 UNKNOWN 跳过）：

| 应用 | 窗口ID | CG bounds | 分类 | 依据 |
|---|---|---|---|---|
| Grok Bot | 2795 | (236,47 1040x760) | ACTIVE | 在屏、layer 0、位于鼠标所在屏、在条右侧 |
| 天气 | 2980 | (16,212 116x126) | STAGED? | 在屏但完全位于左侧条内（缩略图尺寸） |
| Muse | 3479 | (16,350 103x136) | STAGED? | 同上 |
| 访达 | 672 / 2739 | (16,513 94x113) / (32,519 92x100) | STAGED? | 同上（同一组的两窗口叠放） |
| ChatGPT | 459 | (16,641 96x162) | STAGED? | 同上 |
| Gemini | 3043 | (0,482 500x500) | HIDDEN_APP | 应用处于隐藏状态 |
| Arc、夸克×4、Downie → Music、终端×3、备忘录、天气、Grok Bot(2916)、Clash-Neo、Muse(3207)、Tailscale、日历、系统设置 | 多个 | 多为不在屏或位于屏幕左外侧 (-208…-138, 375) | OFF_SCREEN | 不在 CG 在屏列表，无 AX 时无法判断是收纳、其他桌面空间还是内部窗口 → 跳过 |

### 关键观察
1. **台前调度收纳窗口在 CG 中是“在屏”的，但 bounds 被缩成缩略图**：天气/Muse/访达/ChatGPT 的 layer‑0 窗口 bounds 与 WindowManager 进程在同一位置的窗口 bounds **完全一致**（例如 天气 2980 与 WindowManager 987 都是 (16,212 116x126)）。即 WindowManager 在条上绘制的缩略图与真实窗口在 CG 中呈现为同位置、同尺寸。这成为一个**不依赖私有 API、也不依赖 AXWindowsIDs** 的强信号：
   - 规则 A：layer 0 窗口 bounds 与某个 WindowManager 窗口完全一致 → 收纳（STAGED）。
   - 规则 B：窗口完全落在条区域内 → 收纳。
2. **左侧条区域估计**：WindowManager 在屏窗口并集 = CG (-6,212 138x612)，即条右边缘约 x=132pt（内置屏）。Rectangle 默认留 190pt，与本机实测一致方向，可作为保护区宽度的下限参考（建议按实测 + 余量，或固定 ≥ 条右缘 + 间距）。
3. 活动工作组：本次活动组只有 Grok Bot 1 个窗口，因此**尚未验证多窗口活动组**的识别。
4. 无 AX 时，“不在屏”的窗口无法区分是“台前调度收纳但未显示在条上”（如超出条容量）、其他桌面空间还是内部窗口，全部跳过（符合“无法可靠识别则跳过”原则）。

## 8. 可行性判断
- 活动窗口 vs 收纳窗口区分：**初步可行**。仅用公开 CG API 即可区分“主舞台窗口”和“左侧条中的缩略图窗口”（规则 A/B）。AX 授权后可再叠加 AXMinimized、AXWindows（当前 Space）与 AXWindowsIDs（未公开，仅作增强/交叉验证）。
- 移动操作只会针对 ACTIVE 窗口，且需要 AX 权限（移动窗口只能通过 AX）。

## 9. 限制
- 无 AX 权限：AX 窗口列表、标题、最小化、全屏、AXWindowsIDs 均未测试。
- 无屏幕录制权限：kCGWindowName 全为空。
- 不使用 `_AXUIElementGetWindow`：AX↔CG 只能按 pid + bounds（±2pt）匹配；同应用相同 bounds 的窗口无法区分。
- 单显示器：多显示器隔离、不同缩放比例未测试。
- 规则 A/B 依赖台前调度当前的实现细节（同样非官方保证），需在多场景（条自动隐藏、多窗口活动组、外接屏）复测。

## 10. 下一步（等待用户批准）
1. 用户为 **Grok Bot**（或改用终端）授予辅助功能权限后，重跑 `ywprobe list` 只读检测，验证 AX 窗口匹配与 AXWindowsIDs（c 项）。
2. 布置 2–3 个窗口的活动组 + 若干收纳组，再跑一次只读检测，验证多窗口活动组识别。
3. 获得批准后进入步骤 7：只对 1 个 ACTIVE 测试窗口做移动/缩放（AXPosition/AXSize），记录原 frame，执行撤销恢复，并检查台前调度分组和左侧条是否受影响。

## 文件
- `Sources/ywprobe/main.swift` — 只读探针
- `docs/probe-output/list.txt`、`docs/probe-output/list.json`、`docs/probe-output/process-chain.txt`
