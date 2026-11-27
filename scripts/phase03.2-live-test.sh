#!/bin/bash
# phase03.2-live-test.sh
# Phase 03.2 live test: left/right split of TWO blank TextEdit windows (split2), undo, verify.
# MUST be launched from Terminal.app. Prints the plan for both windows, waits for uppercase YES,
# re-checks the plan after YES (re-prompts at most 2 times if it changed), then runs up to 3 cycles of
#   split2 --apply --cg-ids A,B --confirm --expect-fingerprint <approved>  ->  undo --apply --confirm  ->  verify
# Never changes Stage Manager groups, never activates/raises other apps, never targets work apps
# (Grok Bot, Terminal, Cursor, ChatGPT, Arc, ...). Targets are TextEdit documents verified blank by CONTENT.
#   --probe-only : read-only selection + targeted dry-run; never prompts, never applies, never creates documents.
#   --simulate   : control-flow test against scripts/fixtures/fake-ywprobe-split2 (never the real binary).
#   --answer A[,B,...] : answers for successive prompts, only with --simulate.
set -u
set -o pipefail

PROBE_ONLY=0
SIMULATE=0
SIMULATE_ANSWER=""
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
    *)
      echo "REFUSED: 未知参数 ${_arg}"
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
PREFIX="phase03.2-live"
if [[ "${SIMULATE}" -eq 1 ]]; then PREFIX="sim-phase03.2-live"; fi
if [[ "${PROBE_ONLY}" -eq 1 ]]; then PREFIX="phase03.2-probe"; fi
LOG="${OUT}/${PREFIX}-${TS}.txt"
SUM="${OUT}/${PREFIX}-${TS}.json"
RUNDIR="${OUT}/${PREFIX}-${TS}.d"
if [[ -e "${RUNDIR}" ]]; then RUNDIR="${RUNDIR}-$$"; LOG="${LOG%.txt}-$$.txt"; SUM="${SUM%.json}-$$.json"; fi
mkdir -p "${RUNDIR}"

LIB2="scripts/phase03.2-live-lib.py"
LIB1="scripts/phase03.1-live-lib.py"
PYTHON=python3
MAX_REPROMPTS=2

touch "${LOG}"
exec > >(tee -a "${LOG}") 2>&1

write_summary() {
  # write_summary <ok:true|false> <completedCycles> <reason>
  "${PYTHON}" - "${SUM}" "$1" "$2" "$3" "${IDS:-}" "${LOG}" "${RUNDIR}" "${FP:-}" "${REPROMPTS:-0}" <<'PY'
import json, sys
p, ok, cyc, reason, ids, log, rundir, fp, rep = sys.argv[1:10]
json.dump({"ok": ok == "true", "completedCycles": int(cyc), "reason": reason, "cgIDs": ids, "approvedFingerprint": fp,
           "reprompts": int(rep), "log": log, "rundir": rundir}, open(p, "w"), ensure_ascii=False, indent=2)
PY
}

die() {
  echo
  echo "【停止】$(ts)  $*"
  echo "未继续执行任何进一步的 --apply。系统保持当前状态。"
  write_summary false "${COMPLETED:-0}" "$*" || true
  echo "完整日志: ${LOG}"
  echo "分步输出: ${RUNDIR}"
  echo "摘要: ${SUM}"
  exit 1
}

echo "============================================================"
echo "yWindow Phase 03.2  双窗口左右分屏 / 事务式写入 / 撤销测试"
echo "开始时间: $(ts)"
echo "工作目录: ${ROOT}"
echo "日志文件: ${LOG}"
echo "分步输出: ${RUNDIR}"
echo "============================================================"

if [[ "${SIMULATE}" -eq 1 ]]; then
  echo "MODE: --simulate（控制流模拟：使用 stub ywprobe，不会对真实窗口做 AX 写入）"
elif [[ "${PROBE_ONLY}" -eq 1 ]]; then
  echo "MODE: --probe-only（只读：选择两个目标并展示定向 dry-run 计划；不会请求 YES，不会 --apply，不会新建文档）"
else
  if [[ "${TERM_PROGRAM:-}" != "Apple_Terminal" ]]; then
    echo "REFUSED: 本脚本必须在「终端.app」(Terminal.app) 中运行。"
    echo "当前 TERM_PROGRAM=${TERM_PROGRAM:-<unset>}。Grok Bot 或其他壳层不得执行 --apply。"
    echo "只读验证可使用:  bash scripts/phase03.2-live-test.sh --probe-only"
    exit 2
  fi
  if [[ ! -e /dev/tty ]]; then
    echo "REFUSED: 没有可用的终端输入，无法请您确认 YES。已中止，没有写入。"
    exit 2
  fi
