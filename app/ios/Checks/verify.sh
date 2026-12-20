#!/bin/bash
# Run on a Mac from a checkout with Dart dependencies already resolved.
# No Flutter scene, connected device, system clipboard, or real pairing involved.
set -euo pipefail
cd "$(dirname "$0")/../../.."
# Setup must never inspect or replace the user's pasteboard, or execute an
# arbitrary shortcut by name. The user's actual capture action is separate.
if grep -En 'UIPasteboard|beginCaptureShortcutCheck|run-shortcut' app/ios/Runner/InspirationNative.swift ||
   grep -En 'beginCaptureShortcutCheck|Clipboard[.]|run-shortcut' app/lib/{setup,capture_shortcut}.dart; then
    echo "Unexpected pasteboard or Shortcuts invocation in setup" >&2
    exit 1
fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/inspiration-one-tap.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
export CLANG_MODULE_CACHE_PATH="$tmp/modules"
export DART_SUPPRESS_ANALYTICS=true
compiler=(swiftc -swift-version 6 -target "$(uname -m)-apple-macos13.0" -parse-as-library)
"${compiler[@]}" -emit-module -emit-object -module-name InspirationCapture \
  -emit-module-path "$tmp/InspirationCapture.swiftmodule" -o "$tmp/Capture.o" \
  apple/Sources/InspirationCapture/Capture.swift
"${compiler[@]}" -I "$tmp" "$tmp/Capture.o" apple/iOS/SaveInspirationIntent.swift \
  app/ios/Runner/{DeviceKeychain,PendingSync,SyncPendingIntent}.swift \
  app/ios/Checks/OneTap.swift -o "$tmp/one-tap"
"${compiler[@]}" -o "$tmp/check-pending" tool/ios/CheckPendingSync.swift app/ios/Runner/PendingSync.swift
dart run app/ios/Checks/one_tap.dart "$tmp/one-tap"
dart run tool/ios/check_pending.dart "$tmp/check-pending"
if [[ "${1:-}" == "--speech" ]]; then
    export CHECK_SWIFT_ONE_TAP="$tmp/one-tap"
    (cd app && flutter --no-version-check test --no-pub test/receive_test.dart)
fi
