#!/bin/bash
# Simulated end-to-end control-flow tests for scripts/phase03.2-live-test.sh.
# Uses scripts/fixtures/fake-ywprobe-split2 only: no real ywprobe, no AX writes, no apps opened.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
SCRIPT="scripts/phase03.2-live-test.sh"
STUB="scripts/fixtures/fake-ywprobe-split2"
passed=0
failed=0
check() {
  if [ "$1" -eq 0 ]; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "FAIL: $2"; fi
}

bash -n "${SCRIPT}"; check $? "bash -n ${SCRIPT}"
bash -n "$0"; check $? "bash -n test_phase03.2-live-flow.sh"
# hygiene: no unbraced $var directly followed by a non-ASCII byte (the 03.1 'title?' crash pattern)
LC_ALL=C grep -nE '\$[A-Za-z_][A-Za-z0-9_]*[^ -~]' "${SCRIPT}" >/dev/null
[ $? -ne 0 ]; check $? "no unbraced \$var before Unicode in ${SCRIPT}"
# safety: the real binary path never appears next to --apply without the approved fingerprint
grep -n -- '"${YW}" split2 --apply' "${SCRIPT}" | grep -v -- "--expect-fingerprint" >/dev/null
[ $? -ne 0 ]; check $? "every split2 --apply call passes --expect-fingerprint"
[ "$(grep -c -- '"${YW}" split2 --apply' "${SCRIPT}")" -eq 1 ]; check $? "exactly one real split2 --apply call site"

WORK="docs/probe-output/sim-p032"
rm -rf "${WORK}"; mkdir -p "${WORK}"

count() {  # count <calls.json> -> "apply undo"
  python3 - "$1" <<'PY'
import json, sys
try:
    c = json.load(open(sys.argv[1]))
except Exception:
    c = []
a = sum(1 for x in c if x and x[0] == "split2" and "--apply" in x)
u = sum(1 for x in c if x and x[0] == "undo" and "--apply" in x)
print(a, u)
PY
}

# run <scenario> <answers> <expect_rc: 0|nz|N> <apply> <undo> <grep-pattern> <desc>
run() {
  local sc="$1" ans="$2" exp="$3" ea="$4" eu="$5" pat="$6" desc="$7"
  local d="${WORK}/${sc}-${ans//,/_}"
  rm -rf "${d}"; mkdir -p "${d}"
  local rc=0
  YW_FAKE_SCENARIO="${sc}" YW_FAKE_STATE="${ROOT}/${d}/state.json" YW_FAKE_LOG="${ROOT}/${d}/calls.json" \
    YW_PROBE="${STUB}" bash "${SCRIPT}" --simulate --answer "${ans}" >"${d}/stdout.txt" 2>&1 || rc=$?
  case "${exp}" in
    0) [ "${rc}" -eq 0 ]; check $? "${sc}: exit ${rc}, expected 0 — ${desc}" ;;
    nz) [ "${rc}" -ne 0 ]; check $? "${sc}: exit ${rc}, expected non-zero — ${desc}" ;;
    *) [ "${rc}" -eq "${exp}" ]; check $? "${sc}: exit ${rc}, expected ${exp} — ${desc}" ;;
  esac
  local c=""; c="$(count "${d}/calls.json")"
  [ "${c}" = "${ea} ${eu}" ]; check $? "${sc}: apply/undo calls '${c}', expected '${ea} ${eu}' — ${desc}"
  grep -q -- "${pat}" "${d}/stdout.txt"; check $? "${sc}: output contains [${pat}]"
  # simulation never invokes the real binary
  grep -q "\.build/debug/ywprobe split2 --apply" "${d}/stdout.txt"
  [ $? -ne 0 ]; check $? "${sc}: real ywprobe never used"
}

