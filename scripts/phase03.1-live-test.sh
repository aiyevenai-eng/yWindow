#!/bin/bash
# phase03.1-live-test.sh
# Phase 03.1 live test of ONE blank TextEdit window (left-half move-test, undo, verify).
# MUST be launched from Terminal.app. After printing the plan, waits for the user to type YES
# before any --apply. Never change Stage Manager groups or system settings. Never target
# Grok Bot, Terminal, or any non-TextEdit window.
#
# --apply is allowed only after an explicit YES on /dev/tty inside Terminal.app
# (TERM_PROGRAM=Apple_Terminal). The Grok Bot shell must not reach that section.
# --probe-only: read-only selection + targeted dry-run; never prompts YES, never applies.
# --simulate: stubbed control-flow test (optional --answer YES|NO). Never uses the real ywprobe.
set -u
set -o pipefail

PROBE_ONLY=0
SIMULATE=0
SIMULATE_ANSWER=""
# --simulate: end-to-end control-flow test against a stub ywprobe. Never talks to
# the real binary, never performs AX writes, never opens or activates apps.
# --answer YES|NO is accepted only together with --simulate (test harness).
_next=""
for _arg in "$@"; do
  if [[ -n "${_next}" ]]; then
    case "${_next}" in
      --answer) SIMULATE_ANSWER="${_arg}" ;;
    esac
    _next=""
    continue
  fi
  case "${_arg}" in
    --probe-only) PROBE_ONLY=1 ;;
    --simulate) SIMULATE=1 ;;
    --answer) _next="--answer" ;;
    --apply|--confirm)
      echo "REFUSED: 本脚本不接受 ${_arg} 作为自身参数。真实写入只能在终端交互中输入 YES 之后，由脚本内部调用 ywprobe。"
      exit 2
      ;;
  esac
done
if [[ -n "${_next}" ]]; then
  echo "REFUSED: ${_next} 需要一个参数。"
  exit 2
fi
if [[ -n "${SIMULATE_ANSWER}" && "${SIMULATE}" -ne 1 ]]; then
  echo "REFUSED: --answer 只能与 --simulate 一起使用，以免跳过真实确认。"
  exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"

export TZ=Asia/Shanghai
ts() { date '+%Y-%m-%d %H:%M:%S %Z'; }
TS="$(date +%Y%m%d-%H%M%S)"
OUT="docs/probe-output"
mkdir -p "${OUT}"
LOG="${OUT}/phase03.1-live-${TS}.txt"
SUM="${OUT}/phase03.1-live-${TS}.json"
RUNDIR="${OUT}/phase03.1-live-${TS}.d"
mkdir -p "${RUNDIR}"

LIB="scripts/phase03.1-live-lib.py"
PYTHON=python3

touch "${LOG}"
exec > >(tee -a "${LOG}") 2>&1

die() {
  echo
  echo "【停止】$(ts)  $*"
  echo "未继续执行任何进一步的 --apply。系统保持当前状态。"
  echo "完整日志: ${LOG}"
  echo "分步输出: ${RUNDIR}"
  exit 1
}

echo "============================================================"
echo "yWindow Phase 03.1  单窗口真实移动 / 缩放 / 撤销测试"
echo "开始时间: $(ts)"
echo "工作目录: ${ROOT}"
echo "日志文件: ${LOG}"
echo "分步输出: ${RUNDIR}"
echo "============================================================"

if [[ "${SIMULATE}" -eq 1 ]]; then
  echo "MODE: --simulate（控制流模拟：使用 stub ywprobe，不会对真实窗口做 AX 写入）"
elif [[ "${PROBE_ONLY}" -eq 1 ]]; then
  echo "MODE: --probe-only（只读：选择目标并展示定向 dry-run 计划；不会请求 YES，不会 --apply）"
else
  if [[ "${TERM_PROGRAM:-}" != "Apple_Terminal" ]]; then
    echo "REFUSED: 本脚本必须在「终端.app」(Terminal.app) 中运行。"
    echo "当前 TERM_PROGRAM=${TERM_PROGRAM:-<unset>}。Grok Bot 或其他壳层不得执行 --apply。"
    echo "只读验证可使用:  bash scripts/phase03.1-live-test.sh --probe-only"
    echo "真机写入请在终端.app 中运行:  cd ~/Projects/yWindow && bash scripts/phase03.1-live-test.sh"
    exit 2
  fi
  if [[ ! -e /dev/tty ]]; then
    echo "REFUSED: 没有可用的终端输入，无法请您确认 YES。已中止，没有写入。"
    exit 2
  fi
