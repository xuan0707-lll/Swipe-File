#!/bin/bash
# Build a local Apple Silicon Flutter preview without an Xcode project or a full Xcode installation.
set -euo pipefail
[[ $(uname -sm) == 'Darwin arm64' ]] || { echo "Requires Apple Silicon macOS." >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd -P)
repo=$(cd "$here/../.." && pwd -P)
src=${PREVIEW_SOURCE:-"$repo"}
dest=${PREVIEW_DEST:-"$repo/dist"}
mode=${BUILD_MODE:-release}
if [[ "${SWIPE_DISTRIBUTION_BUILD:-0}" == 1 ]]; then
    [[ "$mode" == release && -n "${INSPIRATION_MEDIA_ROOT:-}" ]] || {
        echo 'Distribution requires release mode and bundled media tools' >&2; exit 2;
    }
fi
case "$mode" in debug|release) ;; *) echo 'Use BUILD_MODE=debug or release' >&2; exit 2;; esac
: "${FLUTTER_ROOT:?Set FLUTTER_ROOT to the verified Flutter SDK path}"
test -x "$FLUTTER_ROOT/bin/flutter"
test -f "$src/app/lib/main.dart"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/inspiration-mac.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
export COPYFILE_DISABLE=1
export CI=true FLUTTER_SUPPRESS_ANALYTICS=true DART_SUPPRESS_ANALYTICS=true
export CLANG_MODULE_CACHE_PATH="$scratch/clang"
export PUB_CACHE=${PUB_CACHE:-"$HOME/.pub-cache"}
export SWIPE_PYTHON_ROOT=${SWIPE_PYTHON_ROOT:-"$HOME/.local/share/uv/python/cpython-3.13-macos-aarch64-none"}
export HOME="$scratch/home"
mkdir -p "$scratch/src/app" "$scratch/src/transport" "$scratch/out" "$HOME"
# All Flutter tool metadata gets written to the scratch tree, never to the working copies.
for part in . app transport; do
    cp -R "$src/$part/lib" "$src/$part/pubspec.yaml" "$scratch/src/$part/"
    if [ -f "$src/$part/pubspec.lock" ]; then cp "$src/$part/pubspec.lock" "$scratch/src/$part/"; fi
