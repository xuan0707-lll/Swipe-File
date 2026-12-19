#!/bin/sh
# Local package only; no network, signing, deployment, or app container access.
set -eu
cd "$(dirname "$0")"
root=$(mktemp -d "${TMPDIR:-/tmp}/inspiration-check.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
export CLANG_MODULE_CACHE_PATH="$root/modules" SWIFTPM_MODULECACHE_OVERRIDE="$root/modules" HOME="$root"
set -- --scratch-path "$root/build" --cache-path "$root/cache" --config-path "$root/config" --security-path "$root/security" --disable-xctest
plugins="$(dirname "$(xcrun -f swiftc)")/../lib/swift/host/plugins/testing"
if [ -f "$plugins/libTestingMacros.dylib" ]; then
    set -- "$@" -Xswiftc -plugin-path -Xswiftc "$plugins"
fi
swift test "$@"
# Only a host type check. The iOS target and Shortcuts registration need Xcode and an iPhone.
swiftc -swift-version 6 -target "$(uname -m)-apple-macos13.0" -typecheck -I "$root/build/debug" -I "$root/build/debug/Modules" iOS/SaveInspirationIntent.swift \
    ../app/ios/Runner/DeviceKeychain.swift ../app/ios/Runner/PendingSync.swift \
    ../app/ios/Runner/SyncPendingIntent.swift
"$root/build/debug/capture-cli" --output "$root/Inbox" '样例 https://b23.tv/OfflineDemo' '示例批注' > "$root/output"
test "$(cat "$root/output")" = "$(cat "$root/Inbox/"*.json)"
if "$root/build/debug/capture-cli" --output "$root/Invalid" '不含链接' >/dev/null; then exit 1; fi
test ! -e "$root/Invalid"
echo "Swift CLI and host AppIntent type check passed."