fi
if [[ ! -f "${LIB}" ]]; then
  echo "REFUSED: 找不到 ${LIB}"
  exit 2
fi

if [[ "${SIMULATE}" -eq 1 ]]; then
  YW="${YW_PROBE:-scripts/fixtures/fake-ywprobe}"
  case "${YW}" in
    */.build/debug/ywprobe|.build/debug/ywprobe|./.build/debug/ywprobe)
      die "内部错误：--simulate 不得使用真实 ywprobe 二进制"
      ;;
  esac
  if [[ ! -x "${YW}" ]]; then
    die "找不到模拟用 stub ywprobe: ${YW}"
  fi
  echo "$(ts) SIMULATE ywprobe stub: ${YW}"
else
  YW="${YW_PROBE:-./.build/debug/ywprobe}"
  if [[ ! -x "${YW}" ]]; then
    echo "$(ts) ywprobe 不存在，正在编译（不修改源码）…"
    swift build --product ywprobe || die "swift build 失败"
  fi
  echo "$(ts) ywprobe: ${YW}  ($(ls -l "${YW}" | awk '{print $6,$7,$8,$9}'))"
fi

is_textedit_running() {
  pgrep -x TextEdit >/dev/null 2>&1
}

# Never sets bounds / position / size.
# After `open -a TextEdit`, wait until AppleScript can see existing documents
# so we do not create a second untitled window on top of a restored one.
textedit_has_untitled() {
  osascript <<'APPLESCRIPT'
tell application "TextEdit"
  if (count of documents) is 0 then return "no"
  repeat with d in documents
    set n to name of d as text
    if n starts with "Untitled" or n starts with "无标题" or n starts with "未命名" or n is "" then return "yes"
  end repeat
  return "no"
end tell
APPLESCRIPT
}

ensure_untitled_textedit() {
  local mode="$1"   # launch | newdoc
  if [[ "${mode}" == "launch" ]]; then
    echo "$(ts) 打开 文本编辑（TextEdit）…（不设置窗口位置或大小）"
    open -a TextEdit
  else
    echo "$(ts) 确保文本编辑有一个无标题文档…（不设置窗口位置或大小）"
  fi
  local i="" has=""
  has="no"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    has="$(textedit_has_untitled 2>/dev/null | tr -d '\r' | tail -1)"
    if [[ "${has}" == "yes" ]]; then
      echo "$(ts) 文本编辑已有空白/无标题文档，不再新建。"
      return 0
    fi
    sleep 0.3
  done
  echo "$(ts) 未发现无标题文档，新建一个（不设置位置或大小）"
  osascript <<'APPLESCRIPT'
tell application "TextEdit"
  make new document
end tell
APPLESCRIPT
}

activate_terminal() {
  # Do not set bounds or position of the Terminal window.
  # --probe-only must not activate anything (avoids Stage Manager group changes).
  if [[ "${PROBE_ONLY}" -eq 1 || "${SIMULATE}" -eq 1 ]]; then
    return 0
  fi
  osascript -e 'tell application "Terminal" to activate' >/dev/null 2>&1 || true
  sleep 0.5
}

assert_no_apply() {
  local a=""
  for a in "$@"; do
    if [[ "${a}" == "--apply" ]]; then
      die "内部错误：只读步骤被传入了 --apply"
    fi
  done
}

run_readonly() {
  local label="$1"
  shift
  local base="${RUNDIR}/${label}"
  echo
  echo "----- $(ts) READ-ONLY: $* -----"
  assert_no_apply "$@"
  local rc=0
  "$@" >"${base}.txt" 2>&1 || rc=$?
  echo "exit=${rc}  saved ${base}.txt"
  cat "${base}.txt"
  echo "${rc}" >"${base}.exit"
  return ${rc}
}

lib_pick() {
  "${PYTHON}" "${LIB}" pick "$1" "$2" "$3"
}

lib_plan() {
  "${PYTHON}" "${LIB}" plan "$1"
}

lib_get() {
  "${PYTHON}" "${LIB}" get "$1" "$2"
}

