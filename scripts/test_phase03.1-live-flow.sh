#!/bin/bash
# Simulated end-to-end control-flow tests for phase03.1-live-test.sh.
# Compatible with macOS Bash 3.2. Never invokes the real ywprobe or AX writes.
set -u
# Do not use pipefail here in a way that masks our own counters.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"

SCRIPT="scripts/phase03.1-live-test.sh"
STUB="scripts/fixtures/fake-ywprobe"
PYTHON="${PYTHON:-python3}"

passed=0
failed=0

check() {
  # check <cond> <message>
  if [ "$1" -eq 0 ]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    echo "✘ $2"
  fi
}

# Syntax
bash -n "${SCRIPT}"
check $? "bash -n phase03.1-live-test.sh"
bash -n "scripts/test_phase03.1-live-flow.sh"
check $? "bash -n test_phase03.1-live-flow.sh"

# Hygiene: no unbraced $var immediately followed by a non-ASCII character
"${PYTHON}" - << 'PY'
import re, sys
from pathlib import Path
text = Path("scripts/phase03.1-live-test.sh").read_text(encoding="utf-8")
bad = []
# $NAME not braced, followed by a non-ASCII char (the Bash 3.2 locale identifier bug)
for i, line in enumerate(text.splitlines(), 1):
    for m in re.finditer(r'\$([A-Za-z_][A-Za-z0-9_]*)(?!\{)', line):
        after = line[m.end():m.end()+1]
        if after and ord(after) > 127:
            bad.append("line %d: $%s followed by U+%04X" % (i, m.group(1), ord(after)))
    # specifically the crash pattern
    if re.search(r'\$title[?”」」”]', line) or "$title”" in line or "$title?" in line:
        bad.append("line %d still has crash-prone $title+quote: %s" % (i, line.strip()))
if bad:
    print("\n".join(bad))
    sys.exit(1)
sys.exit(0)
PY
check $? "script has no unbraced \$var immediately before Unicode (the title? crash pattern)"

# Confirm ${title} is used at the former crash site
grep -q '标题仅用于匹配文档: \[${title}\]' "${SCRIPT}"
check $? "line near check_document_blank uses braced \${title} in ASCII brackets"

run_scenario() {
  # run_scenario <name> <answer> <expected_exit> <desc>
  # uses YW_FAKE_SCENARIO, writes a work dir for state/log
  _name="$1"
  _answer="$2"
  _expect="$3"
  _desc="$4"
  _work="${ROOT}/docs/probe-output/sim-${_name}"
  rm -rf "${_work}"
  mkdir -p "${_work}"
  export YW_FAKE_SCENARIO="${_name}"
  export YW_FAKE_STATE="${_work}/state.json"
  export YW_FAKE_LOG="${_work}/calls.json"
  export YW_PROBE="${ROOT}/${STUB}"
  # Do not inherit a real probe path.
  unset YW_CONTENT_JSON
  echo "----- simulate ${_name} (answer=${_answer}, expect_exit=${_expect}) -----"
  set +e
  bash "${SCRIPT}" --simulate --answer "${_answer}" > "${_work}/stdout.txt" 2>&1
  _rc=$?
  set -e
  echo "${_rc}" > "${_work}/exit.txt"
  if [ "${_rc}" -eq "${_expect}" ]; then
    check 0 "scenario ${_name}: exit ${_rc} (expected ${_expect}) — ${_desc}"
  else
    check 1 "scenario ${_name}: exit ${_rc}, expected ${_expect} — ${_desc}"
    echo "---- stdout tail ----"
    tail -30 "${_work}/stdout.txt"
  fi
}

apply_count() {
  _log="$1"
  "${PYTHON}" -c '
import json,sys
p=sys.argv[1]
try:
    recs=json.load(open(p))
except Exception:
    recs=[]
n=sum(1 for r in recs if r.get("has_apply") and "move-test" in r.get("args", []))
u=sum(1 for r in recs if r.get("has_apply") and "undo" in r.get("args", []))
print("%s %s" % (n,u))
' "${_log}"
}

