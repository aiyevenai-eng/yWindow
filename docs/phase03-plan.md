# yWindow Phase 03 计划：窗口移动、二分屏与撤销真机测试（2026-11-27 用户已批准开发；真实写入仍待单独批准）

> 前提：Phase 02.2 验收通过。所有 AX 写操作只在 **终端.app** 中由用户手动执行；Grok Bot 只做编译、dry-run 和只读分析。

## 1. 代码结构（SwiftPM）
```
Sources/
  YWCore/            纯计算，无 AppKit/AX 依赖，可单元测试
    Geometry.swift       Rect、坐标换算（Cocoa ↔ CG/AX，按主屏高度翻转）
    Layout.swift         布局计算：split2(左右)、split3、grid4（后续 grid6、main+side）
                         输入：可用区 = 屏幕 visibleFrame(CG) − 左侧保护宽度 − 四周边距；间距 gap
    Classifier.swift     窗口写入资格判定（规则 A/B、AXWindowsIDs 可选、UNCERTAIN 规则）
    Config.swift         config/ywindow.json（stripInset/stripMargin/stripInsetFallback/gap/padding/useAXWindowIDs）
  YWSystem/          系统读写层（唯一允许调用 AX 写 API 的模块）
    WindowSnapshot.swift 采集快照：屏幕、条区域、CG 列表、AX 窗口、AXWindowsIDs、分类
    AXWindowControl.swift setFrame —— 设置顺序 size → position → size（参考 Rectangle 思路，自行实现）
                         每次写入前重新校验目标仍为 ACTIVE 且唯一匹配；写后读回实际 frame
    UndoStore            撤销存储：~/Library/Application Support/yWindow/undo/<timestamp>.json
                         内容：操作 id、显示器 id、每个窗口 {pid, bundleId, AXTitle, cgId, 原 AX frame, 目标 frame, 实际 frame}
  ywprobe/           CLI
```

## 2. ywprobe 子命令
| 命令 | 作用 | 是否写窗口 |
|---|---|---|
| `ywprobe list [--json]` | 只读探测（现有） | 否 |
| `ywprobe move-test [--cg-id N]` | 默认 dry-run：选 1 个 ACTIVE 窗口，打印原 frame 与目标 frame（左半可用区），校验全部安全条件 | 否 |
| `ywprobe move-test --apply --cg-id N --confirm` | 执行单窗口移动/缩放，写 undo 文件，前后快照对比 | **是（仅终端）** |
| `ywprobe split2` | 默认 dry-run：对活动组 2 个 ACTIVE 窗口计算左右分屏 | 否 |
| `ywprobe split2 --apply --confirm` | 执行二分屏 | **是（仅终端）** |
| `ywprobe undo [--id ID]` | 默认 dry-run：显示将恢复的窗口；加 `--apply --confirm` 才写回原 frame（仍需匹配校验） | 加 apply 时是（仅终端） |
| `ywprobe verify [--save F] [--against F] [--record ID]` | 对比当前状态与快照/撤销记录 | 否 |

`--apply` 必须同时带 `--confirm`；`AXIsProcessTrusted()=false` 时直接退出；默认任何命令都是 dry-run。

## 3. 安全检查
写入前（任一失败即中止，不写任何窗口）：
1. 目标窗口：ACTIVE、pid+bounds ±2pt 唯一匹配、AXStandardWindow、非最小化/全屏、AXPosition 与 AXSize 可设置、不在 AXWindowsIDs、不在排除名单。
2. 目标 frame 完全位于鼠标所在屏的 visibleFrame 内，且 x ≥ 屏幕 minX + 保护宽度（保护宽度每次实时测量 + 8pt，或配置值）。
3. 记录 pre 快照：STAGED 集合（CG ID 与 AXWindowsIDs 分组）、条区域、所有非目标窗口的 CG bounds、其他屏幕窗口 bounds。
4. 写入前持久化原始 frame；写入前再次采集快照，前台应用/活动窗口集合/AXWindowsIDs 分组/z 序任一变化即中止。

写入后（立即复测）：
1. STAGED 集合与分组不变（AXWindowsIDs 按钮数量与每组 ID 相同；规则 A 缩略图数量相同）。
2. 左侧条区域不变（右缘误差 ≤ 2pt），目标窗口不与条区域相交。
3. 非目标窗口 bounds 全部不变；其他显示器窗口全部不变。
4. 目标窗口实际 frame 与目标误差：位置 ≤ 1pt；尺寸若受应用最小/步进尺寸约束，记录实际值。
任一 post 检查失败：立即回滚，并停止后续测试。

## 4. 测试步骤
**T1 单窗口（建议用一个新开的终端窗口或“文本编辑”窗口作为活动组唯一窗口）**
1. `list` 快照 → `move-test`（dry-run），用户确认目标窗口和目标 frame。
2. `move-test --apply --cg-id N --confirm`：移到可用区左半。
3. 自动 post 检查；用户目视确认左侧条和其他组未变化。
4. `undo --apply --confirm`：写回原 frame，测量误差。
5. 重复 3 次，记录每次误差。

**T2 二分屏（活动组 2 个窗口）**
1. `split2`（dry-run）→ 确认。
2. `split2 --apply --confirm` → post 检查（两个窗口均不进入保护区、条与收纳组不变）。
3. `undo --apply --confirm` → 两窗口误差测量。
4. 额外：活动组中 1 个窗口被遮挡 90% 时也要正确参与分屏。

**T3（之后）**：3 窗口横向三分、四宫格；接 27/34 英寸外接屏后的多显示器隔离与不同缩放比例。

## 5. 成功标准
- 撤销后每个窗口位置/尺寸误差 ≤ 1pt（应用尺寸约束导致的偏差需记录原因）。
- 0 次收纳窗口被唤醒、0 次分组变化、0 次其他窗口/其他显示器窗口变化。
- 分屏窗口与左侧条无重叠，间距与配置一致（±1pt）。
- 所有 UNCERTAIN / unmatched 窗口 0 次被写入。

## 6. 中止规则
- 任一 pre 检查失败 → 不执行。
- 任一 post 检查失败 → 自动回滚 → 停止 → 记录日志。
- 写入后 AX 读回 frame 与目标偏差超过容差 → 视为异常，回滚并停止。
- 用户在测试过程中切换了台前调度分组 → 中止。

## 7. 用户在终端中运行的命令（逐条批准后执行）
```
cd ~/Projects/yWindow && swift build
.build/debug/ywprobe move-test
.build/debug/ywprobe move-test --apply --cg-id <ID> --confirm
.build/debug/ywprobe undo --apply --confirm
.build/debug/ywprobe split2
.build/debug/ywprobe split2 --apply --confirm
.build/debug/ywprobe undo --apply --confirm
```
或以 `open -a /System/Applications/Utilities/Terminal.app <脚本>` 方式运行，并把输出写入 `docs/probe-output/phase03-*`。