run happy YES 0 3 3 "三轮双窗口分屏与撤销全部通过" "3-cycle happy path"
run happy NO 0 0 0 "未输入 YES，已取消" "cancel: NO"
run happy yes 0 0 0 "未输入 YES，已取消" "lowercase yes is not YES"
run second-fails YES nz 1 0 "rolled back #6001" "second window fails -> first rolled back, stop"
run second-fails YES nz 1 0 "rollback write #6002" "second window rolled back too"
run size-clamped YES nz 1 0 "sizeClamped" "sizeClamped on window 1 -> rollback, window 2 never written"
run never-converge YES nz 1 0 "axCgNotConverged" "notConverged -> rollback"
run identity-after-yes YES nz 0 0 "身份不一致" "identity change after YES -> stop before any write"
run group-change-once YES 0 3 3 "计划已变化" "group change after YES -> re-prompt, re-approved, then 3 cycles"
run group-change-once YES,NO 0 0 0 "未输入 YES，已取消" "group change -> re-prompt answered NO -> cancel"
run group-change-always YES nz 0 0 "计划连续变化" "plan keeps changing -> abort after 2 re-prompts, no write"
run strip-change YES nz 0 0 "未执行本轮 --apply" "strip change before cycle 1 -> refused, no write"
run other-window-moved YES nz 1 0 "其他窗口 #5747 被移动" "other window moved -> independent check stops"
run rollback-incomplete YES nz 1 0 "ROLLBACK INCOMPLETE" "rollback incomplete surfaced + manual step"
run staged YES 1 0 0 "拖到主舞台" "TextEdit staged -> single manual step, exit before YES"
run too-many YES nz 0 0 "无法唯一确定两个测试目标" "three eligible TextEdit -> refuse"
run one-textedit YES 0 3 3 "三轮双窗口分屏与撤销全部通过" "one TextEdit -> second blank doc created automatically"

# Order of rollback in second-fails: window 2 (most recent) first, then window 1
d="${WORK}/second-fails-YES"
python3 - "${d}/stdout.txt" <<'PY'
import sys
t = open(sys.argv[1]).read()
i2, i1 = t.find("rollback write #6002"), t.find("rollback write #6001")
sys.exit(0 if 0 <= i2 < i1 else 1)
PY
check $? "second-fails: rollback in reverse order (6002 before 6001)"
# group-change-once: the approved fingerprint used for --apply is the re-approved one (inset 150)
grep -q "split2 --apply --cg-ids 6001,6002 --confirm --expect-fingerprint v1|screen=1|inset=150.0" "${WORK}/group-change-once-YES/stdout.txt"
check $? "group-change-once: apply uses the re-approved plan, not the stale one"
grep -q "第 1/2 次重新确认" "${WORK}/group-change-once-YES/stdout.txt"
check $? "group-change-once: re-prompt shown"

# argument guards
bash "${SCRIPT}" --answer YES >/tmp/p032-a.txt 2>&1; rc=$?
[ "${rc}" -eq 2 ]; check $? "--answer without --simulate refused (exit ${rc})"
bash "${SCRIPT}" --apply >/tmp/p032-b.txt 2>&1; rc=$?
[ "${rc}" -eq 2 ]; check $? "--apply as script arg refused (exit ${rc})"
TERM_PROGRAM=vscode bash "${SCRIPT}" >/tmp/p032-c.txt 2>&1; rc=$?
[ "${rc}" -eq 2 ] && grep -q "Terminal.app" /tmp/p032-c.txt; check $? "non-Terminal.app shell refused for real run (exit ${rc})"
YW_FAKE_SCENARIO=happy YW_FAKE_STATE=/tmp/p032-real.json YW_FAKE_LOG=/tmp/p032-real-l.json YW_PROBE=./.build/debug/ywprobe \
  bash "${SCRIPT}" --simulate --answer YES >/tmp/p032-d.txt 2>&1; rc=$?
[ "${rc}" -ne 0 ] && grep -q "不得使用真实 ywprobe" /tmp/p032-d.txt; check $? "--simulate refuses the real ywprobe binary"

echo
echo "test_phase03.2-live-flow: ${passed} checks passed, ${failed} failed"
[ "${failed}" -eq 0 ]