fi
for _f in "${LIB1}" "${LIB2}"; do
  if [[ ! -f "${_f}" ]]; then echo "REFUSED: 找不到 ${_f}"; exit 2; fi
done

if [[ "${SIMULATE}" -eq 1 ]]; then
  YW="${YW_PROBE:-scripts/fixtures/fake-ywprobe-split2}"
  case "${YW}" in
    *.build/debug/ywprobe|*.build/release/ywprobe) die "内部错误：--simulate 不得使用真实 ywprobe 二进制" ;;
  esac
  [[ -x "${YW}" ]] || die "找不到模拟用 stub ywprobe: ${YW}"
  echo "$(ts) SIMULATE ywprobe stub: ${YW}"
else
  YW="${YW_PROBE:-./.build/debug/ywprobe}"
  if [[ ! -x "${YW}" ]]; then
    echo "$(ts) ywprobe 不存在，正在编译（不修改源码）…"
    swift build --product ywprobe || die "swift build 失败"
  fi
  echo "$(ts) ywprobe: ${YW}"
fi

lib2() { "${PYTHON}" "${LIB2}" "$@"; }
get() { lib2 get "$1" "$2"; }

assert_no_apply() {
  local a=""
  for a in "$@"; do
    if [[ "${a}" == "--apply" ]]; then die "内部错误：只读步骤被传入了 --apply"; fi
  done
}

activate_terminal() {
  # Only re-focuses Terminal itself (where this script runs). Never activates/raises any other app.
  if [[ "${PROBE_ONLY}" -eq 1 || "${SIMULATE}" -eq 1 ]]; then return 0; fi
  osascript -e 'tell application "Terminal" to activate' >/dev/null 2>&1 || true
  sleep 0.5
}

# probe <tag> [ids] [expect-fp] : read-only split2 dry-run (+ pick2). Returns ywprobe exit code.
probe() {
  local tag="$1" ids="${2:-}" expect="${3:-}"
  local -a cmd
  cmd=("${YW}" split2)
  if [[ -n "${ids}" ]]; then cmd+=(--cg-ids "${ids}"); fi
  if [[ -n "${expect}" ]]; then cmd+=(--expect-fingerprint "${expect}"); fi
  assert_no_apply "${cmd[@]}"
  echo
  echo "----- $(ts) READ-ONLY: ${cmd[*]} -----"
  local rc=0
  "${cmd[@]}" >"${RUNDIR}/${tag}-split2.txt" 2>&1 || rc=$?
  echo "exit=${rc}  saved ${RUNDIR}/${tag}-split2.txt"
  grep -E "strip inset|usable area|MOVE #|original|target |ERROR|PLAN-FINGERPRINT|PLAN CHANGED|EXPECT|^  - " "${RUNDIR}/${tag}-split2.txt" || true
  lib2 pick2 "${RUNDIR}/${tag}-split2.txt" "${RUNDIR}/${tag}-pick.json" >/dev/null
  return ${rc}
}

check_document_blank() {
  local title="$1" out="$2"
  echo "$(ts) 检查文本编辑文档内容是否为空（不凭标题判断），标题仅用于匹配文档: [${title}]"
  if [[ -n "${YW_CONTENT_JSON:-}" ]]; then
    cp "${YW_CONTENT_JSON}" "${out}" || return 2
  elif [[ "${SIMULATE}" -eq 1 ]]; then
    "${PYTHON}" -c 'import json,sys; json.dump({"matched": True, "isBlank": True, "characterCount": 0, "strippedLength": 0, "reason": "empty-or-whitespace"}, open(sys.argv[1],"w"))' "${out}" || return 2
  else
    "${PYTHON}" "${LIB1}" content-check "${title}" "${out}" >/dev/null || true
  fi
  local matched="" isblank=""
  matched="$(get "${out}" matched)"
  isblank="$(get "${out}" isBlank)"
  echo "  matched=${matched} isBlank=${isblank}"
  if [[ "${matched}" != "true" ]]; then
    echo "  文档内容无法匹配读取。不能仅凭标题[${title}]认定是空白文档。"
    return 2
  fi
  if [[ "${isblank}" != "true" ]]; then
    echo "  文档有正文，不是空白测试文档。不会写入。"
    return 1
  fi
  return 0
}

