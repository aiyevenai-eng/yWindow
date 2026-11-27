#!/usr/bin/env python3
"""Unit tests for scripts/phase03.2-live-lib.py (pure; no AX, no windows)."""
import importlib.util, json, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("p032", HERE / "phase03.2-live-lib.py")
L = importlib.util.module_from_spec(spec); spec.loader.exec_module(L)

passed = failed = 0
def check(c, msg):
    global passed, failed
    if c: passed += 1
    else: failed += 1; print("FAIL:", msg)

# 03.1 run 20261127-222752: approved (before YES) vs live (after YES)
BEFORE = "v1|screen=1|inset=187.0|usable=195.0,41.0,1309.0,870.0|active=4047,4054,4094,4924,4988,5747|staged=83,459,1630,4190,4369|targets=4988:195.0,41.0,650.0,870.0"
AFTER = "v1|screen=1|inset=150.0|usable=158.0,41.0,1346.0,870.0|active=459,4047,4054,4094,4924,4988,5747|staged=83,1630,4190,4369|targets=4988:158.0,41.0,669.0,870.0"
d = L.fp_diff(BEFORE, AFTER)
check(len(d) == 5, "222752 drift: 5 differences, got %s" % d)
check(any("strip inset 187.0 -> 150.0" in x for x in d), "inset diff text")
check(L.fp_diff(BEFORE, BEFORE) == [], "same fp -> no diff")
check(L.fp_diff(BEFORE, None) != [], "missing live fp -> diff")
check(L.fp_diff("garbage", BEFORE) != [], "malformed approved -> diff")
check(L.fp_decode("v1|screen=1|inset=1|usable=1,2,3|active=|staged=|targets=1:1,2,3,4") is None, "bad usable rejected")
two = "v1|screen=1|inset=186.0|usable=194.0,41.0,1310.0,870.0|active=5747,6001,6002|staged=|targets=6001:194.0,41.0,651.0,870.0;6002:853.0,41.0,651.0,870.0"
dec = L.fp_decode(two)
check(dec and dec["staged"] == [] and set(dec["targets"]) == {6001, 6002}, "two-window decode")

def mk(windows, moves=(), fp=None, errors=(), ready=None):
    lines = ["taken: x  AXIsProcessTrusted: true  StageManager: true autoHide: false",
             "  screen[0] B id=1 scale=2.0 frame=(0.0,0.0 1512.0x982.0) visible=(0.0,33.0 1512.0x886.0)  <- mouse strip=(-6.0,173.0 184.0x690.0)",
             "  strip inset: 186.0pt [measured + margin(8)] measured right edge: 178.0", "  windows considered (on-screen, layer 0, regular apps):"]
    for (i, app, title, elig) in windows:
        if elig:
            lines.append('    #%d z=1 %s "%s" cg=(300.0,150.0 500.0x400.0) ax=(300.0,150.0 500.0x400.0) A=n B=n IDs=n axMatch=1 -> eligible' % (i, app, title))
        else:
            lines.append('    #%d z=1 %s "%s" cg=(16.0,400.0 110.0x140.0) ax=- A=Y B=Y IDs=Y axMatch=0 -> C1: staged (rule AB)' % (i, app, title))
    lines.append("-- PLAN split2")
    for (i, t) in moves:
        lines.append('  MOVE #%d 文本编辑 "%s"\n       original (300.0,150.0 500.0x400.0)\n       target   %s' % (i, t, "(194.0,41.0 651.0x870.0)"))
    for e in errors:
        lines.append("  ERROR: %s" % e)
    if fp:
        lines.append("PLAN-FINGERPRINT: %s" % fp)
    f = tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False); f.write("\n".join(lines)); f.close()
    o = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False); o.close()
    rp = None
    if ready is not None:
        rf = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False); json.dump(ready, rf); rf.close(); rp = rf.name
    return L.pick2(f.name, o.name, rp)

