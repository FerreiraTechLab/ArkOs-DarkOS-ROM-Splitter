#!/usr/bin/env bash
# Disposable VM only. Run via unshare -m --propagation private.
set -eu
[[ ${1:-} == 5000 || ${1:-} == 10000 ]] || { echo "Skipped VM stress test (pass 5000 or 10000)"; exit 0; }
[[ $EUID == 0 && ! /proc/self/ns/mnt -ef /proc/1/ns/mnt ]]
cd "$(dirname "$0")/.."
root=$(mktemp -d)
export ROMS_ROOT="$root/sd1" ROMS2_ROOT="$root/sd2" ROMS2_BASE_DIR="$root/app" ROMS2_HYBRID=1 ROMS2_DEMO=0
for lib in common devices mount games groups; do source "lib/$lib.sh"; done
ensure_runtime_dirs
mount_sd2(){ CURRENT_SD2_UUID=test; set_active_card_id test; }
systems=(nes snes gb gbc gba megadrive mastersystem gamegear n64 pce)
mkdir -p "$ROMS_ROOT/arcade" "$ROMS2_ROOT"/{psx,arcade}
for s in "${systems[@]}"; do mkdir -p "$ROMS2_ROOT/$s"; done
echo local > "$ROMS_ROOT/arcade/save.srm"
n=$1
{
  for ((i=0;i<n-32;i++)); do
    rel="${systems[i%10]}/Game $i.zip"
    echo "$i" > "$ROMS2_ROOT/$rel"
    printf '%s\tfile\n' "$rel"
  done
  for i in {1..16}; do
    echo "$i" > "$ROMS2_ROOT/arcade/$i.zip"
    printf 'arcade/%s.zip\tfile\n' "$i"
    name="Game $i"
    printf '%s\n' "$name Disc 1.chd" "$name Disc 2.cue" > "$ROMS2_ROOT/psx/$name.m3u"
    printf 'FILE "%s" BINARY\n' "$name Track 2.bin" > "$ROMS2_ROOT/psx/$name Disc 2.cue"
    echo disc > "$ROMS2_ROOT/psx/$name Disc 1.chd"
    echo track > "$ROMS2_ROOT/psx/$name Track 2.bin"
    printf 'psx/%s\tfile\n' "$name.m3u" "$name Disc 1.chd" "$name Disc 2.cue" "$name Track 2.bin"
  done
} > "$ROMS2_ROOT/.roms2-manifest.tsv"
TIMEFORMAT='activation=%3R s'
time activate_inserted_sd2
echo "$n games $SWITCH_BOUND files $SWITCH_MISSING missing $SWITCH_CONFLICTS conflicts $(wc -l < "$(active_binds_file)") mounts"
[[ $SWITCH_BOUND == $((n+48)) && $SWITCH_MISSING == 0 && $SWITCH_CONFLICTS == 0 && $(wc -l < "$(active_binds_file)") == 27 ]]
while IFS=$'\t' read -r rel kind; do [[ "$ROMS_ROOT/$rel" -ef "$ROMS2_ROOT/$rel" ]]; done < "$ROMS2_ROOT/.roms2-manifest.tsv"
for i in {1..16}; do
  group=$(resolve_game_group "psx/Game $i.m3u")
  [[ $group == "$(printf 'psx/Game %s.m3u\npsx/Game %s Disc 1.chd\npsx/Game %s Disc 2.cue\npsx/Game %s Track 2.bin' "$i" "$i" "$i" "$i")" ]]
done
deactivate_recorded_binds
[[ $(<"$ROMS_ROOT/arcade/save.srm") == local && ! -e "$ROMS_ROOT/psx/Game 1.m3u" ]]
echo stress-ok
