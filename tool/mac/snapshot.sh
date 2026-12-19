#!/bin/bash
# Capture only an already-open preview window. Do not launch, activate or change system settings.
set -euo pipefail
out=${1:?pass a new PNG file path}
[[ "$out" == *.png && ! -e "$out" ]] || { echo 'Provide a new .png path.' >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd -P)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/inspiration-window.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
if ! id=$(swift -module-cache-path "$scratch/modules" "$here/WindowID.swift"); then
    echo 'Preview window is unavailable.' >&2
    exit 1
fi
[[ "$id" =~ ^[1-9][0-9]*$ ]] || exit 2
/usr/sbin/screencapture -x -o -l "$id" "$out"
