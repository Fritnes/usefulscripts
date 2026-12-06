#!/usr/bin/env bash
# ssh_check.sh [options] <host> [user] [expected-hostname]
# Determine SSH access mode for a host.
#
# Options:
#   -u <user>       SSH user                         (default: current user)
#   -e <hostname>   expected hostname -> adds MATCH / MISMATCH verdict
#   -j <jump>       jump host, e.g. user@jump-host. Repeatable; each is tried
#                   SEPARATELY as a fallback. For a real multi-hop chain,
#                   comma-join inside one value: -j user@hopA,user@hopB
#   -t <seconds>    per-hop connect timeout          (default: 4)
#   -h              show this help
# [user] and [expected-hostname] may also be given positionally (-u / -e win).
#
# Output (one line):
#   OK|direct[|MATCH|MISMATCH]
#   OK|jump[|MATCH|MISMATCH]
#   NONE|<reason>   (NO-KEY-AUTH, PORT-CLOSED, UNREACHABLE,
#                    HOSTKEY-CHANGED, TIMEOUT/filtered, BAD-ARGS)
# Exit: 0 = OK, 1 = NONE, 2 = bad arguments.
#
# Example:
#   ssh_check.sh -u remote-user -j remote-user@jump-a -j remote-user@jump-b \
#                -e expected-host target-host
#
# NOTE: command substitution $(...) around ssh with ProxyJump hangs ~2min in the
# Hermes desktop sandbox (pipe quirk), so ssh output is captured via temp files.

set -u
set -f

usage() { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; }
bad()   { echo "NONE|BAD-ARGS ($1)"; exit 2; }

user="" expect="" CONNECT_TIMEOUT=4
jumps=()
pos=()

# parse options and positionals in any order
while [ $# -gt 0 ]; do
  OPTIND=1
  while getopts ":u:j:e:t:h" o; do
    case "$o" in
      u) user="$OPTARG" ;;
      e) expect="$OPTARG" ;;
      j) jumps+=("$OPTARG") ;;
      t) CONNECT_TIMEOUT="$OPTARG" ;;
      h) usage; exit 0 ;;
      :) bad "option -$OPTARG needs a value" ;;
      *) bad "unknown option -$OPTARG" ;;
    esac
  done
  shift $((OPTIND-1))
  if [ $# -gt 0 ]; then pos+=("$1"); shift; fi
done

ip="${pos[0]:-}"
[ -z "$user" ]   && user="${pos[1]:-$(id -un)}"
[ -z "$expect" ] && expect="${pos[2]:-}"

# --- validation (prevents option injection when called by an agent) ---------
[ -n "$ip" ] || bad "usage: ssh_check.sh [-u user] [-j jump]... [-e hostname] [-t secs] <host>"
[[ $CONNECT_TIMEOUT =~ ^[0-9]+$ ]] || bad "-t must be a number"
[[ $ip   =~ ^[A-Za-z0-9][A-Za-z0-9._:-]*$ ]]   || bad "invalid ip/host"
[[ $user =~ ^[A-Za-z0-9._][A-Za-z0-9._-]*$ ]]  || bad "invalid user"
[ -z "$expect" ] || [[ $expect =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || bad "invalid hostname"
for j in ${jumps[@]+"${jumps[@]}"}; do
  [[ $j =~ ^[A-Za-z0-9][A-Za-z0-9._@:,-]*$ ]] || bad "invalid jump host"
done

OPTS=(
  -n
  -o BatchMode=yes
  -o ConnectTimeout="$CONNECT_TIMEOUT"
  -o StrictHostKeyChecking=accept-new
  -o LogLevel=ERROR
)

classify() {
  case "$1" in
    *"Permission denied"*)                         echo NO-KEY-AUTH ;;
    *"Connection refused"*)                        echo PORT-CLOSED ;;
    *"No route to host"*|*"Could not resolve"*|*"Network is unreachable"*)
                                                   echo UNREACHABLE ;;
    *"Host key verification failed"*|*"IDENTIFICATION HAS CHANGED"*)
                                                   echo HOSTKEY-CHANGED ;;
    *)                                             echo TIMEOUT/filtered ;;
  esac
}

LAST=""
OUT=$(mktemp) && ERR=$(mktemp) || { echo "NONE|mktemp-failed"; exit 1; }
trap 'rm -f "$OUT" "$ERR"' EXIT

# try <mode-label> [extra ssh options...]
# returns 0 = success, 1 = failed (try next), 9 = refused/no-route from here
# (caller stops only if no -j fallback was given; otherwise it tries the jumps)
try() {
  local label="$1"; shift
  local rc host verdict

  # Outer `timeout` guards hangs beyond ssh's own ConnectTimeout. This coreutils
  # build rejects `--`, so the duration must come directly after -k.
  timeout -k 2 "$((CONNECT_TIMEOUT*4))" ssh "${OPTS[@]}" ${1+"$@"} "$user@$ip" hostname \
    >"$OUT" 2>"$ERR"; rc=$?
  LAST=$(cat "$ERR")

  if [ $rc -eq 0 ] && [ -s "$OUT" ]; then
    host=$(awk '$0 !~ /^\*\*/ && $0 !~ /^Warning/ {print; exit}' "$OUT")
    verdict=""
    if [ -n "$expect" ]; then
      if [ "${host,,}" = "${expect,,}" ]; then verdict="|MATCH"
      else verdict="|MISMATCH"; fi
    fi
    echo "OK|$label$verdict"
    return 0
  fi

  case "$LAST" in
    *"Connection refused"*|*"No route to host"*) return 9 ;;
  esac
  return 1
}

rc=0
try direct || rc=$?
[ $rc -eq 0 ] && exit 0
DIRECT_LAST="$LAST"
# Refused / no-route from here only proves THIS machine can't reach the target;
# a jump host may still. Stop early only when no -j fallback was given.
if [ $rc -eq 9 ] && [ ${#jumps[@]} -eq 0 ]; then
  echo "NONE|$(classify "$LAST")"; exit 1
fi

# ProxyJump as an -o option (not bare -J) so ConnectTimeout applies to EACH hop.
for j in ${jumps[@]+"${jumps[@]}"}; do
  rc=0
  try jump -o ProxyJump="$j" || rc=$?
  [ $rc -eq 0 ] && exit 0
done

# All attempts failed. Pick the most informative reason: an auth / host-key
# rejection on the direct try wins (target reachable, key problem); otherwise
# the last attempt's reason, unless that is only a generic timeout, in which
# case the direct try's more specific reason (refused / unreachable) is kept.
dreason=$(classify "$DIRECT_LAST")
lreason=$(classify "$LAST")
case "$dreason" in
  NO-KEY-AUTH|HOSTKEY-CHANGED) reason="$dreason" ;;
  *) if [ "$lreason" = "TIMEOUT/filtered" ]; then reason="$dreason"; else reason="$lreason"; fi ;;
esac
echo "NONE|$reason"
exit 1