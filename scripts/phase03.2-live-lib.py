#!/usr/bin/env python3
"""Phase 03.2 helper: pick TWO blank TextEdit windows, show the split2 plan, compare
approved vs live plan fingerprints, and verify two-window apply/undo results.

Read-only: never writes windows. Reuses the 03.1 helper for parsing, the five
conditions and the TextEdit content check (by document body, never by title).
"""
from __future__ import annotations

import importlib.util
import json
import re
import sys
from pathlib import Path
from typing import Any

_HERE = Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("p031lib", _HERE / "phase03.1-live-lib.py")
L1 = importlib.util.module_from_spec(_spec)
assert _spec.loader is not None
_spec.loader.exec_module(L1)

# Apps that are the user's work tools: never targets, even if eligible.
WORK_APPS = ("grok", "terminal", "终端", "cursor", "chatgpt", "arc", "safari", "chrome", "mail", "邮件",
             "slack", "wechat", "微信", "xcode", "notes", "备忘录", "系统设置", "system settings", "finder", "访达")

MOVE_RE = re.compile(r'MOVE #(\d+) (.+?) "([^"]*)"\s+original (\([^)]+\))\s+target\s+(\([^)]+\))', re.S)
FP_RE = re.compile(r"^PLAN-FINGERPRINT:\s+(\S+)\s*$", re.M)


def is_work_app(app: str) -> bool:
    a = (app or "").lower()
    return (not L1.is_textedit(app)) and any(w in a for w in WORK_APPS)


def parse_split2(text: str) -> dict[str, Any]:
    base = L1.parse_move_test(text)
    moves = [{"cgID": int(m.group(1)), "app": m.group(2).strip(), "title": m.group(3),
              "original": m.group(4), "target": m.group(5)} for m in MOVE_RE.finditer(text)]
    m = FP_RE.search(text)
    errors = re.findall(r"ERROR:\s+(.+)", text)
    base.update({"moves": moves, "fingerprint": m.group(1) if m else None, "planErrors": errors})
    return base


# ---------- fingerprint (mirror of YWCore.PlanFingerprint, for display / decisions) ----------
def fp_decode(s: str | None) -> dict[str, Any] | None:
    if not s:
        return None
    parts = s.split("|")
    if not parts or parts[0] != "v1":
        return None
    kv = {}
    for p in parts[1:]:
        if "=" not in p:
            return None
        k, v = p.split("=", 1)
        kv[k] = v
    try:
        rect = lambda t: [float(x) for x in t.split(",")]
        ids = lambda t: [int(x) for x in t.split(",")] if t else []
        targets = {}
        for item in kv["targets"].split(";"):
            if not item:
                continue
            i, r = item.split(":", 1)
            targets[int(i)] = rect(r)
        out = {"screen": int(kv["screen"]), "inset": float(kv["inset"]), "usable": rect(kv["usable"]),
               "active": sorted(ids(kv["active"])), "staged": sorted(ids(kv["staged"])), "targets": targets}
        if len(out["usable"]) != 4 or not targets or any(len(r) != 4 for r in targets.values()):
            return None
        return out
    except (KeyError, ValueError):
        return None


def _rd(a, b):
    return max(abs(x - y) for x, y in zip(a, b))


def fp_diff(approved: str | None, live: str | None, tol: float = 0.5) -> list[str]:
    a, l = fp_decode(approved), fp_decode(live)
    if a is None:
        return ["approved fingerprint missing/malformed"]
    if l is None:
        return ["live plan has no valid fingerprint (plan errors or targets not eligible)"]
    d = []
    if a["screen"] != l["screen"]:
        d.append("屏幕 screen %s -> %s" % (a["screen"], l["screen"]))
    if abs(a["inset"] - l["inset"]) > tol:
        d.append("左侧保护宽度 strip inset %.1f -> %.1f" % (a["inset"], l["inset"]))
    if _rd(a["usable"], l["usable"]) > tol:
        d.append("可用区 usable %s -> %s" % (a["usable"], l["usable"]))
    if set(a["targets"]) != set(l["targets"]):
        d.append("目标窗口集合 %s -> %s" % (sorted(a["targets"]), sorted(l["targets"])))
    else:
        for i in sorted(a["targets"]):
            if _rd(a["targets"][i], l["targets"][i]) > tol:
                d.append("窗口 #%d 目标 %s -> %s" % (i, a["targets"][i], l["targets"][i]))
    if a["active"] != l["active"]:
        d.append("活动组窗口 active %s -> %s" % (a["active"], l["active"]))
    if a["staged"] != l["staged"]:
        d.append("收纳窗口 staged %s -> %s" % (a["staged"], l["staged"]))
    return d


