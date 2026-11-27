#!/usr/bin/env python3
"""Regression tests for scripts/phase03.1-live-lib.py.

Covers the 2026-11-27 14:13:47 failure: one eligible TextEdit + one staged
TextEdit was wrongly reported as ambiguous, and the default move-test plan
for Terminal was shown as the origin frame.
"""
from __future__ import annotations

import io
import sys
import tempfile
from contextlib import redirect_stdout
from pathlib import Path

LIB = Path(__file__).resolve().parent / "phase03.1-live-lib.py"
FIX = Path(__file__).resolve().parent / "fixtures"
sys.path.insert(0, str(Path(__file__).resolve().parent))

import importlib.util

spec = importlib.util.spec_from_file_location("phase03_1_live_lib", LIB)
lib = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lib)

passed = 0
failed = 0


def check(cond: bool, msg: str) -> None:
    global passed, failed
    if cond:
        passed += 1
    else:
        failed += 1
        print(f"✘ {msg}")


def pick_file(mt_path: Path):
    with tempfile.TemporaryDirectory() as td:
        out = Path(td) / "pick.json"
        empty_list = Path(td) / "list.json"
        empty_list.write_text("{}")
        return lib.pick(str(empty_list), str(mt_path), str(out))


def test_141347_one_eligible_and_one_staged_is_not_ambiguous():
    r = pick_file(FIX / "phase03.1-141347-move-test.txt")
    te = r["textEditWindows"]
    elig = r["eligibleTextEditWindows"]
    check(len(te) == 2, f"fixture should contain 2 TextEdit windows, got {len(te)}")
    check(len(elig) == 1, f"exactly one eligible TextEdit, got {len(elig)}")
    check(r["status"] != "ambiguous", f"must not be ambiguous, got status={r['status']!r} message={r.get('message')!r}")
    check(r["status"] == "ok", f"status should be ok, got {r['status']!r}")
    check(r["chosen"] is not None, "should auto-select the single eligible TextEdit")
    check(r["chosen"]["cgID"] == 4988, f"chosen id should be the eligible window 4988, got {r['chosen']}")
    check(r["chosen"]["title"] == "未命名2", f"chosen title, got {r['chosen'].get('title')!r}")
    check(r["chosen"]["reason"] == "eligible", "chosen must be eligible")
    # The staged window must not be a candidate
    staged = [w for w in te if w["cgID"] == 4958]
    check(len(staged) == 1, "fixture still lists staged #4958")
    check(staged[0]["reason"].startswith("C1: staged"), f"4958 reason {staged[0]['reason']}")
    check(not lib.is_eligible_write_candidate(staged[0]), "staged window must not count as a candidate")
    check(r["conditions"]["all_pass"] is True, "five conditions must pass for the chosen window")
    check(r["axTrusted"] is True, "AX trusted in fixture")


def test_default_dry_run_plan_is_not_shown_for_other_window():
    r = pick_file(FIX / "phase03.1-141347-move-test.txt")
    check(r["planMove"] is None, f"default plan (Terminal #5246) must be discarded, got {r['planMove']}")
    discarded = r.get("defaultPlanDiscarded") or {}
    check(discarded.get("cgID") == 5246, f"discarded plan should be Terminal 5246, got {discarded}")
    check(discarded.get("original") == "(652.0,127.0 860.0x535.0)", f"discarded origin {discarded.get('original')}")
    # print_plan must not present Terminal's origin as the TextEdit plan
    buf = io.StringIO()
    with redirect_stdout(buf):
        lib.print_plan(r)
    text = buf.getvalue()
    check("计划原帧: (652.0,127.0 860.0x535.0)" not in text, "print_plan must not show Terminal origin as the plan")
    check("未展示默认 dry-run 计划" in text or "尚未用该窗口的 --cg-id" in text, "print_plan should explain why default plan is hidden")
    check("#5246" in text, "Terminal can still appear in the observe-only list")


def test_targeted_dry_run_plan_is_shown_for_chosen_id():
    r = pick_file(FIX / "phase03.1-141347-move-test-cgid.txt")
    check(r["status"] == "ok", f"targeted fixture status {r['status']}")
    check(r["chosen"]["cgID"] == 4988, "still selects eligible TextEdit")
    mv = r["planMove"]
    check(mv is not None, "targeted dry-run plan must be kept")
    check(mv["cgID"] == 4988, f"plan id {mv}")
    check(mv["app"] == "文本编辑", f"plan app {mv['app']}")
    check(mv["original"] == "(143.0,284.0 586.0x488.0)", f"origin must be TextEdit frame, got {mv['original']}")
    check(mv["target"] == "(194.0,41.0 651.0x868.0)", f"target {mv['target']}")
    check(r.get("defaultPlanDiscarded") is None, "no discarded plan when ids match")
    buf = io.StringIO()
    with redirect_stdout(buf):
        lib.print_plan(r)
    text = buf.getvalue()
    check("计划原帧: (143.0,284.0 586.0x488.0)" in text, "print_plan shows TextEdit origin")
    check("计划原帧: (652.0,127.0 860.0x535.0)" not in text, "print_plan must not show Terminal origin")
    check("(194.0,41.0 651.0x868.0)" in text, "print_plan shows computed target")


