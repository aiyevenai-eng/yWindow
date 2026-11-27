# Phase 03.1 首次真实写入：AX/CG 尺寸不一致排查与修复报告

- 日志：`docs/probe-output/phase03.1-live-20261127-220920.txt`（分步目录 `.d/`，撤销记录 `~/Library/Application Support/yWindow/undo/20261127-220939-497.json`）
- 修复前 HEAD：`2a8ac42`
- 所有时间为北京时间（UTC+8）。本次排查与修复全程**只读**，机器人未执行任何 `--apply` / AX 写入。

## 1. 时间线（证据：日志 + 撤销记录）

| 时间 | 事件 | 文本编辑 #4988 帧 |
|---|---|---|
| 22:09:20 | 脚本启动，第一轮只读探测 | — |
| 22:09:36.499 | YES 后再验证（reverify）`move-test --cg-id 4988` dry-run，五项条件全部通过，文档空白 | AX=CG=(143,284 586×488) |
| 22:09:37.999 | 第 1 轮写前快照（dry-run） | AX=CG=(143,284 586×488) |
| 22:09:38.357 | `verify --save c1-before.json` | CG (143,284 586×488) |
| 22:09:39.496 | `move-test --apply --cg-id 4988 --confirm` 内部快照（preSummary）；原帧写入撤销记录 | AX=CG=(143,284 586×488) |
| 22:09:39 | 写入顺序（`AXWindowControl.setFrame`）：**AXSize → AXPosition → AXSize**，三次均返回 success；随后立即 AX 回读 | AX 回读 (194,41 651×870) |
| 22:09:39.662 | post-verify 快照（距 apply 快照 **166 ms**，中间无任何等待） | AX (194,41 651×870) / **CG (194,41 651×634)** → `axCgMismatch` |
| 22:09:39 | 自动回滚：同样 size→position→size 写回原帧，**仅凭 AX 回读**判定 `rolledBack` | AX 回读 (143,284 586×488)；回滚后**没有任何 CG 读取** |
| 22:09:39 | 脚本检测到 apply 退出码 1，停止，不再写入 | — |

整个过程只有**一次** CG 读取发生在写入之后（22:09:39.662），此后 CG 再无读取，因此日志**无法证明** CG 最终是否会到达 870。

## 2. 回滚是否完整

| 项目 | 写前 (22:09:39.496) | 写后 post-verify (22:09:39.662) | 现在 (22:20 只读) |
|---|---|---|---|
| #4988 AX 帧 | 143,284 586×488 | 194,41 651×870 | **143,284 586×488**（System Events 只读读取，与原帧完全一致） |
| #4988 CG 帧 | 143,284 586×488 | 194,41 651×634 | 16,196 68×96（台前调度左侧缩略图——窗口所在分组已被收起） |
| 左侧条 stripRect | (-6,173 184×690) | (-6,173 184×690) 不变 | (-6,180 184×676)（用户之后切换到 Grok Bot，分组变化） |
| 其他 10 个窗口 | — | 全部与写前一致（0 偏差） | 用户切换应用后终端组被收起 |

结论：
- **证据**：AX 层面回滚完整——现在 “未命名2” 的 AX 帧与原帧逐点一致；写入期间条与其他窗口没有任何变化（preSummary vs postSummary 全等）。
- **不足（已修复）**：旧代码回滚后只看 AX 回读，没有 CG 复核、没有回滚后整体状态比较。本次无法用 CG 证明回滚时的视觉帧；CG 现在显示缩略图是因为用户切换到 Grok Bot 后该分组进入左侧条（发生在 22:09:39 之后，与写入无关——此判断为推断，依据是 22:09:39.662 时各分组完全未变）。
- 无需任何手动恢复。撤销记录状态为 `rolledBack`，不要对该记录再执行 undo。

## 3. 根因分析

### 证据
1. 写入顺序是 size → position → size（与 Rectangle 相同）。
2. 第一次 AXSize 发生在**原位置** y=284。屏幕可见区 visible=(0,33 1512×886)，下边界 y=919。919 − 284 = **635**，与 CG 读到的 **634** 只差 1pt。即 CG 帧 = “第一次 size 被 AppKit 按屏幕可见区裁剪 → 再移动到 (194,41)” 之后的**中间状态**；第二次 AXSize(870) 已被 AX 接受（AX 回读 870），但 166 ms 内 CG 尚未反映。
3. 目标本身在几何上可达：41 + 870 = 911 ≤ 919（usable = visible 内缩 padding 8，即 y 41..911）。usable 计算与 visible 一致，没有把菜单栏算进去。
4. 旧 post-verify 只读一次、没有任何等待；任何异步刷新都会被判为失败。