# Content check uses TextEdit document *text*, never the window title alone.
# Does not activate TextEdit or set bounds. Writes JSON next to other step logs.
check_document_blank() {
  local title="$1"
  local out="$2"
  echo "$(ts) 检查文本编辑文档内容是否为空（不凭标题判断），标题仅用于匹配文档: [${title}]"
  local rc=0
  if [[ -n "${YW_CONTENT_JSON:-}" ]]; then
    if [[ ! -f "${YW_CONTENT_JSON}" ]]; then
      echo "YW_CONTENT_JSON 不存在: ${YW_CONTENT_JSON}"
      return 2
    fi
    cp "${YW_CONTENT_JSON}" "${out}" || return 2
  elif [[ "${SIMULATE}" -eq 1 ]]; then
    # Default simulated document is blank; do not call osascript / real TextEdit.
    "${PYTHON}" -c 'import json,sys; json.dump({"matched": True, "isBlank": True, "characterCount": 0, "strippedLength": 0, "reason": "empty-or-whitespace", "error": None}, open(sys.argv[1],"w"), ensure_ascii=False, indent=2)' "${out}" || return 2
  else
    "${PYTHON}" "${LIB}" content-check "${title}" "${out}" || rc=$?
  fi
  # content-check exits 1 when not blank; still wrote JSON. Display it.
  if [[ -f "${out}" ]]; then
    cat "${out}"
  fi
  local matched="" isblank=""
  matched="$(lib_get "${out}" matched)"
  isblank="$(lib_get "${out}" isBlank)"
  if [[ "${matched}" != "true" ]]; then
    echo "文档内容无法匹配读取（matched=${matched}）。不能仅凭标题[${title}]认定是空白文档。"
    return 2
  fi
  if [[ "${isblank}" != "true" ]]; then
    echo "文档有正文，不是空白测试文档（isBlank=${isblank}）。不会写入。"
    return 1
  fi
  echo "$(ts) 文档内容检查通过：空白（或仅空白字符）。"
  return 0
}

# Re-verify identity + five conditions + blank content + mouse-screen/eligibility.
# Used after YES and again immediately before each --apply. Never writes.
reverify_target() {
  local tag="$1"
  local expect_id="$2"
  echo "$(ts) 写入前再验证身份与安全条件（tag=${tag} id=${expect_id}）…"
  assert_no_apply "${YW}" list --json
  "${YW}" list --json >"${RUNDIR}/${tag}-list.json" 2>"${RUNDIR}/${tag}-list.err" || true
  run_readonly "${tag}-move-test" "${YW}" move-test --cg-id "${expect_id}" || true
  lib_pick "${RUNDIR}/${tag}-list.json" "${RUNDIR}/${tag}-move-test.txt" "${RUNDIR}/${tag}-pick.json"
  local st="" app="" id="" pass="" reason=""
  st="$(lib_get "${RUNDIR}/${tag}-pick.json" status)"
  app="$(lib_get "${RUNDIR}/${tag}-pick.json" chosen.app)"
  id="$(lib_get "${RUNDIR}/${tag}-pick.json" chosen.cgID)"
  pass="$(lib_get "${RUNDIR}/${tag}-pick.json" conditions.all_pass)"
  reason="$(lib_get "${RUNDIR}/${tag}-pick.json" conditions.reason)"
  echo "  reverify: status=${st} app=${app} id=${id} all_pass=${pass} reason=${reason}"
  case "${app}" in
    TextEdit|文本编辑) ;;
    *) echo "身份不一致：当前窗口应用是 [${app}]，不是文本编辑。"; return 1 ;;
  esac
  if [[ "${id}" != "${expect_id}" ]]; then
    echo "身份不一致：CG ID 从 ${expect_id} 变成了 ${id:-<missing>}。"
    return 1
  fi
  if [[ "${st}" != "ok" || "${pass}" != "true" ]]; then
    echo "安全条件不再全部满足（status=${st} all_pass=${pass} reason=${reason}）。"
    return 1
  fi
  local title=""
  title="$(lib_get "${RUNDIR}/${tag}-pick.json" chosen.title)"
  if ! check_document_blank "${title}" "${RUNDIR}/${tag}-content.json"; then
    return 1
  fi
  return 0
}

