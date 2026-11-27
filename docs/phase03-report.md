# yWindow Phase 03 测试报告

- 日期：2026-11-27（Asia/Shanghai，UTC+8）
- 机器：wuyelindeMacBook Pro（本机实测，非推断）
- 基线提交：`abb183e`（Phase 02.2 验收 + `docs/phase03-plan.md`）
- 本阶段结论：**单元测试与 dry-run 均已完成；全程没有移动、缩放或对任何真实窗口执行 AX 写入。** 真实窗口写入仍须在「终端.app」中另行批准后执行。

## 1. 环境

| 项 | 本机结果 |
|---|---|
| 系统 / 架构 | macOS 14+，内建视网膜屏 1512×982 @2x（display id=1） |
| 工具链 | 仅 Command Line Tools（未安装完整 Xcode） |
| Swift | Swift 6 / SwiftPM，`platforms: macOS v14` |
| 台前调度 | 已开启，条自动隐藏 = false |
| 辅助功能 | `AXIsProcessTrusted() = true`（Grok Bot 进程本机已受信任） |
| 配置 | `config/ywindow.json`：`stripInset=null`，`stripInsetFallback=190`，`stripMargin=8`，`useAXWindowIDs=true` |
| 撤销目录 | `~/Library/Application Support/yWindow/undo`（本次 dry-run 未写入任何记录） |
| 写入开关 | `AXWriteGate.enabled` 默认 `false`；仅 CLI 在同时给出 `--apply --confirm` 时才会打开。本次所有命令均未带 `--apply`，开关保持关闭。 |

公开 API：AppKit、CoreGraphics、ApplicationServices（含 `AXUIElementCopyAttributeValue` / `AXUIElementIsAttributeSettable` / `AXIsProcessTrusted` 等）。  
未文档化能力：仅通过公开 `AXUIElementCopyAttributeValue` 读取 WindowManager 元素上的属性名 `AXWindowsIDs`（可用 `--no-ax-windowids` 关闭）。未使用私有 `_AXUIElementGetWindow`；AX 与 CG 的匹配仍是 pid + bounds ±2pt。  
下列屏幕尺寸、窗口 ID、条区域与分类结果均为 **本机 2026-11-27 13:27 左右的一次快照**，换一台机器或改一下桌面就会不同。

## 2. 本阶段实现（未改已有未提交设计，只补测试与报告）

在 `abb183e` 之后、此前已解压进仓库但尚未提交的 Phase 03 源码包括：

- `Sources/YWCore/`：几何与坐标换算、布局引擎（`left-half` / `right-half` / `split2` / `split3` / `grid4`）、保护宽度解析、窗口写入资格、撤销记录与存储、写入前后状态比对。
- `Sources/YWSystem/`：只读快照、唯一允许走 AX 写 API 的控制层（受 `AXWriteGate` 闸门约束）、执行器（先持久化原 frame，再逐窗写入、写后校验、失败自动回滚；回滚不完整时报告 `RESTORE INCOMPLETE`）。
- `Sources/ywprobe/Phase03CLI.swift` 及 `main.swift` 分发：`move-test`、`split2`、`undo`、`verify`。默认 dry-run；`--apply` 必须同时带 `--confirm`，否则直接拒绝且不改任何窗口。`move-test --apply` 还须显式 `--cg-id`。
- `Tests/YWCoreTests/`：与核心逻辑对应的 Swift Testing 用例（CLT 下测试运行器发现 0 个用例，见第 3 节，本阶段不再继续折腾该运行器）。

本次为跑通测试而新增、且不覆盖已有 Phase 03 源码的内容：

- `Package.swift` 增加可执行目标 `ywcore-tests`（保留原有 CLT Framework 搜索路径，未改其他 target）。
- `Sources/ywcore-tests/main.swift`：独立断言运行器，镜像 `YWCoreTests` 的检查。
- 本报告与 `docs/probe-output/phase03-*.txt` / `phase03-verify.json`。

