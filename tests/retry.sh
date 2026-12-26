#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
root=$(mktemp -d)
export ROMS_ROOT="$root/sd1" ROMS2_ROOT="$root/sd2" ROMS2_BASE_DIR="$root/app" ROMS2_DEMO=1
if [[ ${1:-} == --vm ]]; then
  [[ $EUID == 0 && ! /proc/self/ns/mnt -ef /proc/1/ns/mnt ]]
  export ROMS2_DEMO=0
fi
for lib in common devices mount games groups transfer; do source "lib/$lib.sh"; done
ensure_runtime_dirs
mount_sd2(){ CURRENT_SD2_UUID=test; set_active_card_id test; }
mkdir -p "$ROMS_ROOT/psx" "$ROMS2_ROOT/psx"
rel='psx/Test Game.chd'
a=$ROMS_ROOT/$rel
b=$ROMS2_ROOT/$rel
head -c 1048576 /dev/urandom > "$root/reference"
cp "$root/reference" "$a"
echo keep > "$b"
if move_to_sd2 "$rel"; then exit 1; fi
[[ $(cat "$b") == keep ]]
unlink "$b"
for n in 2 1; do
  rc=0
  (
    worker=$BASHPID
    copy_with_progress(){ head -c 65536 "$1" > "$2"; kill -KILL "$worker" "$BASHPID"; }
    move_to_sd$n "$rel"
  ) || rc=$?
  [[ $rc == 137 ]]
  sleep 0.1
  if [[ $n == 2 ]]; then src=$a; dst=$b; else src=$b; dst=$a; fi
  cmp "$src" "$root/reference"
  [[ ! -e "$dst" ]]
  copy_with_progress(){ cp -a -- "$1" "$2"; }
  move_to_sd$n "$rel"
  cmp "$dst" "$root/reference"
  [[ -z $(find "$root" -name "*.partial" -print -quit) ]]
done
copy_with_progress(){ cp "$1" "$2"; echo conflict > "$b"; }
if move_to_sd2 "$rel"; then exit 1; fi
[[ $(cat "$b") == conflict ]]
cmp "$a" "$root/reference"
echo retry-ok