print_staged_instructions() {
  cat <<'EOF'

【需要您手动操作一次 —— 脚本不会改台前调度分组，也不会写入】

打开/激活终端后，「文本编辑」被收进了左侧台前调度条（STAGED），不在当前活动组。

请您现在手动：
  1. 看向屏幕左侧的台前调度收纳条；
  2. 把「文本编辑」那个空白/无标题窗口的缩略图，拖到当前这个「终端」窗口所在的活动组
     （让文本编辑和终端同时出现在主舞台上；不要拖到 Grok Bot 或其他组）；
  3. 不要把终端窗口收起来，不要移动或缩放 Grok Bot / 终端窗口；
  4. 然后在本终端重新运行：

     cd ~/Projects/yWindow && bash scripts/phase03.1-live-test.sh

脚本现在退出。没有对任何窗口执行 AX 写入。
EOF
}

probe_round() {
  local tag="$1"
  activate_terminal
  assert_no_apply "${YW}" list --json
  local lrc=0
  "${YW}" list --json >"${RUNDIR}/${tag}-list.json" 2>"${RUNDIR}/${tag}-list.err" || lrc=$?
  echo "$(ts) list --json exit=${lrc}  (${RUNDIR}/${tag}-list.json)"
  local mrc=0
  run_readonly "${tag}-move-test" "${YW}" move-test || mrc=$?
  lib_pick "${RUNDIR}/${tag}-list.json" "${RUNDIR}/${tag}-move-test.txt" "${RUNDIR}/${tag}-pick.json"
  return 0
}

echo
echo "$(ts) 第一轮只读探测（先看当前舞台是否已有空白文本编辑窗口；"
echo "          此时还不主动激活已在运行的 TextEdit，以免切换台前调度分组）"
probe_round "00-initial"
STATUS="$(lib_get "${RUNDIR}/00-initial-pick.json" status)"
echo "$(ts) 初探状态: ${STATUS}"
PICK="${RUNDIR}/00-initial-pick.json"

if [[ "${STATUS}" == "not_found" ]]; then
  if [[ "${PROBE_ONLY}" -eq 1 || "${SIMULATE}" -eq 1 ]]; then
    lib_plan "${PICK}"
    die "探测未看到文本编辑窗口（--probe-only / --simulate 不会打开或激活任何窗口）。"
  fi
  if is_textedit_running; then
    echo "$(ts) 文本编辑已在运行，但当前活动组的探测里看不到它的窗口（可能在其他组或已被收纳）。"
    echo "$(ts) 为避免切换台前调度分组，脚本不会激活它。"
    lib_plan "${PICK}"
    print_staged_instructions
    exit 1
  fi
  ensure_untitled_textedit launch
  echo "$(ts) 已请求打开文本编辑并确保有无标题文档。重新探测…"
  found=0
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    probe_round "01-wait${i}"
    STATUS="$(lib_get "${RUNDIR}/01-wait${i}-pick.json" status)"
    if [[ "${STATUS}" != "not_found" ]]; then
      found=1
      PICK="${RUNDIR}/01-wait${i}-pick.json"
      break
    fi
    echo "$(ts) 等待文本编辑窗口出现… (${i}/12)"
    sleep 0.5
  done
  [[ ${found} -eq 1 ]] || die "打开文本编辑后，探测仍看不到它的窗口。请确认辅助功能权限后重试。"
fi

STATUS="$(lib_get "${PICK}" status)"
if [[ "${STATUS}" == "staged" ]]; then
  lib_plan "${PICK}"
  print_staged_instructions
  exit 1
fi
if [[ "${STATUS}" == "ambiguous" || "${STATUS}" == "not_blank" || "${STATUS}" == "not_found" ]]; then
  lib_plan "${PICK}"
  MSG="$(lib_get "${PICK}" message)"
  die "${MSG:-${STATUS}}"
fi

CGID="$(lib_get "${PICK}" chosen.cgID)"
APPNAME="$(lib_get "${PICK}" chosen.app)"
echo
echo "$(ts) 已识别文本编辑 CG Window ID = ${CGID}  (app=${APPNAME})"
case "${APPNAME}" in
  TextEdit|文本编辑) ;;
  *) die "拒绝：识别到的应用是 [${APPNAME}]，不是文本编辑。不会写入。" ;;
esac
if [[ ! "${CGID}" =~ ^[0-9]+$ ]] || [[ "${CGID}" -le 0 ]]; then
  die "拒绝：CG Window ID 无效：${CGID}"
fi

