#!/usr/bin/env bash
# Run normally for planner checks. For real binds use only in a disposable
# VM with unshare -m --propagation private bash tests/hybrid.sh --vm.
set -eu
cd "$(dirname "$0")/.."
root=$(mktemp -d)
export ROMS_ROOT="$root/sd1" ROMS2_ROOT="$root/sd2" ROMS2_BASE_DIR="$root/app" ROMS2_HYBRID=1 ROMS2_DEMO=0
for lib in common devices mount games groups transfer; do source "lib/$lib.sh"; done
ensure_runtime_dirs
mount_sd2(){ CURRENT_SD2_UUID=test; set_active_card_id test; }
for sys in nes snes gba; do
  mkdir -p "$ROMS_ROOT/$sys" "$ROMS2_ROOT/$sys"
  for i in {1..8}; do
    echo "$i" > "$ROMS2_ROOT/$sys/Game $i.zip"
    printf '%s/Game %s.zip\tfile\n' "$sys" "$i"
  done
done > "$ROMS2_ROOT/.roms2-manifest.tsv"
echo save > "$ROMS_ROOT/snes/keep.srm"
echo secret > "$ROMS2_ROOT/gba/.hidden"
if [[ ${1:-} != --vm ]]; then
  trap 'rm -rf -- "$root"' EXIT
  run_root(){ [[ "$1" == mount && "$2" == --bind ]]; }
  declare -A grouped=()
  plan_system_binds "$ROMS2_ROOT/.roms2-manifest.tsv" "$(active_binds_file)" test
  [[ ${#grouped[@]} == 1 && ${grouped[nes]} == 1 ]]
  grouped=()
  run_root(){ return 1; }
  plan_system_binds "$ROMS2_ROOT/.roms2-manifest.tsv" "$(active_binds_file)" test
  [[ ${#grouped[@]} == 0 ]]
  echo hybrid-planner-ok
  exit 0
fi
[[ $EUID == 0 && ! /proc/self/ns/mnt -ef /proc/1/ns/mnt ]]
activate_inserted_sd2
[[ $SWITCH_BOUND == 24 && $SWITCH_CONFLICTS == 0 && $(wc -l < "$(active_binds_file)") == 17 ]]
mountpoint -q "$ROMS_ROOT/nes"
mountpoint -q "$ROMS_ROOT/snes/Game 1.zip"
[[ ! -e "$ROMS_ROOT/gba/.hidden" && $(<"$ROMS_ROOT/snes/keep.srm") == save ]]
[[ $(item_location 'nes/Game 1.zip') == SD2 ]]
copy_with_progress(){ cp -- "$1" "$2"; }
verify_copy_with_progress(){ cmp "$1" "$2"; }
show_finalizing_transfer(){ :; }
move_to_sd1 'nes/Game 1.zip'
[[ $(item_location 'nes/Game 1.zip') == SD1 && ! -e "$ROMS2_ROOT/nes/Game 1.zip" ]]
[[ $(<"$ROMS_ROOT/nes/Game 1.zip") == 1 && $(<"$ROMS_ROOT/nes/Game 2.zip") == 2 ]]
deactivate_recorded_binds
[[ $(<"$ROMS_ROOT/nes/Game 1.zip") == 1 && ! -e "$ROMS_ROOT/nes/Game 2.zip" ]]
[[ $(<"$ROMS2_ROOT/nes/Game 2.zip") == 2 && $(<"$ROMS_ROOT/snes/keep.srm") == save ]]
echo hybrid-vm-ok