done
cp -R "$src/app/assets" "$scratch/src/app/"
cd "$scratch/src/app"
flutter="$FLUTTER_ROOT/bin/flutter"
"$flutter" --no-version-check pub get --offline
# Optional local preview or pinned, on-demand GitHub asset. Default builds
# contain neither a phone package nor a third-party signing tool.
ipa=${IPHONE_IPA:-}
ipa_url=${IPHONE_IPA_URL:-}
ipa_hash=${IPHONE_IPA_SHA256:-}
if [[ -n "$ipa" ]]; then
    [[ "$ipa" == /* && -f "$ipa" && -z "$ipa_url" ]] || exit 2
    ipa_hash=$(shasum -a 256 "$ipa" | cut -d' ' -f1)
elif [[ -n "$ipa_hash$ipa_url" ]]; then
    [[ "$ipa_url" == https://github.com/*/releases/download/* && "$ipa_hash" =~ ^[0-9a-f]{64}$ ]] || exit 2
fi
signer_hash=
if [[ -n "$ipa$ipa_url" ]]; then
    [[ -x "${IPHONE_SIGNER:-}" && -n "${IPHONE_SIGNER_SHA256:-}" ]] || { echo 'Protected iPhone signer required' >&2; exit 2; }
    cp "$IPHONE_SIGNER" "$scratch/SwipeFileSigner"
    [[ $(shasum -a 256 "$scratch/SwipeFileSigner" | cut -d' ' -f1) == "$IPHONE_SIGNER_SHA256" ]] || exit 2
    codesign --force --sign - --timestamp=none "$scratch/SwipeFileSigner"
    signer_hash=$(shasum -a 256 "$scratch/SwipeFileSigner" | cut -d' ' -f1)
fi
signer_define=$(printf 'IPHONE_SIGNER_SHA256=%s' "$signer_hash" | base64 | tr -d '\n')
hash_define=$(printf 'IPHONE_IPA_SHA256=%s' "$ipa_hash" | base64 | tr -d '\n')
url_define=$(printf 'IPHONE_IPA_URL=%s' "$ipa_url" | base64 | tr -d '\n')
"$flutter" --no-version-check assemble --output="$scratch/out" \
    --dart-define="$hash_define" --dart-define="$url_define" --dart-define="$signer_define" \
    -dTargetFile=lib/main.dart -dTargetPlatform=darwin -dBuildMode="$mode" \
    -dConfiguration="$mode" -dDarwinArchs=arm64 -dTreeShakeIcons=false \
    -dSdkRoot="$(xcrun --sdk macosx --show-sdk-path)" "${mode}_macos_bundle_flutter_assets"

name='灵感库·预览版.app'
contents="$scratch/$name/Contents"
resources="$contents/Resources"
frameworks="$contents/Frameworks"
mkdir -p "$frameworks" "$resources" "$contents/MacOS"
cp "$here/Info.plist" "$contents/Info.plist"
for framework in App FlutterMacOS; do
    ditto --norsrc --noextattr "$scratch/out/$framework.framework" "$frameworks/$framework.framework"
done
swiftc -parse-as-library -target arm64-apple-macos13.0 -O -F "$frameworks" -framework FlutterMacOS \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    "$here/PreviewHost.swift" "$here/DiscoveryBridge.swift" "$here/CaptureHotKey.swift" "$here/HotKeySetting.swift" \
    "$repo/apple_discovery/Sources/InboxDiscovery/Discovery.swift" -o "$contents/MacOS/InspirationNext"
for framework in App FlutterMacOS; do
    binary="$frameworks/$framework.framework/Versions/A/$framework"
    lipo -verify_arch arm64 "$binary"
    codesign --force --sign - --timestamp=none "$frameworks/$framework.framework"
done

icons="$scratch/AppIcon.iconset"
mkdir -p "$icons"
for base in 16 32 128 256 512; do
    sips -z "$base" "$base" assets/icon.png --out "$icons/icon_${base}x${base}.png" >/dev/null
    sips -z "$((base*2))" "$((base*2))" assets/icon.png --out "$icons/icon_${base}x${base}@2x.png" >/dev/null
done
if ! iconutil -c icns "$icons" -o "$resources/AppIcon.icns" 2>/dev/null; then
    # Some CLT sandboxes can't access icon services. Pack the existing PNGs as ICNS chunks.
    /usr/bin/python3 - "$icons" "$resources/AppIcon.icns" <<'PY'
from pathlib import Path
import struct, sys
def chunk(tag, data):
    return struct.pack(">4sI", tag.encode("ascii"), 8 + len(data)) + data
sizes = [(16,"icp4","ic11"),(32,"icp5","ic12"),(128,"ic07","ic13"),
         (256,"ic08","ic14"),(512,"ic09","ic10")]
data = b""
for size, standard, retina in sizes:
    for suffix, tag in [("",standard),("@2x",retina)]:
        png = (Path(sys.argv[1]) / f"icon_{size}x{size}{suffix}.png").read_bytes()
        assert png.startswith(b"\x89PNG")
        data += chunk(tag, png)
Path(sys.argv[2]).write_bytes(chunk("icns", data))
PY
fi

cp "$repo/app/assets/capture.wav" "$resources/capture.wav"
if [[ -n "$ipa" ]]; then cp "$ipa" "$resources/Inspiration-iPhone.ipa"; fi
/usr/bin/python3 -IB "$repo/browser/package.py" --bundle-in "$resources"

worker="$resources/worker"
mkdir -p "$worker"
for file in engine.py material.py note_format.py note_format.json models.py windows_audio.py sources.py wechat.py process.py summarize.py transcribe_mlx.py describe_frames.py read_frames.swift LICENSE media-requirements.txt; do
    cp "$src/worker/$file" "$worker/"
done
cp -R "$src/worker/fixtures" "$worker/"
mkdir -p "$contents/Helpers"
if [[ -n "$signer_hash" ]]; then
    cp "$scratch/SwipeFileSigner" "$contents/Helpers/"
    cp "$repo/tool/signing/LICENSE" "$resources/Sidelight-LICENSE"
fi
swiftc -target arm64-apple-macos13.0 -O "$worker/read_frames.swift" -o "$contents/Helpers/read-frames"
codesign --force --sign - --timestamp=none "$contents/Helpers/read-frames"
if [ -n "${INSPIRATION_MEDIA_ROOT:-}" ]; then
    bash "$here/media.sh" "$INSPIRATION_MEDIA_ROOT" "$contents"
    # Model status and fixture transcription must work with only the packaged
    # interpreter, a fresh home and system tools, including on an offline Mac.
    packaged="$resources/python/bin/python3.13"
    env -i HOME="$HOME" PATH=/usr/bin:/bin "$packaged" -IB "$worker/models.py" |
        "$packaged" -IB -c 'import json,sys; assert json.load(sys.stdin)["media"]'
    printf '%s' '{"url":"https://www.bilibili.com/video/BV1xx411c7mD"}' |
        env -i HOME="$HOME" PATH=/usr/bin:/bin "$packaged" -B "$worker/process.py" --fixture |
        "$packaged" -IB -c 'import json,sys; assert json.load(sys.stdin)["status"] == "ready"'
fi
# The packaged worker resolves models only on the user's computer.
test ! -e "$worker/local-runtime.txt"
printf '%s' '{"url":"https://www.bilibili.com/video/BV1xx411c7mD"}' | \
    /usr/bin/python3 -B "$worker/process.py" --fixture | \
    /usr/bin/python3 -c 'import json,sys; assert json.load(sys.stdin)["status"] == "ready"'
codesign --force --sign - --timestamp=none "$scratch/$name"
codesign --verify --deep --strict --verbose=2 "$scratch/$name"
mkdir -p "$dest"
# Never replace another app or install into /Applications.
if [[ -e "$dest/$name" ]]; then
    [[ ! -L "$dest/$name" && $(plutil -extract CFBundleIdentifier raw "$dest/$name/Contents/Info.plist") == com.inspirationinbox.next.dev ]] || exit 3
    mv "$dest/$name" "$scratch/previous.app"
fi
if ! mv "$scratch/$name" "$dest/$name"; then
    if [[ -d "$scratch/previous.app" ]]; then mv "$scratch/previous.app" "$dest/$name"; fi
    exit 1
fi
echo "Built $dest/$name"
