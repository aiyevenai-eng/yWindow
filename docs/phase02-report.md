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

---

# Phase 02.2：辅助功能与多窗口活动组识别验证（2026-11-27 01:21–01:24，UTC+8）

> 仍为只读：未移动/缩放/隐藏/最小化窗口，未调用 AX set/perform，未改系统设置，未使用 `--prompt`，未请求屏幕录制。

## A. 辅助功能权限：仍未生效（实测）
- `AXIsProcessTrusted = false`（新旧两版 ywprobe 及诊断程序均为 false）。
- Grok Bot 已重启：主进程启动时间从 00:46:14 变为 **01:11:26**（pid 55429），重启后仍为 false，所以不是“未重启”导致。
- 进程链：`ywprobe` → `/bin/zsh` → `Grok Bot Helper`（pid 55470，bundle id `com.anysphere.sand.electron-helper`）→ `Grok Bot`（pid 55429，`/Applications/Grok Bot.app`，bundle id `com.anysphere.sand`，Team DCNK4UB866）。
- **负责进程（responsible process）实测**：诊断程序 `Diagnostics/responsible.swift`（仅诊断用，调用未公开的 `responsibility_get_pid_responsible_for_pid`，不属于产品代码）显示 ywprobe 所在进程链的负责进程是 **pid 55429 /Applications/Grok Bot.app/Contents/MacOS/Grok Bot**。即 macOS 以 `com.anysphere.sand`（Grok Bot 主应用）判定辅助功能权限，不是 Helper，也不是 ywprobe 自己（ywprobe 为 ad-hoc 签名，`Signature=adhoc`）。
- TCC 数据库只读查询：用户库和系统库都返回 `authorization denied`（需要“完全磁盘访问”），无法直接确认条目；未使用 tccutil，未做任何修改。系统日志中也没有可用的 tccd 归因记录。
- 结论：负责进程已正确指向 Grok Bot 且已重启，但 TCC 中当前**没有与 `com.anysphere.sand`（Team DCNK4UB866）签名匹配的已允许辅助功能条目**。可能原因（无法在无完全磁盘访问的情况下区分）：
  1. 列表中打开的是别的条目（例如 “Grok Bot Helper”、终端，或名字相近的其他应用）；
  2. 列表中的 “Grok Bot” 条目是旧版本签名留下的过期记录（应用更新后代码签名要求不再匹配，界面上看似已打开但实际不生效）。
- 最可靠的替代方案（不需要重复同一授权）：在 **终端.app** 中手动运行 `cd ~/Projects/yWindow && .build/debug/ywprobe list`，只给“终端”授予辅助功能（系统设置 → 隐私与安全性 → 辅助功能 → 打开“终端”）。此时负责进程为 Terminal（Apple 签名，条目稳定），且 ywprobe 重新编译后也不会失效。

## B. 代码改动（已编译通过，`swift build` 无错误无警告）
- 读取 AX 标题/位置/大小/AXMinimized/AXFullScreen/AXMain/AXFocused，以及 `AXUIElementIsAttributeSettable(AXPosition/AXSize)`（只读查询）。
- AX↔CG 匹配统计：matched / ambiguous / unmatched / 一个 CG 窗口被多个 AX 窗口认领。
- WindowManager AX 树：打印 role/subrole/全部属性名（`AXUIElementCopyAttributeNames`），AXWindowsIDs 返回的 ID 映射到 CG（缩略图 / 真实应用窗口 / 不在 CG 列表）。
- 收纳判定信号：规则 A（bounds 与 WindowManager 缩略图一致）、规则 B（完全落在左侧条内）、AXWindowsIDs（可选），并统计三者一致/冲突。
- 遮挡率：按 CG z 序采样 20×20 点估算被前方 layer‑0 窗口遮挡的比例；被遮挡不影响 ACTIVE 判定。
- 左侧保护宽度可配置，优先级：`--strip-inset PT` → `config/ywindow.json` 的 `stripInset` → 实测条右缘 + `stripMargin`(8) → `stripInsetFallback`(190，仅在无法测量时使用)。
- `--no-ax-windowids` 或配置 `useAXWindowIDs:false` 可关闭 AXWindowsIDs 增强。
- 不确定的窗口标记 `UNCERTAIN` 并跳过：AX 匹配歧义、无 AX 匹配、仅 AXWindowsIDs 判收纳而 CG 认为正常、AX 中存在但不在屏、全屏、位置/大小不可设置。尺寸过小/菜单栏类窗口标 `IGNORED`。任何命中规则 A 或 B 的窗口一律 `STAGED`，不可能被判为 ACTIVE。

