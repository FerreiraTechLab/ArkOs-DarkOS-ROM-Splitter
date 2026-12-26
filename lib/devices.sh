#!/usr/bin/env bash
set -Eeuo pipefail

root_parent_device() {
  local src pk
  src="$(findmnt -n -o SOURCE / 2>/dev/null || true)"
  [[ -n "$src" ]] || return 1
  pk="$(lsblk -no PKNAME "${src%%\[*}" 2>/dev/null | head -n1)"
  [[ -n "$pk" ]] && printf '/dev/%s\n' "$pk"
}

roms_parent_device() {
  local src pk
  src="$(findmnt -n -o SOURCE "$ROMS_ROOT" 2>/dev/null || true)"
  [[ -n "$src" ]] || return 1
  pk="$(lsblk -no PKNAME "${src%%\[*}" 2>/dev/null | head -n1)"
  [[ -n "$pk" ]] && printf '/dev/%s\n' "$pk"
}

list_candidate_sd2_devices() {
  local rootdev romsdev
  rootdev="$(root_parent_device || true)"
  romsdev="$(roms_parent_device || true)"

  [[ -n "$rootdev" && -n "$romsdev" ]] || return 1
  lsblk -dpno NAME,TYPE,RM,SIZE,MODEL | while read -r name type rm size model; do
    [[ "$type" == "disk" ]] || continue
    [[ "$name" == "$rootdev" ]] && continue
    [[ "$name" == "$romsdev" ]] && continue
    case "$name" in
      /dev/mmcblk*|/dev/sd*|/dev/nvme*) ;;
      *) continue ;;
    esac
    printf '%s|%s|%s\n' "$name" "$size" "${model:-Unknown}"
  done
}

find_sd2_partition() {
  load_config
  local dev part type fs uuid label fallback="" count=0 selected="" matches=0
  while IFS='|' read -r dev _ _; do
    [[ -n "$dev" ]] || continue
    while read -r part type fs uuid label; do
      [[ "$type" == part && "$fs" == exfat && -n "$uuid" ]] || continue
      if [[ -n "${ROMS2_UUID:-}" && "$uuid" == "$ROMS2_UUID" ]]; then
        selected="$part"
        matches=$((matches+1))
      fi
      if [[ "$label" == ROMS2 ]]; then
        fallback="$part"
        count=$((count + 1))
      fi
    done < <(lsblk -nrpo NAME,TYPE,FSTYPE,UUID,LABEL "$dev")
  done < <(list_candidate_sd2_devices)
  if ((matches)); then
    [[ $matches == 1 ]] || return 1
    printf '%s\n' "$selected"
    return 0
  fi
  [[ "${1:-}" != registered && "$count" == 1 ]] || return 1
  printf '%s\n' "$fallback"
}

validate_not_system_device() {
  local dev="$1" rootdev romsdev
  rootdev="$(root_parent_device || true)"
  romsdev="$(roms_parent_device || true)"
  [[ "$dev" != "$rootdev" && "$dev" != "$romsdev" ]] || return 1

  if findmnt -rn -S "${dev}"* -o TARGET 2>/dev/null | grep -Eq '^/$|^/boot$|^/roms$'; then
    return 1
  fi
  return 0
}

sd2_info() {
  local part
  part="$(find_sd2_partition || true)"
  if [[ -z "$part" ]]; then
    printf 'not-configured\n'
    return 0
  fi
  lsblk -no NAME,SIZE,FSTYPE,LABEL,UUID,MOUNTPOINTS "$part"
}

# Never fall back to a label on an unsolicited device event.
runtime_partition() {
  local event=$1 match
  match=$(find_sd2_partition registered) || return 1
  [[ -z "$event" || "$match" == "/dev/$event" ]] || return 1
  printf '%s\n' "$match"
}

wait_sd2_partition() {
  local event=$1 attempt part
  for attempt in 1 2 3 4 5; do
    if [[ "$event" == manual ]]; then
      part=$(find_sd2_partition) || part=""
    else
      part=$(runtime_partition "$event") || part=""
    fi
    if [[ -n "$part" ]]; then printf '%s\n' "$part"; return 0; fi
    if ((attempt < 5)); then sleep 1; fi
  done
  return 1
}

# A stale MMC node may still carry the old udev UUID. Probe the media itself.
probe_registered_sd2() {
  local part=$1 result
  [[ -n ${ROMS2_UUID:-} ]] || return 1
  result=$(run_root timeout 8 blkid -p -o export "$part") || return 1
  grep -Fxq "TYPE=exfat" <<< "$result" &&
    grep -Fxq "UUID=$ROMS2_UUID" <<< "$result"
}

poll_registered_sd2() {
  local part
  if [[ -e "$STATE_DIR/.ejected" ]]; then
    # Rearm only after the recorded node disappears. Never probe during eject.
    local node
    read -r node < "$STATE_DIR/.ejected" || return 0
    [[ $node == /dev/* && ! -e "$node" ]] || return 0
    rm -f -- "$STATE_DIR/.ejected" || return 1
    return 0
  fi
  findmnt -rn "$ROMS2_ROOT" >/dev/null && return 0
  load_config || return 0
  [[ -n ${ROMS2_UUID:-} ]] || return 0
  part=$(runtime_partition "") || return 0
  detect_inserted_sd2 "${part##*/}" || log "Fallback detection skipped ($?)"
}
