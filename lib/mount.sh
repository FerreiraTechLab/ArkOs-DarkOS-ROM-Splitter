#!/usr/bin/env bash
set -Eeuo pipefail

CURRENT_SD2_UUID=""
SWITCH_BOUND=0
SWITCH_NEW_BINDS=0
SWITCH_CONFLICTS=0
SWITCH_MISSING=0

mounted_sd2_partition() {
  findmnt -n -o SOURCE "$ROMS2_ROOT" 2>/dev/null | sed 's/\[.*$//'
}

sd2_partition_uuid() {
  local part="$1"
  if [[ "${ROMS2_DEMO:-0}" == 1 ]]; then
    printf '%s\n' "${ROMS2_DEMO_UUID:-demo-card}"
  else
    lsblk -dnro UUID "$part" 2>/dev/null
  fi
}

safe_managed_placeholder() {
  local target="$1" kind="$2"
  case "$kind" in
    dir) [[ -d "$target" && ! -L "$target" ]] && [[ -z "$(find "$target" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]] ;;
    file) [[ -f "$target" && ! -L "$target" && ! -s "$target" ]] ;;
    *) return 1 ;;
  esac
}

remove_managed_placeholder() {
  local rel="$1" kind="$2" target="$ROMS_ROOT/$rel"
  [[ -e "$target" || -L "$target" ]] || return 0
  if safe_managed_placeholder "$target" "$kind"; then
    if [[ "$kind" == dir ]]; then rmdir -- "$target"; else rm -f -- "$target"; fi
    log "Removed managed placeholder: $rel"
  else
    log "Preserved non-empty SD1 path while deactivating card: $rel"
    return 1
  fi
}

migrate_legacy_bind_registry() {
  local marker="$STATE_DIR/.bind-registry-v1" cache rel kind card_id target
  [[ -e "$marker" ]] && return 0
  mkdir -p "$STATE_DIR"
  cache="$(manifest_cache_file)"
  load_config
  card_id="${ROMS2_UUID:-legacy-card}"
  if [[ -f "$cache" ]]; then
    while IFS=$'\t' read -r rel kind; do
      validate_manifest_rel "$rel" || continue
      target="$ROMS_ROOT/$rel"
      if mountpoint -q "$target" 2>/dev/null || safe_managed_placeholder "$target" "$kind"; then
        active_bind_add "$card_id" "$rel" "$kind"
      fi
    done < "$cache"
  fi
  : > "$marker"
}

# fuser -m matches the filesystem, including files opened via game binds.
check_sd2_idle() {
  [[ "${ROMS2_DEMO:-0}" != 1 ]] || return 0
  mountpoint -q "$ROMS2_ROOT" || return 0
  local rc=0
  run_root sh -c 'command -v fuser >/dev/null || exit 127
    fuser -s -m -M "$1"' sh "$ROMS2_ROOT" || rc=$?
  case "$rc" in
    1) return 0 ;;
    0) fail "SD2 busy. Close games, previews and open files before retrying." ;;
    *) fail "Could not check SD2 users (status $rc)." ;;
  esac
  return 1
}

deactivate_recorded_binds() {
  check_sd2_idle || return 1
  local registry card_id rel kind target failures=0
  migrate_legacy_bind_registry
  registry="$(active_binds_file)"
  [[ -f "$registry" ]] || { clear_active_card_id; return 0; }

  while IFS=$'\t' read -r card_id rel kind; do
    [[ -n "$rel" ]] || continue
    validate_manifest_rel "$rel" || return 1
    target="$ROMS_ROOT/$rel"
    [[ -e "$target" || -L "$target" ]] || continue
    if [[ "$kind" == system ]] && mountpoint -q "$target" && [[ ! "$target" -ef "$ROMS2_ROOT/$rel" ]]; then
      fail "Refusing to detach unrelated system mount: $rel"
      return 1
    fi
    unbind_one "$target" || return 1
    [[ "$kind" != system ]] || continue
    remove_managed_placeholder "$rel" "$kind" || failures=$((failures+1))
  done < "$registry"
  ((failures == 0)) || return 1
  : > "$registry"
  clear_active_card_id
}