### 假设（尚未被真实环境证实）
- H1（最可能）：AX 已接受最终尺寸，WindowServer/CG 刷新滞后（或 TextEdit 的尺寸调整异步提交），数百毫秒内会收敛到 870。
- H2：TextEdit 或台前调度真的把高度限制在 634（若如此，AX 后续读数也会回落到 634）。若 H2 成立，则是真实的尺寸限制，需要上报 `sizeClamped`，不能当作成功。
- 排除：窗口动画（AX 写入不触发缩放动画）、可见区计算错误（见证据 3）。

修复后的稳定性等待能在下一次真实测试中**直接区分** H1 / H2：每次轮询都记录 AX 与 CG。

## 4. 修复内容

| 文件 | 变更 |
|---|---|
| `Sources/YWCore/Stability.swift`（新） | 纯函数 `StabilityWaiter.wait`：写后只读轮询 AX+CG，间隔 60 ms，最多 25 次且总时长 ≤ 1500 ms（硬上限 2000 ms / 40 次）；AX 与 CG 在**原有容差 2pt** 内一致且连续 2 次稳定（0.5pt）才算 settled；再与目标比较（**原有容差 1pt**）。结论：`reached` / `positionOff` / `sizeClamped` / `notConverged` / `unreadable`。不放宽任何容差。 |
| `Sources/YWSystem/Executor.swift` | 写入后调用 `settle()`（AX 读 + `CGWindowListCopyWindowInfo(.optionIncludingWindow)` 单窗口读），每次轮询写入日志与撤销记录；只有 `reached` 才进入原有 post-verify（条、分组、其他窗口、AX/CG 比较照旧）。**`sizeClamped` 决策：按真实失败处理并自动回滚**（原代码对“被应用约束的尺寸”在布局合法时会默默接受，现改为保守失败）。回滚与 undo 也改为“写回 + 稳定性等待 + 必须 AX==CG==原帧”才算 `rolledBack` / `restored`；回滚后再拍整体快照，与写前比较（`Verifier.rollbackResidue`），任何残留 → `ROLLBACK INCOMPLETE`。 |
| `Sources/YWCore/Verify.swift` | 新增 `rollbackResidue(pre:post:)`（所有窗口含目标窗口都必须回到写前帧）。 |
| `Sources/YWCore/Undo.swift` | 撤销记录新增可选字段 `postRollbackSummary`（旧记录仍可读取）。 |
| `scripts/phase03.1-live-test.sh` | apply 后打印稳定性/回滚摘要；`ROLLBACK INCOMPLETE` 与 `RESTORE INCOMPLETE` 都立即停止并提示人工处理；对 `sizeClamped` / `axCgNotConverged` 给出中文结论。 |
| `scripts/fixtures/fake-ywprobe`、`scripts/test_phase03.1-live-flow.sh` | 新模拟场景：transient-converge、never-converge、size-clamped、rollback-incomplete（数据取自 220920）。 |
| `Sources/ywcore-tests/main.swift` | 12 组新回归测试（见下）。 |

保留不变：左侧台前调度保护（strip inset 186pt）、写前 guard（身份、分组、z 序）、五项条件、紧急停止、自动回滚、RESTORE INCOMPLETE 上报。写入次数不变（没有增加“重试写入”，等待期间只读）。

## 5. 测试结果（Mac，2026-11-27 22:19）

- `swift build`：成功，无 error。
- `swift run ywcore-tests`：**2965 checks passed, 0 failed**（layout matrix 300）。新增：220920 瞬时不一致收敛→reached；永不收敛→notConverged 且有界；单次一致不算稳定；稳定于 634→sizeClamped；位置偏移→positionOff；3pt 差异不被容忍；1pt 取整差异仍判一致；不可读→unreadable；超大参数被压到硬上限；回滚收敛→完整；回滚卡住→不完整；回滚后其他窗口变化→残留被报告。
- `python3 scripts/test_phase03.1-live-lib.py`：**57 passed, 0 failed**。
- `/bin/bash scripts/test_phase03.1-live-flow.sh`：**47 passed, 0 failed**（含 4 个新场景）。
- `bash -n` 两个脚本：通过。

## 6. 下一次真实测试

