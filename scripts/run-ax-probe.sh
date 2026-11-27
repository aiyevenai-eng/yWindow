#!/bin/zsh
# Run from Terminal.app (which has Accessibility permission). READ-ONLY probe.
set -e
cd "$(dirname "$0")/.."
swift build
OUT=docs/probe-output
.build/debug/ywprobe list > "$OUT/phase02.2-ax.txt" 2>&1
.build/debug/ywprobe list --json > "$OUT/phase02.2-ax.json" 2>&1
.build/debug/ywprobe list --no-ax-windowids > "$OUT/phase02.2-ax-noaxids.txt" 2>&1
grep -E "AXIsProcessTrusted|WindowManager AX tree|match stats|Counts|CG rules" "$OUT/phase02.2-ax.txt"
ls -la "$OUT"/phase02.2-ax*