mount_sd2() {
  if [[ "${ROMS2_DEMO:-0}" == 1 ]]; then
    mkdir -p "$ROMS2_ROOT"
    CURRENT_SD2_UUID="$(sd2_partition_uuid demo)"
    set_active_card_id "$CURRENT_SD2_UUID"
    sync_manifest_cache
    return 0
  fi
  local part uuid
  part="$(find_sd2_partition || true)"
  [[ -n "$part" ]] || { fail "ROMS2 card not found."; return 1; }
  uuid="$(sd2_partition_uuid "$part" || true)"
  [[ -n "$uuid" ]] || { fail "Cannot read SD2 UUID for $part."; return 1; }

  if [[ -n "${runtime_expected_part:-}" ]]; then
    [[ "$part" == "$runtime_expected_part" && ( -z "$runtime_expected_uuid" || "$uuid" == "$runtime_expected_uuid" ) ]] || return 1
  fi
  mkdir -p "$ROMS2_ROOT" || return 1
  if findmnt -rn "$ROMS2_ROOT" >/dev/null 2>&1; then
    local src
    src="$(findmnt -n -o SOURCE "$ROMS2_ROOT")"
    if [[ "$src" == "$part" ]]; then
      CURRENT_SD2_UUID="$uuid"
      [[ -n "$uuid" ]] && set_active_card_id "$uuid"
      sync_manifest_cache
      return 0
    fi
    fail "$ROMS2_ROOT is already mounted from $src"
    return 1
  fi

  run_root mount -t exfat -o uid=1000,gid=1000,fmask=0000,dmask=0000,noatime "$part" "$ROMS2_ROOT" || {
    fail "Could not mount $part at $ROMS2_ROOT."
    return 1
  }
  [[ "$(mounted_sd2_partition || true)" == "$part" ]] || {
    fail "SD2 source verification failed for $part."
    return 1
  }
  CURRENT_SD2_UUID="$uuid"
  set_active_card_id "$uuid"
  [[ -n "$uuid" ]] && save_config_value ROMS2_UUID "$uuid"
  save_config_value ROMS2_PARTITION "$part"
  sync_manifest_cache
  log "Mounted SD2 $part at $ROMS2_ROOT"
}

unbind_one() {
  local target="$1"
  if [[ "${ROMS2_DEMO:-0}" == 1 && -L "$target" ]]; then
    rm -f -- "$target"
    log "Demo bind removed $target"
    return 0
  fi
  if mountpoint -q "$target" 2>/dev/null; then
    run_root umount "$target" || return 1
    log "Unmounted bind $target"
  fi
}

unmount_all_binds() {
  deactivate_recorded_binds
}

unmount_sd2() {
  sync_manifest_cache
  printf '%s\n' "$(mounted_sd2_partition || true)" > "$STATE_DIR/.ejected" || return 1
  unmount_all_binds || { fail "Could not safely deactivate every SD2 bind."; return 1; }
  [[ "${ROMS2_DEMO:-0}" == 1 ]] && { log "Demo SD2 unmounted"; return 0; }
  if findmnt -rn "$ROMS2_ROOT" >/dev/null 2>&1; then
    run_root umount "$ROMS2_ROOT" || return 1
    log "Unmounted SD2"
  fi
}

# After deactivation the registry is empty. Append each unique entry
# before creating its placeholder. Incremental updates still use upsert.
record_binding() {
  if [[ -n "$4" ]]; then
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$4"
  else
    active_bind_add "$1" "$2" "$3"
  fi
}

