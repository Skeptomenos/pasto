#!/bin/bash
# Renders scenes to PNGs without opening a window: ui/snap.sh OUT_DIR [dark|light] [SCENE...]
set -euo pipefail
out=${1:?output directory}; theme=${2:-dark}; shift 2 || shift 1
cd "$(dirname "$0")"
mkdir -p "$out"
export TZ=UTC # Dates in previews are local.
cargo build --quiet
bin=${CARGO_TARGET_DIR:-target}/debug/pasto-ui

render() { # window, size, scene
  "$bin" ${1:+--window "$1"} --scene "$3" --theme "$theme" --size "$2" --scale "${SCALE:-1}" --settle \
    --snap "$out/$3-$theme.png" >/dev/null
}

names() { grep -oE '^    \("[a-z0-9-]+"' "$1" | tr -d ' ("'; }
want() { [ $# -eq 1 ] || [[ " ${*:2} " == *" $1 "* ]]; }

for scene in $(names src/drawer/scenes.rs); do want "$scene" "$@" && render drawer 1440x900 "$scene"; done
for scene in $(names src/stack/scenes.rs); do want "$scene" "$@" && render stack 360x440 "$scene"; done
for scene in $(names src/settings/scenes.rs); do want "$scene" "$@" && render "" 680x540 "$scene"; done
exit 0
