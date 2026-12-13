#!/usr/bin/env bash
set -euo pipefail
# Fork-only (divramod/blaze, legion-a-windows.yml): carry a release build across rounds of the 6 h
# job cap. `save <dir>` packs the blaze home's incremental store and target/release into zstd parts
# under <dir> (an artifact); `restore <dir>` unpacks them before the next round's setup.
export LC_ALL=C
die() { echo "::error::$*" >&2; exit 1; }

home_dirs=(store sources proc-macro build-script native-code-v1 native-sysroot-v1 warm-toolchain c-cache sdk-answers pgo)
part_size=1900m

pack() {
  local root=$1 name=$2 dir=$3
  shift 3
  local present=() path
  for path in "$@"; do
    if [[ -e "$root/$path" ]]; then present+=("$path"); fi
  done
  (( ${#present[@]} > 0 )) || return 0
  tar -C "$root" -cf - "${present[@]}" | zstd -T0 -3 -q | split -b "$part_size" -d -a 3 - "$dir/$name.tar.zst."
}

unpack() {
  local root=$1 name=$2 dir=$3 parts
  parts=("$dir/$name".tar.zst.*)
  [[ -e "${parts[0]}" ]] || return 0
  mkdir -p "$root"
  cat "${parts[@]}" | zstd -d -q | tar -C "$root" -xf -
}

summary() {
  echo "$1: $(du -sh "$2" | cut -f1) in $(find "$2" -type f | wc -l | tr -d ' ') part(s); disk: $(df -h --output=avail "$HOME" | tail -1 | tr -d ' ') free" |
    tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
}

[[ $# == 2 ]] || die "usage: legion-a-windows-state.sh save|restore <dir>"
dir=$2
case "$1" in
  save)
    rm -rf "$dir"
    mkdir -p "$dir"
    pack "$HOME/.blaze" blaze-home "$dir" "${home_dirs[@]}"
    pack "$PWD" target "$dir" target/release
    summary "state saved" "$dir"
    ;;
  restore)
    [[ -d "$dir" ]] || die "no state at $dir"
    summary "state restored" "$dir"
    unpack "$HOME/.blaze" blaze-home "$dir"
    unpack "$PWD" target "$dir"
    rm -rf "$dir"
    ;;
  *) die "expected save or restore" ;;
esac
