#!/usr/bin/env bash
set -Eeuo pipefail

GAME_LIBRARY_MUTATION_COUNT=0

mark_game_library_mutation() {
  GAME_LIBRARY_MUTATION_COUNT=$((GAME_LIBRARY_MUTATION_COUNT+1))
}

free_bytes() {
  df -B1 --output=avail "$1" | tail -n1 | tr -d ' '
}

copy_with_progress() {
  local src="$1" dst="$2" gauge_title="${3:-Copying}"
  local total_files=1
  local -a rsync_args=(-a --info=progress2 --out-format=ROMFILE:%n --)
  mkdir -p "$(dirname "$dst")"

  if [[ -d "$src" ]]; then
    mkdir -p "$dst"
    total_files="$(find "$src" \( -type f -o -type l \) -printf . | wc -c)"
    rsync_args+=("$src/" "$dst/")
  else
    rsync_args+=("$src" "$dst")
  fi

  if command -v rsync >/dev/null 2>&1; then
    # rsync progress2 emits percentage; feed it to dialog gauge if available.
    if command -v dialog >/dev/null 2>&1; then
      local rsync_rc dialog_rc
      local -a pipeline_status
      set +e
      rsync "${rsync_args[@]}" 2>&1 | \
        stdbuf -oL tr '\r' '\n' | \
        stdbuf -oL awk -v total_files="$total_files" -v fallback_name="$(basename "$src")" -v log_file="$LOG_FILE" '
          BEGIN { current_file = fallback_name; copied = 0 }
          /^ROMFILE:/ {
            current_file = substr($0, 9)
            if (current_file !~ /\/$/) copied++
            next
          }
          match($0, /[0-9][0-9]*%/) {
            percentage = substr($0, RSTART, RLENGTH - 1) + 0
            if (percentage < 100 && percentage != previous) {
              print "XXX"
              print percentage
              print current_file "\n\nFiles copied: " copied "/" total_files
              print "XXX"
              previous = percentage
            }
            next
          }
          NF { print "RSYNC: " $0 >> log_file; fflush(log_file) }
          END {
            print "XXX"
            print 100
            print current_file "\n\nFiles copied: " total_files "/" total_files
            print "XXX"
          }
        ' | \
        dialog --title "$gauge_title" --gauge "$(basename "$src")" 9 68 0
      pipeline_status=("${PIPESTATUS[@]}")
      rsync_rc=${pipeline_status[0]}
      dialog_rc=${pipeline_status[3]:-0}
      set -e
      (( rsync_rc == 0 && dialog_rc == 0 ))
    else
      rsync "${rsync_args[@]}"
    fi
  else
    if [[ -d "$src" ]]; then
      cp -a -- "$src/." "$dst/"
    else
      cp -a -- "$src" "$dst"
    fi
  fi
}

verify_copy() {
  local src="$1" dst="$2"
  [[ -e "$src" && -e "$dst" ]] || return 1
  local a b
  a="$(file_size_bytes "$src")"
  b="$(file_size_bytes "$dst")"
  [[ "$a" == "$b" ]] || return 1

  command -v sha256sum >/dev/null 2>&1 || return 0
  if [[ -f "$src" && -f "$dst" ]]; then
    [[ "$(sha256sum -- "$src" | awk '{print $1}')" == "$(sha256sum -- "$dst" | awk '{print $1}')" ]]
  elif [[ -d "$src" && -d "$dst" ]]; then
    verify_directory_checksums "$src" "$dst"
  else
    return 1
  fi
}

verification_progress() {
  local fd="${1:-}" percentage="$2" message="$3"
  [[ -n "$fd" ]] || return 0
  printf 'XXX\n%s\n%s\nXXX\n' "$percentage" "$message" >&"$fd"
}

directory_digest_with_progress() {
  local root="$1" progress_fd="$2" offset="$3" span="$4" total_files="$5" phase="$6"
  local path index=0 percentage status_text
  (
    cd "$root"
    while IFS= read -r -d '' path; do
      index=$((index+1))
      percentage=$((offset + index * span / (total_files > 0 ? total_files : 1)))
      printf -v status_text '%s: %s\n\nFiles checked: %s/%s' \
        "$phase" "${path#./}" "$index" "$total_files"
      verification_progress "$progress_fd" "$percentage" "$status_text"
      printf 'F\0%s\0' "$path"
      sha256sum -- "$path" | awk '{printf "%s\\0", $1}'
    done < <(find . -type f -print0 | sort -z)
    find . -type d -print0 | sort -z | while IFS= read -r -d '' path; do printf 'D\0%s\0' "$path"; done
    find . -type l -print0 | sort -z | while IFS= read -r -d '' path; do printf 'L\0%s\0%s\0' "$path" "$(readlink -- "$path")"; done
  ) | sha256sum | awk '{print $1}'
}