echo "$(ts) 用真实 ID 再做一次只读 move-test（现场重测条宽并计算左半目标，不硬编码旧坐标）"
activate_terminal
assert_no_apply "${YW}" list --json
"${YW}" list --json >"${RUNDIR}/02-list.json" 2>"${RUNDIR}/02-list.err" || true
run_readonly "02-move-test-id" "${YW}" move-test --cg-id "${CGID}" || true
lib_pick "${RUNDIR}/02-list.json" "${RUNDIR}/02-move-test-id.txt" "${RUNDIR}/02-plan-pick.json"
PICK="${RUNDIR}/02-plan-pick.json"

STATUS="$(lib_get "${PICK}" status)"
ALLPASS="$(lib_get "${PICK}" conditions.all_pass)"
PLAN_ID="$(lib_get "${PICK}" planMove.cgID)"
PLAN_TARGET="$(lib_get "${PICK}" planMove.target)"
MOVEAPP="$(lib_get "${PICK}" planMove.app)"

lib_plan "${PICK}"

if [[ "${STATUS}" == "staged" ]]; then
  print_staged_instructions
  exit 1
fi
if [[ "${STATUS}" != "ok" ]]; then
  MSG="$(lib_get "${PICK}" message)"
  die "${MSG:-${STATUS}}"
fi
if [[ "${ALLPASS}" != "true" ]]; then
  die "五项写入条件未全部通过，或窗口身份不确定。不会写入。"
fi
if [[ "${PLAN_ID}" != "${CGID}" || -z "${PLAN_TARGET}" ]]; then
  die "未能为该文本编辑窗口计算出左半屏目标（请查看上方 ERROR）。不会写入。"
fi
case "${MOVEAPP}" in
  TextEdit|文本编辑) ;;
  *) die "拒绝：计划移动的应用是 [${MOVEAPP}]，不是文本编辑。" ;;
esac

ORIG="$(lib_get "${PICK}" planMove.original)"
TARGET="${PLAN_TARGET}"
# Approved plan fingerprint (Phase 03.2 lesson from run 222752: never silently use a changed plan after YES).
FP1="$(sed -n 's/^PLAN-FINGERPRINT: //p' "${RUNDIR}/02-move-test-id.txt" | tail -1)"
if [[ -z "${FP1}" && "${SIMULATE}" -ne 1 ]]; then
  die "ywprobe 没有输出 PLAN-FINGERPRINT（请先 swift build）。不会写入。"
fi
CHOSEN_TITLE="$(lib_get "${PICK}" chosen.title)"

echo
echo "$(ts) 已用真实 CG ID ${CGID} 完成定向 dry-run。展示的原帧/目标帧只属于该文本编辑窗口。"
if ! check_document_blank "${CHOSEN_TITLE}" "${RUNDIR}/02-content.json"; then
  die "选定窗口 [${CHOSEN_TITLE}]（#${CGID}）未能通过空白文档内容检查。请改用一个空白的无标题文档后重跑。不会写入。"
fi

if [[ "${PROBE_ONLY}" -eq 1 ]]; then
  echo
  echo "$(ts) --probe-only 完成。已选定文本编辑 #${CGID}。"
  echo "  原帧 ${ORIG}"
  echo "  目标 ${TARGET}"
  echo "未请求 YES，未执行 --apply，没有移动任何窗口。"
  echo "完整日志: ${LOG}"
  echo "分步输出: ${RUNDIR}"
  exit 0
fi

echo
echo "其他窗口仅观察，不会被当作写入目标。"
echo "容差（写在日志里备查）："
echo "  - 撤销后相对 original 的位置/尺寸最大误差必须 ≤ 1pt，否则立即停止"
echo "  - 写入后目标窗相对计划 target 的最大误差期望 ≤ 1pt（尺寸若受应用约束将记录并停止继续循环）"
echo "  - 左侧条区域各分量及右缘容差 ≤ 2pt"
echo "  - 其他窗口帧容差 ≤ 1pt；不得出现意外的 STAGED/ACTIVE 翻转或身份变化"
echo "  - 若身份不一致、活动组切换、其他窗口被影响或 RESTORE INCOMPLETE：立即停止，不再尝试写入"
echo
echo "确认后将在本终端自动执行最多 3 轮："
echo "  ${YW} move-test --apply --cg-id ${CGID} --confirm"
echo "  ${YW} undo --apply --confirm"
echo "  ${YW} verify --record last"
echo
echo "请核对本轮现场计算的目标，不要沿用旧报告里的坐标："
echo "  ID=${CGID}   原帧 ${ORIG}"
echo "  目标     ${TARGET}"
echo
echo "若同意开始对「文本编辑 #${CGID}」执行真实移动/缩放/撤销，请输入 YES 后回车。"
echo "输入其他任何内容，或按 Ctrl-C，将取消并且不会写入。"
printf "请输入 YES: "

