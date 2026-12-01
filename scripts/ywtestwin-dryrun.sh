#!/bin/bash
# Non-destructive harness: open project-owned test windows, dry-run split2 / move-test, then quit them.
# Never passes --apply. Does not touch other applications' windows.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build --product ywtestwin --product ywprobe

TOKEN="$(python3 -c 'import uuid; print(uuid.uuid4().hex[:6])')"
STAMP="$(date +%Y%m%d-%H%M%S)"
DIR="$(mktemp -d "${TMPDIR:-/tmp}/ywindow-dryrun.XXXXXX")"
READY="$DIR/ready.json"
CTRL="$DIR/ctrl"
LOG="$ROOT/docs/probe-output/app-dryrun-$STAMP.txt"
mkdir -p "$CTRL" "$ROOT/docs/probe-output"

echo "== ywtestwin dry-run $STAMP token=$TOKEN" | tee "$LOG"
"$ROOT/.build/debug/ywtestwin" --token "$TOKEN" --count 2 --ready-file "$READY" --control-dir "$CTRL" --activate &
WINPID=$!
cleanup() {
  touch "$CTRL/quit" 2>/dev/null || true
  sleep 0.4
  if kill -0 "$WINPID" 2>/dev/null; then kill "$WINPID" 2>/dev/null || true; fi
  wait "$WINPID" 2>/dev/null || true
}
trap cleanup EXIT

for _ in $(seq 1 50); do
  [[ -s "$READY" ]] && break
  sleep 0.1
done
if [[ ! -s "$READY" ]]; then
  echo "FAIL: test windows did not become ready" | tee -a "$LOG"
  exit 1
fi
sleep 0.8
echo "-- ready --" | tee -a "$LOG"
cat "$READY" | tee -a "$LOG"
IDS="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(",".join(str(w["cgWindowID"]) for w in d["windows"]))' "$READY")"
FIRST="${IDS%%,*}"
echo "-- split2 dry-run ids=$IDS --" | tee -a "$LOG"
set +e
"$ROOT/.build/debug/ywprobe" split2 --cg-ids "$IDS" --config "$ROOT/config/ywindow.json" >>"$LOG" 2>&1
SPLIT=$?
echo "-- move-test dry-run id=$FIRST --" | tee -a "$LOG"
"$ROOT/.build/debug/ywprobe" move-test --layout left-half --cg-id "$FIRST" --config "$ROOT/config/ywindow.json" >>"$LOG" 2>&1
MOVE=$?
set -e
echo "split2_exit=$SPLIT move_test_exit=$MOVE" | tee -a "$LOG"
if grep -q "MODE: APPLY" "$LOG"; then
  echo "FAIL: a probe ran in APPLY mode" | tee -a "$LOG"
  exit 1
fi
echo "LOG $LOG"
exit 0
