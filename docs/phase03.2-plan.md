# Phase 03.2 双窗口自动分屏真实测试方案

> **状态（2026-11-27 22:45）**：Phase 03.1 已真实验收通过（222752）。本方案已实现，见 `docs/phase03.2-report.md`；一键脚本 `scripts/phase03.2-live-test.sh`。新增：计划指纹 + YES 后有界重新确认（第 4 节补充）、窗口间事务守卫、相反顺序回滚。真实写入仍需用户输入大写 YES。

> 仅在 Phase 03.1 单窗口测试**全部真实轮次通过**（3 轮 move/undo/verify，稳定性等待均为 `reached`，无回滚）后使用。本文件不授权任何写入；每次真实写入仍需用户在 Terminal.app 输入大写 YES。

## 1. 测试目标窗口
- 首选：两个**空白** TextEdit 文档（内容经 AppleScript 检查为空，不凭标题），与运行脚本的终端处于**同一台前调度分组**的主舞台上。
- 备选：一个空白 TextEdit + 一个仅用于测试的终端窗口（不运行脚本的那个；内容不重要但必须可写入且非全屏）。
- 运行脚本的终端窗口永远不作为目标。

## 2. 选择规则
1. 读取 `ywprobe list --json` + 定向 dry-run；先按五项条件过滤，再计数。
2. 每个目标必须：ACTIVE（CG 规则 A/B 均为 n）、pid+bounds 唯一 AX 匹配、不在 AXWindowsIDs 分组、标准窗口/非最小化/非全屏、AXPosition 与 AXSize 可设置；且在鼠标所在屏幕。
3. 恰好 2 个合格候选才继续；0/1/≥3 个 → 停止，不写入。
4. 记录两窗口的 CG id、pid、标题、原帧；YES 后与每轮写前再验证一次（身份 + 五项条件 + 文档空白）。

## 3. 目标帧（现场计算，不写死）
- `ywprobe split2 --cg-id A --cg-id B`（dry-run）输出：usable = visible 去掉左侧 strip inset（实测 + 8pt）与 padding，左右各半，中间 gap。
- 校验：两目标不重叠、均在 usable 内、x ≥ strip inset、尺寸 ≥ min；并检查高度 ≤ visible 下边界（吸取 03.1 教训）。

## 4. 写入顺序
- 一次只写一个窗口；每个窗口 size → position → size。
- 每个窗口写后立即执行**有界稳定性等待**（≤1.5 s，≤25 次只读轮询，AX==CG 容差 2pt，连续 2 次稳定）；只有 `reached` 才写下一个窗口。
- 两个窗口都 `reached` 后：整体 post-verify（条、分组、z 序集合、非目标窗口零偏差、两窗口不重叠）。

### 4.1 计划指纹与重新确认（03.1 验收发现后补充）
- YES 前展示的计划生成 `PLAN-FINGERPRINT`；YES 后重新快照比对。目标 id 变化 → 停止；inset / 可用区 / 目标帧 / 活动集合 / 收纳集合变化 → 重新展示并再次要求 YES（最多 2 次）。
- 每次 `split2 --apply` 携带 `--expect-fingerprint`，ywprobe 在写入前一刻比对，不一致退出码 3、不写入。

## 5. 撤销
- 失败时自动回滚**两个**窗口（含已写的第一个），每个回滚都要稳定性等待 + AX==CG==原帧；然后整体快照与写前比较，任何残留 → `ROLLBACK INCOMPLETE`，立即停止。
- 成功轮次后执行 `undo --apply --confirm`，两窗口均须 `restored`（AX==CG==原帧，稳定），再 `verify --record last`。
- 共 3 轮，任一轮失败即停止。

## 6. 停止条件（任一触发立即停止、不再写入）
- 合格候选数 ≠ 2；身份/标题/pid 变化；文档非空白；
- 写前 guard：分组、z 序、strip、staged 集合变化；
- 任一窗口 `positionOff` / `sizeClamped` / `notConverged` / `unreadable`；
- 两窗口重叠、进入左侧条、其他窗口移动；
- `ROLLBACK INCOMPLETE` / `RESTORE INCOMPLETE`；apply/undo 非 0 退出码。

## 7. 进入 03.2 前需新增的非破坏性测试
- `fake-ywprobe` 增加 split2 场景：第二窗口不收敛 → 两窗口回滚；第一窗口 sizeClamped → 第二窗口不写；
- ywcore-tests：两目标高度不超过 visible 下边界；split2 回滚残留检测。
