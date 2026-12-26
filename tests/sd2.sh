#!/usr/bin/env bash
# Run from the project root. All device commands are simulated.
set -eu
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export ROMS2_BASE_DIR="$tmp" ROMS2_ROOT="$tmp/sd2" ROMS_ROOT="$tmp/sd1" ROMS2_DEMO=0
mkdir -p "$tmp/config" "$ROMS_ROOT"
printf 'ROMS2_UUID=ABCD-1234\n' > "$tmp/config/roms2.conf"
source "$root/lib/common.sh"
source "$root/lib/devices.sh"
source "$root/lib/mount.sh"
list_candidate_sd2_devices(){ echo 'dev|1|test'; }
lsblk(){
  if [[ "$1" == -dnro ]]; then printf '%s\n' "$id"; else printf '%s\n' "$rows"; fi
}
blkid(){ return 127; }
findmnt(){ [[ -n "$mounted" ]] || return 1; echo "$mounted"; }
run_root(){ echo "$1" >> "$tmp/calls"; return 1; }
save_config_value(){ exit 10; }
set_active_card_id(){ exit 11; }
sync_manifest_cache(){ exit 12; }
fail(){ echo "$*" >> "$tmp/errors"; return 1; }
reject(){
  : > "$tmp/calls"
  : > "$tmp/errors"
  if mount_sd2; then exit 13; fi
  test "$(cat "$tmp/calls")" = "$1"
  test "$(wc -l < "$tmp/errors")" -eq 1
}
mounted=''
id=ABCD-1234
rows='part1 part exfat ABCD-1234 ROMs'
[[ $(find_sd2_partition) == part1 ]]
rows='part2 part exfat ABCD-ABCD ROMS2'
[[ $(find_sd2_partition) == part2 ]]
rows+='
part3 part exfat 1234-1234 ROMS2'
if find_sd2_partition; then exit 14; fi
rows='part1 part exfat 0000-0000 ROMs'
reject ''
rows='part1 part exfat ABCD-1234 ROMs'
id=''
reject ''
id=ABCD-1234
mounted=/dev/other
reject ''
mounted=''
reject mount
echo 'OK: 7 cenarios simulados'
