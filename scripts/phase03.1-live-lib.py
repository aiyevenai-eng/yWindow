#!/usr/bin/env python3
"""Helpers for scripts/phase03.1-live-test.sh (parse ywprobe output, pick TextEdit, compare snapshots)."""
from __future__ import annotations

import json
import os
import re
import sys
from pathlib import Path
from typing import Any


def load_json(path: str | Path, default=None):
    p = Path(path)
    if not p.exists() or p.stat().st_size == 0:
        return default
    try:
        return json.loads(p.read_text(encoding="utf-8", errors="replace"))
    except Exception as e:
        return {"_parse_error": str(e)}


def parse_rect(s: str | None):
    if not s or s in {"-", "none", "nil"}:
        return None
    m = re.match(
        r"\(\s*([-\d.]+),\s*([-\d.]+)(?:\s+|,)\s*([-\d.]+)\s*[x×]\s*([-\d.]+)\s*\)",
        s,
    )
    if not m:
        m = re.match(
            r"\(\s*([-\d.]+),\s*([-\d.]+),\s*([-\d.]+),\s*([-\d.]+)\s*\)",
            s,
        )
    if not m:
        return None
    return {"x": float(m.group(1)), "y": float(m.group(2)), "w": float(m.group(3)), "h": float(m.group(4))}


def max_delta(a, b):
    if not a or not b:
        return None
    return max(abs(a["x"] - b["x"]), abs(a["y"] - b["y"]), abs(a["w"] - b["w"]), abs(a["h"] - b["h"]))


def is_textedit(app: str) -> bool:
    return app.strip().lower() in {"textedit", "文本编辑"}


def is_blank_title(title: str) -> bool:
    t = (title or "").strip()
    return (
        t == ""
        or t.startswith("Untitled")
        or t.startswith("无标题")
        or t.startswith("未命名")
    )


WIN_RE = re.compile(
    r'^\s+#(\d+) z=(-?\d+) (.+?) "([^"]*)" '
    r"cg=(\([^)]+\)|-) ax=(\([^)]+\)|-) "
    r"A=([Yn]) B=([Yn]) IDs=([Yn-]) axMatch=(\d+) -> (.+)$",
    re.M,
)


def parse_move_test(text: str) -> dict[str, Any]:
    windows = []
    for m in WIN_RE.finditer(text):
        windows.append(
            {
                "cgID": int(m.group(1)),
                "z": int(m.group(2)),
                "app": m.group(3).strip(),
                "title": m.group(4),
                "cg": m.group(5),
                "ax": m.group(6),
                "ruleA": m.group(7) == "Y",
                "ruleB": m.group(8) == "Y",
                "inAXWindowIDs": {"Y": True, "n": False}.get(m.group(9)),
                "axMatch": int(m.group(10)),
                "reason": m.group(11).strip(),
            }
        )
    def grp(rx, flags=0):
        m = re.search(rx, text, flags)
        return m.groups() if m else None

    ax_trusted = None
    m = re.search(r"AXIsProcessTrusted:\s+(true|false)", text)
    if m:
        ax_trusted = m.group(1) == "true"
    stage = None
    m = re.search(r"StageManager:\s+(true|false)\s+autoHide:\s+(true|false)", text)
    if m:
        stage = {"enabled": m.group(1) == "true", "autoHide": m.group(2) == "true"}
    inset = None
    m = re.search(
        r"strip inset:\s+([0-9.]+)pt\s+\[([^\]]+)\]\s+measured right edge:\s+(\S+)",
        text,
    )
    if m:
        inset = {
            "value": float(m.group(1)),
            "source": m.group(2),
            "measuredRightEdge": m.group(3),
        }
    strip = None
    # Prefer the mouse-screen line ("<- mouse") if present.
    m = re.search(r"<- mouse strip=(\([^)]+\)|none)", text)
    if not m:
        m = re.search(r"strip=(\([^)]+\)|none)", text)
    if m:
        strip = m.group(1)
    usable = None
    m = re.search(r"usable area:\s+(\([^)]+\))", text)
    if m:
        usable = m.group(1)
    params = None
    m = re.search(r"params:\s+(gap=.+)", text)
    if m:
        params = m.group(1)
    plan_error = None
    m = re.search(r"ERROR:\s+(.+)", text)
    if m:
        plan_error = m.group(1).strip()
    move = None
    m = re.search(
        r'MOVE #(\d+) (.+?) "([^"]*)"\s+original (\([^)]+\))\s+target\s+(\([^)]+\))',
        text,
        re.S,
    )
    if m:
        move = {
            "cgID": int(m.group(1)),
            "app": m.group(2).strip(),
            "title": m.group(3),
            "original": m.group(4),
            "target": m.group(5),
        }
    frontmost_pid = None
    m = re.search(r"frontmost pid:\s+(\S+)", text)
    if m:
        frontmost_pid = m.group(1)
    mode = None
    m = re.search(r"MODE:\s+(.+?)\s{2,}", text)
    if m:
        mode = m.group(1).strip()
    return {
        "windows": windows,
        "axTrusted": ax_trusted,
        "stageManager": stage,
        "stripInset": inset,
        "strip": strip,
        "usable": usable,
        "params": params,
        "planError": plan_error,
        "planMove": move,
        "frontmostPid": frontmost_pid,
        "mode": mode,
    }


