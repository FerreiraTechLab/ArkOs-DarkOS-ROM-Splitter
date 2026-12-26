#!/usr/bin/env bash
set -eu
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export ROMS2_BASE_DIR="$root/app" ROMS_ROOT="$root/sd1" ROMS2_ROOT="$root/sd2" ROMS2_DEMO=0
cd "$(dirname "$0")/.."
for lib in common games mount groups; do source "lib/$lib.sh"; done
ensure_runtime_dirs
mkdir -p "$ROMS_ROOT/nes" "$ROMS2_ROOT/nes"
mount_sd2(){ set_active_card_id test; }
mountpoint(){ return 1; }
calls=0
run_root(){
  [[ $1 == mount && $2 == --bind && -f "$4" ]] || return 1
  calls=$((calls+1))
}
active_bind_add(){ echo "Unexpected registry rewrite" >&2; exit 1; }
echo save > "$ROMS_ROOT/nes/existing"
echo game > "$ROMS2_ROOT/nes/existing"
{
  for ((n=1;n<=2000;n++)); do
    echo game > "$ROMS2_ROOT/nes/Game $n"
    printf 'nes/Game %s\tfile\n' "$n"
  done
  printf 'nes/Game 1\tfile\nnes/missing\tfile\nnes/existing\tfile\n'
} > "$ROMS2_ROOT/.roms2-manifest.tsv"
activate_inserted_sd2
[[ $calls == 2000 && $SWITCH_NEW_BINDS == 2000 && $SWITCH_CONFLICTS == 1 && $SWITCH_MISSING == 1 ]]
[[ $(wc -l < "$(active_binds_file)") == 2000 && $(<"$ROMS_ROOT/nes/existing") == save ]]
echo large-manifest-ok