def test_two_eligible_textedits_are_ambiguous():
    src = (FIX / "phase03.1-141347-move-test.txt").read_text()
    # Promote the staged TextEdit to a second eligible window (synthetic).
    src = src.replace(
        '#4958 z=36 文本编辑 "" cg=(16.0,542.0 79.0x101.0) ax=- A=Y B=Y IDs=Y axMatch=0 -> C1: staged (rule AB)',
        '#4958 z=36 文本编辑 "未命名" cg=(200.0,200.0 500.0x400.0) ax=(200.0,200.0 500.0x400.0) A=n B=n IDs=n axMatch=1 -> eligible',
    )
    with tempfile.TemporaryDirectory() as td:
        mt = Path(td) / "mt.txt"
        mt.write_text(src)
        r = pick_file(mt)
    check(r["status"] == "ambiguous", f"two eligible TextEdits must be ambiguous, got {r['status']}")
    check(len(r["eligibleTextEditWindows"]) == 2, f"eligible count {len(r['eligibleTextEditWindows'])}")
    check(r["chosen"] is None, "must not pick a winner when ambiguous")


def test_unavailable_windows_do_not_count():
    def w(**kw):
        base = {
            "cgID": 1,
            "app": "文本编辑",
            "title": "未命名",
            "cg": "(10.0,10.0 100.0x100.0)",
            "ax": "(10.0,10.0 100.0x100.0)",
            "ruleA": False,
            "ruleB": False,
            "inAXWindowIDs": False,
            "axMatch": 1,
            "reason": "eligible",
        }
        base.update(kw)
        return base

    cases = [
        w(reason="C1: staged (rule AB)", ruleA=True, ruleB=True, inAXWindowIDs=True, axMatch=0, ax="-"),
        w(reason="C1: app hidden"),
        w(reason="C4: minimized or unknown"),
        w(reason="C4: full screen"),
        w(reason="C2: no AX window matches (pid+bounds ±2pt)", axMatch=0, ax="-"),
        w(reason="C2: ambiguous identity (2 candidates)", axMatch=2),
        w(reason="C1: not on the mouse screen"),
        w(reason="UNCERTAIN: conflict, skip"),
        w(reason="C3: listed in WindowManager AXWindowsIDs (staged)", inAXWindowIDs=True),
    ]
    for i, case in enumerate(cases):
        check(
            not lib.is_eligible_write_candidate(case),
            f"case {i} should be excluded: {case['reason']}",
        )
    ok = w()
    check(lib.is_eligible_write_candidate(ok), "a fully eligible window must count")


def test_blank_content_does_not_rely_on_title():
    # Title 「未命名2」 with body text is NOT blank.
    r = lib.assess_blank_content(text="hello world", matched=True, title="未命名2")
    check(r["isBlank"] is False, "titled 未命名2 with body text must not be blank")
    check(r["characterCount"] == len("hello world"), "character count is body length")
    # Empty / whitespace body IS blank, even if title is a saved-looking name.
    r = lib.assess_blank_content(text="", matched=True, title="notes.txt")
    check(r["isBlank"] is True, "empty body is blank regardless of title")
    r = lib.assess_blank_content(text="  \n\t\n  ", matched=True, title="Untitled")
    check(r["isBlank"] is True, "whitespace-only body is blank")
    # Unmatched / missing text is not treated as blank, even with an untitled title.
    r = lib.assess_blank_content(text=None, matched=False, title="未命名")
    check(r["isBlank"] is False, "unmatched document must not be assumed blank from title")
    check(r["matched"] is False, "matched flag")
    check("title is not used" in (r.get("reason") or ""), f"reason should mention title is not used: {r}")
    check(lib.is_blank_document_text("") is True, "empty string is blank")
    check(lib.is_blank_document_text(None) is False, "None is not blank")
    check(lib.is_blank_document_text("x") is False, "non-empty is not blank")



def test_live_script_does_not_expand_unbraced_title_before_unicode():
    """The 14:29 crash: macOS Bash 3.2 + set -u treated “$title” as a variable named title”/title?."""
    script = Path(__file__).resolve().parent / "phase03.1-live-test.sh"
    text = script.read_text(encoding="utf-8")
    check(script.is_file(), "live-test.sh exists")
    check("${title}" in text, "script uses braced ${title}")
    check("$title”" not in text and "$title?" not in text, "no unbraced $title before typographic quote or ?")
    import re
    bad = 0
    for line in text.splitlines():
        for m in re.finditer(r"\$([A-Za-z_][A-Za-z0-9_]*)(?!\{)", line):
            after = line[m.end():m.end() + 1]
            if after and ord(after) > 127:
                bad += 1
                print("unbraced $%s before unicode: %s" % (m.group(1), line.strip()))
    check(bad == 0, "no unbraced $VAR immediately before a non-ASCII character")


def main() -> int:
    test_141347_one_eligible_and_one_staged_is_not_ambiguous()
    test_default_dry_run_plan_is_not_shown_for_other_window()
    test_targeted_dry_run_plan_is_shown_for_chosen_id()
    test_two_eligible_textedits_are_ambiguous()
    test_unavailable_windows_do_not_count()
    test_blank_content_does_not_rely_on_title()
    test_live_script_does_not_expand_unbraced_title_before_unicode()
    print(f"test_phase03.1-live-lib: {passed} checks passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