def five_conditions(w: dict[str, Any] | None):
    if not w:
        return None
    reason = str(w["reason"])
    eligible = reason == "eligible"
    c1 = (not w["ruleA"]) and (not w["ruleB"]) and (not reason.startswith("C1:"))
    c2 = w["axMatch"] == 1 and w["ax"] != "-"
    c3 = w["inAXWindowIDs"] is not True
    c4 = eligible or not reason.startswith("C4:")
    # Position/size settable is part of C4 in YWCore; surface it as the fifth user-facing condition.
    c5 = eligible or ("not settable" not in reason)
    return {
        "C1_ACTIVE_not_rule_AB": c1,
        "C2_unique_pid_bounds_ax_match": c2,
        "C3_not_in_AXWindowsIDs": c3,
        "C4_standard_nonmin_nonfs": c4,
        "C5_position_and_size_settable": c5,
        "reason": reason,
        "eligible": eligible,
        "ruleA": w["ruleA"],
        "ruleB": w["ruleB"],
        "inAXWindowIDs": w["inAXWindowIDs"],
        "axMatch": w["axMatch"],
        "all_pass": bool(eligible and c1 and c2 and c3 and c4 and c5),
    }



# Tokens that mean a window is not a writable test candidate.
_UNAVAILABLE_REASON_SNIPPETS = (
    "staged",
    "uncertain",
    "hidden",
    "minimized",
    "full screen",
    "not on the mouse screen",
    "no ax window matches",
    "ambiguous identity",
    "not settable",
    "listed in windowmanager axwindowids",
)


def is_eligible_write_candidate(w: dict[str, Any] | None) -> bool:
    """A test candidate must pass every write-safety condition.

    STAGED, UNCERTAIN, hidden, minimized, fullscreen, off the mouse screen,
    or non-unique AX matches must not count toward the candidate total.
    """
    if not w:
        return False
    reason = str(w.get("reason") or "")
    lowered = reason.lower()
    if reason != "eligible":
        return False
    if w.get("ruleA") or w.get("ruleB"):
        return False
    if w.get("inAXWindowIDs") is True:
        return False
    if w.get("axMatch") != 1 or w.get("ax") in {None, "-", ""}:
        return False
    for snippet in _UNAVAILABLE_REASON_SNIPPETS:
        if snippet in lowered:
            return False
    c = five_conditions(w)
    return bool(c and c.get("all_pass"))


def is_blank_document_text(text: str | None) -> bool:
    """True only when the document body is empty or whitespace. Title is irrelevant."""
    if text is None:
        return False
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    return normalized.strip() == ""


