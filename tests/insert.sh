#!/usr/bin/env bash
# Block discovery simulated. --vm uses real bind mounts in an isolated VM.
set -eu
cd "$(dirname "$0")/.."
root=$(mktemp -d)
export ROMS_ROOT="$root/sd1" ROMS2_ROOT="$root/sd2" ROMS2_BASE_DIR="$root/app" ROMS2_HYBRID=1 ROMS2_DEMO=0
for lib in common devices mount games groups; do source "lib/$lib.sh"; done
ensure_runtime_dirs
mkdir -p "$ROMS_ROOT" "$ROMS2_ROOT/nes"
for i in {1..10}; do
  echo "$i" > "$ROMS2_ROOT/nes/$i.zip"
  printf 'nes/%s.zip\tfile\n' "$i"
done > "$ROMS2_ROOT/.roms2-manifest.tsv"
if [[ ${1:-} == --vm ]]; then
  [[ $EUID == 0 && ! /proc/self/ns/mnt -ef /proc/1/ns/mnt ]]
else
  trap 'rm -rf -- "$root"' EXIT
fi
echo ROMS2_UUID=ABCD-1234 > "$CONFIG_FILE"
list_candidate_sd2_devices(){ echo '/dev/mmcblk1|64|test'; }
row='/dev/mmcblk1p1 part exfat ABCD-1234 ROMs'
lsblk(){
  if [[ "$1" == -dnro ]]; then echo ABCD-1234; else cat "$root/rows"; fi
}
findmnt(){
  if [[ $* == *" -S "* ]]; then [[ -e "$root/elsewhere" ]]; return; fi
  [[ -e "$root/mounted" ]] || return 1
  echo /dev/mmcblk1p1
}
sleep(){ echo "$row" > "$root/rows"; echo retry >> "$root/retries"; }
run_root(){
  if [[ "$1" == timeout ]]; then printf "TYPE=exfat\nUUID=ABCD-1234\n"
  elif [[ "$1" == mount && "$2" == -t ]]; then touch "$root/mounted"
  elif [[ "$1" == umount && "$2" == "$ROMS2_ROOT" ]]; then rm "$root/mounted"
  elif [[ ${vm:-0} == 1 ]]; then "$@"
  else [[ "$1" == mount && "$2" == --bind ]]; fi
}
[[ ${1:-} != --vm ]] || vm=1
expect(){ local rc=0; detect_inserted_sd2 "$2" || rc=$?; [[ $rc == "$1" ]]; }
printf '%s\n%s\n' "$row" '/dev/mmcblk1p2 part exfat ABCD-1234 ROMS2' > "$root/rows"
if runtime_partition mmcblk1p1; then exit 1; fi
echo '/dev/mmcblk1p1 part exfat DEAD-BEEF ROMS2' > "$root/rows"
if runtime_partition mmcblk1p1; then exit 1; fi
echo "$row" > "$root/rows"
expect 1 mmcblk2p1
touch "$root/elsewhere"
expect 3 mmcblk1p1
rm "$root/elsewhere"
: > "$root/rows"
: > "$root/retries"
expect 0 mmcblk1p1
[[ $(wc -l < "$root/retries") == 1 && $SWITCH_BOUND == 10 && $(wc -l < "$(active_binds_file)") == 1 ]]
expect 2 mmcblk1p1
[[ -f "$STATE_DIR/.refresh-pending" ]]
if [[ ${vm:-0} == 1 ]]; then
  mountpoint -q "$ROMS_ROOT/nes"
  [[ $(<"$ROMS_ROOT/nes/5.zip") == 5 ]]
fi
unmount_sd2
[[ ! -e "$root/mounted" && ! -s "$(active_binds_file)" ]]
expect 0 manual
[[ $SWITCH_BOUND == 10 ]]
unmount_sd2
poll_registered_sd2
[[ ! -e "$root/mounted" ]]
[[ ! -e "$STATE_DIR/.ejected" ]]
poll_registered_sd2
[[ -e "$root/mounted" && $SWITCH_BOUND == 10 ]]
unmount_sd2
echo insert-ok
