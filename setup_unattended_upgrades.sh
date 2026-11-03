#!/usr/bin/env bash

set -euo pipefail

AUTO_FILE="/etc/apt/apt.conf.d/20auto-upgrades"
LOCAL_FILE="/etc/apt/apt.conf.d/52unattended-upgrades-local"

AUTO_REBOOT=false
REBOOT_TIME="03:30"
EMAIL=""
REMOVE_UNUSED=true
DRY_RUN=false
UNINSTALL=false

usage() {
  cat << USAGE
Usage: sudo $(basename "$0") [options]

Options:
  --reboot              Reboot automatically when an update requires it
  --reboot-time HH:MM   Time for automatic reboots (default: $REBOOT_TIME, implies --reboot)
  --email ADDRESS       Send a report to ADDRESS (needs a working local MTA)
  --keep-unused         Do not auto-remove unused dependencies
  --dry-run             Show what would be done without changing anything
  --uninstall           Remove the two config files written by this script
  -h, --help            Show this help
USAGE
}

die() { echo "Error: $*" >&2; exit 1; }
log() { echo "[*] $*"; }

main() {
while [[ $# -gt 0 ]]; do
  case "$1" in
    --reboot) AUTO_REBOOT=true; shift ;;
    --reboot-time)
      [[ $# -ge 2 ]] || die "--reboot-time needs a value"
      REBOOT_TIME="$2"; AUTO_REBOOT=true; shift 2 ;;
    --email)
      [[ $# -ge 2 ]] || die "--email needs a value"
      EMAIL="$2"; shift 2 ;;
    --keep-unused) REMOVE_UNUSED=false; shift ;;
    --dry-run) DRY_RUN=true; shift ;;
    --uninstall) UNINSTALL=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

[[ "$REBOOT_TIME" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] \
  || die "--reboot-time must be HH:MM in 24h format (got '$REBOOT_TIME')"
if [[ -n "$EMAIL" ]]; then
  [[ "$EMAIL" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$ ]] \
    || die "invalid email address: '$EMAIL'"
fi

if ! $DRY_RUN && [[ $EUID -ne 0 ]]; then
  die "run as root (or use --dry-run)"
fi

run() {
  if $DRY_RUN; then
    echo "[dry-run] $*"
  else
    "$@" < /dev/null
  fi
}

write_file() { # write_file <path> <content>
  local path="$1" content="$2"
  if $DRY_RUN; then
    echo "[dry-run] would write $path:"
    sed 's/^/    | /' <<< "$content"
    return
  fi
  if [[ -f "$path" ]] && [[ "$(cat "$path")" == "$content" ]]; then
    log "$path already up to date"
    return
  fi
  if [[ -f "$path" ]]; then
    cp -a "$path" "${path}.bak.$(date +%Y%m%d%H%M%S)"
    log "backed up existing $path"
  fi
  printf '%s\n' "$content" > "$path"
  chmod 0644 "$path"
  log "wrote $path"
}

# --- uninstall --------------------------------------------------------------

if $UNINSTALL; then
  log "Removing $AUTO_FILE and $LOCAL_FILE"
  run rm -f "$AUTO_FILE" "$LOCAL_FILE"
  log "Done. The unattended-upgrades package itself was left installed."
  exit 0
fi

# --- preflight --------------------------------------------------------------

[[ -r /etc/os-release ]] || die "/etc/os-release not found"
# shellcheck disable=SC1091
. /etc/os-release
case "${ID:-}:${ID_LIKE:-}" in
  *debian*|*ubuntu*) ;;
  *) die "this script supports Debian/Ubuntu only (detected: ${PRETTY_NAME:-unknown})" ;;
esac
command -v apt-get > /dev/null 2>&1 || die "apt-get not found"

# --- install ----------------------------------------------------------------

PACKAGES=(unattended-upgrades)
[[ -n "$EMAIL" ]] && PACKAGES+=(apt-listchanges)

log "Installing: ${PACKAGES[*]}"
if $DRY_RUN; then
  echo "[dry-run] apt-get update && apt-get install -y ${PACKAGES[*]}"
else
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq < /dev/null
  apt-get install -y -qq "${PACKAGES[@]}" < /dev/null
fi

# --- configuration ----------------------------------------------------------

auto_content='APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";'

local_content="// Managed by setup_unattended_upgrades.sh - local overrides.
// Origins (security updates) come from the distribution's 50unattended-upgrades.
Unattended-Upgrade::Remove-Unused-Kernel-Packages \"true\";
Unattended-Upgrade::Remove-New-Unused-Dependencies \"$REMOVE_UNUSED\";
Unattended-Upgrade::Remove-Unused-Dependencies \"$REMOVE_UNUSED\";
Unattended-Upgrade::Automatic-Reboot \"$AUTO_REBOOT\";
Unattended-Upgrade::Automatic-Reboot-WithUsers \"false\";
Unattended-Upgrade::Automatic-Reboot-Time \"$REBOOT_TIME\";"

if [[ -n "$EMAIL" ]]; then
  local_content+="
Unattended-Upgrade::Mail \"$EMAIL\";
Unattended-Upgrade::MailReport \"on-change\";"
fi

write_file "$AUTO_FILE" "$auto_content"
write_file "$LOCAL_FILE" "$local_content"

# --- enable timers and validate ---------------------------------------------

if command -v systemctl > /dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
  run systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
fi

log "Validating configuration with a dry run..."
if $DRY_RUN; then
  echo "[dry-run] unattended-upgrade --dry-run"
else
  unattended-upgrade --dry-run < /dev/null > /tmp/unattended-upgrades-check.log 2>&1 \
    || { cat /tmp/unattended-upgrades-check.log >&2; die "dry run failed, see output above"; }
  log "Dry run OK"
fi

cat << SUMMARY

Automatic security updates are configured.
  Reboot when needed : $AUTO_REBOOT$($AUTO_REBOOT && echo " (at $REBOOT_TIME)")
  Remove unused deps : $REMOVE_UNUSED
  Email reports      : ${EMAIL:-disabled}

Useful commands:
  systemctl list-timers 'apt-daily*'
  tail -f /var/log/unattended-upgrades/unattended-upgrades.log
  sudo unattended-upgrade --dry-run --debug
SUMMARY
}

# Called last so a truncated download (curl | bash) never runs half a script.
main "$@"