def assess_blank_content(
    *,
    text: str | None,
    matched: bool,
    title: str | None = None,
) -> dict[str, Any]:
    """Judge blankness from document body text only.

    The window/document title (Untitled / 未命名 / 未命名2 / …) is ignored and
    must never be treated as proof that the content is empty.
    """
    _ = title  # explicitly unused
    if not matched or text is None:
        return {
            "matched": False,
            "isBlank": False,
            "characterCount": None,
            "strippedLength": None,
            "reason": "document text not available; window title is not used as a substitute",
        }
    return {
        "matched": True,
        "isBlank": is_blank_document_text(text),
        "characterCount": len(text),
        "strippedLength": len(text.replace("\r\n", "\n").replace("\r", "\n").strip()),
        "reason": "empty-or-whitespace" if is_blank_document_text(text) else "has-body-text",
    }


def _applescript_escape(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"')


def read_textedit_document_text(title: str) -> dict[str, Any]:
    """Read the body of a TextEdit document whose name equals the window title.

    Does not activate TextEdit, set bounds, or change Stage Manager groups.
    """
    import subprocess

    # Do not tell application "TextEdit" unless it is already running;
    # otherwise AppleScript would launch it and may change Stage Manager groups.
    try:
        running = subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True, timeout=5)
        if running.returncode != 0:
            return {"matched": False, "text": None, "error": "TextEdit is not running"}
    except Exception as e:
        return {"matched": False, "text": None, "error": f"could not check TextEdit process: {e}"}

    escaped = _applescript_escape(title or "")
    script = f"""
tell application "TextEdit"
  if (count of documents) is 0 then return "___UNMATCHED___"
  repeat with d in documents
    if (name of d as text) is "{escaped}" then
      return text of d
    end if
  end repeat
  return "___UNMATCHED___"
end tell
"""
    try:
        proc = subprocess.run(
            ["osascript", "-e", script],
            capture_output=True,
            text=True,
            timeout=15,
        )
    except Exception as e:
        return {"matched": False, "text": None, "error": str(e)}
    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout or "").strip()
        return {"matched": False, "text": None, "error": err or f"osascript exit {proc.returncode}"}
    raw = proc.stdout
    # osascript adds a trailing newline to the result
    if raw.endswith("\n"):
        raw = raw[:-1]
    if raw == "___UNMATCHED___":
        return {"matched": False, "text": None, "error": "no TextEdit document whose name matches the window title"}
    return {"matched": True, "text": raw, "error": None}


def plan_for_chosen(parsed_or_plan: dict[str, Any] | None, chosen: dict[str, Any] | None):
    """Return the MOVE plan only when it belongs to the chosen window.

    A default `move-test` dry-run (no --cg-id) may pick the frontmost eligible
    window (often Terminal). That plan must never be shown as the TextEdit plan.
    """
    if not parsed_or_plan or not chosen:
        return None
    plan = parsed_or_plan.get("planMove", parsed_or_plan) if "planMove" in parsed_or_plan else parsed_or_plan
    if not plan or plan.get("cgID") != chosen.get("cgID"):
        return None
    return plan