## C. 实测结果（CG-only，因 AX 未授权）
- 屏幕：内置屏 1512x982，CG 可用区 (0,33 1512x884)（本次 Dock 区为 65pt），鼠标 CG (635,607) → 屏幕 0 ✅。
- 左侧条实测：WindowManager 在屏窗口并集 CG (-6,216 138x604)，右缘 x=132；保护宽度 = 132 + 8 = **140pt（来源：实测）**；`--strip-inset 190` 时显示 `190pt [cli --strip-inset]`，配置覆盖生效。

| 应用 | CG ID | bounds | 分类 | 规则A | 规则B | AXWindowsIDs | 遮挡 | 原因 |
|---|---|---|---|---|---|---|---|---|
| Grok Bot | 3578 | (236,47 1040x760) | ACTIVE | n | n | 未测 | 0% | 在屏、鼠标所在屏、不在条内（仅 CG，移动需 AX） |
| ChatGPT | 459 | (16,354 116x140) | STAGED | Y | Y | 未测 | 100% | 与 WindowManager #1478 bounds 相同，且在条内 |
| Muse | 3479 | (16,648 103x151) | STAGED | Y | Y | 未测 | 100% | 与 #984 相同 |
| 天气 | 2980 | (16,216 116x126) | STAGED | Y | Y | 未测 | 100% | 与 #987 相同 |
| 访达 | 2739 | (32,527 92x100) | STAGED | Y | Y | 未测 | 100% | 与 #983 相同 |
| 访达 | 672 | (16,520 94x114) | STAGED | Y | Y | 未测 | 100% | 与 #1988 相同 |
| Gemini | 3043 | (0,482 500x500) | HIDDEN_APP | – | – | – | – | 应用隐藏 |
| Arc、夸克×4、Downie → Music、终端×3、备忘录×2、天气、Grok Bot(3580)、Clash-Neo×2、Muse(3207)、Tailscale、日历、系统设置 | – | 多为不在屏或位于屏幕左外侧 | OFF_SCREEN | n | n | – | – | 不在 CG 在屏列表，跳过 |

- 计数：ACTIVE=1，STAGED=5，HIDDEN_APP=1，OFF_SCREEN=19，IGNORED=73（菜单栏/1x1/64x64 等辅助窗口），UNCERTAIN=0（无 AX 时不会产生 AX 相关的 UNCERTAIN）。
- `--no-ax-windowids` 与默认运行结果相同（因 AX 未授权，AXWindowsIDs 本来就不可用）。
- 规则 A 与规则 B 在 5 个收纳窗口上 **100% 一致**，没有收纳窗口被判为 ACTIVE。
- **多窗口活动组未能验证**：本次探测时，屏幕中央（主舞台）上只有 Grok Bot 1 个在屏应用窗口；没有观察到 2–3 个窗口的活动组。夸克的 3 个大窗口（201/146/117）不在 CG 在屏列表中，按规则跳过。可能是检测时活动组已切换回 Grok Bot（前台应用为 Grok Bot）。

## D. AXWindowsIDs（三者分开）
- (a) 公开 API：`AXUIElementCreateApplication`、`AXUIElementCopyAttributeValue`、`AXUIElementCopyAttributeNames`、`AXUIElementIsAttributeSettable`、`AXUIElementSetMessagingTimeout`（仅客户端超时）。
- (b) `AXWindowsIDs` 是 Apple 未公开的属性名，不是稳定官方接口；yWindow 中仅作为可关闭的增强信号，默认与 CG 规则冲突时按“不确定、跳过”处理。
- (c) 本机实测：**仍未能测试**（AXIsProcessTrusted=false，WindowManager AX 树 0 个节点，0 个 ID）。