verify_copy_progress_stream() {
  local src="$1" dst="$2" src_hash dst_hash src_files dst_files
  [[ -e "$src" && -e "$dst" ]] || return 1

  verification_progress 3 2 "Checking copied size..."
  if [[ -f "$src" && -f "$dst" ]]; then
    [[ "$(file_size_bytes "$src")" == "$(file_size_bytes "$dst")" ]] || return 1
    verification_progress 3 10 "Verifying source: $(basename "$src")"
    src_hash="$(sha256sum -- "$src" | awk '{print $1}')"
    verification_progress 3 55 "Verifying destination: $(basename "$dst")"
    dst_hash="$(sha256sum -- "$dst" | awk '{print $1}')"
  elif [[ -d "$src" && -d "$dst" ]]; then
    src_files="$(find "$src" -type f -printf . | wc -c)"
    dst_files="$(find "$dst" -type f -printf . | wc -c)"
    verification_progress 3 5 "Preparing verification for $src_files file(s)..."
    src_hash="$(directory_digest_with_progress "$src" 3 5 45 "$src_files" "Checking source")"
    dst_hash="$(directory_digest_with_progress "$dst" 3 50 45 "$dst_files" "Checking copy")"
  else
    return 1
  fi

  [[ "$src_hash" == "$dst_hash" ]] || return 1
  verification_progress 3 100 "Copy verified successfully."
}

verify_copy_with_progress() {
  local src="$1" dst="$2" title="${3:-Verifying copy}"
  local verify_rc gauge_rc
  local -a pipeline_status

  if declare -F ui_gauge >/dev/null 2>&1 && [[ -n "${UI_BIN:-}" ]]; then
    set +e
    verify_copy_progress_stream "$src" "$dst" 3>&1 | ui_gauge "$title" "Checking copied data..."
    pipeline_status=("${PIPESTATUS[@]}")
    verify_rc=${pipeline_status[0]:-1}
    gauge_rc=${pipeline_status[1]:-1}
    set -e
    ((verify_rc == 0 && gauge_rc == 0))
  else
    verify_copy "$src" "$dst"
  fi
}

show_finalizing_transfer() {
  local message="$1"
  if declare -F ui_infobox >/dev/null 2>&1; then
    ui_infobox "Finalizing transfer" "$message\n\nDo not turn off the device."
  fi
}

directory_digest() {
  local root="$1"
  (
    cd "$root"
    find . -type f -print0 | sort -z | while IFS= read -r -d '' path; do
      printf 'F\0%s\0' "$path"
      sha256sum -- "$path" | awk '{printf "%s\\0", $1}'
    done
    find . -type d -print0 | sort -z | while IFS= read -r -d '' path; do printf 'D\0%s\0' "$path"; done
    find . -type l -print0 | sort -z | while IFS= read -r -d '' path; do printf 'L\0%s\0%s\0' "$path" "$(readlink -- "$path")"; done
  ) | sha256sum | awk '{print $1}'
}

verify_directory_checksums() {
  [[ "$(directory_digest "$1")" == "$(directory_digest "$2")" ]]
}

# Only publish a verified payload. A retry uses a fresh directory so an
# interrupted writer cannot corrupt its successor or block the final path.
stage_copy() (
  local src=$1 dst=$2 card=$3 work payload
  [[ ! -e "$dst" && ! -L "$dst" ]] || return 1
  mkdir -p -- "${dst%/*}" || return 1
  local key ticket old dir bytes
  key=$(printf '%s\0' "$src" "$dst" "${CURRENT_SD2_UUID:-}" | sha256sum) || return 1
  ticket="$STATE_DIR/transfer-${key%% *}"
  exec 8>"$ticket.lock" || return 1
  flock -n 8 || return 1
  # Only reclaim a recorded regular file that still matches the source prefix.
  if [[ -f "$ticket" ]] && read -r old < "$ticket" &&
     [[ $old =~ ^\.romsplitter\.[a-zA-Z0-9]{8}\.partial$ ]]; then
    dir="${dst%/*}/$old"
    if [[ -f "$src" && -f "$dir/data" && ! -L "$dir" && ! -L "$dir/data" ]]; then
      bytes=$(stat -c %s "$dir/data") || return 1
      if cmp -s -n "$bytes" -- "$src" "$dir/data"; then
        unlink "$dir/data" || return 1
        rmdir "$dir" || log "Other files preserved in $dir"
      fi
    fi
  fi
  work=$(mktemp -d "${dst%/*}/.romsplitter.XXXXXXXX.partial") || return 1
  printf '%s\n' "${work##*/}" > "$ticket" || return 1
  payload="$work/data"
  log "Staging $src in $work"
  if ! copy_with_progress "$src" "$payload" "Moving to $card" ||
     ! verify_copy_with_progress "$src" "$payload" "Verifying $card copy"; then
    rm -rf -- "$work"
    return 1
  fi
  mv -nT -- "$payload" "$dst" && [[ ! -e "$payload" ]] || {
    log "Publication conflict at $dst. Preserved $work"
    return 1
  }
  rmdir -- "$work" || log "Check staging directory $work"
  rm -f -- "$ticket" || log "Stale transfer record $ticket"
)

