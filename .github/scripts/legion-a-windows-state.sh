#!/usr/bin/env bash
set -euo pipefail
# Fork-only (divramod/blaze, legion-a-windows.yml): carry a release build across rounds of the 6 h
# job cap. `save <dir>` packs the blaze home (all but what setup and prepare make again) and
# target/release into zstd parts under <dir> (an artifact), with the list of home entries it holds;
# `restore <dir>` replaces those entries whole (a store is never merged into another) after prepare,
# so the round's scripts are built and run in the fresh home first, as in round 1.
export LC_ALL=C
die() { echo "::error::$*" >&2; exit 1; }

# Made again by .github/actions/blaze (bin, bins, toolchain with the clang shelf) and prepare (v2 link).
skip_entries=" bin bins toolchain v2 "
# The entries of states saved before the list was written (run 49043534116's legion-a-windows-state-1).
old_entries=(store sources proc-macro build-script native-code-v1 native-sysroot-v1 warm-toolchain c-cache sdk-answers pgo)
part_size=1900m

pack() {
  local root=$1 name=$2 dir=$3
  shift 3
  (( $# > 0 )) || return 0
  tar -C "$root" -cf - "$@" | zstd -T0 -3 -q | split -b "$part_size" -d -a 3 - "$dir/$name.tar.zst."
}

unpack() {
  local root=$1 name=$2 dir=$3 parts
  parts=("$dir/$name".tar.zst.*)
  [[ -e "${parts[0]}" ]] || return 0
  mkdir -p "$root"
  cat "${parts[@]}" | zstd -d -q | tar -C "$root" -xf -
}

summary() {
  echo "$1: $(du -sh "$2" | cut -f1) in $(find "$2" -type f | wc -l | tr -d ' ') file(s); disk: $(df -h --output=avail "$HOME" | tail -1 | tr -d ' ') free" |
    tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
}

save_state() {
  local entry entries=()
  rm -rf "$dir"
  mkdir -p "$dir"
  for entry in "$HOME"/.blaze/* "$HOME"/.blaze/.[!.]*; do
    [[ -e "$entry" ]] || continue
    entry=${entry##*/}
    if [[ "$skip_entries" != *" $entry "* ]]; then entries+=("$entry"); fi
  done
  printf '%s\n' "${entries[@]}" > "$dir/home-entries.txt"
  echo "home entries: ${entries[*]}" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  pack "$HOME/.blaze" blaze-home "$dir" "${entries[@]}"
  if [[ -d target/release ]]; then pack "$PWD" target "$dir" target/release; fi
  summary "state saved" "$dir"
}

restore_state() {
  local entry entries=()
  [[ -d "$dir" ]] || die "no state at $dir"
  summary "state restored" "$dir"
  if [[ -f "$dir/home-entries.txt" ]]; then
    while IFS= read -r entry; do
      if [[ -n "$entry" ]]; then entries+=("$entry"); fi
    done < "$dir/home-entries.txt"
  else
    entries=("${old_entries[@]}")
  fi
  for entry in "${entries[@]}"; do
    [[ "$entry" != */* && "$entry" != . && "$entry" != .. ]] || die "bad home entry '$entry'"
    rm -rf "${HOME:?}/.blaze/$entry"
  done
  rm -rf target/release
  unpack "$HOME/.blaze" blaze-home "$dir"
  unpack "$PWD" target "$dir"
  rm -rf "$dir"
}

[[ $# == 2 ]] || die "usage: legion-a-windows-state.sh save|restore <dir>"
dir=$2
case "$1" in
  save) save_state ;;
  restore) restore_state ;;
  *) die "expected save or restore" ;;
esac