def pick(list_json: str, movetest_txt: str, out_json: str) -> dict[str, Any]:
    mt = Path(movetest_txt).read_text(encoding="utf-8", errors="replace")
    parsed = parse_move_test(mt)
    windows = parsed["windows"]
    te = [w for w in windows if is_textedit(w["app"])]
    # Filter by ALL write-safety conditions FIRST; only then count candidates.
    eligible_te = [w for w in te if is_eligible_write_candidate(w)]
    status = "ok"
    message = ""
    chosen = None

    if not te:
        status = "not_found"
        message = "探测未看到任何文本编辑（TextEdit）窗口。"
    elif not eligible_te:
        status = "staged"
        chosen = te[0] if len(te) == 1 else None
        extra = ""
        if len(te) > 1:
            ids = ", ".join("#%s" % w["cgID"] for w in te)
            extra = " 当前共有 %d 个文本编辑窗口（%s），但没有一个满足全部写入条件。" % (len(te), ids)
        message = (
            "没有满足全部安全条件的文本编辑窗口（收纳 / 不确定 / 隐藏 / 最小化 / "
            "全屏 / 无法唯一 AX 匹配 / 不在鼠标所在屏）。脚本不会修改台前调度分组。"
            + extra
        )
    elif len(eligible_te) > 1:
        # Ambiguous ONLY when two or more *eligible* test-candidate windows exist.
        status = "ambiguous"
        ids = ", ".join("#%s" % w["cgID"] for w in eligible_te)
        message = (
            "发现 %d 个均满足写入条件的文本编辑窗口（%s），无法唯一确定测试目标，拒绝猜测。"
            "请先关掉多余的，只留一个空白测试文档后重跑。" % (len(eligible_te), ids)
        )
    else:
        # Exactly one eligible TextEdit: auto-select it.
        # Blankness is NOT decided from the title; a later content check is required.
        chosen = eligible_te[0]
        status = "ok"
        message = ""

    conds = five_conditions(chosen)
    raw_plan = parsed["planMove"]
    display_plan = plan_for_chosen({"planMove": raw_plan}, chosen)
    list_data = load_json(list_json, default=None)
    result: dict[str, Any] = {
        "status": status,
        "message": message,
        "axTrusted": parsed["axTrusted"],
        "stageManager": parsed["stageManager"],
        "stripInset": parsed["stripInset"],
        "strip": parsed["strip"],
        "usable": parsed["usable"],
        "params": parsed["params"],
        "planError": parsed["planError"],
        "planMove": display_plan,
        "defaultPlanDiscarded": None if display_plan or not raw_plan else raw_plan,
        "chosen": chosen,
        "conditions": conds,
        "textEditWindows": te,
        "eligibleTextEditWindows": eligible_te,
        "allWindows": windows,
        "frontmostPid": parsed["frontmostPid"],
        "mode": parsed["mode"],
    }
    if isinstance(list_data, dict) and "classified" in list_data:
        result["listFrontmostApp"] = list_data.get("frontmostApp")
        result["listAxTrusted"] = list_data.get("axTrusted")
        mapped = []
        for c in list_data.get("classified") or []:
            if c.get("classification") in {"IGNORED", "UNKNOWN", "OFF_SCREEN", "HIDDEN_APP"}:
                continue
            mapped.append(
                {
                    "cgWindowID": c.get("cgWindowID"),
                    "classification": c.get("classification"),
                    "owner": c.get("owner"),
                    "title": c.get("title"),
                    "pid": c.get("pid"),
                    "bounds": c.get("bounds"),
                    "reason": c.get("reason"),
                    "signals": c.get("signals"),
                }
            )
        result["listClassified"] = mapped
    Path(out_json).write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    return result


