#!/usr/bin/env bash

set -euo pipefail

WARN_DISK=80
CRIT_DISK=90
WARN_MEM=85
CRIT_MEM=95
SHOW_PORTS=true
USE_COLOR=true

usage() {
  cat << USAGE
Usage: $(basename "$0") [options]

Options:
  --warn-disk PCT   Disk/inode usage warning threshold   (default: $WARN_DISK)
  --crit-disk PCT   Disk/inode usage critical threshold  (default: $CRIT_DISK)
  --warn-mem PCT    Memory/swap usage warning threshold  (default: $WARN_MEM)
  --crit-mem PCT    Memory/swap usage critical threshold (default: $CRIT_MEM)
  --no-ports        Skip the listening ports section
  --no-color        Disable colored output (also honors NO_COLOR)
  -h, --help        Show this help

Exit codes: 0 OK, 1 warning, 2 critical.
USAGE
}

die() { echo "Error: $*" >&2; exit 64; }

is_pct() { [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 100 )); }

main() {
while [[ $# -gt 0 ]]; do
  case "$1" in
    --warn-disk) [[ $# -ge 2 ]] || die "$1 needs a value"; WARN_DISK="$2"; shift 2 ;;
    --crit-disk) [[ $# -ge 2 ]] || die "$1 needs a value"; CRIT_DISK="$2"; shift 2 ;;
    --warn-mem)  [[ $# -ge 2 ]] || die "$1 needs a value"; WARN_MEM="$2";  shift 2 ;;
    --crit-mem)  [[ $# -ge 2 ]] || die "$1 needs a value"; CRIT_MEM="$2";  shift 2 ;;
    --no-ports)  SHOW_PORTS=false; shift ;;
    --no-color)  USE_COLOR=false; shift ;;
    -h|--help)   usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

for v in "$WARN_DISK" "$CRIT_DISK" "$WARN_MEM" "$CRIT_MEM"; do
  is_pct "$v" || die "thresholds must be integers between 1 and 100 (got '$v')"
done
(( WARN_DISK < CRIT_DISK )) || die "--warn-disk must be lower than --crit-disk"
(( WARN_MEM < CRIT_MEM )) || die "--warn-mem must be lower than --crit-mem"

# --- output helpers ---------------------------------------------------------

if [[ ! -t 1 || -n "${NO_COLOR:-}" ]]; then USE_COLOR=false; fi
if $USE_COLOR; then
  C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_CRIT=$'\033[31m'; C_BOLD=$'\033[1m'; C_OFF=$'\033[0m'
else
  C_OK=""; C_WARN=""; C_CRIT=""; C_BOLD=""; C_OFF=""
fi

EXIT_CODE=0
bump() { (( $1 > EXIT_CODE )) && EXIT_CODE=$1; return 0; }

section() { printf '\n%s== %s ==%s\n' "$C_BOLD" "$1" "$C_OFF"; }
ok()    { printf '  %s[ OK ]%s %s\n' "$C_OK" "$C_OFF" "$*"; }
warn()  { printf '  %s[WARN]%s %s\n' "$C_WARN" "$C_OFF" "$*"; bump 1; }
crit()  { printf '  %s[CRIT]%s %s\n' "$C_CRIT" "$C_OFF" "$*"; bump 2; }
info()  { printf '  %s[INFO]%s %s\n' "" "" "$*"; }

have() { command -v "$1" > /dev/null 2>&1; }

# level <value> <warn> <crit> -> prints ok|warn|crit
level() {
  if (( $1 >= $3 )); then echo crit
  elif (( $1 >= $2 )); then echo warn
  else echo ok
  fi
}

report() { # report <level> <message>
  case "$1" in
    ok) ok "$2" ;;
    warn) warn "$2" ;;
    crit) crit "$2" ;;
  esac
}

# --- checks -----------------------------------------------------------------

check_system() {
  section "System"
  local os="unknown"
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    os="$(. /etc/os-release && echo "${PRETTY_NAME:-unknown}")"
  fi
  info "Host:   $(hostname)"
  info "OS:     $os"
  info "Kernel: $(uname -r) ($(uname -m))"
  if have uptime && uptime -p > /dev/null 2>&1; then
    info "Uptime: $(uptime -p)"
  fi
  info "Time:   $(date '+%Y-%m-%d %H:%M:%S %Z')"
}

check_load() {
  section "CPU load"
  [[ -r /proc/loadavg ]] || { info "/proc/loadavg not available"; return; }
  local cpus l1 l5 l15 lvl
  cpus="$(nproc 2> /dev/null || echo 1)"
  read -r l1 l5 l15 _ < /proc/loadavg
  lvl="$(awk -v l="$l5" -v c="$cpus" 'BEGIN { if (l > 2*c) print "crit"; else if (l > c) print "warn"; else print "ok" }')"
  report "$lvl" "load average ${l1} ${l5} ${l15} (1/5/15 min) on ${cpus} CPU(s)"
}

mem_check() { # mem_check <label> <total_kb> <available_kb>
  local label="$1" total="$2" avail="$3" used pct
  if (( total == 0 )); then
    info "$label: none configured"
    return
  fi
  used=$(( total - avail ))
  pct=$(( used * 100 / total ))
  report "$(level "$pct" "$WARN_MEM" "$CRIT_MEM")" \
    "$label ${pct}% used ($(( used / 1024 )) MiB of $(( total / 1024 )) MiB)"
}

check_memory() {
  section "Memory"
  [[ -r /proc/meminfo ]] || { info "/proc/meminfo not available"; return; }
  local mt ma st sf
  mt="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)"
  ma="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
  st="$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo)"
  sf="$(awk '/^SwapFree:/ {print $2}' /proc/meminfo)"
  mem_check "RAM" "${mt:-0}" "${ma:-0}"
  mem_check "Swap" "${st:-0}" "${sf:-0}"
}

check_disk() {
  section "Disk space"
  local fs mount pct line any=false
  while read -r line; do
    [[ -n "$line" ]] || continue
    read -r fs _ _ _ pct mount <<< "$line"
    pct="${pct%\%}"
    [[ "$pct" =~ ^[0-9]+$ ]] || continue
    any=true
    report "$(level "$pct" "$WARN_DISK" "$CRIT_DISK")" "${mount} ${pct}% used (${fs})"
  done < <(df -P -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2> /dev/null | tail -n +2)
  $any || info "no filesystems found"

  section "Inodes"
  any=false
  while read -r line; do
    [[ -n "$line" ]] || continue
    read -r fs _ _ _ pct mount <<< "$line"
    pct="${pct%\%}"
    [[ "$pct" =~ ^[0-9]+$ ]] || continue   # skips "-" on filesystems without inodes
    any=true
    report "$(level "$pct" "$WARN_DISK" "$CRIT_DISK")" "${mount} ${pct}% inodes used"
  done < <(df -Pi -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2> /dev/null | tail -n +2)
  $any || info "no inode data available"
}

check_systemd() {
  section "Services"
  if ! have systemctl || [[ ! -d /run/systemd/system ]]; then
    info "systemd not in use, skipping"
    return
  fi
  local failed count
  failed="$(systemctl --failed --no-legend --plain 2> /dev/null | awk '{print $1}')"
  if [[ -z "$failed" ]]; then
    ok "no failed systemd units"
  else
    count="$(wc -l <<< "$failed")"
    crit "${count} failed unit(s): $(tr '\n' ' ' <<< "$failed")"
  fi
}

check_processes() {
  section "Processes"
  local zombies
  zombies="$(ps -eo stat= 2> /dev/null | grep -c '^Z' || true)"
  if (( zombies > 0 )); then
    warn "${zombies} zombie process(es)"
  else
    ok "no zombie processes"
  fi
}

check_time() {
  section "Time sync"
  if have timedatectl; then
    local sync
    sync="$(timedatectl show -p NTPSynchronized --value 2> /dev/null || true)"
    case "$sync" in
      yes) ok "clock is synchronized (NTP)" ;;
      no)  warn "clock is not synchronized" ;;
      *)   info "could not determine NTP status" ;;
    esac
  else
    info "timedatectl not available, skipping"
  fi
}