bind_item() {
  local source="$1" target="$2" rel="${3:-${2#"$ROMS_ROOT/"}}" card_id kind
  [[ -e "$source" ]] || return 1
  validate_manifest_rel "$rel" || return 1
  [[ -d "${target%/*}" ]] || mkdir -p -- "${target%/*}" || return 1
  BIND_WAS_ACTIVE=0
  kind=file; [[ -d "$source" ]] && kind=dir
  card_id="${4:-$(active_card_id || true)}"
  [[ -n "$card_id" ]] || card_id="${CURRENT_SD2_UUID:-unknown-card}"

  if [[ "${ROMS2_DEMO:-0}" == 1 ]]; then
    if [[ -e "$target" || -L "$target" ]]; then
      active_bind_contains "$rel" || { fail "SD1 conflict blocks SD2 activation: $rel"; return 1; }
      [[ -L "$target" ]] || return 1
      BIND_WAS_ACTIVE=1
      rm -f -- "$target" || return 1
    fi
    ln -s -- "$source" "$target" || return 1
    record_binding "$card_id" "$rel" "$kind" "${5:-}" || return 1
    log "Demo bind $source -> $target"
    return 0
  fi

  if [[ -e "$target" ]] && mountpoint -q "$target" 2>/dev/null; then
    BIND_WAS_ACTIVE=1
    record_binding "$card_id" "$rel" "$kind" "${5:-}" || return 1
    return 0
  fi

  if [[ -e "$target" || -L "$target" ]]; then
    if active_bind_contains "$rel" && safe_managed_placeholder "$target" "$kind"; then
      :
    else
      fail "SD1 conflict blocks SD2 activation: $rel"
      return 1
    fi
  fi

  # Record ownership before creating a placeholder. A power interruption
  # cannot leave a newly created target without a registry entry.
  record_binding "$card_id" "$rel" "$kind" "${5:-}" || return 1
  if [[ -d "$source" ]]; then
    [[ -d "$target" ]] || { rm -f -- "$target" 2>/dev/null || true; mkdir -p "$target"; }
  else
    [[ -e "$target" ]] || : > "$target"
  fi

  run_root mount --bind "$source" "$target" || { fail "Bind mount failed: $rel"; return 1; }
  [[ -n "${5:-}" ]] || log "Bind mounted $source -> $target"
}