def print_plan(result: dict[str, Any]) -> None:
    w = result.get("chosen") or {}
    c = result.get("conditions") or {}
    print()
    print("==================== 测试计划（只读，尚未写入） ====================")
    print(f"辅助功能 AXIsProcessTrusted: {result.get('axTrusted')}")
    sm = result.get("stageManager") or {}
    print(f"台前调度: enabled={sm.get('enabled')}  autoHide={sm.get('autoHide')}")
    ins = result.get("stripInset") or {}
    print(
        f"本轮实测保护宽度: {ins.get('value')}pt  [{ins.get('source')}]  "
        f"条右缘: {ins.get('measuredRightEdge')}"
    )
    print(f"条区域: {result.get('strip')}")
    print(f"本轮计算的可用区: {result.get('usable')}")
    print(f"布局参数: {result.get('params')}")
    if result.get("mode"):
        print(f"MODE: {result.get('mode')}")
    print()
    print("探测到的文本编辑窗口:")
    te = result.get("textEditWindows") or []
    if not te:
        print("  （无）")
    for t in te:
        mark = "  <-- 候选" if w and t.get("cgID") == w.get("cgID") else ""
        print(f"  #{t['cgID']}  {t['app']}  “{t['title']}”  cg={t['cg']}  ax={t['ax']}")
        print(
            f"       A={t['ruleA']} B={t['ruleB']} IDs={t['inAXWindowIDs']} "
            f"axMatch={t['axMatch']}  -> {t['reason']}{mark}"
        )
    print()
    if w:
        label = "选定目标" if result.get("status") == "ok" else "参考窗口（不是可写入目标）"
        print(f"{label}: 文本编辑  CG Window ID = {w.get('cgID')}")
        print(f"  标题: “{w.get('title')}”")
        print(f"  当前帧 (cg): {w.get('cg')}")
        print(f"  当前帧 (ax): {w.get('ax')}")
    mv = plan_for_chosen({"planMove": result.get("planMove")}, w if w else None)
    if mv:
        print(f"  计划原帧: {mv.get('original')}")
        print("  计划目标（本轮按当前鼠标所在屏、条宽、padding、gap 现场计算，非硬编码）:")
        print(f"            {mv.get('target')}")
    else:
        discarded = result.get("defaultPlanDiscarded") or result.get("planMove")
        if discarded and w and discarded.get("cgID") != w.get("cgID"):
            print(
                f"  （未展示默认 dry-run 计划：那是窗口 #{discarded.get('cgID')} "
                f"{discarded.get('app')} 的帧，不是选定文本编辑 #{w.get('cgID')} 的帧。"
                "确定目标后会用 --cg-id 重新探测。）"
            )
        elif w:
            print("  （尚未用该窗口的 --cg-id 做过定向 dry-run，不展示其他窗口的计划。）")
    if result.get("contentCheck"):
        cc = result["contentCheck"]
        print(
            f"  文档内容检查（不凭标题判断）: matched={cc.get('matched')}  "
            f"isBlank={cc.get('isBlank')}  chars={cc.get('characterCount')}  "
            f"reason={cc.get('reason')}"
        )
    if result.get("planError"):
        print(f"  计划错误: {result.get('planError')}")
    print()
    print("五项写入条件（外加不得为 STAGED）:")

    def yn(v):
        return "通过" if v else "未通过"

    if c:
        print(f"  1. ACTIVE CG 窗口（非规则 A/B 收纳）: {yn(c.get('C1_ACTIVE_not_rule_AB'))}")
        print(
            f"  2. pid+bounds ±2pt 唯一 AX 匹配 (axMatch={c.get('axMatch')}): "
            f"{yn(c.get('C2_unique_pid_bounds_ax_match'))}"
        )
        print(
            f"  3. 不在 AXWindowsIDs 中: {yn(c.get('C3_not_in_AXWindowsIDs'))}  "
            f"(IDs={c.get('inAXWindowIDs')})"
        )
        print(f"  4. 标准窗口 / 非最小化 / 非全屏: {yn(c.get('C4_standard_nonmin_nonfs'))}")
        print(f"  5. AXPosition 与 AXSize 可设置: {yn(c.get('C5_position_and_size_settable'))}")
        print(
            f"  综合判定: {c.get('reason')}   eligible={c.get('eligible')}   "
            f"all_pass={c.get('all_pass')}"
        )
    print()
    print("其他窗口（Grok Bot、终端等）只观察、不操作:")
    for t in result.get("allWindows") or []:
        if w and t.get("cgID") == w.get("cgID"):
            continue
        print(f"  #{t['cgID']}  {t['app']}  “{t['title']}”  cg={t['cg']}  -> {t['reason']}")
    if result.get("message"):
        print()
        print(f"说明: {result.get('message')}")
    print("====================================================================")


def dotted_get(data: dict[str, Any], key: str):
    cur: Any = data
    for part in key.split("."):
        if cur is None:
            return ""
        if isinstance(cur, dict):
            cur = cur.get(part)
        else:
            return ""
    if cur is None or cur is False:
        return cur if cur is False else ""
    if isinstance(cur, bool):
        return "true" if cur else "false"
    return cur