## E. 误判与限制
- 本次未发现误判：5 个收纳缩略图全部 STAGED；唯一的 ACTIVE 为主舞台上的 Grok Bot。
- 限制：无 AX → 标题、可设置性、AX↔CG 匹配精度、AXWindowsIDs 全部未测；多窗口活动组、被遮挡的活动窗口未实际出现；单显示器，多显示器未测；规则 A/B 依赖台前调度当前的实现细节（非官方保证）。

## F. 下一步
1. 用户在终端.app 中运行 ywprobe（只给终端授予辅助功能），并在运行前让 2–3 个窗口留在主舞台（例如先点击目标组，再切到终端运行；终端自身也会加入活动组，可在报告里区分）。
2. 补齐 AX 匹配、AXWindowsIDs、多窗口/遮挡验证后，再进入 Phase 03（移动/分屏/撤销测试，见下方计划，需单独批准）。

## G. Phase 03 测试计划（待批准）
1. **单窗口移动/缩放/撤销**：只选 1 个 ACTIVE 且 AX 位置/大小可设置的测试窗口（建议用终端或一个新建的文本编辑窗口）。
   - 记录原始 frame（AX 与 CG 各一份）、所有窗口的分类快照、左侧条缩略图 bounds。
   - 通过 AXPosition/AXSize 将其移到保护区右侧（x ≥ 屏幕 minX + 保护宽度）的左半屏。
   - 立即再次只读探测：检查台前调度分组是否变化（STAGED 集合、缩略图数量与 bounds 不变），左侧条未被遮挡，其他窗口 frame 未变。
   - 撤销：写回原 frame，复测误差（目标 ≤ 1pt），记录实际误差和应用自身的尺寸约束。
2. **双窗口左右分屏**：活动组 2 个窗口，可用区 = visibleFrame 去掉左侧保护宽度与间距，左右各一半；同样做前后快照、分组/条/其他窗口不变检查、一键撤销与误差测量。
3. **多显示器（接 27/34 英寸屏后）**：鼠标在 A 屏执行时，B 屏所有窗口 frame 必须不变；不同缩放比例下检查坐标换算。
4. 失败即停：任何一步若发现分组被改变、收纳窗口被唤醒或撤销误差过大，立即撤销并停止测试，记录现象。

---

# Phase 02.2 验收（AX 已授权，2026-11-27 11:09–11:13，UTC+8）

## 0. 权限问题的最终原因与解决
- 10:44 / 10:58 两次终端运行 AX=false，原因：系统设置中“终端”的辅助功能开关未打开；用户于 11:07 打开后，11:09 运行 AX=true。
- `phase02.2-responsible-terminal.txt`：从终端启动时负责进程为 `/System/Applications/Utilities/Terminal.app`（pid 60825），进程链 Terminal → login → -zsh → zsh → 程序。
- 推荐运行方式（AX 需要时）：`open -a /System/Applications/Utilities/Terminal.app ~/Projects/yWindow/scripts/run-ax-probe.sh`
- 附注：11:13 在 Grok Bot 的命令行中运行新版 ywprobe，`AXIsProcessTrusted` 也返回 true（Grok Bot 主进程启动于 01:11:26，未重启），说明 Grok Bot 的辅助功能条目此时也已生效（具体何时打开未知）。**Phase 03 仍约定所有 AX 写操作只在终端中由用户执行**。

## 1. 数据来源
- 用户终端运行（AX=true，活动组=终端）：`phase02.2-ax.txt / .json / -noaxids.txt`（11:09）
- 修复后复测（AX=true，活动组=Grok Bot，终端组已被收纳）：`phase02.2-postfix-grokbot-shell.txt / .json`（11:13）

