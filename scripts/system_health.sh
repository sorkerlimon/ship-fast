#!/usr/bin/env bash
# system_health.sh - host health check for ship-fast (Step 6)
#
# Collects CPU, memory, disk (all mounts), load average, and top-5 processes
# by memory. Appends a timestamped line to health_log.txt (with rotation).
#
# Exit codes:
#   0  healthy
#   1  warning  - a --disk/--cpu/--mem threshold was exceeded
#   2  critical - a hard ceiling was hit (disk>=95, cpu>=98, mem>=95)
#
set -euo pipefail

SCRIPT_NAME="$(basename "$0")"
DEFAULT_DISK=80
DEFAULT_CPU=90
DEFAULT_MEM=85
CRITICAL_DISK=95
CRITICAL_CPU=98
CRITICAL_MEM=95
LOG_FILE="${HEALTH_LOG_FILE:-health_log.txt}"
LOG_MAX_BYTES="${HEALTH_LOG_MAX_BYTES:-1048576}" # 1 MiB
# Optional Slack/Discord incoming webhook (env preferred; never commit the URL).
WEBHOOK_URL="${HEALTH_WEBHOOK_URL:-${SLACK_WEBHOOK_URL:-}}"
JSON_MODE=0
DISK_THRESH="${DEFAULT_DISK}"
CPU_THRESH="${DEFAULT_CPU}"
MEM_THRESH="${DEFAULT_MEM}"

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [options]

Collect host health metrics, print a report, and append to ${LOG_FILE}.

Options:
  --disk N       Disk usage warning threshold percent (default: ${DEFAULT_DISK})
  --cpu N        CPU usage warning threshold percent  (default: ${DEFAULT_CPU})
  --mem N        Memory usage warning threshold percent (default: ${DEFAULT_MEM})
  --json         Print JSON instead of human-readable text
  --log-file P   Log file path (default: ${LOG_FILE} or \$HEALTH_LOG_FILE)
  --webhook URL  Slack/Discord webhook (or \$HEALTH_WEBHOOK_URL / \$SLACK_WEBHOOK_URL)
  -h, --help     Show this help

Exit codes: 0 healthy | 1 warning | 2 critical
Critical ceilings (fixed): disk>=${CRITICAL_DISK} cpu>=${CRITICAL_CPU} mem>=${CRITICAL_MEM}
Webhook posts only on warning/critical when a URL is set.
EOF
}