# both_blank <pick.json> <tag>
both_blank() {
  local pick="$1" tag="$2" t0="" t1=""
  t0="$(lib2 title "${pick}" 0)"
  t1="$(lib2 title "${pick}" 1)"
  check_document_blank "${t0}" "${RUNDIR}/${tag}-content-0.json" || return 1
  check_document_blank "${t1}" "${RUNDIR}/${tag}-content-1.json" || return 1
  return 0
}

print_stage_instructions() {
  cat <<'TXT'

【需要您手动操作一次 —— 脚本不会改台前调度分组，也不会写入】

两个空白「文本编辑」窗口必须和这个「终端」窗口同时在主舞台上。
请只做这一步：
  把屏幕左侧台前调度条里「文本编辑」那一组的缩略图，拖到主舞台（当前终端窗口所在的区域）上松开。
  （不要点击缩略图——点击会切换整个舞台，终端会被收起。）
然后在本终端重新运行：

  cd ~/Projects/yWindow && bash scripts/phase03.2-live-test.sh

脚本现在退出。没有对任何窗口执行 AX 写入。
TXT
}

textedit_untitled_count() {
  osascript <<'APPLESCRIPT' 2>/dev/null | tr -d '\r' | tail -1
tell application "TextEdit"
  set n to 0
  repeat with d in documents
    if (text of d as text) is "" then set n to n + 1
  end repeat
  return n
end tell
APPLESCRIPT
}

make_blank_doc() {
  if [[ "${SIMULATE}" -eq 1 ]]; then
    "${YW}" fake-create-second >/dev/null 2>&1 || true
    return 0
  fi
  echo "$(ts) 新建一个空白文本编辑文档（不设置位置或大小，不激活其他应用）"
  osascript -e 'tell application "TextEdit" to make new document' >/dev/null 2>&1 || return 1
  return 0
}