def compare(
    phase: str,
    before_json: str,
    after_json: str,
    after_list: str,
    target_id: str,
    planned_target: str,
    planned_original: str,
    verify_txt: str,
    out_json: str,
) -> dict[str, Any]:
    before = load_json(before_json, default={}) or {}
    after = load_json(after_json, default={}) or {}
    planned_t = parse_rect(planned_target)
    planned_o = parse_rect(planned_original)
    vtext = ""
    if verify_txt and Path(verify_txt).exists():
        vtext = Path(verify_txt).read_text(encoding="utf-8", errors="replace")

    problems: list[str] = []
    notes: list[str] = []
    tid = str(target_id)
    wb0 = {str(k): v for k, v in (before.get("windowBounds") or {}).items()}
    wb1 = {str(k): v for k, v in (after.get("windowBounds") or {}).items()}
    if tid not in wb1:
        problems.append(f"identity: target CG id {tid} missing after {phase}")
    if tid not in wb0:
        problems.append(f"identity: target CG id {tid} missing in before snapshot")

    s0 = before.get("stripRect")
    s1 = after.get("stripRect")
    strip_tol = 2.0
    if s0 and s1:
        sd = max(
            abs(s0["x"] - s1["x"]),
            abs(s0["y"] - s1["y"]),
            abs(s0["w"] - s1["w"]),
            abs(s0["h"] - s1["h"]),
        )
        rd = abs((s0["x"] + s0["w"]) - (s1["x"] + s1["w"]))
        notes.append(f"strip max-component Δ={sd:.2f}pt  right-edge Δ={rd:.2f}pt  (tol 2pt)")
        if sd > strip_tol or rd > strip_tol:
            problems.append(
                f"left strip changed beyond 2pt: rect Δ={sd:.2f} right-edge Δ={rd:.2f}; "
                f"before={s0} after={s1}"
            )
    elif s0 != s1:
        problems.append(f"strip presence changed: before={s0} after={s1}")

    frame_tol = 1.0
    for cid, fr in wb0.items():
        if cid == tid:
            continue
        if cid not in wb1:
            problems.append(f"other window gone: #{cid} was {fr}")
            continue
        d = max_delta(fr, wb1[cid])
        if d is not None and d > frame_tol:
            problems.append(f"other window moved: #{cid} Δ={d:.2f}pt  {fr} -> {wb1[cid]}")
    for cid in wb1:
        if cid != tid and cid not in wb0:
            problems.append(f"unexpected new window in summary: #{cid} {wb1[cid]}")

    def norm_ids(xs):
        return sorted(int(x) for x in (xs or []))

    def norm_groups(gs):
        if not gs:
            return []
        return sorted(tuple(sorted(int(x) for x in g)) for g in gs)

    if norm_ids(before.get("stagedCGIDs")) != norm_ids(after.get("stagedCGIDs")):
        problems.append(
            f"staged set changed: {before.get('stagedCGIDs')} -> {after.get('stagedCGIDs')}"
        )
    if norm_groups(before.get("axWindowIDGroups")) != norm_groups(after.get("axWindowIDGroups")):
        problems.append(
            f"AXWindowsIDs groups changed: {before.get('axWindowIDGroups')} -> "
            f"{after.get('axWindowIDGroups')}"
        )
    ac1 = set(norm_ids(after.get("activeCGIDs")))
    st1 = set(norm_ids(after.get("stagedCGIDs")))
    try:
        tid_i = int(tid)
        if tid_i in st1:
            problems.append(f"target #{tid} became STAGED after {phase}")
        if tid_i not in ac1:
            problems.append(f"target #{tid} not in activeCGIDs after {phase}")
    except ValueError:
        problems.append(f"bad target id {tid}")

    t_after = wb1.get(tid)
    if phase == "after-apply" and planned_t and t_after:
        d = max_delta(planned_t, t_after)
        notes.append(f"target vs planned left-half  Δ={d:.2f}pt  actual={t_after}  planned={planned_t}")
        if d is not None and d > 1.0:
            problems.append(f"target frame not within 1pt of planned left-half after apply: Δ={d:.2f}pt")
    if phase == "after-undo" and planned_o and t_after:
        d = max_delta(planned_o, t_after)
        notes.append(f"target vs original  Δ={d:.2f}pt  actual={t_after}  original={planned_o}")
        if d is not None and d > 1.0:
            problems.append(f"restore Δ vs original is {d:.2f}pt > 1pt")

    d_orig = d_tgt = None
    m = re.search(
        r"#" + re.escape(tid) + r"\b.*?Δoriginal=([-\d.]+)pt\s+Δtarget=([-\d.]+)pt",
        vtext,
    )
    if m:
        d_orig = float(m.group(1))
        d_tgt = float(m.group(2))
        notes.append(f"verify --record last  Δoriginal={d_orig:.2f}pt  Δtarget={d_tgt:.2f}pt")
        if phase == "after-undo" and d_orig > 1.0:
            problems.append(f"verify Δoriginal={d_orig:.2f}pt > 1pt")

    out = {
        "phase": phase,
        "ok": not problems,
        "problems": problems,
        "notes": notes,
        "beforeStrip": s0,
        "afterStrip": s1,
        "targetBefore": wb0.get(tid),
        "targetAfter": t_after,
        "deltaOriginalVerify": d_orig,
        "deltaTargetVerify": d_tgt,
    }
    Path(out_json).write_text(json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8")
    return out


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("usage: phase03.1-live-lib.py pick|plan|get|compare ...", file=sys.stderr)
        return 2
    cmd = argv[1]
    if cmd == "pick":
        _, _, list_json, movetest_txt, out_json = argv[:5]
        r = pick(list_json, movetest_txt, out_json)
        print(
            json.dumps(
                {
                    "status": r["status"],
                    "id": (r.get("chosen") or {}).get("cgID"),
                    "message": r.get("message"),
                },
                ensure_ascii=False,
            )
        )
        return 0
    if cmd == "plan":
        r = load_json(argv[2], default={})
        print_plan(r or {})
        return 0
    if cmd == "get":
        r = load_json(argv[2], default={}) or {}
        val = dotted_get(r, argv[3])
        if val is True:
            print("true")
        elif val is False:
            print("false")
        else:
            print(val)
        return 0
    if cmd == "assess-blank":
        # assess-blank --text TEXT  |  assess-blank --file PATH  [--title TITLE]
        text = None
        title = None
        matched = True
        args = argv[2:]
        i = 0
        while i < len(args):
            if args[i] == "--text" and i + 1 < len(args):
                text = args[i + 1]
                i += 2
            elif args[i] == "--file" and i + 1 < len(args):
                text = Path(args[i + 1]).read_text(encoding="utf-8")
                i += 2
            elif args[i] == "--title" and i + 1 < len(args):
                title = args[i + 1]
                i += 2
            elif args[i] == "--unmatched":
                matched = False
                i += 1
            else:
                print("unknown assess-blank arg", args[i], file=sys.stderr)
                return 2
        r = assess_blank_content(text=text, matched=matched, title=title)
        print(json.dumps(r, ensure_ascii=False))
        return 0 if r.get("isBlank") else 1
    if cmd == "content-check":
        # content-check TITLE OUT.json
        title = argv[2]
        out = argv[3] if len(argv) > 3 else None
        fetched = read_textedit_document_text(title)
        r = assess_blank_content(
            text=fetched.get("text"),
            matched=bool(fetched.get("matched")),
            title=title,
        )
        if fetched.get("error"):
            r["error"] = fetched["error"]
        if out:
            Path(out).write_text(json.dumps(r, ensure_ascii=False, indent=2), encoding="utf-8")
        print(json.dumps(r, ensure_ascii=False))
        return 0 if r.get("isBlank") else 1
    if cmd == "compare":
        # compare PHASE BEFORE AFTER AFTER_LIST TARGET_ID PLANNED_TARGET PLANNED_ORIGINAL VERIFY_TXT OUT
        _, _, phase, before, after, after_list, tid, pt, po, vtxt, out = argv[:12]
        r = compare(phase, before, after, after_list, tid, pt, po, vtxt, out)
        print(f"比较结果: ok={r['ok']}")
        for n in r["notes"]:
            print("  note:", n)
        for p in r["problems"]:
            print("  PROBLEM:", p)
        return 0 if r["ok"] else 1
    print("unknown command", cmd, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