# ---------- selection ----------
def load_ready(path: str | None) -> dict[str, Any] | None:
    if not path:
        return None
    d = L1.load_json(path, default=None)
    if not d or "windows" not in d:
        return None
    return d


def pick_testwin(p: dict[str, Any], ready: dict[str, Any]):
    """Targets = exactly the windows the project-owned ywtestwin app reported (CG id) with the per-run titles."""
    want = {int(w["cgWindowID"]): w["title"] for w in ready["windows"]}
    present = [w for w in p["windows"] if w["cgID"] in want]
    elig = [w for w in present if L1.is_eligible_write_candidate(w)]
    bad_title = [w for w in elig if w["title"] != want[w["cgID"]]]
    if bad_title:
        return "identity", "测试窗口标题与本次运行令牌不符（%s）。" % ", ".join("#%d[%s]" % (w["cgID"], w["title"]) for w in bad_title), []
    if not present:
        return "not_found", "屏幕与左侧条中都检测不到本次启动的测试窗口 %s。" % sorted(want), []
    if len(elig) == len(want) == 2:
        return "ok", "", sorted(elig, key=lambda w: w["cgID"])
    if len(present) < len(want):
        return "partial", "只检测到部分测试窗口（%s / %s）。" % (sorted(w["cgID"] for w in present), sorted(want)), []
    return "staged", "测试窗口存在但未全部在主舞台/未满足全部写入条件（%s）。" % ", ".join("#%d:%s" % (w["cgID"], w["reason"]) for w in present), []


def pick2(split2_txt: str, out_json: str, ready_json: str | None = None) -> dict[str, Any]:
    text = Path(split2_txt).read_text(encoding="utf-8", errors="replace")
    p = parse_split2(text)
    ready = load_ready(ready_json)
    if ready is not None:
        status, msg, chosen = pick_testwin(p, ready)
        return _finish_pick(p, status, msg, chosen, out_json, mode="testwin")
    te = [w for w in p["windows"] if L1.is_textedit(w["app"])]
    elig = [w for w in te if L1.is_eligible_write_candidate(w)]
    if not te:
        status, msg = "not_found", "主舞台与左侧条里都没有看到文本编辑（TextEdit）窗口。"
    elif not elig:
        status, msg = "staged", "有文本编辑窗口，但没有一个满足全部写入条件（多半在左侧台前调度条里）。"
    elif len(elig) == 1:
        status, msg = "need_second", "主舞台上只有 1 个合格的文本编辑窗口，需要第 2 个空白文档。"
    elif len(elig) == 2:
        status, msg = "ok", ""
    else:
        status, msg = "too_many", "主舞台上有 %d 个合格的文本编辑窗口（%s），无法唯一确定两个测试目标。" % (
            len(elig), ", ".join("#%d" % w["cgID"] for w in elig))
    chosen = sorted(elig, key=lambda w: w["cgID"]) if status in ("ok", "need_second") else []
    titles = [w["title"] for w in chosen]
    if status == "ok" and len(set(titles)) != len(titles):
        status, msg = "dup_title", "两个文本编辑窗口标题相同（%s），无法按文档逐一核对内容是否空白。" % titles[0]
    res = _finish_pick(p, status, msg, chosen, out_json, mode="textedit")
    # Thumbnail actually detected in the strip? Only then may the script tell the user to drag it.
    res["stagedThumbnailDetected"] = any((not L1.is_eligible_write_candidate(w)) and "staged" in str(w["reason"]) for w in te)
    Path(out_json).write_text(json.dumps(res, ensure_ascii=False, indent=2), encoding="utf-8")
    return res