orphan_placeholder_candidates() {
  local manifest="$ROMS2_ROOT/.roms2-manifest.tsv" rel kind src dst
  [[ -f "$manifest" ]] || return 0
  while IFS=$'\t' read -r rel kind; do
    [[ -n "$rel" && "$rel" != \#* ]] || continue
    validate_manifest_rel "$rel" || continue
    [[ "$kind" == file || "$kind" == dir ]] || continue
    src="$ROMS2_ROOT/$rel"; dst="$ROMS_ROOT/$rel"
    [[ -e "$src" ]] || continue
    mountpoint -q "$dst" 2>/dev/null && continue
    active_bind_contains "$rel" && continue
    safe_managed_placeholder "$dst" "$kind" && printf '%s\0' "$rel"
  done < "$manifest"
}

recover_orphan_placeholders() {
  local backup_dir="$1" rel target
  local -a candidates=()
  mapfile -d '' -t candidates < <(orphan_placeholder_candidates)
  ((${#candidates[@]})) || return 0
  mkdir -p "$backup_dir"
  for rel in "${candidates[@]}"; do
    validate_manifest_rel "$rel" || return 1
    target="$ROMS_ROOT/$rel"
    # Recheck immediately before moving, and never touch a live bind or data.
    [[ -e "$ROMS2_ROOT/$rel" ]] || continue
    active_bind_contains "$rel" && continue
    mountpoint -q "$target" 2>/dev/null && continue
    if [[ -f "$target" && ! -L "$target" ]]; then
      safe_managed_placeholder "$target" file || continue
    elif [[ -d "$target" && ! -L "$target" ]]; then
      safe_managed_placeholder "$target" dir || continue
    else
      continue
    fi
    mkdir -p "$(dirname "$backup_dir/$rel")"
    [[ ! -e "$backup_dir/$rel" ]] || { fail "Recovery backup already contains: $rel"; return 1; }
    mv -- "$target" "$backup_dir/$rel"
    log "Backed up orphan placeholder: $rel to $backup_dir"
  done
}

# Optional ES metadata mode also accepts manifested directories.
plan_system_binds() {
  local manifest=$1 registry=$2 card=$3 rel kind sys src dst entry
  local -A counts=() blocked=() expected=()
  while IFS=$'\t' read -r rel kind; do
    [[ -n "$rel" && "$rel" != \#* ]] || continue
    validate_manifest_rel "$rel" || return 0
    sys=${rel%%/*}
    [[ "$sys" =~ ^[a-zA-Z0-9_-]+$ ]] || continue
    case "${sys,,}" in tools|ports|bios|saves|backup|themes) continue ;; esac
    if [[ "$kind" != file && ( "$kind" != dir || "${ROMS2_ES_METADATA:-0}" != 1 ) ]]; then
      blocked["$sys"]=1
      continue
    fi
    if [[ "$rel" != */* || "${rel#*/}" == */* || -n "${expected[$rel]+x}" ]]; then
      blocked["$sys"]=1
      continue
    fi
    expected["$rel"]=$kind
    counts["$sys"]=$(( ${counts[$sys]:-0} + 1 ))
  done < "$manifest"

  for sys in "${!counts[@]}"; do
    [[ -z "${blocked[$sys]+x}" && ${counts[$sys]} -ge 8 ]] || continue
    src="$ROMS2_ROOT/$sys"; dst="$ROMS_ROOT/$sys"
    [[ -d "$src" && ! -L "$src" && ! -L "$dst" ]] || continue
    if [[ -e "$dst" ]]; then
      [[ -d "$dst" ]] || continue
      mountpoint -q "$dst" && continue
      entry=$(find "$dst" -mindepth 1 -maxdepth 1 -printf x -quit) || continue
      [[ -z "$entry" ]] || continue
    fi
    complete_system "$src" "${counts[$sys]}" || continue
    mkdir -p -- "$dst" || continue
    # Preserve even pre-existing empty system directories on deactivation.
    record_binding "$card" "$sys" system "$registry" || return 1
    if ! run_root mount --bind "$src" "$dst"; then
      active_bind_remove "$sys" || return 1
      continue
    fi
    grouped["$sys"]=1
    log "System bind: $sys (${counts[$sys]} files)"
  done
}

# expected is the manifest index local to plan_system_binds.
complete_system() {
  local src=$1 count=$2 path rel
  [[ -r "$src" && -x "$src" ]] || return 1
  for path in "$src"/* "$src"/.[!.]* "$src"/..?*; do
    [[ -e "$path" || -L "$path" ]] || continue
    [[ ! -L "$path" ]] || return 1
    rel=${path#"$ROMS2_ROOT/"}
    case "${expected[$rel]:-}" in
      file) [[ -f "$path" ]] || return 1 ;;
      dir) [[ -d "$path" ]] || return 1 ;;
      *)
        [[ "${ROMS2_ES_METADATA:-0}" == 1 ]] || return 1
        case "${path##*/}" in
          gamelist.xml|gamelist.xml.old) [[ -f "$path" ]] || return 1 ;;
          images|media) [[ -d "$path" ]] || return 1 ;;
          *) return 1 ;;
        esac
        continue ;;
    esac
    count=$((count-1))
  done
  [[ $count == 0 ]]
}

# A member of a directory bind aliases its SD2 source. Never unlink
# or copy through this alias. Expand before modifying the library.
expand_system_binds() {
  local registry card sys kind
  registry=$(active_binds_file)
  [[ -f "$registry" ]] || return 0
  # Group records precede individual ones. Avoid a shell loop over
  # every game on each transfer after expansion.
  grep -q $'\tsystem$' "$registry" || { [[ $? == 1 ]] && return 0; return 1; }
  while IFS=$'\t' read -r card sys kind; do
    [[ "$kind" == system ]] || continue
    [[ -z "${1:-}" || "$sys" == "${1%%/*}" ]] || continue
    mount_sd2 || return 1
    [[ "$card" == "$(active_card_id)" ]] || return 1
    if [[ -n "${1:-}" ]]; then
      [[ "$sys" =~ ^[a-zA-Z0-9_-]+$ && "$ROMS_ROOT/$sys" -ef "$ROMS2_ROOT/$sys" ]] || return 1
      run_root umount "$ROMS_ROOT/$sys" || return 1
      active_bind_remove "$sys" || return 1
      rebuild_binds "" split "$sys" || return 1
    else
      deactivate_recorded_binds || return 1
      rebuild_binds || return 1
    fi
    [[ $SWITCH_CONFLICTS == 0 && $SWITCH_MISSING == 0 ]] || return 1
    return 0
  done < "$registry"
}

rebuild_binds() {
  local progress_fd="${1:-}" total=0 processed=0
  mount_sd2 || return 1
  sync_manifest_cache
  local manifest="$ROMS2_ROOT/.roms2-manifest.tsv"
  local rel kind src dst registry card_id BIND_WAS_ACTIVE=0
  local -A seen=() grouped=()
  registry="$(active_binds_file)"
  [[ "${2:-}" == split || ! -s "$registry" ]] || registry=""
  card_id="$(active_card_id || true)"
  SWITCH_BOUND=0
  SWITCH_NEW_BINDS=0
  SWITCH_CONFLICTS=0
  SWITCH_MISSING=0
  [[ -f "$manifest" ]] || { inventory_progress "$progress_fd" 70 "No SD2 manifest to rebuild."; return 0; }
  if [[ "${2:-}" == activate && -n "$registry" && "${ROMS2_DEMO:-0}" != 1 ]]; then
    load_config || true
    if [[ "${ROMS2_HYBRID:-0}" == 1 ]]; then
      plan_system_binds "$manifest" "$registry" "$card_id" || return 1
    fi
  fi
  total="$(awk 'NF && $1 !~ /^#/ { count++ } END { print count+0 }' "$manifest")"

  while IFS=$'\t' read -r rel kind; do
    [[ -n "$rel" ]] || continue
    [[ "$rel" == \#* ]] && continue
    [[ "${2:-}" != split || "$rel" == "$3/"* ]] || continue
    processed=$((processed+1))
    inventory_progress "$progress_fd" $((5 + processed * 65 / (total > 0 ? total : 1))) \
      "Rebuilding game links: $processed/$total"
    src="$ROMS2_ROOT/$rel"; dst="$ROMS_ROOT/$rel"
    if [[ ! -e "$src" ]]; then
      SWITCH_MISSING=$((SWITCH_MISSING+1))
      log "Missing manifest source: $src"
      continue
    fi
    if ! validate_manifest_rel "$rel"; then
      SWITCH_CONFLICTS=$((SWITCH_CONFLICTS+1))
      continue
    fi
    [[ -z "${seen[$rel]+x}" ]] || continue
    seen["$rel"]=1
    if [[ -n "${grouped[${rel%%/*}]+x}" ]]; then
      SWITCH_BOUND=$((SWITCH_BOUND+1))
      SWITCH_NEW_BINDS=$((SWITCH_NEW_BINDS+1))
      continue
    fi
    if bind_item "$src" "$dst" "$rel" "$card_id" "$registry"; then
      SWITCH_BOUND=$((SWITCH_BOUND+1))
      if ((BIND_WAS_ACTIVE == 0)); then SWITCH_NEW_BINDS=$((SWITCH_NEW_BINDS+1)); fi
    else
      SWITCH_CONFLICTS=$((SWITCH_CONFLICTS+1))
      log "Failed bind: $rel"
    fi
  done < "$manifest"
}

activate_inserted_sd2() {
  local previous_card new_card
  previous_card="$(active_card_id || true)"
  deactivate_recorded_binds || return 1
  mount_sd2 || return 1
  new_card="$(active_card_id || true)"
  rebuild_binds "" activate || return 1
  log "Activated SD2 profile: ${new_card:-unknown} (previous=${previous_card:-none}, bound=$SWITCH_BOUND, conflicts=$SWITCH_CONFLICTS, missing=$SWITCH_MISSING)"
}

# Caller holds the application lock. Never switch an active volume here.
detect_inserted_sd2() {
  local event=$1 part runtime_expected_uuid="" runtime_expected_part=""
  SWITCH_NEW_BINDS=0
  if findmnt -rn "$ROMS2_ROOT" >/dev/null 2>&1; then
    return 2
  fi
  if [[ "$event" != manual ]]; then
    load_config || return 1
    [[ -n "${ROMS2_UUID:-}" ]] || return 1
    runtime_expected_uuid=$ROMS2_UUID
  fi
  part=$(wait_sd2_partition "$event") || return 1
  load_config || return 1
  if [[ -n ${ROMS2_UUID:-} ]]; then
    runtime_expected_uuid=$ROMS2_UUID
    [[ "$(runtime_partition "")" == "$part" ]] || return 1
  fi
  runtime_expected_part=$part
  findmnt -rn "$ROMS2_ROOT" >/dev/null 2>&1 && return 2
  # Leave volumes mounted elsewhere under their current owner's control.
  findmnt -rn -S "$part" >/dev/null 2>&1 && return 3
  [[ ! -s "$(active_binds_file)" ]] || return 4
  if [[ -n "$runtime_expected_uuid" ]]; then
    probe_registered_sd2 "$part" || return 1
  fi
  mount_sd2 || return 5
  rm -f -- "$STATE_DIR/.ejected"
  rebuild_binds "" activate || return 5
  if ((SWITCH_NEW_BINDS > 0)) && [[ "$event" != manual ]]; then
    : > "$STATE_DIR/.refresh-pending"
  fi
  log "Runtime activation: $part, linked=$SWITCH_BOUND conflicts=$SWITCH_CONFLICTS missing=$SWITCH_MISSING"
}
