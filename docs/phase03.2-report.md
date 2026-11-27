# Phase 03.2 双窗口左右分屏：开发与测试准备报告

- 基线：`9bbe182`（Phase 03.1 验收提交）
- 状态：开发完成；编译、单元测试、脚本模拟测试、只读 probe 全部完成；**真实双窗口写入尚未执行，等待用户在终端.app 中输入大写 YES**。
- 机器人全程未执行任何 `--apply` / AX 写入。时间均为北京时间（UTC+8）。

## 1. 实现内容（在 `docs/phase03.2-plan.md` 基础上，复用已完成的 split2 布局与 03.1 稳定性等待）

| 需求 | 实现 |
|---|---|
| 指定两个窗口左右分屏，现场计算条宽、间距、padding、可用区 | 沿用 `ywprobe split2 --cg-ids A,B`（YWCore `LayoutEngine.split2`）；`--apply` 必须恰好两个显式 CG id |
| 每个窗口复用 AX/CG 稳定性等待 | 沿用 03.1 `settle()`：每个窗口写后只读轮询，`reached` 才继续 |
| 事务式写入 | 写前一次性持久化两个原帧（一个撤销记录）→ 写窗口 1 → 稳定 → **窗口间事务守卫**（重新快照：条、收纳、分组、活动集合、非目标窗口、尚未写入的窗口 2 都必须不变）→ 写窗口 2 → 稳定 → 整体 post-verify |
| 任一步失败全部回滚 | 写入错误 / sizeClamped / notConverged / positionOff / 身份变化 / 其他窗口受影响 / 条或分组变化 → **按相反顺序**（`RollbackOrder`）回滚所有被修改的窗口，每个都需 AX==CG==原帧且稳定；回滚后整体快照与写前比对，任何残留 → `ROLLBACK INCOMPLETE` |
| 撤销 | 一个撤销记录覆盖两个窗口；`undo --apply --confirm` 按相反顺序恢复，每个都做稳定性等待 |
| 不唤醒/移动收纳组、不碰其他窗口/显示器、不 raise/activate 其他应用 | 写入只调用 AXSize/AXPosition；两个目标必须在鼠标所在屏、五项条件全过；脚本只会激活终端自身 |
| YES 前后活动组检查 | 新增 `PLAN-FINGERPRINT`（屏幕、inset、可用区、目标 id 与目标帧、活动集合、收纳集合）。YES 后重新快照：目标 id 变化 → 身份不一致直接停止；其余变化 → **重新展示新计划并要求再次 YES，最多 2 次**，仍变化则中止。每次 `--apply` 都带 `--expect-fingerprint`，ywprobe 在写入前一刻再次比对，不一致退出码 3、不写入 |

### 修改 / 新增文件

- `Sources/YWCore/PlanFingerprint.swift`（新）：指纹编码/解码/差异（纯函数）。
- `Sources/YWCore/Undo.swift`：`RollbackOrder`（相反顺序，纯函数）。
- `Sources/YWSystem/Executor.swift`：窗口间事务守卫；回滚与撤销改为相反顺序；去掉未使用变量。
- `Sources/ywprobe/Phase03CLI.swift`：`PLAN-FINGERPRINT` 输出、`--expect-fingerprint`（退出码 3）、split2 `--apply` 需两个显式 id。
- `scripts/phase03.2-live-test.sh`（新）：一键真实测试脚本（Terminal.app 守卫、只选两个**内容为空**的文本编辑窗口、只有 1 个时自动新建第 2 个空白文档、工作软件永不作为目标、计划展示含两窗口原帧/目标/五项条件、大写 YES、有界重新确认、最多 3 轮 apply→稳定→undo→verify、日志 + JSON 摘要）。
- `scripts/phase03.2-live-lib.py`（新）：选目标、计划展示、指纹比对、两窗口独立校验。
- `scripts/fixtures/fake-ywprobe-split2`（新）、`scripts/test_phase03.2-live-lib.py`（新）、`scripts/test_phase03.2-live-flow.sh`（新）。
- `scripts/phase03.1-live-test.sh`：回补指纹守卫（YES 后计划变化即停止；apply 带 `--expect-fingerprint`）。
- `.gitignore`：忽略 `docs/probe-output/sim-*` 模拟输出。

## 2. 测试结果（Mac，/bin/bash 3.2.57，2026-11-27 22:41）

| 测试 | 结果 |
|---|---|
| `swift build` | 成功，0 warning |
| `swift run ywcore-tests` | **2993 passed, 0 failed**（新增：222752 指纹漂移检测、指纹编解码/容差/恶意输入、回滚顺序、inset 150/187 下 split2 目标不进条/不重叠/不超可见区） |
| `python3 scripts/test_phase03.1-live-lib.py` | 57 passed, 0 failed |
| `python3 scripts/test_phase03.2-live-lib.py` | **35 passed, 0 failed** |
| `/bin/bash scripts/test_phase03.1-live-flow.sh` | 47 passed, 0 failed |
| `/bin/bash scripts/test_phase03.2-live-flow.sh` | **80 passed, 0 failed** |
| `bash -n`（全部脚本，Bash 3.2） | 通过 |

03.2 故障模拟覆盖：3 轮正常流程；NO / 小写 yes 取消；第二个窗口失败 → 两窗口按 6002→6001 顺序回滚；窗口 1 sizeClamped → 窗口 2 不写；notConverged；YES 后身份变化 → 不写；YES 后分组变化 → 重新确认后用**新确认的**计划（inset 150）写入；重新确认时回答 NO；计划持续变化 → 2 次后中止；第 1 轮前条变化 → 拒绝；其他窗口被移动 → 独立校验停止；ROLLBACK INCOMPLETE → 提示人工处理；文本编辑被收纳 → 单步手动说明且在 YES 前退出；3 个合格文本编辑 → 拒绝；只有 1 个 → 自动新建第 2 个空白文档；`--answer` 无 `--simulate`、`--apply` 作参数、非 Terminal.app、模拟模式调用真实二进制 → 全部拒绝。

## 3. 只读 probe 结果（22:42，`docs/probe-output/phase03.2-probe-20261127-224250.txt`）

- 主舞台只有 Grok Bot #4369；终端 #5747/#4924（以及文本编辑 “未命名2” #4988 的缩略图）在左侧条同一组中；Cursor、ChatGPT、Clash-Neo、系统设置均为收纳状态。
- 文本编辑正在运行，有两个文档 “未命名”（AX 152,73 586×488）与 “未命名2”（AX 143,284 586×488），**两者正文均为空**（AppleScript 只读检查，characterCount=0）。
- 因此 probe 判定“主舞台没有文本编辑窗口”并在 YES 之前安全退出（预期行为）。
- 本次 strip inset 实测 184pt，可用区 (192,41 1312×870)；真实运行时会重新测量。

## 4. 下一步（真实测试）

手动 1 步：点击左侧台前调度条里**终端**那一组的缩略图（其中包含文本编辑 “未命名2”），让终端回到主舞台。然后在该终端中运行：

```
cd ~/Projects/yWindow && bash scripts/phase03.2-live-test.sh
```

- 若两个空白文本编辑都在主舞台：直接展示两窗口计划，等待大写 YES。
- 若只有 “未命名2” 在主舞台：脚本先确认它为空白，再自动新建第 2 个空白文档，然后展示计划。
- 若文本编辑不在主舞台：脚本打印一步拖动说明并在 YES 前退出，不写入。