五项写入条件仍完整保留（本次未实际触发写入，只在单元测试与代码路径中验证逻辑）：目标须为 ACTIVE 的 CG 窗口；pid+bounds ±2pt 唯一 AX 匹配；不在 `AXWindowsIDs` 中；标准窗口、非最小化、非全屏；Position 与 Size 可设置。`AXWindowsIDs` 只增加跳过原因，不能把已判定为收纳的窗口「救」成可写。不确定的窗口一律跳过，不强行写入。不调用 `AXRaise` / `NSRunningApplication.activate`。

## 3. 单元测试结果（真实运行，未编造）

CLT 环境下 `swift test` 此前能编译 swift-testing，但运行器发现 0 个测试用例（遗留空文件 `docs/probe-output/phase03-swift-test.txt` 未纳入本次提交）。按用户批准，不再安装完整 Xcode，也不再花费时间修复该运行器。

改用独立可执行文件 `ywcore-tests`：

```
时间：2026-11-27 13:21:31 CST（Asia/Shanghai）
命令：cd ~/Projects/yWindow && swift run ywcore-tests
编译：swift build 成功（ywcore-tests 0.78s；后续 swift run 0.10s）
输出：ywcore-tests: 2945 checks passed, 0 failed (layout matrix cases: 300)
退出码：0
完整日志：docs/probe-output/phase03-ywcore-tests.txt
```

覆盖范围：

- 内建屏精确帧：`split2`、gap=8、padding=8、stripInset=186 时，两槽位为 `(194, 41, 651×863)` 与 `(853, 41, 651×863)`。
- 布局矩阵 300 组：4 种屏幕（含 27/34 英寸与 5120×2160 缩放为 2560×1080）× 全部 `LayoutKind` × 5 档 inset × 3 档 gap。每组检查槽位数、完全落在可用区、不进入左侧保护带、坐标取整、无重叠；`split2`/`split3` 再检查间距与等宽（容差 1pt）。
- 保护宽度相对屏幕左缘计算、最小宽高不足时抛错、无可用区 / 非法 gap、`LayoutKind.auto`、Cocoa→CG 坐标翻转。
- 保护宽度优先级：CLI > 配置固定值 > 实测+边距 > fallback；台前调度关闭时为 0。
- 五项资格条件及各类跳过原因（规则 A/B、AX 无匹配/歧义、`AXWindowsIDs`、对话框、最小化未知、全屏、不可设置、排除名单）；`AXWindowsIDs` 不能解救已被规则 A 判定为收纳的窗口；增强关闭且 `inAXWindowIDs=nil` 时仅由 CG 规则决定。
- 校验器：预期内变化、其他窗口被移动、收纳集合/分组/条区域/窗口消失、分组顺序无关、可选 z 序与前台应用、目标侵入保护带。
- 撤销存储往返、latest、缺失/损坏/版本不符；撤销匹配（已找到 / 窗口消失 / 被用户移走 / 现已收纳 / 歧义 / 不同 CG ID 不得恢复 / 不可控）。

盒子上该运行器原始字符计数为 69 个 `{`、68 个 `}`，差 1 来自测试夹具字符串 `"{not json"`，结构上花括号已配对，无需修改。

## 4. Dry-run 结果（本机真实桌面，未带 `--apply`）

命令均从 Grok Bot 的 Mac 壳执行，且全部是只读模拟。`ywprobe` 二进制在 13:27 再次 `swift build --product ywprobe` 确认与当前源码一致（时间戳仍为 11:55，属增量构建已是最新）。每条命令的 `MODE` 行均为 `DRY-RUN (no window will be modified)`。

实测条区域与可用区（三次快照一致，时间 13:27:15–13:27:16 CST）：

- 条：`(-6, 175, 184×686)`，右缘 178pt
- 保护宽度：`186.0pt [measured + margin(8)]`（178+8）
- 可用区：`(194.0, 41.0 1310.0×863.0)`（可见区 y=33、h=879，加上 padding 8 后 y=41、h=863；左缘 186+8=194）。与单元测试中内建屏精确值一致。

窗口分类（on-screen、layer 0、常规应用）：