check_updates() {
  section "Updates"
  if have apt-get; then
    local sim total sec
    sim="$(apt-get -s upgrade < /dev/null 2> /dev/null | grep '^Inst' || true)"
    if [[ -z "$sim" ]]; then
      ok "no pending package updates (based on local package lists)"
    else
      total="$(wc -l <<< "$sim")"
      sec="$(grep -ci 'security' <<< "$sim" || true)"
      if (( sec > 0 )); then
        warn "${total} update(s) pending, ${sec} security"
      else
        warn "${total} update(s) pending"
      fi
    fi
    info "package lists are not refreshed by this script (run 'apt update' first for fresh data)"
  elif have dnf; then
    local rc=0
    dnf -q check-update < /dev/null > /dev/null 2>&1 || rc=$?
    case "$rc" in
      0)   ok "no pending package updates" ;;
      100) warn "package updates are available" ;;
      *)   info "could not check for updates (dnf exit code $rc)" ;;
    esac
  else
    info "no supported package manager found (apt/dnf), skipping"
  fi

  if [[ -f /var/run/reboot-required ]]; then
    warn "reboot required"
  else
    ok "no reboot required"
  fi
}

check_ports() {
  $SHOW_PORTS || return 0
  section "Listening ports"
  if ! have ss; then
    info "ss not available, skipping"
    return
  fi
  local line proto addr count=0
  while read -r line; do
    [[ -n "$line" ]] || continue
    read -r proto _ _ addr _ <<< "$line"
    info "${proto} ${addr}"
    count=$(( count + 1 ))
  done < <(ss -H -tuln 2> /dev/null | sort -u)
  (( count > 0 )) || info "nothing listening"
  [[ $EUID -eq 0 ]] || info "run as root to see process names via 'ss -tulnp'"
}

# --- main -------------------------------------------------------------------

check_system
check_load
check_memory
check_disk
check_systemd
check_processes
check_time
check_updates
check_ports

section "Summary"
case "$EXIT_CODE" in
  0) printf '  %sAll checks passed.%s\n' "$C_OK" "$C_OFF" ;;
  1) printf '  %sFinished with warnings.%s\n' "$C_WARN" "$C_OFF" ;;
  *) printf '  %sFinished with critical issues.%s\n' "$C_CRIT" "$C_OFF" ;;
esac

exit "$EXIT_CODE"
}

# Called last so a truncated download (curl | bash) never runs half a script.
main "$@"