T = ("终端", "yWindow", True)
r = mk([(5747,) + T, (6001, "文本编辑", "未命名", True), (6002, "文本编辑", "未命名2", True)], [(6001, "未命名"), (6002, "未命名2")], two)
check(r["status"] == "ok" and r["ids"] == "6001,6002" and r["planValid"] and r["fingerprint"] == two, "two eligible TextEdit -> ok %s" % r["status"])
check(all(w["cgID"] not in (6001, 6002) for w in r["others"]) and any(w["cgID"] == 5747 for w in r["others"]), "terminal only observed")
r = mk([(5747,) + T, (6001, "文本编辑", "未命名", True)])
check(r["status"] == "need_second", "one TextEdit -> need_second")
r = mk([(5747,) + T, (6001, "文本编辑", "", False)])
check(r["status"] == "staged", "staged TextEdit -> staged")
r = mk([(5747,) + T])
check(r["status"] == "not_found", "no TextEdit -> not_found")
r = mk([(6001, "文本编辑", "a", True), (6002, "文本编辑", "b", True), (6003, "文本编辑", "c", True)])
check(r["status"] == "too_many", "three eligible -> too_many")
r = mk([(6001, "文本编辑", "未命名", True), (6002, "文本编辑", "未命名", True)])
check(r["status"] == "dup_title", "duplicate titles -> dup_title (content check would be ambiguous)")
r = mk([(6001, "文本编辑", "a", True), (6002, "文本编辑", "b", True), (6003, "文本编辑", "c", False)], [(6001, "a"), (6002, "b")], two.replace("6001", "6001"))
check(r["status"] == "ok", "staged third TextEdit is not counted")
r = mk([(6001, "文本编辑", "a", True), (6002, "文本编辑", "b", True)], [(6001, "a"), (6002, "b")], None)
check(r["status"] == "ok" and not r["planValid"] and r["fingerprint"] is None, "no fingerprint -> plan not valid")
r = mk([(6001, "文本编辑", "a", True), (6002, "文本编辑", "b", True)], [(6001, "a")], two)
check(not r["planValid"], "plan covering only one target -> not valid")
r = mk([(6001, "文本编辑", "a", True), (6002, "文本编辑", "b", True)], [(6001, "a"), (6002, "b")], two, errors=["planned targets overlap"])
check(not r["planValid"], "plan errors -> not valid")
for app in ("Grok Bot", "终端", "Terminal", "Cursor", "ChatGPT", "Arc", "系统设置"):
    check(L.is_work_app(app), "work app %s" % app)
check(not L.is_work_app("文本编辑") and not L.is_work_app("TextEdit"), "TextEdit is not a work app")
# Grok Bot / ChatGPT eligible on stage never become targets
r = mk([(4369, "Grok Bot", "Grok Bot", True), (459, "ChatGPT", "x", True), (6001, "文本编辑", "a", True)])
check(r["status"] == "need_second" and r["ids"] == "6001", "work apps never selected")

# ---- test-window mode (ywtestwin): targets are exactly the app-reported CG ids with per-run titles ----
RD = {"pid": 900, "token": "tok1", "windows": [{"letter": "A", "title": "yWindow-Test-A-tok1", "cgWindowID": 6001},
                                               {"letter": "B", "title": "yWindow-Test-B-tok1", "cgWindowID": 6002}]}