## 2. 逐项验收
| 检查项 | 结果 | 实测数据 |
|---|---|---|
| AX 权限生效 | ✅ 通过 | AXIsProcessTrusted=true |
| AX↔CG 匹配（pid+bounds ±2pt） | ⚠️ 部分（按设计安全） | 11:09：AX 窗口 16，matched 5，ambiguous 0，unmatched 11；11:13：matched 2，ambiguous 0，unmatched 14。活动组窗口全部匹配（4/4 终端；11:13 时 Grok Bot 1/1），收纳窗口全部不匹配 |
| AXWindowsIDs 读取 | ✅ 通过 | WindowManager AX 树 7 个节点，见第 3 节 |
| AXWindowsIDs 与规则 A/B 一致性 | ✅ 通过 | 11:09：agree_staged=4，agree_not_staged=4，冲突 0；11:13：agree_staged=7，agree_not_staged=1，冲突 0 |
| 关闭 AXWindowsIDs（--no-ax-windowids） | ✅ 通过 | 分类结果与开启时逐行相同（仅信号列不同），说明 CG 规则可独立工作 |
| 多窗口活动组完整识别 | ✅ 通过 | 11:09：终端 4 个窗口全部 ACTIVE，其中 2 个遮挡 90%、1 个遮挡 56%、1 个 0% |
| 收纳窗口被误判为 ACTIVE | ✅ 无 | 两次运行 0 个 |
| 活动窗口漏判 | ✅ 无 | 主舞台上所有可见应用窗口均为 ACTIVE |
| 不确定窗口跳过 | ✅ 通过 | 11:09 UNCERTAIN=11（均为无 CG 匹配的 AX 窗口） |
| 左侧保护宽度 | ✅ 可配置 | 实测条右缘 x=178 → 186pt（来源：实测 + 8）；Phase 02 单窗口缩略图时为 132 → 140pt；190 仅为测不到时的回退值，`--strip-inset` 可覆盖 |
| 发现的缺陷 | 已修复 | 系统设置 #1630 缩略图宽 76pt，被“<80x60 小窗口”规则先判为 IGNORED（未误判为 ACTIVE，但信息丢失）。已改为：命中规则 A/B 或 AXWindowsIDs 的窗口不再被小窗口规则吞掉；11:13 复测 #1630 = STAGED |

## 3. AXWindowsIDs（三者分开）
- (a) 公开 API：`AXUIElementCreateApplication`(com.apple.WindowManager)、`AXUIElementCopyAttributeValue`、`AXUIElementCopyAttributeNames`。
- (b) `AXWindowsIDs` 为 Apple 未公开属性名（只出现在 WindowManager 的 AXButton 上），不是稳定官方接口，yWindow 中仅作可关闭的交叉验证信号。
- (c) 本机实测结果：
  - 树结构：`AXApplication(WindowManager)` → `AXGroup`（整屏 1512x982，属性含 AXWindow/AXFrame）→ `AXList`（含 AXSelectedChildren/AXVisibleChildren）→ 每个收纳分组一个 `AXButton`（title/desc 为空，属性名列表包含 `AXWindowsIDs`）。
  - 11:09：4 个按钮 → `[2980]` 天气、`[459, 1630]` ChatGPT + 系统设置（同一组 2 个窗口）、`[672]` 访达、`[3578]` Grok Bot。
  - 11:13：4 个按钮 → `[1630, 459]`、`[2980]`、`[672]`、`[4094, 4054, 4047]`（终端组被收纳后出现）。
  - **活动组不出现在 AXWindowsIDs 中**（11:09 的 4 个终端窗口均不在列表里）。
  - ID 全部是**真实应用窗口的 CGWindowID**（不是 WindowManager 缩略图窗口 ID），且这些应用窗口在 CG 中位于条内、bounds 与对应 WindowManager 缩略图完全相同（规则 A）。
  - **ID 1630 = 系统设置“辅助功能”窗口**（pid 42320），与 ChatGPT 同组，CG 缩略图 (102,347 76x142)，对应 AX 全尺寸窗口 (630,66 723x859)。
  - 局限：每组按钮最多列出可见的缩略图窗口。11:13 时终端组有 4 个窗口，但只列出 3 个 ID；第 4 个 #4017 的缩略图不在屏（CG OFF_SCREEN），被安全跳过。