ANSWER=""
if [[ "${SIMULATE}" -eq 1 ]]; then
  if [[ -n "${SIMULATE_ANSWER}" ]]; then
    ANSWER="${SIMULATE_ANSWER}"
  elif [[ -n "${YW_CONFIRM_FILE:-}" ]]; then
    if ! IFS= read -r ANSWER < "${YW_CONFIRM_FILE}"; then
      die "无法从 YW_CONFIRM_FILE 读取确认输入，已取消。"
    fi
  else
    die "内部错误：--simulate 需要 --answer 或 YW_CONFIRM_FILE。"
  fi
else
  if ! IFS= read -r ANSWER </dev/tty; then
    die "无法读取确认输入，已取消。"
  fi
fi
echo "您输入了: [${ANSWER}]"
if [[ "${ANSWER}" != "YES" ]]; then
  echo "$(ts) 未输入 YES，已取消。没有任何窗口被移动。"
  echo "完整日志: ${LOG}"
  exit 0
fi

echo
echo "$(ts) 已收到 YES。在任何真实写入之前，再次验证目标身份、安全条件与文档内容。"
if ! reverify_target "post-yes" "${CGID}"; then
  lib_plan "${RUNDIR}/post-yes-pick.json" 2>/dev/null || true
  die "YES 之后的再验证失败。未执行任何 --apply。"
fi
LFP1="$(sed -n 's/^PLAN-FINGERPRINT: //p' "${RUNDIR}/post-yes-move-test.txt" | tail -1)"
if [[ "${LFP1}" != "${FP1}" ]]; then
  echo "确认时的计划指纹: ${FP1}"
  echo "YES 之后的计划指纹: ${LFP1}"
  die "YES 之后现场计划已变化（活动组 / 左侧条 / 目标）。不会静默使用新目标。请重新运行脚本，核对新计划后再确认。未执行任何 --apply。"
fi
ORIG="$(lib_get "${RUNDIR}/post-yes-pick.json" planMove.original)"
TARGET="$(lib_get "${RUNDIR}/post-yes-pick.json" planMove.target)"
echo "$(ts) 再验证通过。本轮现场目标: #${CGID}  ${ORIG}  ->  ${TARGET}"
echo "$(ts) 开始最多 3 轮真实测试（目标仅限文本编辑 #${CGID}）。"

