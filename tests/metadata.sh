#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
source lib/mount.sh
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
ROMS2_ROOT="$tmp"
mkdir -p "$tmp/nes/images" "$tmp/nes/Collection"
touch "$tmp/nes/gamelist.xml" "$tmp/nes/game.zip"
declare -A expected=([nes/game.zip]=file [nes/Collection]=dir)
ROMS2_ES_METADATA=0
if complete_system "$tmp/nes" 2; then exit 1; fi
ROMS2_ES_METADATA=1
complete_system "$tmp/nes" 2
touch "$tmp/nes/save.srm"
if complete_system "$tmp/nes" 2; then exit 1; fi
echo metadata-ok