ANSWER_IDX=0
read_answer() {
  ANSWER=""
  if [[ "${SIMULATE}" -eq 1 ]]; then
    local IFS=","
    local -a arr
    read -r -a arr <<< "${SIMULATE_ANSWER}"
    if [[ ${#arr[@]} -eq 0 ]]; then die "内部错误：--simulate 需要 --answer"; fi
    if [[ ${ANSWER_IDX} -lt ${#arr[@]} ]]; then ANSWER="${arr[${ANSWER_IDX}]}"; else ANSWER="${arr[$(( ${#arr[@]} - 1 ))]}"; fi
    ANSWER_IDX=$(( ANSWER_IDX + 1 ))
  else
    if ! IFS= read -r ANSWER </dev/tty; then die "无法读取确认输入，已取消。"; fi
  fi
  echo "您输入了: [${ANSWER}]"
}

# ------------------------------------------------------------------ selection
COMPLETED=0
REPROMPTS=0
IDS=""
FP=""
echo
echo "$(ts) 第一轮只读探测（不激活文本编辑，以免切换台前调度分组）"
probe "00-initial" || true
PICK="${RUNDIR}/00-initial-pick.json"
STATUS="$(get "${PICK}" status)"
echo "$(ts) 初探状态: ${STATUS}  $(get "${PICK}" message)"

if [[ "${STATUS}" == "not_found" ]]; then
  if [[ "${PROBE_ONLY}" -eq 1 || "${SIMULATE}" -eq 1 ]]; then
    die "探测未看到文本编辑窗口（--probe-only / --simulate 不会打开任何应用）。真实运行时脚本会自动打开文本编辑并准备两个空白文档。"
  fi
  if pgrep -x TextEdit >/dev/null 2>&1; then
    print_stage_instructions
    write_summary false 0 "TextEdit running but not on stage" || true
    exit 1
  fi
  echo "$(ts) 打开文本编辑（不设置窗口位置或大小）…"
  open -a TextEdit
  sleep 1.5
  _n="$(textedit_untitled_count)"
  [[ "${_n}" =~ ^[0-9]+$ ]] || _n=0
  while [[ "${_n}" -lt 2 ]]; do make_blank_doc || break; _n=$(( _n + 1 )); sleep 0.5; done
  activate_terminal
  for _i in 1 2 3 4 5 6 7 8 9 10; do
    probe "01-wait${_i}" || true
    PICK="${RUNDIR}/01-wait${_i}-pick.json"
    STATUS="$(get "${PICK}" status)"
    if [[ "${STATUS}" == "ok" ]]; then break; fi
    sleep 0.5
  done
fi

if [[ "${STATUS}" == "need_second" ]]; then
  if [[ "${PROBE_ONLY}" -eq 1 ]]; then
    lib2 plan2 "${PICK}"
    echo "$(ts) --probe-only：主舞台上只有 1 个合格的文本编辑窗口。真实运行时脚本会先确认它是空白文档，再自动新建第 2 个空白文档。"
    write_summary true 0 "probe-only: need_second" || true
    echo "未请求 YES，未执行 --apply，没有新建文档，没有移动任何窗口。"
    exit 0
  fi
  _t0="$(lib2 title "${PICK}" 0)"
  if ! check_document_blank "${_t0}" "${RUNDIR}/00-first-content.json"; then
    die "主舞台上唯一的文本编辑窗口 [${_t0}] 不是空白文档。不会把它当作测试目标。"
  fi
  make_blank_doc || die "无法新建第 2 个空白文档。"
  activate_terminal
  for _i in 1 2 3 4 5 6 7 8 9 10; do
    probe "01-second${_i}" || true
    PICK="${RUNDIR}/01-second${_i}-pick.json"
    STATUS="$(get "${PICK}" status)"
    if [[ "${STATUS}" == "ok" ]]; then break; fi
    sleep 0.5
  done
fi

if [[ "${STATUS}" == "staged" || "${STATUS}" == "need_second" || "${STATUS}" == "not_found" ]]; then
  lib2 plan2 "${PICK}"
  print_stage_instructions
  write_summary false 0 "targets not on main stage (${STATUS})" || true
  exit 1
fi
if [[ "${STATUS}" != "ok" ]]; then
  lib2 plan2 "${PICK}"
  die "$(get "${PICK}" message)（status=${STATUS}）。请只保留两个空白文本编辑文档后重跑。"
fi

IDS="$(get "${PICK}" ids)"
[[ "${IDS}" =~ ^[0-9]+,[0-9]+$ ]] || die "内部错误：目标 ID 无效 [${IDS}]"
echo "$(ts) 已识别两个文本编辑窗口: ${IDS}"
activate_terminal
probe "02-plan" "${IDS}" || true
PICK="${RUNDIR}/02-plan-pick.json"
lib2 plan2 "${PICK}"
[[ "$(get "${PICK}" status)" == "ok" ]] || die "定向 dry-run 状态异常: $(get "${PICK}" status)"
[[ "$(get "${PICK}" ids)" == "${IDS}" ]] || die "定向 dry-run 的目标 ID 与识别结果不一致。"
[[ "$(get "${PICK}" all_pass)" == "true" ]] || die "两个窗口未全部通过五项写入条件。不会写入。"
[[ "$(get "${PICK}" planValid)" == "true" ]] || die "未能为两个窗口计算出有效分屏计划（见上方 ERROR）。不会写入。"
both_blank "${PICK}" "02" || die "两个目标未全部通过空白文档内容检查。不会写入。"
FP="$(get "${PICK}" fingerprint)"
APPROVED_PICK="${PICK}"

if [[ "${PROBE_ONLY}" -eq 1 ]]; then
  echo
  echo "$(ts) --probe-only 完成。已选定文本编辑 ${IDS}，两者均为空白文档，五项条件全部通过。"
  write_summary true 0 "probe-only ok" || true
  echo "未请求 YES，未执行 --apply，没有移动任何窗口。"
  echo "完整日志: ${LOG}"
  exit 0
fi

# ------------------------------------------------------------------ confirmation (bounded re-prompt)
while true; do
  echo
  echo "确认后将在本终端自动执行最多 3 轮："
  echo "  ${YW} split2 --apply --cg-ids ${IDS} --confirm --expect-fingerprint <上面的计划指纹>"
  echo "  ${YW} undo --apply --confirm"
  echo "  ${YW} verify --record last"
  echo "任一窗口写入失败 / sizeClamped / 不收敛 / 身份或分组变化 / 其他窗口受影响 → 两个窗口按相反顺序自动回滚并停止。"
  echo
  echo "若同意对「文本编辑 ${IDS}」执行真实左右分屏/撤销，请输入大写 YES 后回车。其他任何输入将取消。"
  printf "请输入 YES: "
  read_answer
  if [[ "${ANSWER}" != "YES" ]]; then
    echo "$(ts) 未输入 YES，已取消。没有任何窗口被移动。"
    write_summary true 0 "cancelled by user" || true
    exit 0
  fi
  echo "$(ts) 已收到 YES。写入前重新拍快照并核对计划是否仍与您确认的一致…"
  activate_terminal
  _tag="post-yes-$(( REPROMPTS + 1 ))"
  probe "${_tag}" "${IDS}" || true
  LPICK="${RUNDIR}/${_tag}-pick.json"
  if [[ "$(get "${LPICK}" ids)" != "${IDS}" ]]; then
    lib2 plan2 "${LPICK}"
    die "身份不一致：YES 之后的目标窗口从 ${IDS} 变成了 [$(get "${LPICK}" ids)]（status=$(get "${LPICK}" status)）。未执行任何 --apply。"
  fi
  if [[ "$(get "${LPICK}" status)" != "ok" || "$(get "${LPICK}" all_pass)" != "true" || "$(get "${LPICK}" planValid)" != "true" ]]; then
    lib2 plan2 "${LPICK}"
    die "YES 之后目标不再全部满足写入条件。未执行任何 --apply。"
  fi
  both_blank "${LPICK}" "${_tag}" || die "YES 之后文档不再是空白测试文档。未执行任何 --apply。"
  LFP="$(get "${LPICK}" fingerprint)"
  if lib2 fpdiff "${FP}" "${LFP}" >"${RUNDIR}/${_tag}-fpdiff.txt"; then
    echo "$(ts) 计划与确认时一致（指纹相同）。"
    break
  fi
  echo
  echo "【计划已变化】YES 之后的现场计划与您确认的不同，不会静默使用新目标："
  cat "${RUNDIR}/${_tag}-fpdiff.txt"
  REPROMPTS=$(( REPROMPTS + 1 ))
  if [[ ${REPROMPTS} -gt ${MAX_REPROMPTS} ]]; then
    die "计划连续变化，已重新确认 ${MAX_REPROMPTS} 次仍不稳定。为安全起见中止。未执行任何 --apply。"
  fi
  echo "下面是新的计划（第 ${REPROMPTS}/${MAX_REPROMPTS} 次重新确认）："
  lib2 plan2 "${LPICK}"
  FP="${LFP}"
  APPROVED_PICK="${LPICK}"
done

EXP_TARGETS="$(lib2 expect "${APPROVED_PICK}" target)"
EXP_ORIG="$(lib2 expect "${APPROVED_PICK}" original)"
echo "$(ts) 批准的目标: ${EXP_TARGETS}"
echo "$(ts) 原帧: ${EXP_ORIG}"

# ------------------------------------------------------------------ cycles
for CY in 1 2 3; do
  echo
  echo "==================== 第 ${CY} / 3 轮  $(ts) ===================="
  activate_terminal
  "${YW}" verify --save "${RUNDIR}/c${CY}-before.json" >"${RUNDIR}/c${CY}-before-verify.txt" 2>&1 || true
  PRC=0
  probe "c${CY}-before" "${IDS}" "${FP}" || PRC=$?
  if [[ ${PRC} -eq 3 ]]; then
    die "第 ${CY} 轮写入前现场计划与确认的不同（活动组 / 左侧条 / 目标变化）。未执行本轮 --apply。"
  fi
  CPICK="${RUNDIR}/c${CY}-before-pick.json"
  [[ ${PRC} -eq 0 && "$(get "${CPICK}" ids)" == "${IDS}" && "$(get "${CPICK}" all_pass)" == "true" ]] || \
    die "第 ${CY} 轮开始前目标身份或五项条件不再满足。未执行本轮 --apply。"
  both_blank "${CPICK}" "c${CY}-before" || die "第 ${CY} 轮开始前文档不再空白。未执行本轮 --apply。"

  if [[ "${SIMULATE}" -eq 1 ]]; then
    case "${YW}" in *.build/*/ywprobe) die "内部错误：模拟模式拒绝调用真实 ywprobe --apply" ;; esac
  fi
  echo
  echo "$(ts) APPLY: ${YW} split2 --apply --cg-ids ${IDS} --confirm --expect-fingerprint ${FP}"
  ARC=0
  "${YW}" split2 --apply --cg-ids "${IDS}" --confirm --expect-fingerprint "${FP}" >"${RUNDIR}/c${CY}-apply.txt" 2>&1 || ARC=$?
  echo "apply exit=${ARC}"
  cat "${RUNDIR}/c${CY}-apply.txt"
  echo "----- 第 ${CY} 轮 稳定性 / 事务 / 回滚 摘要 -----"
  grep -E "stability:|mid-transaction|STOP:|rolled back|ROLLBACK|post-rollback|PLAN CHANGED|APPLY OUTCOME" "${RUNDIR}/c${CY}-apply.txt" || true
  if grep -qE "ROLLBACK INCOMPLETE|RESTORE INCOMPLETE" "${RUNDIR}/c${CY}-apply.txt"; then
    echo "【需要人工处理】自动回滚未能完全恢复。请不要再运行本脚本；把两个空白文本编辑窗口手动拖回任意位置即可（它们只是空白测试文档）。"
    die "第 ${CY} 轮 APPLY 报告 ROLLBACK/RESTORE INCOMPLETE。已立即停止。"
  fi
  if [[ ${ARC} -eq 3 ]]; then
    die "第 ${CY} 轮在写入前一刻发现计划变化（PLAN CHANGED），ywprobe 拒绝写入。没有窗口被修改。"
  fi
  if grep -q "^MODE: DRY-RUN" "${RUNDIR}/c${CY}-apply.txt"; then
    die "第 ${CY} 轮 APPLY 仍处于 DRY-RUN。已停止。"
  fi
  if [[ ${ARC} -ne 0 ]]; then
    if grep -q "sizeClamped" "${RUNDIR}/c${CY}-apply.txt"; then echo "结论: sizeClamped —— 应用/系统没有接受目标尺寸（真实结果）。两个窗口已按相反顺序回滚。"; fi
    if grep -q "axCgNotConverged" "${RUNDIR}/c${CY}-apply.txt"; then echo "结论: axCgNotConverged —— 在有上限的稳定等待内 AX 与 CG 未一致。已回滚。"; fi
    die "第 ${CY} 轮 split2 --apply 退出码 ${ARC}（事务已回滚）。已停止，不再尝试写入。"
  fi

  "${YW}" verify --save "${RUNDIR}/c${CY}-after-apply.json" >"${RUNDIR}/c${CY}-after-apply-verify.txt" 2>&1 || true
  if ! lib2 compare2 after-apply "${RUNDIR}/c${CY}-before.json" "${RUNDIR}/c${CY}-after-apply.json" "${EXP_TARGETS}" "${RUNDIR}/c${CY}-after-apply-compare.json"; then
    echo "两个窗口目前停在分屏位置。请在本终端执行以下命令恢复（仍需在终端.app 中）："
    echo "  ${YW} undo --apply --confirm"
    die "第 ${CY} 轮写入后独立校验失败（目标未到计划帧、条/分组/其他窗口变化）。已停止。"
  fi

  echo
  echo "$(ts) UNDO: ${YW} undo --apply --confirm"
  URC=0
  "${YW}" undo --apply --confirm >"${RUNDIR}/c${CY}-undo.txt" 2>&1 || URC=$?
  echo "undo exit=${URC}"
  cat "${RUNDIR}/c${CY}-undo.txt"
  if grep -q "RESTORE INCOMPLETE" "${RUNDIR}/c${CY}-undo.txt"; then
    die "第 ${CY} 轮 UNDO 报告 RESTORE INCOMPLETE。已立即停止。"
  fi
  [[ ${URC} -eq 0 ]] || die "第 ${CY} 轮 undo --apply 退出码 ${URC}。已停止。"
  grep -q "UNDO OUTCOME: restored" "${RUNDIR}/c${CY}-undo.txt" || die "第 ${CY} 轮 UNDO 未报告 restored。已停止。"

  "${YW}" verify --record last >"${RUNDIR}/c${CY}-verify-record.txt" 2>&1 || true
  cat "${RUNDIR}/c${CY}-verify-record.txt" | grep -E "record|Δoriginal" || true
  "${YW}" verify --save "${RUNDIR}/c${CY}-after-undo.json" >"${RUNDIR}/c${CY}-after-undo-verify.txt" 2>&1 || true
  if ! lib2 compare2 after-undo "${RUNDIR}/c${CY}-before.json" "${RUNDIR}/c${CY}-after-undo.json" "${EXP_ORIG}" "${RUNDIR}/c${CY}-after-undo-compare.json"; then
    die "第 ${CY} 轮撤销后校验失败（未回到原帧或其他窗口变化）。已停止。"
  fi
  COMPLETED=${CY}
  echo "$(ts) 第 ${CY} 轮通过。"
done

write_summary true "${COMPLETED}" "all cycles passed" || true
echo
echo "============================================================"
echo "$(ts) 三轮双窗口分屏与撤销全部通过。目标: 文本编辑 ${IDS}"
echo "完整日志: ${LOG}"
echo "分步输出: ${RUNDIR}"
echo "摘要: ${SUM}"
echo "============================================================"