move_to_sd2() {
  expand_system_binds "$1" || return 1
  local rel="$1"
  validate_manifest_rel "$rel" || { fail "Invalid or unsupported item path: $rel"; return 1; }
  mount_sd2 || return 1
  local src="$ROMS_ROOT/$rel" dst="$ROMS2_ROOT/$rel"
  [[ -e "$src" ]] || { fail "Source not found: $src"; return 1; }
  [[ ! -e "$dst" ]] || { fail "Destination already exists: $dst"; return 1; }
  if mountpoint -q "$src" 2>/dev/null; then fail "Item is already mounted from SD2: $rel"; return 1; fi

  local size free kind
  size="$(file_size_bytes "$src")"
  free="$(free_bytes "$ROMS2_ROOT")"
  (( free > size + 10485760 )) || { fail "Not enough free space on SD2."; return 1; }
  kind="file"; [[ -d "$src" ]] && kind="dir"

  local backup="${src}.roms2-tmp-backup"
  [[ ! -e "$backup" && ! -L "$backup" ]] || { fail "Existing backup: $backup"; return 1; }
  stage_copy "$src" "$dst" SD2 || {
    fail "Transfer failed or destination in use. Original preserved."
    return 1
  }

  show_finalizing_transfer "Creating the SD2 link and safely removing the SD1 source..."
  mv -nT -- "$src" "$backup" && [[ ! -e "$src" ]] || return 1

  if ! bind_item "$dst" "$src" "$rel"; then
    mv -nT -- "$backup" "$src" || return 1
    fail "Bind mount failed. Original was restored."
    return 1
  fi

  manifest_add "$rel" "$kind" || return 1
  rm -rf -- "$backup"
  mark_game_library_mutation
  log "Moved to SD2: $rel"
}

move_to_sd1() {
  expand_system_binds "$1" || return 1
  local rel="$1"
  validate_manifest_rel "$rel" || { fail "Invalid or unsupported item path: $rel"; return 1; }
  mount_sd2 || return 1
  local src="$ROMS2_ROOT/$rel" dst="$ROMS_ROOT/$rel"
  [[ -e "$src" ]] || { fail "SD2 source not found: $src"; return 1; }

  local size free kind
  size="$(file_size_bytes "$src")"
  free="$(free_bytes "$ROMS_ROOT")"
  (( free > size + 10485760 )) || { fail "Not enough free space on SD1."; return 1; }
  kind="file"; [[ -d "$src" ]] && kind="dir"

  [[ ! "$ROMS_ROOT/${rel%%/*}" -ef "$ROMS2_ROOT/${rel%%/*}" ]] || return 1
  if [[ -e "$dst" || -L "$dst" ]]; then
    active_bind_contains "$rel" && [[ "$dst" -ef "$src" ]] || return 1
    unbind_one "$dst" || return 1
    if [[ -e "$dst" || -L "$dst" ]]; then
      safe_managed_placeholder "$dst" "$kind" || return 1
      if [[ "$kind" == dir ]]; then rmdir -- "$dst" || return 1
      else unlink "$dst" || return 1; fi
    fi
  fi
  mkdir -p "$(dirname "$dst")"

  stage_copy "$src" "$dst" SD1 || {
    if [[ ! -e "$dst" && ! -L "$dst" ]]; then bind_item "$src" "$dst" "$rel" || true; fi
    fail "Transfer failed or destination in use. Original preserved."
    return 1
  }

  show_finalizing_transfer "Removing the SD2 source and updating storage records..."
  rm -rf -- "$src"
  manifest_remove "$rel"
  mark_game_library_mutation
  log "Moved to SD1: $rel"
}