def _finish_pick(p, status, msg, chosen, out_json, mode):
    moves = {m["cgID"]: m for m in p["moves"]}
    chosen_ids = {w["cgID"] for w in chosen}
    plan_ok = status == "ok" and set(moves) == chosen_ids and not p["planErrors"] and p["fingerprint"] is not None
    res = {
        "status": status, "message": msg,
        "axTrusted": p["axTrusted"], "stageManager": p["stageManager"], "stripInset": p["stripInset"],
        "strip": p["strip"], "usable": p["usable"], "params": p["params"],
        "chosen": [dict(w, conditions=L1.five_conditions(w)) for w in chosen],
        "ids": ",".join(str(w["cgID"]) for w in chosen),
        "all_pass": bool(chosen) and all(L1.five_conditions(w)["all_pass"] for w in chosen),
        "plan": [moves[i] for i in sorted(moves) if i in chosen_ids],
        "planValid": plan_ok, "planErrors": p["planErrors"], "fingerprint": p["fingerprint"] if plan_ok else None,
        "others": [w for w in p["windows"] if w["cgID"] not in chosen_ids],
        "workAppTargets": [w["cgID"] for w in chosen if is_work_app(w["app"])],
        "mode": mode,
    }
    if res["workAppTargets"]:
        res["status"], res["message"] = "refused", "内部错误：工作软件不得作为目标。"
    Path(out_json).write_text(json.dumps(res, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({"status": res["status"], "ids": res["ids"], "planValid": plan_ok}, ensure_ascii=False))
    return res


def print_plan2(pick_json: str) -> None:
    r = L1.load_json(pick_json, default={}) or {}
    ins = r.get("stripInset") or {}
    sm = r.get("stageManager") or {}
    print("==================== 双窗口分屏测试计划（只读，尚未写入） ====================")
    if r.get("mode") == "testwin":
        print("目标来源: 项目自带测试窗口程序 ywtestwin（两个空白、无关闭按钮、不会被自动终止的窗口；与您的工作软件无关）")
    print("辅助功能 AXIsProcessTrusted: %s" % r.get("axTrusted"))
    print("台前调度: enabled=%s autoHide=%s" % (sm.get("enabled"), sm.get("autoHide")))
    print("本轮实测左侧保护宽度: %spt [%s] 条右缘: %s" % (ins.get("value"), ins.get("source"), ins.get("measuredRightEdge")))
    print("条区域: %s" % r.get("strip"))
    print("本轮计算的可用区: %s" % r.get("usable"))
    print("布局参数: %s" % r.get("params"))
    print("状态: %s %s" % (r.get("status"), r.get("message") or ""))
    plan = {m["cgID"]: m for m in r.get("plan") or []}
    for i, w in enumerate(r.get("chosen") or [], 1):
        c = w.get("conditions") or {}
        m = plan.get(w["cgID"], {})
        print("")
        print("目标 %d: %s CG Window ID = %s  标题 [%s]" % (i, w["app"], w["cgID"], w["title"]))
        print("  当前帧 cg=%s  ax=%s" % (w["cg"], w["ax"]))
        print("  计划原帧: %s" % m.get("original", "-"))
        print("  计划目标: %s   （本轮现场计算，非硬编码）" % m.get("target", "-"))
        print("  五项条件: 1.ACTIVE=%s 2.唯一AX匹配=%s 3.不在AXWindowsIDs=%s 4.标准/非最小化/非全屏=%s 5.位置尺寸可设置=%s  -> all_pass=%s" % (
            c.get("C1_ACTIVE_not_rule_AB"), c.get("C2_unique_pid_bounds_ax_match"), c.get("C3_not_in_AXWindowsIDs"),
            c.get("C4_standard_nonmin_nonfs"), c.get("C5_position_and_size_settable"), c.get("all_pass")))
    for e in r.get("planErrors") or []:
        print("  ERROR: %s" % e)
    print("")
    print("其他窗口（Grok Bot、终端、Cursor、ChatGPT 等）只观察、不操作:")
    for w in r.get("others") or []:
        print("  #%s  %s  [%s]  cg=%s  -> %s" % (w["cgID"], w["app"], w["title"], w["cg"], w["reason"]))
    print("计划指纹: %s" % (r.get("fingerprint") or "-"))
    print("=============================================================================")


# ---------- two-window result comparison (CG summaries from `verify --save`) ----------
def compare2(phase: str, before_json: str, after_json: str, expect_json: str, out_json: str) -> int:
    """expect_json: {"<id>": [x,y,w,h], ...} — where the targets must be now (targets after apply, originals after undo)."""
    b = L1.load_json(before_json, default=None)
    a = L1.load_json(after_json, default=None)
    exp = json.loads(Path(expect_json).read_text()) if Path(expect_json).exists() else json.loads(expect_json)
    problems, notes = [], []
    if not b or not a:
        problems.append("missing summary json")
    else:
        rect = lambda d: [d["x"], d["y"], d["w"], d["h"]] if d else None
        for k, want in exp.items():
            got = rect(a["windowBounds"].get(str(k)))
            if got is None:
                problems.append("目标 #%s 不在 CG 列表（可能被收纳/关闭）" % k)
                continue
            d = _rd(got, want)
            (problems if d > 1 else notes).append("目标 #%s CG %s vs 期望 %s Δ=%.2fpt (tol 1pt)" % (k, got, want, d))
        sb, sa = b.get("stripRect"), a.get("stripRect")
        if (sb is None) != (sa is None) or (sb and _rd(rect(sb), rect(sa)) > 2):
            problems.append("左侧条变化 %s -> %s" % (sb, sa))
        else:
            notes.append("左侧条不变 %s" % sb)
        if sorted(b.get("stagedCGIDs") or []) != sorted(a.get("stagedCGIDs") or []):
            problems.append("收纳集合变化 %s -> %s" % (b.get("stagedCGIDs"), a.get("stagedCGIDs")))
        norm = lambda g: sorted(sorted(x) for x in (g or []))
        if norm(b.get("axWindowIDGroups")) != norm(a.get("axWindowIDGroups")):
            problems.append("台前调度分组变化 %s -> %s" % (b.get("axWindowIDGroups"), a.get("axWindowIDGroups")))
        if sorted(b.get("activeCGIDs") or []) != sorted(a.get("activeCGIDs") or []):
            problems.append("活动窗口集合变化 %s -> %s" % (b.get("activeCGIDs"), a.get("activeCGIDs")))
        others = 0
        for k, r in (b.get("windowBounds") or {}).items():
            if k in {str(x) for x in exp}:
                continue
            others += 1
            r2 = a["windowBounds"].get(k)
            if r2 is None:
                problems.append("其他窗口 #%s 消失" % k)
            elif _rd(rect(r), rect(r2)) > 1:
                problems.append("其他窗口 #%s 被移动 %s -> %s" % (k, rect(r), rect(r2)))
        notes.append("其他窗口检查 %d 个" % others)
    res = {"phase": phase, "ok": not problems, "problems": problems, "notes": notes}
    Path(out_json).write_text(json.dumps(res, ensure_ascii=False, indent=2), encoding="utf-8")
    print("比较结果(%s): ok=%s" % (phase, res["ok"]))
    for x in problems:
        print("  PROBLEM: %s" % x)
    for x in notes:
        print("  note: %s" % x)
    return 0 if res["ok"] else 1


def expect_from_pick(pick_json: str, which: str) -> str:
    r = L1.load_json(pick_json, default={}) or {}
    out = {}
    for m in r.get("plan") or []:
        rr = L1.parse_rect(m[which])
        out[str(m["cgID"])] = [rr["x"], rr["y"], rr["w"], rr["h"]]
    return json.dumps(out)


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("usage: pick2|plan2|fpdiff|compare2|expect|get|title", file=sys.stderr)
        return 2
    cmd = argv[1]
    if cmd == "pick2":
        pick2(argv[2], argv[3], argv[4] if len(argv) > 4 else None); return 0
    if cmd == "plan2":
        print_plan2(argv[2]); return 0
    if cmd == "fpdiff":
        d = fp_diff(argv[2], argv[3])
        for x in d:
            print("  - %s" % x)
        return 1 if d else 0
    if cmd == "compare2":
        return compare2(argv[2], argv[3], argv[4], argv[5], argv[6])
    if cmd == "expect":
        print(expect_from_pick(argv[2], argv[3])); return 0
    if cmd == "get":
        return L1.main([argv[0], "get", argv[2], argv[3]])
    if cmd == "title":   # title of chosen[i]
        r = L1.load_json(argv[2], default={}) or {}
        ch = r.get("chosen") or []
        i = int(argv[3])
        print(ch[i]["title"] if i < len(ch) else "")
        return 0
    print("unknown command", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