| CG ID | 应用 | 分类 | 当前 CG 帧 | 原因 |
|---:|---|---|---|---|
| 4369 | Grok Bot | **ACTIVE / eligible** | (236, 47, 1040×760)，AX 帧相同，axMatch=1 | 唯一合格主舞台窗口 |
| 83 | Clash-Neo | **STAGED** | (16, 175, 118×163) | C1: staged (rule AB)；亦在 AXWindowsIDs |
| 459 | ChatGPT | **STAGED** | (16, 375, 114×136) | 同上；与 #1630 同组 |
| 1630 | 系统设置 | **STAGED** | (102, 350, 76×142) | 同上；与 #459 同组 |
| 4190 | Cursor | **STAGED** | (16, 534, 126×152) | 同上 |
| 4506 | 抖音 | **STAGED** | (16, 694, 107×146) | 同上 |

`AXWindowsIDs` 分组：`[[83], [459, 1630], [4190], [4506]]`。前台 pid=66466（Grok Bot）。以上收纳窗均被跳过，未进入计划移动列表。

### 4.1 `move-test`（默认 `left-half`）

日志：`docs/probe-output/phase03-move-test.txt`，退出码 0。

计划移动（仅 1 扇）：

- 窗口：#4369 Grok Bot `"Grok Bot"`
- 原帧：`(236.0, 47.0, 1040.0×760.0)`
- 目标：`(194.0, 41.0, 651.0×863.0)` —— 可用区左半，与单元测试 `split2` 左槽完全一致；不进入 x<194 的保护带，右缘 194+651=845，距右半起始 853 正好是 gap=8。
- 附注：未给 `--cg-id` 时选中最前面的合格窗口；`--apply` 仍必须显式 `--cg-id`。

结论：目标坐标正确，写入开关未打开，**窗口未被移动**。输出有 `DRY-RUN OK: no window was modified.`

说明：当前主舞台唯一合格窗口是 Grok Bot 自己。这只是 dry-run 选窗结果，**不应**把 Grok Bot 当作下一步真机写入的目标。

### 4.2 `split2`

日志：`docs/probe-output/phase03-split2.txt`，退出码 1（计划错误，属预期，不是崩溃）。

- 合格 ACTIVE 窗口只有 1 个（#4369），不足 2 个。
- 报错：`split2 needs exactly 2 eligible ACTIVE windows, found 1; pass --cg-ids to choose`
- 输出：`DRY-RUN: plan has errors; nothing would be applied. No window was modified.`
- 按计划要求，**没有**通过移动窗口去凑两个合格窗口。本机当前桌面无法做 split2 的有效 dry-run 规划，拒绝信息已如实保存。

### 4.3 `undo` / `verify`（只读）

- `undo`（`docs/probe-output/phase03-undo.txt`，退出码 1）：`UNDO: no undo records in .../yWindow/undo`。符合「从未做过真实写入」的事实。
- `verify --save docs/probe-output/phase03-verify.json`（`docs/probe-output/phase03-verify.txt`，退出码 0）：只读快照与 JSON 已保存。`activeCGIDs=[4369]`，`stagedCGIDs=[83,459,1630,4190,4506]`，条区域与窗口 bounds 与上表一致。因没有撤销记录，未使用 `--record`。

## 5. 测试中发现的问题与修复

- 独立测试与 dry-run **均未发现需要修改的产品代码缺陷**。因此未改 YWCore / YWSystem / Phase03CLI 的既有设计，也未放宽五项写入条件。
- `split2` 因桌面不合格窗口数量不足而拒绝，是规定行为，不是 bug。
- 花括号计数差 1 已核实为字符串字面量，不是缺失的闭合括号。

## 6. 残留风险