## 4. 窗口识别表（11:09，活动组 = 终端）
| 应用 | 标题 | CG ID | 分类 | A | B | AXWindowsIDs | AX 匹配 | 遮挡 |
|---|---|---|---|---|---|---|---|---|
| 终端 | wuyelin — run-ax-probe.sh | 4094 | ACTIVE | n | n | n | matched | 0% |
| 终端 | wuyelin — run-ax-probe.sh | 4017 | ACTIVE | n | n | n | matched | 56% |
| 终端 | wuyelin — yw-prompt.command | 4054 | ACTIVE | n | n | n | matched | 90% |
| 终端 | wuyelin — yw-diag.command | 4047 | ACTIVE | n | n | n | matched | 90% |
| ChatGPT | （AX：开发工具App） | 459 | STAGED | Y | Y | Y | unmatched | 100% |
| 系统设置 | （AX：辅助功能） | 1630 | IGNORED→修复后 STAGED | Y | Y | Y | unmatched | 100% |
| 天气 | （AX：惠城区） | 2980 | STAGED | Y | Y | Y | unmatched | 100% |
| 访达 | – | 672 | STAGED | Y | Y | Y | unmatched | 100% |
| Grok Bot | （AX：Grok Bot） | 3578 | STAGED | Y | Y | Y | unmatched | 100% |
| 夸克 | 新标签页 - 夸克 | 117 | MINIMIZED | n | n | n | matched | – |
| Gemini | – | 3043 | HIDDEN_APP | – | – | – | – | – |
| Arc、Clash-Neo、Downie、备忘录、日历、Tailscale、夸克×3 等 | – | 14 个 | OFF_SCREEN | n | n | n | – | – |
| ChatGPT/Clash-Neo/Grok Bot/Tailscale/备忘录/天气/日历/系统设置/访达×2 | 各 AX 标题 | 无 | UNCERTAIN ×11 | – | – | – | unmatched | – |

另：`universalAccessAuth`（pid 1808，系统授权对话框）在屏，非 regular 应用，不参与分类。

## 5. 匹配分析与 Phase 03 映射规则
- 未匹配的 11 个 AX 窗口分三类：
  1. 收纳窗口：AX 报告的是**真实全尺寸 frame**（如 ChatGPT AX (115,224 1050x823)），CG 报告的是**缩略图 bounds**（16,372 114x136），因此 pid+bounds 必然不匹配（ChatGPT、天气、系统设置、Grok Bot、访达“下载”）。
  2. 不在条可见范围内的收纳组（Clash-Neo、备忘录、日历、Tailscale）：CG 窗口在屏幕左外侧（x<0）或不在屏。
  3. 特殊窗口：访达桌面窗口 (0,0 1512x982，无 subrole，位置/大小不可设置)；ChatGPT 的 AXDialog (368,6 1138x1867)；Grok Bot 的小浮层 (214x19)。
- **Phase 03 的安全映射规则（不使用私有 `_AXUIElementGetWindow`）**：只对同时满足以下条件的 AX 窗口执行写操作，其余一律跳过：
  1. 对应 CG 窗口分类为 ACTIVE（在屏、layer 0、鼠标所在屏、规则 A/B 均为否）；
  2. pid 相同且 bounds 在 ±2pt 内**唯一**匹配（ambiguous → 跳过）；
  3. 该 CG ID 不在 AXWindowsIDs 中（若增强开启）；
  4. AXSubrole = AXStandardWindow，AXMinimized=false，AXFullScreen=false，AXPosition/AXSize 可设置；
  5. 若同 pid 出现 bounds 相同的多个窗口，以 AXTitle 作为辅助区分；标题也相同则跳过。
- **风险**：对收纳窗口设置 AXPosition/AXSize 可能把它从左侧条唤醒到主舞台（破坏需求 2/3），因此 **unmatched / UNCERTAIN 的 AX 窗口绝不写入**。写入前后各取一次快照校验。

## 6. 限制
- 单显示器；多显示器、不同缩放比例未测。
- AXWindowsIDs 只列出可见缩略图，组内窗口多于可见数时不完整；且为未公开属性。
- 规则 A/B 依赖台前调度当前实现（缩略图窗口与应用窗口 bounds 相同），非官方保证。
- 条宽度随缩略图内容变化（132 → 178），保护宽度应在每次执行前实时测量，或由用户在配置中固定。
- 无屏幕录制权限时 CG 标题为空，标题仅来自 AX（满足需求，无需申请）。

## 7. 结论
**Phase 02.2 验收通过**：活动组（含被遮挡窗口）可完整识别，收纳窗口零误判为 ACTIVE；AXWindowsIDs 可读且与公开 CG 规则 100% 一致，但只作可关闭的增强信号。可进入 Phase 03（需用户批准，写操作仅在终端运行）。详见 `docs/phase03-plan.md`。