# 1) Happy path: YES, three apply+undo cycles
run_scenario happy YES 0 "three move+undo+verify cycles"
if [ -f docs/probe-output/sim-happy/calls.json ]; then
  _counts="$(apply_count docs/probe-output/sim-happy/calls.json)"
  _ac="${_counts% *}"
  _uc="${_counts#* }"
  [ "${_ac}" = "3" ]
  check $? "happy path recorded 3 move-test --apply calls (got ${_ac})"
  [ "${_uc}" = "3" ]
  check $? "happy path recorded 3 undo --apply calls (got ${_uc})"
else
  check 1 "happy path wrote calls.json"
fi
# Reached YES prompt / accepted YES, did not crash on title?
grep -q "请输入 YES" docs/probe-output/sim-happy/stdout.txt
check $? "happy path printed the YES prompt (the previous crash happened before this)"
grep -q "已收到 YES" docs/probe-output/sim-happy/stdout.txt
check $? "happy path accepted YES"
grep -q "三次移动与撤销全部通过" docs/probe-output/sim-happy/stdout.txt
check $? "happy path printed the completion report"
# The displayed plan must be the TextEdit frame, not Terminal #5246
if grep -q "计划原帧: (143.0,284.0 586.0x488.0)" docs/probe-output/sim-happy/stdout.txt; then
  check 0 "happy path showed TextEdit origin, not Terminal"
else
  check 1 "happy path did not show TextEdit origin (143.0,284.0 586.0x488.0)"
fi
if grep -q "计划原帧: (652.0,127.0 860.0x535.0)" docs/probe-output/sim-happy/stdout.txt; then
  check 1 "happy path must not present Terminal #5246 origin as the plan"
else
  check 0 "happy path did not present Terminal origin as the plan"
fi
# No title? unbound variable
if grep -q "unbound variable" docs/probe-output/sim-happy/stdout.txt; then
  check 1 "happy path must not hit an unbound variable"
else
  check 0 "happy path had no unbound variable error"
fi
# A report summary json should exist from the last run
_sum="$(ls -t docs/probe-output/phase03.1-live-*.json 2>/dev/null | head -1)"
if [ -n "${_sum}" ] && grep -q '"completedCycles"' "${_sum}"; then
  check 0 "happy path wrote a report summary (${_sum})"
else
  check 1 "happy path did not write a completedCycles report"
fi

# 2) Cancel: non-YES answer, zero writes
rm -rf docs/probe-output/sim-cancel
mkdir -p docs/probe-output/sim-cancel
export YW_FAKE_SCENARIO=happy
export YW_FAKE_STATE="$(pwd)/docs/probe-output/sim-cancel/state.json"
export YW_FAKE_LOG="$(pwd)/docs/probe-output/sim-cancel/calls.json"
export YW_PROBE="${ROOT}/${STUB}"
set +e
bash "${SCRIPT}" --simulate --answer NO > docs/probe-output/sim-cancel/stdout.txt 2>&1
_rc=$?
set -e
[ "${_rc}" -eq 0 ]
check $? "cancel (NO) exits 0"
grep -q "未输入 YES，已取消" docs/probe-output/sim-cancel/stdout.txt
check $? "cancel message printed"
_counts="$(apply_count docs/probe-output/sim-cancel/calls.json)"
_ac="${_counts% *}"
[ "${_ac}" = "0" ]
check $? "cancel recorded 0 move-test --apply calls (got ${_ac})"
grep -q "请输入 YES" docs/probe-output/sim-cancel/stdout.txt
check $? "cancel still reached the YES prompt"
if grep -q "unbound variable" docs/probe-output/sim-cancel/stdout.txt; then
  check 1 "cancel must not hit an unbound variable"
else
  check 0 "cancel had no unbound variable error"
fi