is_uint() {
  [[ "${1}" =~ ^[0-9]+$ ]] && ((10#${1} >= 0 && 10#${1} <= 100))
}

json_escape() {
  # Escape a string for JSON (no jq/python required).
  local s=${1-}
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\t'/\\t}
  s=${s//$'\r'/\\r}
  s=${s//$'\n'/\\n}
  printf '%s' "${s}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --disk)
      [[ $# -ge 2 ]] || { echo "error: --disk needs a value" >&2; exit 2; }
      is_uint "$2" || { echo "error: --disk must be 0-100" >&2; exit 2; }
      DISK_THRESH="$2"
      shift 2
      ;;
    --cpu)
      [[ $# -ge 2 ]] || { echo "error: --cpu needs a value" >&2; exit 2; }
      is_uint "$2" || { echo "error: --cpu must be 0-100" >&2; exit 2; }
      CPU_THRESH="$2"
      shift 2
      ;;
    --mem)
      [[ $# -ge 2 ]] || { echo "error: --mem needs a value" >&2; exit 2; }
      is_uint "$2" || { echo "error: --mem must be 0-100" >&2; exit 2; }
      MEM_THRESH="$2"
      shift 2
      ;;
    --json)
      JSON_MODE=1
      shift
      ;;
    --log-file)
      [[ $# -ge 2 ]] || { echo "error: --log-file needs a path" >&2; exit 2; }
      LOG_FILE="$2"
      shift 2
      ;;
    --webhook)
      [[ $# -ge 2 ]] || { echo "error: --webhook needs a URL" >&2; exit 2; }
      WEBHOOK_URL="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

read_cpu_pct() {
  local a_user a_nice a_system a_idle a_iowait a_irq a_soft a_steal
  local b_user b_nice b_system b_idle b_iowait b_irq b_soft b_steal
  local a_idle_all a_total b_idle_all b_total idle_delta total_delta

  # shellcheck disable=SC2034
  read -r _ a_user a_nice a_system a_idle a_iowait a_irq a_soft a_steal _ < /proc/stat
  sleep 1
  # shellcheck disable=SC2034
  read -r _ b_user b_nice b_system b_idle b_iowait b_irq b_soft b_steal _ < /proc/stat

  a_idle_all=$((a_idle + a_iowait))
  b_idle_all=$((b_idle + b_iowait))
  a_total=$((a_user + a_nice + a_system + a_idle + a_iowait + a_irq + a_soft + a_steal))
  b_total=$((b_user + b_nice + b_system + b_idle + b_iowait + b_irq + b_soft + b_steal))

  idle_delta=$((b_idle_all - a_idle_all))
  total_delta=$((b_total - a_total))
  if ((total_delta <= 0)); then
    echo "0"
    return
  fi
  awk -v idle="${idle_delta}" -v total="${total_delta}" \
    'BEGIN { printf "%.0f", (1 - idle / total) * 100 }'
}

read_mem_pct() {
  local total avail
  total="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)"
  avail="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
  if [[ -z "${total}" || -z "${avail}" || "${total}" -eq 0 ]]; then
    echo "0"
    return
  fi
  awk -v t="${total}" -v a="${avail}" 'BEGIN { printf "%.0f", (1 - a / t) * 100 }'
}

read_loadavg() {
  awk '{print $1, $2, $3}' /proc/loadavg
}

read_disks() {
  df -P -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null \
    | awk 'NR>1 { gsub(/%/,"",$5); print $6, $5 }'
}

read_top_procs() {
  ps -eo pid=,rss=,user=,comm= --sort=-rss 2>/dev/null | head -n 5 \
    | awk '{ printf "%s %s %s %s\n", $1, $2, $3, $4 }'
}

rotate_log_if_needed() {
  local size
  [[ -f "${LOG_FILE}" ]] || return 0
  size="$(wc -c < "${LOG_FILE}" | tr -d ' ')"
  if ((size >= LOG_MAX_BYTES)); then
    mv -f "${LOG_FILE}" "${LOG_FILE}.1"
  fi
}

json_string_array() {
  local first=1 item
  printf '['
  for item in "$@"; do
    if ((first)); then first=0; else printf ','; fi
    printf '"%s"' "$(json_escape "${item}")"
  done
  printf ']'
}

ts="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
cpu_pct="$(read_cpu_pct)"
mem_pct="$(read_mem_pct)"
loadavg="$(read_loadavg)"
read -r load1 load5 load15 <<<"${loadavg}"

max_disk=0
disk_lines=()
warnings=()
criticals=()

while read -r mount pct; do
  [[ -n "${mount}" ]] || continue
  disk_lines+=("${mount}:${pct}")
  if ((pct > max_disk)); then
    max_disk="${pct}"
  fi
  if ((pct >= CRITICAL_DISK)); then
    criticals+=("[CRITICAL] disk ${mount} at ${pct}% (ceiling ${CRITICAL_DISK}%)")
  elif ((pct >= DISK_THRESH)); then
    warnings+=("[WARNING] disk ${mount} at ${pct}% (threshold ${DISK_THRESH}%)")
  fi
done < <(read_disks)

if ((cpu_pct >= CRITICAL_CPU)); then
  criticals+=("[CRITICAL] cpu at ${cpu_pct}% (ceiling ${CRITICAL_CPU}%)")
elif ((cpu_pct >= CPU_THRESH)); then
  warnings+=("[WARNING] cpu at ${cpu_pct}% (threshold ${CPU_THRESH}%)")
fi

if ((mem_pct >= CRITICAL_MEM)); then
  criticals+=("[CRITICAL] memory at ${mem_pct}% (ceiling ${CRITICAL_MEM}%)")
elif ((mem_pct >= MEM_THRESH)); then
  warnings+=("[WARNING] memory at ${mem_pct}% (threshold ${MEM_THRESH}%)")
fi

mapfile -t top_procs < <(read_top_procs)

exit_code=0
if ((${#criticals[@]} > 0)); then
  exit_code=2
elif ((${#warnings[@]} > 0)); then
  exit_code=1
fi

if ((JSON_MODE == 1)); then
  disks_json="["
  first=1
  for entry in "${disk_lines[@]+"${disk_lines[@]}"}"; do
    mount="${entry%%:*}"
    pct="${entry##*:}"
    if ((first)); then first=0; else disks_json+=","; fi
    disks_json+=$(printf '{"mount":"%s","used_percent":%s}' "$(json_escape "${mount}")" "${pct}")
  done
  disks_json+="]"

  procs_json="["
  first=1
  for line in "${top_procs[@]+"${top_procs[@]}"}"; do
    read -r pid rss user comm <<<"${line}"
    if ((first)); then first=0; else procs_json+=","; fi
    procs_json+=$(printf '{"pid":%s,"rss_kib":%s,"user":"%s","comm":"%s"}' \
      "${pid}" "${rss}" "$(json_escape "${user}")" "$(json_escape "${comm}")")
  done
  procs_json+="]"

  if ((${#warnings[@]} > 0)); then
    warns_json="$(json_string_array "${warnings[@]}")"
  else
    warns_json="[]"
  fi
  if ((${#criticals[@]} > 0)); then
    crits_json="$(json_string_array "${criticals[@]}")"
  else
    crits_json="[]"
  fi

  printf '{"timestamp":"%s","cpu_percent":%s,"mem_percent":%s,"loadavg":{"1m":%s,"5m":%s,"15m":%s},"disks":%s,"top_procs_by_mem":%s,"warnings":%s,"criticals":%s,"exit_code":%s}\n' \
    "${ts}" "${cpu_pct}" "${mem_pct}" "${load1}" "${load5}" "${load15}" \
    "${disks_json}" "${procs_json}" "${warns_json}" "${crits_json}" "${exit_code}"
else
  echo "=== system health @ ${ts} ==="
  echo "CPU:    ${cpu_pct}%  (warn>=${CPU_THRESH}, crit>=${CRITICAL_CPU})"
  echo "Memory: ${mem_pct}%  (warn>=${MEM_THRESH}, crit>=${CRITICAL_MEM})"
  echo "Load:   ${load1} ${load5} ${load15}  (1m 5m 15m)"
  echo "Disks:"
  if ((${#disk_lines[@]} == 0)); then
    echo "  (none)"
  else
    for entry in "${disk_lines[@]}"; do
      echo "  ${entry%%:*}  ${entry##*:}%  (warn>=${DISK_THRESH}, crit>=${CRITICAL_DISK})"
    done
  fi
  echo "Top 5 processes by memory (pid rss_kib user comm):"
  if ((${#top_procs[@]} == 0)); then
    echo "  (none)"
  else
    for line in "${top_procs[@]}"; do
      echo "  ${line}"
    done
  fi
  for w in "${warnings[@]+"${warnings[@]}"}"; do
    echo "${w}"
  done
  for c in "${criticals[@]+"${criticals[@]}"}"; do
    echo "${c}"
  done
  case "${exit_code}" in
    0) echo "Status: HEALTHY" ;;
    1) echo "Status: WARNING" ;;
    2) echo "Status: CRITICAL" ;;
  esac
fi

rotate_log_if_needed
status_word="healthy"
case "${exit_code}" in
  1) status_word="warning" ;;
  2) status_word="critical" ;;
esac
{
  printf '%s status=%s cpu=%s%% mem=%s%% load1=%s max_disk=%s%%' \
    "${ts}" "${status_word}" "${cpu_pct}" "${mem_pct}" "${load1}" "${max_disk}"
  if ((${#warnings[@]} + ${#criticals[@]} > 0)); then
    printf ' messages="'
    printf '%s; ' "${warnings[@]+"${warnings[@]}"}" "${criticals[@]+"${criticals[@]}"}"
    printf '"'
  fi
  printf '\n'
} >>"${LOG_FILE}"

notify_webhook() {
  # Slack and Discord both accept {"text":"..."}. No-op without curl/URL.
  [[ -n "${WEBHOOK_URL}" ]] || return 0
  ((exit_code > 0)) || return 0
  command -v curl >/dev/null 2>&1 || {
    echo "warning: curl missing; skipping webhook notify" >&2
    return 0
  }
  local msg payload
  msg="ship-fast health ${status_word}: cpu=${cpu_pct}% mem=${mem_pct}% max_disk=${max_disk}% load1=${load1}"
  if ((${#warnings[@]} + ${#criticals[@]} > 0)); then
    msg+=" | ${warnings[*]-} ${criticals[*]-}"
  fi
  payload=$(printf '{"text":"%s"}' "$(json_escape "${msg}")")
  curl -sS -m 10 -X POST -H 'Content-Type: application/json' \
    --data "${payload}" "${WEBHOOK_URL}" >/dev/null || \
    echo "warning: webhook notify failed" >&2
}

notify_webhook

exit "${exit_code}"