COMPLETED=0
for CY in 1 2 3; do
  echo
  echo "==================== 第 ${CY} / 3 轮  $(ts) ===================="
  activate_terminal
  echo "$(ts) 采集写前快照…"
  run_readonly "c${CY}-before-move-test" "${YW}" move-test --cg-id "${CGID}" || true
  "${YW}" verify --save "${RUNDIR}/c${CY}-before.json" >"${RUNDIR}/c${CY}-before-verify.txt" 2>&1 || true
  echo "$(ts) before verify --save 已写入 ${RUNDIR}/c${CY}-before.json"
  cat "${RUNDIR}/c${CY}-before-verify.txt"
  "${YW}" list --json >"${RUNDIR}/c${CY}-before-list.json" 2>"${RUNDIR}/c${CY}-before-list.err" || true
  lib_pick "${RUNDIR}/c${CY}-before-list.json" "${RUNDIR}/c${CY}-before-move-test.txt" "${RUNDIR}/c${CY}-before-pick.json"

  CY_STATUS="$(lib_get "${RUNDIR}/c${CY}-before-pick.json" status)"
  CY_PASS="$(lib_get "${RUNDIR}/c${CY}-before-pick.json" conditions.all_pass)"
  echo "$(ts) 本轮写前状态: status=${CY_STATUS} all_pass=${CY_PASS}"
  if [[ "${CY_STATUS}" != "ok" || "${CY_PASS}" != "true" ]]; then
    lib_plan "${RUNDIR}/c${CY}-before-pick.json"
    if [[ "${CY_STATUS}" == "staged" ]]; then
      print_staged_instructions
    fi
    die "第 ${CY} 轮开始前，文本编辑 #${CGID} 不再全部满足写入条件（可能活动组已变或身份不确定）。已停止，未执行本轮 --apply。"
  fi
  CY_ID="$(lib_get "${RUNDIR}/c${CY}-before-pick.json" chosen.cgID)"
  if [[ "${CY_ID}" != "${CGID}" ]]; then
    die "第 ${CY} 轮开始前 CG Window ID 从 ${CGID} 变成了 ${CY_ID}（身份不一致）。已停止，未执行本轮 --apply。"
  fi
  CY_ORIG="$(lib_get "${RUNDIR}/c${CY}-before-pick.json" planMove.original)"
  CY_TARGET="$(lib_get "${RUNDIR}/c${CY}-before-pick.json" planMove.target)"
  if [[ -z "${CY_TARGET}" ]]; then
    die "第 ${CY} 轮开始前未能计算目标帧。已停止，未执行本轮 --apply。"
  fi
  CY_TITLE="$(lib_get "${RUNDIR}/c${CY}-before-pick.json" chosen.title)"
  CY_APP="$(lib_get "${RUNDIR}/c${CY}-before-pick.json" chosen.app)"
  case "${CY_APP}" in
    TextEdit|文本编辑) ;;
    *) die "第 ${CY} 轮开始前身份不一致：应用是 [${CY_APP}]。已停止，未执行本轮 --apply。" ;;
  esac
  if ! check_document_blank "${CY_TITLE}" "${RUNDIR}/c${CY}-before-content.json"; then
    die "第 ${CY} 轮开始前文档不再是空白测试文档。已停止，未执行本轮 --apply。"
  fi
  echo "$(ts) 本轮计划: #${CGID}  ${CY_ORIG}  ->  ${CY_TARGET}"

  if [[ "${PROBE_ONLY}" -eq 1 ]]; then
    die "内部错误：--probe-only 不应进入写入循环。"
  fi

  if [[ "${SIMULATE}" -eq 1 ]]; then
    case "${YW}" in
      */.build/debug/ywprobe|.build/debug/ywprobe|./.build/debug/ywprobe)
        die "内部错误：模拟模式拒绝调用真实 ywprobe --apply"
        ;;
    esac
  fi

  echo
  echo "$(ts) APPLY: ${YW} move-test --apply --cg-id ${CGID} --confirm"
  ARC=0
  if [[ -n "${FP1}" ]]; then
    "${YW}" move-test --apply --cg-id "${CGID}" --confirm --expect-fingerprint "${FP1}" >"${RUNDIR}/c${CY}-apply.txt" 2>&1 || ARC=$?
  else
    "${YW}" move-test --apply --cg-id "${CGID}" --confirm >"${RUNDIR}/c${CY}-apply.txt" 2>&1 || ARC=$?
  fi
  echo "apply exit=${ARC}"
  cat "${RUNDIR}/c${CY}-apply.txt"
  echo "----- 第 ${CY} 轮 稳定性等待 / 回滚 摘要 -----"
  grep -E "stability:|STOP:|rolled back|ROLLBACK|post-rollback|APPLY OUTCOME" "${RUNDIR}/c${CY}-apply.txt" || true
  if grep -qE "RESTORE INCOMPLETE|ROLLBACK INCOMPLETE" "${RUNDIR}/c${CY}-apply.txt"; then
    echo "【需要人工处理】自动回滚未能完全恢复。请不要再运行本脚本；把文本编辑窗口手动拖回原位即可（它只是空白测试文档）。"
    die "第 ${CY} 轮 APPLY 报告 ROLLBACK/RESTORE INCOMPLETE。已立即停止，不再尝试写入。请查看 ${RUNDIR}/c${CY}-apply.txt"
  fi
  if grep -q "sizeClamped" "${RUNDIR}/c${CY}-apply.txt"; then
    echo "结论: sizeClamped —— AX 与 CG 一致且稳定，但应用/系统没有接受目标尺寸（真实结果，不是时序问题）。已自动回滚。"
  elif grep -q "axCgNotConverged" "${RUNDIR}/c${CY}-apply.txt"; then
    echo "结论: axCgNotConverged —— 在有上限的稳定等待内 AX 与 CG 始终不一致。已自动回滚。"
  fi
  if grep -q "^MODE: DRY-RUN" "${RUNDIR}/c${CY}-apply.txt"; then
    die "第 ${CY} 轮 APPLY 仍处于 DRY-RUN（未真正写入）。已停止。"
  fi
  if [[ ${ARC} -ne 0 ]]; then
    die "第 ${CY} 轮 move-test --apply 退出码 ${ARC}。已停止，不再尝试写入。"
  fi

  "${YW}" verify --save "${RUNDIR}/c${CY}-after-apply.json" >"${RUNDIR}/c${CY}-after-apply-verify.txt" 2>&1 || true
  "${YW}" list --json >"${RUNDIR}/c${CY}-after-apply-list.json" 2>"${RUNDIR}/c${CY}-after-apply-list.err" || true
  run_readonly "c${CY}-after-apply-move-test" "${YW}" move-test --cg-id "${CGID}" || true

  CRC=0
  "${PYTHON}" "${LIB}" compare after-apply \
    "${RUNDIR}/c${CY}-before.json" "${RUNDIR}/c${CY}-after-apply.json" \
    "${RUNDIR}/c${CY}-after-apply-list.json" \
    "${CGID}" "${CY_TARGET}" "${CY_ORIG}" \
    "${RUNDIR}/c${CY}-after-apply-verify.txt" \
    "${RUNDIR}/c${CY}-after-apply-compare.json" || CRC=$?
  if [[ ${CRC} -ne 0 ]]; then
    die "第 ${CY} 轮写入后校验失败（目标未到计划帧、条/其他窗口被影响、或身份/分组变化）。已停止，不再尝试写入或自动撤销循环。"
  fi

  echo
  echo "$(ts) UNDO: ${YW} undo --apply --confirm"
  URC=0
  "${YW}" undo --apply --confirm >"${RUNDIR}/c${CY}-undo.txt" 2>&1 || URC=$?
  echo "undo exit=${URC}"
  cat "${RUNDIR}/c${CY}-undo.txt"
  if grep -q "RESTORE INCOMPLETE" "${RUNDIR}/c${CY}-undo.txt"; then
    die "第 ${CY} 轮 UNDO 报告 RESTORE INCOMPLETE。已立即停止，不再尝试写入。"
  fi
  if [[ ${URC} -ne 0 ]]; then
    die "第 ${CY} 轮 undo --apply 退出码 ${URC}。已停止。"
  fi

  echo "$(ts) VERIFY: ${YW} verify --record last"
  VRC=0
  "${YW}" verify --record last --save "${RUNDIR}/c${CY}-after-undo.json" >"${RUNDIR}/c${CY}-verify-record.txt" 2>&1 || VRC=$?
  "${YW}" list --json >"${RUNDIR}/c${CY}-after-undo-list.json" 2>"${RUNDIR}/c${CY}-after-undo-list.err" || true
  echo "verify --record last exit=${VRC}"
  cat "${RUNDIR}/c${CY}-verify-record.txt"

  CRC=0
  "${PYTHON}" "${LIB}" compare after-undo \
    "${RUNDIR}/c${CY}-before.json" "${RUNDIR}/c${CY}-after-undo.json" \
    "${RUNDIR}/c${CY}-after-undo-list.json" \
    "${CGID}" "${CY_TARGET}" "${CY_ORIG}" \
    "${RUNDIR}/c${CY}-verify-record.txt" \
    "${RUNDIR}/c${CY}-after-undo-compare.json" || CRC=$?
  if [[ ${CRC} -ne 0 ]]; then
    die "第 ${CY} 轮撤销后校验失败（恢复 Δ>1pt，或条/其他窗口/身份/分组异常）。已停止。"
  fi

  COMPLETED=$((COMPLETED + 1))
  echo "$(ts) 第 ${CY} 轮通过。"
done

echo
echo "============================================================"
echo "$(ts) 三次移动与撤销全部通过。目标窗口: 文本编辑 #${CGID}"
echo "完整日志: ${LOG}"
echo "分步输出: ${RUNDIR}"
echo "============================================================"
"${PYTHON}" -c 'import json,sys; from pathlib import Path; Path(sys.argv[1]).write_text(json.dumps({"ok": True, "completedCycles": int(sys.argv[2]), "cgID": int(sys.argv[3]), "log": sys.argv[4], "rundir": sys.argv[5]}, ensure_ascii=False, indent=2), encoding="utf-8")' \
  "${SUM}" "${COMPLETED}" "${CGID}" "${LOG}" "${RUNDIR}"
echo "摘要: ${SUM}"
exit 0
