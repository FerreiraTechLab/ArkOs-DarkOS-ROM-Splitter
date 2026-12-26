#!/usr/bin/env bash
set -Eeuo pipefail
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ROMS2_BASE_DIR="$BASE_DIR"
source "$BASE_DIR/lib/common.sh"
source "$BASE_DIR/lib/devices.sh"
source "$BASE_DIR/lib/mount.sh"
source "$BASE_DIR/lib/games.sh"
source "$BASE_DIR/lib/groups.sh"
ensure_runtime_dirs
exec 9<"$STATE_DIR"
if [[ ${1:-} == --poll ]]; then
  flock -n 9 || exit 0
  poll_registered_sd2
elif [[ ${1:-} == --insert ]]; then
  [[ ${2:-} =~ ^(mmcblk[0-9]+p[0-9]+|sd[a-z]+[0-9]+|nvme[0-9]+n[0-9]+p[0-9]+)$ ]] || exit 0
  flock -n 9 || exit 0
  detect_inserted_sd2 "$2" || {
    rc=$?
    if ((rc >= 3)); then log "SD2 event $2 skipped (status $rc)"; fi
  }
else
  flock -w 10 9 || exit 1
  rm -f -- "$STATE_DIR/.ejected"
  # Absence is normal. Do not schedule restarts racing a later insert.
  if ! find_sd2_partition >/dev/null; then
    if ! findmnt -rn "$ROMS2_ROOT" >/dev/null 2>&1; then
      deactivate_recorded_binds
    fi
    log "No eligible SD2 at boot. Waiting for insertion."
    exit 0
  fi
  activate_inserted_sd2
fi