- **前台应用守卫**：从「终端.app」运行时，终端自己会变成前台应用。若终端窗口也在主舞台且合格，不带 `--cg-id` 的 `move-test` 会选中终端窗口。`--apply` 已强制要求 `--cg-id`，但操作者仍必须先在 dry-run 里核对 ID。
- Grok Bot 目前已是辅助功能信任进程，且此刻是主舞台唯一合格窗口。Bot 壳层即使误加 `--apply --confirm`，从机制上也能写入；本阶段靠流程约束（不传 `--apply`、闸门默认关闭）保证未写。下一步真机测试必须在终端.app 进行，且不要选 Grok Bot 当目标。
- 台前调度分组、条位置、其他窗口都可能在两次命令之间被用户改动；`--apply` 前执行器仍会再采集并复核，但测试过程中请勿切换分组。
- `AXWindowsIDs` 是未文档化属性，只作增强跳过信号；本机此次与规则 A/B 一致，但不保证系统版本或场景下永远可用。
- 部分应用有最小尺寸或尺寸步进，写后实际帧可能与目标差超过 1pt；执行器会记录实际值，超差则回滚。文本编辑通常比较听话，但仍以写后读回为准。
- 若写后校验失败，会自动回滚；若回滚也不完整，会报告 `RESTORE INCOMPLETE`，那时需要按撤销记录手工核对。
- 当前桌面没有 2 个合格 ACTIVE 窗口，split2 真机测试尚不具备条件。

## 7. 建议的下一步：终端.app 真实窗口测试（尚未执行，等待批准）

**请先批准后再在「终端.app」中执行。Grok Bot 不会代为执行下面任何带 `--apply` 的命令。**

推荐首次真机对象：只把「文本编辑」放在主舞台上，作为唯一合格 ACTIVE 窗口（把 Grok Bot 等收进台前调度条或放到其他空间）。不要选 Grok Bot、不要选终端窗口本身。

在终端.app 中执行：

```bash
cd ~/Projects/yWindow

# A. 只读：确认「文本编辑」出现在列表中且为 eligible，记下它的 #CG ID。
#    若终端窗口也变成 eligible，不要用默认选中的前台窗，必须以文本编辑的 ID 为准。
.build/debug/ywprobe move-test

# B. 仍只读，显式指定 ID，再次核对目标帧（当前这台内建屏、条不变时，
#    左半目标应为 (194, 41, 651×863)；若桌面已变，以这次输出为准）。
.build/debug/ywprobe move-test --cg-id <ID>

# C. 真实写入（须三者同时出现：--apply、--cg-id、<ID>、--confirm）：
.build/debug/ywprobe move-test --apply --cg-id <ID> --confirm

# D. 撤销，写回原帧：
.build/debug/ywprobe undo --apply --confirm

# E. 对照最近一条撤销记录，期望当前位置相对 original 的 Δ ≤ 1pt：
.build/debug/ywprobe verify --record last
```

预期效果：

- A/B：只打印计划，窗口不动。`MODE` 必须是 `DRY-RUN`。
- C：文本编辑移到可用区左半并拉高到可用区高度；写入撤销记录；自动做写后校验。若校验失败，自动回滚并停止。
- D：窗口回到 A 中记录的 original。
- E：打印 `Δoriginal` 与 `Δtarget`。成功撤销后 `Δoriginal` 应 ≤ 1pt。

风险：错误的 `--cg-id` 会移动别的窗口；测试中途切换台前调度分组会导致中止或误判；若自动回滚失败，可能出现 `RESTORE INCOMPLETE`。`--apply` 缺少 `--confirm` 会被拒绝（`REFUSED: --apply requires --confirm. Nothing was changed.`），不要省略。

撤销方法：立即执行 D（`undo --apply --confirm`，默认最近一条记录）。撤销文件在 `~/Library/Application Support/yWindow/undo/`，每条记录含 original / target / actual。必要时可再 `--id <记录ID>` 指定。未批准前不要执行 C/D。

split2 真机测试需另开两个合格主舞台窗口（或显式 `--cg-ids`），当前桌面条件不满足，不纳入本次首次真机步骤。

## 8. 明确声明

本次 Phase 03 收尾工作中：

- 没有对任何窗口执行 AX 写入（未调用会改变位置/尺寸的 AX 写 API，未打开 `AXWriteGate`，未传递 `--apply`）。
- 没有安装完整 Xcode，没有修改系统辅助功能 / 屏幕录制权限。
- 没有推送到任何远程仓库。
- 没有覆盖中断前已解压、尚未提交的 Phase 03 源码。