前置（手动 1 步）：TextEdit “未命名2” 目前在左侧条中。请点击左侧条里 **终端 + 文本编辑** 那一组缩略图，让终端与空白文本编辑窗口回到主舞台（不要拖动窗口）。另有一个 “未命名” 文本编辑文档；若它也出现在主舞台且为空白，脚本会因“多个候选”安全停止——此时把其中一个关掉（不保存）即可。

```
cd ~/Projects/yWindow && bash scripts/phase03.1-live-test.sh
```

仍需输入大写 `YES`。新的日志里会出现 `post-write #<id> poll N ... agree/MISMATCH` 与 `stability: reached|sizeClamped|notConverged`，据此即可判定 H1 / H2。

---

## 7. 真实环境验收（2026-11-27 22:27:52 运行，独立核验）

- 日志：`docs/probe-output/phase03.1-live-20261127-222752.txt`、`.json`（`ok=true, completedCycles=3`）、`.d/`（83 个分步文件）
- 目标：文本编辑 “未命名2” #4988，原帧 (143,284 586×488)，执行目标 (158,41 669×870)
- 核验方法：机器人只读读取每轮 `cN-apply.txt` / `cN-undo.txt` / `cN-before|after-apply|after-undo.json`，逐项重新计算，不仅依赖脚本结论。

| 轮次 | 写入后稳定性 | 写入后 AX / CG vs 目标 | 撤销稳定性 | 撤销后 AX / CG vs 原帧 | 条 | 其他 10 个窗口 | 分组/收纳/活动集合 |
|---|---|---|---|---|---|---|---|
| 1 | reached，3 次读取，134 ms（第 1 次 t+0ms CG 仍为原帧 → 第 2 次 t+66ms 一致） | 两者均 (158,41 669×870)，Δ=0.00 | reached，3 次，132 ms | 两者均 (143,284 586×488)，Δ=0.00 | (-6,181 148×674) 不变 | 全部 Δ=0 | 全部不变 |
| 2 | reached，3 次，131 ms（第 1 次 CG=(143,284 **669×634**)） | Δ=0.00 | reached，3 次，133 ms | Δ=0.00 | 不变 | 全部 Δ=0 | 全部不变 |
| 3 | reached，3 次，138 ms | Δ=0.00 | reached，3 次，147 ms | Δ=0.00 | 不变 | 全部 Δ=0 | 全部不变 |

- 无 ROLLBACK INCOMPLETE / RESTORE INCOMPLETE（日志中唯一一处该字样是计划说明文字），无回滚，身份（#4988、pid、标题）三轮稳定。
- **H1 已被逐次轮询证实**：每次写入/撤销后的第 1 次读取 AX 已是新帧而 CG 仍是旧帧，约 65 ms 内收敛；第 2 轮第 1 次读取恰好捕获到 CG=(143,284 669×634)，即“第一次 AXSize 在原位置被裁剪到 919−284≈634 → 尚未移动”的中间态，与 220920 的 634 完全对应。H2（真实尺寸限制）被排除。

### 验收发现的一项缺陷（已在 Phase 03.2 修复）

YES 之前展示给用户的计划是 **inset 187 / 目标 (195,41 650×870)**；用户在 YES 提示期间 ChatGPT #459 进入主舞台、左侧条变窄（条右缘 179→142，inset 187→150），YES 之后脚本**静默采用了新计划 (158,41 669×870)** 并写入。写入本身安全（x=158 ≥ 当时条右缘 142 + 8，条与其他窗口均未受影响），但“写入的目标 ≠ 用户确认的目标”违反确认语义。

修复：ywprobe 输出 `PLAN-FINGERPRINT`（屏幕、inset、可用区、目标集合与目标帧、活动集合、收纳集合），`--apply` 必须带 `--expect-fingerprint`，不一致时拒绝写入（退出码 3）。03.1 脚本 YES 后若指纹变化直接停止；03.2 脚本重新展示新计划并要求再次 YES（最多 2 次）。

### 结论

Phase 03.1 单窗口真实移动 / 缩放 / 撤销：**通过**（3/3 轮，所有数值 Δ=0.00pt）。附带的确认流程缺陷已记录并修复，不影响本次写入结果的安全性。

## 8. 开发进度

| 阶段 | 状态 |
|---|---|
| Phase 03 布局 / 资格 / 撤销核心 + dry-run | 完成 |
| Phase 03.1 单窗口真实写入 + 稳定性等待 + 验证回滚 | **真实验收通过（222752）** |
| Phase 03.2 双窗口事务式分屏 | 开发完成，模拟测试通过，等待用户真实测试（见 `docs/phase03.2-report.md`） |