TWA, TWB = (6001, "ywtestwin", "yWindow-Test-A-tok1", True), (6002, "ywtestwin", "yWindow-Test-B-tok1", True)
r = mk([(5747,) + T, TWA, TWB], [(6001, "a"), (6002, "b")], two, ready=RD)
check(r["status"] == "ok" and r["ids"] == "6001,6002" and r["planValid"] and r["mode"] == "testwin", "testwin ok %s" % r["status"])
r = mk([(5747,) + T, TWA, TWB, (6003, "文本编辑", "未命名", True)], [(6001, "a"), (6002, "b")], two, ready=RD)
check(r["status"] == "ok" and r["ids"] == "6001,6002", "testwin: an extra eligible TextEdit is never a target")
r = mk([(5747,) + T, (6001, "ywtestwin", "", False), (6002, "ywtestwin", "", False)], ready=RD)
check(r["status"] == "staged" and r["ids"] == "", "testwin staged (Terminal on stage) -> staged")
r = mk([(5747,) + T], ready=RD)
check(r["status"] == "not_found", "testwin windows gone -> not_found")
r = mk([(5747,) + T, TWA], ready=RD)
check(r["status"] == "partial", "testwin only one window -> partial")
r = mk([(5747,) + T, TWA, (6002, "ywtestwin", "yWindow-Test-B-other", True)], ready=RD)
check(r["status"] == "identity", "testwin title without this run's token -> identity")
r = mk([(4369, "Grok Bot", "yWindow-Test-A-tok1", True), (459, "ChatGPT", "yWindow-Test-B-tok1", True)], ready=RD)
check(r["status"] == "not_found" and r["ids"] == "", "testwin: titles alone never select other apps' windows")
# TextEdit fallback: drag guidance only when a TextEdit thumbnail is actually detected
r = mk([(5747,) + T, (6001, "文本编辑", "", False)])
check(r["stagedThumbnailDetected"] is True, "textedit staged thumbnail detected")
r = mk([(5747,) + T])
check(r["stagedThumbnailDetected"] is False, "no textedit thumbnail -> no drag guidance")

# compare2
def summ(wb, strip=(-6, 173, 184, 690), staged=(4369,), active=(5747, 6001, 6002)):
    return {"stripRect": dict(zip("xywh", strip)), "stagedCGIDs": list(staged), "axWindowIDGroups": [[s] for s in staged],
            "activeCGIDs": list(active), "windowBounds": {k: dict(zip("xywh", v)) for k, v in wb.items()}}
def run_cmp(b, a, exp):
    tmp = Path(tempfile.mkdtemp())
    (tmp / "b.json").write_text(json.dumps(b)); (tmp / "a.json").write_text(json.dumps(a))
    return L.compare2("t", str(tmp / "b.json"), str(tmp / "a.json"), json.dumps(exp), str(tmp / "o.json"))
base = {"5747": (414, 238, 860, 535), "6001": (300, 150, 500, 400), "6002": (420, 260, 500, 400), "4369": (16, 363, 115, 129)}
moved = dict(base); moved["6001"] = (194, 41, 651, 870); moved["6002"] = (853, 41, 651, 870)
exp = {"6001": [194, 41, 651, 870], "6002": [853, 41, 651, 870]}
check(run_cmp(summ(base), summ(moved), exp) == 0, "compare2 ok")
bad = dict(moved); bad["5747"] = (500, 238, 860, 535)
check(run_cmp(summ(base), summ(bad), exp) == 1, "compare2: other window moved")
bad = dict(moved); bad["6002"] = (853, 41, 651, 634)
check(run_cmp(summ(base), summ(bad), exp) == 1, "compare2: target clamped")
check(run_cmp(summ(base), summ(moved, strip=(-6, 181, 148, 674)), exp) == 1, "compare2: strip change")
check(run_cmp(summ(base), summ(moved, staged=(4369, 4190)), exp) == 1, "compare2: staged change")
check(run_cmp(summ(base), summ(moved, active=(5747, 6001, 6002, 459)), exp) == 1, "compare2: active group change")
gone = dict(moved); del gone["6002"]
check(run_cmp(summ(base), summ(gone), exp) == 1, "compare2: target gone")
jit = dict(moved); jit["6001"] = (194.5, 41, 651, 870)
check(run_cmp(summ(base), summ(jit), exp) == 0, "compare2: sub-1pt jitter ok")

print("test_phase03.2-live-lib: %d checks passed, %d failed" % (passed, failed))
sys.exit(0 if failed == 0 else 1)