move_group_to_sd2() {
  local primary="$1" rel resolved
  local -a members moved=()
  battery_allows_heavy_operation || { fail "$BATTERY_BLOCK_REASON"; return 1; }
  resolved="$(resolve_game_group "$primary")" || return 1
  mapfile -t members <<< "$resolved"
  ((${#members[@]})) || { fail "No files found for game: $primary"; return 1; }

  for rel in "${members[@]}"; do
    case "$(item_location "$rel")" in
      SD1)
        if move_to_sd2 "$rel"; then
          moved+=("$rel")
        else
          local rollback
          for ((rollback=${#moved[@]}-1; rollback>=0; rollback--)); do
            move_to_sd1 "${moved[rollback]}" || log "Group rollback failed: ${moved[rollback]}"
          done
          fail "Game group transfer failed and completed items were rolled back: $primary"
          return 1
        fi
        ;;
      SD2|SD2-unmounted) ;;
      *) fail "Invalid member state in game group: $rel"; return 1 ;;
    esac
  done
  log "Moved game group to SD2: $primary (${#members[@]} items)"
}

move_group_to_sd1() {
  local primary="$1" rel resolved
  battery_allows_heavy_operation || { fail "$BATTERY_BLOCK_REASON"; return 1; }
  mount_sd2 || return 1
  local -a members moved=()
  resolved="$(resolve_game_group "$primary")" || return 1
  mapfile -t members <<< "$resolved"
  ((${#members[@]})) || { fail "No files found for game: $primary"; return 1; }

  for rel in "${members[@]}"; do
    case "$(item_location "$rel")" in
      SD2)
        if move_to_sd1 "$rel"; then
          moved+=("$rel")
        else
          local rollback
          for ((rollback=${#moved[@]}-1; rollback>=0; rollback--)); do
            move_to_sd2 "${moved[rollback]}" || log "Group rollback failed: ${moved[rollback]}"
          done
          fail "Game group restore failed and completed items were rolled back: $primary"
          return 1
        fi
        ;;
      SD1) ;;
      *) fail "Invalid member state in game group: $rel"; return 1 ;;
    esac
  done
  log "Moved game group to SD1: $primary (${#members[@]} items)"
}

delete_item_permanently() {
  expand_system_binds "$1" || return 1
  local rel="$1" location src_sd1 src_sd2
  src_sd1="$ROMS_ROOT/$rel"
  src_sd2="$ROMS2_ROOT/$rel"
  validate_manifest_rel "$rel" || { fail "Invalid or unsupported item path: $rel"; return 1; }
  [[ ! "$ROMS_ROOT/${rel%%/*}" -ef "$ROMS2_ROOT/${rel%%/*}" ]] || return 1
  location="$(item_location "$rel")"

  case "$location" in
    SD1)
      rm -rf -- "$src_sd1" || { fail "Could not delete from SD1: $rel"; return 1; }
      mark_game_library_mutation
      ;;
    SD2)
      unbind_one "$src_sd1" || { fail "Could not unmount before deleting: $rel"; return 1; }
      if [[ -e "$src_sd1" || -L "$src_sd1" ]]; then
        safe_managed_placeholder "$src_sd1" file || safe_managed_placeholder "$src_sd1" dir || return 1
        rm -rf -- "$src_sd1" || return 1
      fi
      rm -rf -- "$src_sd2" || { fail "Could not delete from SD2: $rel"; return 1; }
      mark_game_library_mutation
      manifest_remove "$rel"
      ;;
    SD2-unmounted)
      rm -rf -- "$src_sd2" || { fail "Could not delete from SD2: $rel"; return 1; }
      mark_game_library_mutation
      # An unmounted entry may have a real SD1 conflict. Preserve it.
      manifest_remove "$rel"
      ;;
    *) fail "Game item was not found for deletion: $rel"; return 1 ;;
  esac
  log "Permanently deleted: $rel ($location)"
}

delete_game_group() {
  local primary="$1" rel resolved deleted=0
  local -a members
  battery_allows_heavy_operation || { fail "$BATTERY_BLOCK_REASON"; return 1; }
  resolved="$(resolve_game_group "$primary")" || return 1
  mapfile -t members <<< "$resolved"
  ((${#members[@]})) || { fail "No files found for game: $primary"; return 1; }

  for rel in "${members[@]}"; do
    if delete_item_permanently "$rel"; then
      deleted=$((deleted+1))
    else
      fail "Game group deletion stopped after $deleted of ${#members[@]} items: $primary"
      return 1
    fi
  done
  log "Permanently deleted game group: $primary (${#members[@]} items)"
}

repair_storage() {
  expand_system_binds || return 1
  local progress_fd="${1:-}" status_file="${2:-}" total=0 processed=0 new_binds=0
  inventory_progress "$progress_fd" 2 "Checking the active SD2 card..."
  mount_sd2 || return 1
  rebuild_binds "$progress_fd" || return 1

  local manifest="$ROMS2_ROOT/.roms2-manifest.tsv"
  if [[ ! -f "$manifest" ]]; then
    [[ -z "$status_file" ]] || printf '0\n' > "$status_file"
    inventory_progress "$progress_fd" 100 "No game links to repair."
    return 0
  fi
  new_binds=$SWITCH_NEW_BINDS
  total="$(awk 'NF && $1 !~ /^#/ { count++ } END { print count+0 }' "$manifest")"
  while IFS=$'\t' read -r rel kind; do
    [[ -n "$rel" ]] || continue
    [[ "$rel" == \#* ]] && continue
    processed=$((processed+1))
    inventory_progress "$progress_fd" $((70 + processed * 29 / (total > 0 ? total : 1))) \
      "Checking game links: $processed/$total"
    local src="$ROMS2_ROOT/$rel" dst="$ROMS_ROOT/$rel"
    if [[ ! -e "$src" ]]; then
      log "Manifest orphan: $rel"
      continue
    fi
    if ! mountpoint -q "$dst" 2>/dev/null; then
      if bind_item "$src" "$dst"; then new_binds=$((new_binds+1)); fi
    fi
  done < "$manifest"
  [[ -z "$status_file" ]] || printf '%s\n' "$new_binds" > "$status_file"
  inventory_progress "$progress_fd" 100 "Repair complete."
}

IMPORT_ADDED=0
IMPORT_CONFLICTS=0
IMPORT_FAILED=0

import_new_sd2_items() {
  expand_system_binds || return 1
  local progress_fd="${1:-}" status_file="${2:-}" inventory_file total=0 processed=0 percentage status_text
  mount_sd2 || return 1
  IMPORT_ADDED=0
  IMPORT_CONFLICTS=0
  IMPORT_FAILED=0

  inventory_file="$(mktemp "$STATE_DIR/sd2-import.XXXXXX")"
  discover_unmanaged_sd2_items > "$inventory_file"
  while IFS= read -r -d '' rel; do total=$((total+1)); done < "$inventory_file"
  verification_progress "$progress_fd" 5 "Found $total new item(s) to inspect."

  local rel src dst kind
  while IFS= read -r -d '' rel; do
    processed=$((processed+1))
    percentage=$((5 + processed * 94 / (total > 0 ? total : 1)))
    src="$ROMS2_ROOT/$rel"
    dst="$ROMS_ROOT/$rel"
    kind=file; [[ -d "$src" ]] && kind=dir

    if [[ -e "$dst" || -L "$dst" ]]; then
      log "SD2 import conflict, SD1 path already exists: $rel"
      IMPORT_CONFLICTS=$((IMPORT_CONFLICTS+1))
    elif bind_item "$src" "$dst"; then
      manifest_add "$rel" "$kind"
      IMPORT_ADDED=$((IMPORT_ADDED+1))
      log "Imported new SD2 item: $rel"
    else
      IMPORT_FAILED=$((IMPORT_FAILED+1))
      log "Failed to import SD2 item: $rel"
    fi
    printf -v status_text 'Inspected: %s\n\nProcessed: %s/%s | Linked: %s | Conflicts: %s | Failed: %s' \
      "$rel" "$processed" "$total" "$IMPORT_ADDED" "$IMPORT_CONFLICTS" "$IMPORT_FAILED"
    verification_progress "$progress_fd" "$percentage" "$status_text"
  done < "$inventory_file"
  rm -f -- "$inventory_file"

  if [[ -n "$status_file" ]]; then
    printf '%s\t%s\t%s\t%s\n' "$IMPORT_ADDED" "$IMPORT_CONFLICTS" "$IMPORT_FAILED" "$total" > "$status_file"
  fi
  printf -v status_text 'Scan complete.\n\nInspected: %s | Linked: %s | Conflicts: %s | Failed: %s' \
    "$total" "$IMPORT_ADDED" "$IMPORT_CONFLICTS" "$IMPORT_FAILED"
  verification_progress "$progress_fd" 99 "$status_text"

  (( IMPORT_FAILED == 0 ))
}