# 3) Emergency: identity mismatch after YES, no apply
rm -rf docs/probe-output/sim-identity-mismatch
mkdir -p docs/probe-output/sim-identity-mismatch
export YW_FAKE_SCENARIO=identity-mismatch
export YW_FAKE_STATE="$(pwd)/docs/probe-output/sim-identity-mismatch/state.json"
export YW_FAKE_LOG="$(pwd)/docs/probe-output/sim-identity-mismatch/calls.json"
export YW_PROBE="${ROOT}/${STUB}"
set +e
bash "${SCRIPT}" --simulate --answer YES > docs/probe-output/sim-identity-mismatch/stdout.txt 2>&1
_rc=$?
set -e
[ "${_rc}" -ne 0 ]
check $? "identity-mismatch exits non-zero (got ${_rc})"
grep -q "再验证失败\|身份不一致\|不再全部满足" docs/probe-output/sim-identity-mismatch/stdout.txt
check $? "identity-mismatch printed a re-verify / identity failure"
_counts="$(apply_count docs/probe-output/sim-identity-mismatch/calls.json)"
_ac="${_counts% *}"
[ "${_ac}" = "0" ]
check $? "identity-mismatch recorded 0 --apply calls (got ${_ac})"

# 4) Emergency: staging change after apply — stop, no further cycles
rm -rf docs/probe-output/sim-staging-change
mkdir -p docs/probe-output/sim-staging-change
export YW_FAKE_SCENARIO=staging-change
export YW_FAKE_STATE="$(pwd)/docs/probe-output/sim-staging-change/state.json"
export YW_FAKE_LOG="$(pwd)/docs/probe-output/sim-staging-change/calls.json"
export YW_PROBE="${ROOT}/${STUB}"
set +e
bash "${SCRIPT}" --simulate --answer YES > docs/probe-output/sim-staging-change/stdout.txt 2>&1
_rc=$?
set -e
[ "${_rc}" -ne 0 ]
check $? "staging-change exits non-zero (got ${_rc})"
grep -q "写入后校验失败\|staged set changed\|【停止】" docs/probe-output/sim-staging-change/stdout.txt
check $? "staging-change printed a stop after post-apply compare"
_counts="$(apply_count docs/probe-output/sim-staging-change/calls.json)"
_ac="${_counts% *}"
_uc="${_counts#* }"
[ "${_ac}" = "1" ]
check $? "staging-change applied once then stopped (apply=${_ac})"
[ "${_uc}" = "0" ]
check $? "staging-change did not continue undo/further writes after emergency stop (undo=${_uc})"

# 5) Emergency: other window moved
rm -rf docs/probe-output/sim-other-window-moved
mkdir -p docs/probe-output/sim-other-window-moved
export YW_FAKE_SCENARIO=other-window-moved
export YW_FAKE_STATE="$(pwd)/docs/probe-output/sim-other-window-moved/state.json"
export YW_FAKE_LOG="$(pwd)/docs/probe-output/sim-other-window-moved/calls.json"
export YW_PROBE="${ROOT}/${STUB}"
set +e
bash "${SCRIPT}" --simulate --answer YES > docs/probe-output/sim-other-window-moved/stdout.txt 2>&1
_rc=$?
set -e
[ "${_rc}" -ne 0 ]
check $? "other-window-moved exits non-zero (got ${_rc})"
grep -q "other window moved\|写入后校验失败\|【停止】" docs/probe-output/sim-other-window-moved/stdout.txt
check $? "other-window-moved printed a stop"
_counts="$(apply_count docs/probe-output/sim-other-window-moved/calls.json)"
_ac="${_counts% *}"
[ "${_ac}" = "1" ]
check $? "other-window-moved applied once then stopped (apply=${_ac})"

# 6) Emergency: RESTORE INCOMPLETE on apply
rm -rf docs/probe-output/sim-restore-incomplete
mkdir -p docs/probe-output/sim-restore-incomplete
export YW_FAKE_SCENARIO=restore-incomplete
export YW_FAKE_STATE="$(pwd)/docs/probe-output/sim-restore-incomplete/state.json"
export YW_FAKE_LOG="$(pwd)/docs/probe-output/sim-restore-incomplete/calls.json"
export YW_PROBE="${ROOT}/${STUB}"
set +e
bash "${SCRIPT}" --simulate --answer YES > docs/probe-output/sim-restore-incomplete/stdout.txt 2>&1
_rc=$?
set -e
[ "${_rc}" -ne 0 ]
check $? "restore-incomplete exits non-zero (got ${_rc})"
grep -q "RESTORE INCOMPLETE" docs/probe-output/sim-restore-incomplete/stdout.txt
check $? "restore-incomplete surfaced RESTORE INCOMPLETE and stopped"
# After first apply (which reports incomplete), no undo loop
_counts="$(apply_count docs/probe-output/sim-restore-incomplete/calls.json)"
_uc="${_counts#* }"
[ "${_uc}" = "0" ]
check $? "restore-incomplete did not continue with undo after the stop (undo=${_uc})"

# 8) Stability wait scenarios (fixtures from live run 20261127-220920)
stab_case() {
  # stab_case <scenario> <expect_rc_zero:0|1> <must_grep> <desc>
  _sc="$1"; _zero="$2"; _pat="$3"; _desc="$4"
  _d="docs/probe-output/sim-${_sc}"
  rm -rf "${_d}"; mkdir -p "${_d}"
  export YW_FAKE_SCENARIO="${_sc}"
  export YW_FAKE_STATE="$(pwd)/${_d}/state.json"
  export YW_FAKE_LOG="$(pwd)/${_d}/calls.json"
  export YW_PROBE="${ROOT}/${STUB}"
  set +e
  bash "${SCRIPT}" --simulate --answer YES > "${_d}/stdout.txt" 2>&1
  _rc=$?
  set -e
  if [ "${_zero}" = "0" ]; then [ "${_rc}" -eq 0 ]; else [ "${_rc}" -ne 0 ]; fi
  check $? "${_sc}: exit ${_rc} — ${_desc}"
  grep -q "${_pat}" "${_d}/stdout.txt"
  check $? "${_sc}: output contains [${_pat}]"
  _counts="$(apply_count "${_d}/calls.json")"
  _ac="${_counts% *}"; _uc="${_counts#* }"
  if [ "${_zero}" = "0" ]; then
    [ "${_ac}" = "3" ] && [ "${_uc}" = "3" ]
    check $? "${_sc}: three apply/undo cycles (apply=${_ac} undo=${_uc})"
  else
    [ "${_ac}" = "1" ] && [ "${_uc}" = "0" ]
    check $? "${_sc}: stopped after first apply, no further writes (apply=${_ac} undo=${_uc})"
  fi
}
stab_case transient-converge 0 "stability: reached" "transient AX/CG mismatch converges -> success"
stab_case never-converge 1 "axCgNotConverged" "never converges -> rolled back + stop"
stab_case size-clamped 1 "sizeClamped" "clamped size reported, rolled back + stop"
stab_case rollback-incomplete 1 "ROLLBACK INCOMPLETE" "rollback incomplete surfaced + manual step"
grep -q "stability: notConverged after 23 read" docs/probe-output/sim-never-converge/stdout.txt
check $? "never-converge: bounded poll count logged"

# 7) --answer without --simulate must be refused (does not start a live write)
set +e
bash "${SCRIPT}" --answer YES > /tmp/yw-answer-only.txt 2>&1
_rc=$?
set -e
[ "${_rc}" -eq 2 ]
check $? "--answer without --simulate is refused (exit ${_rc})"
grep -q "REFUSED" /tmp/yw-answer-only.txt
check $? "--answer without --simulate printed REFUSED"

echo
echo "test_phase03.1-live-flow: ${passed} checks passed, ${failed} failed"
if [ "${failed}" -eq 0 ]; then
  exit 0
fi
exit 1
