#!/bin/bash
# Self-contained Android toolchain for this project. Nothing is installed system-wide.
#   tool/android/setup.sh base      JDK 21 + Android SDK (platform 36, build-tools, NDK) + flutter config
#   tool/android/setup.sh emulator  emulator + arm64 system image + AVD "inbox-test"
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
T=${INSPIRATION_TOOLS:-$HOME/.local/share/inspiration-next-tools}
SDK=$T/android-sdk
export JAVA_HOME=$T/jdk/Contents/Home
mkdir -p "$T"
sm() { "$SDK/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$SDK" "$@"; }
case "${1:-base}" in
base)
    if [ ! -x "$JAVA_HOME/bin/java" ]; then
        read -r url sum < <(/usr/bin/python3 "$here/sdk_meta.py" jdk)
        tmp=$(mktemp -d)
        curl -fL --retry 3 -o "$tmp/jdk.tar.gz" "$url"
        echo "$sum  $tmp/jdk.tar.gz" | shasum -a 256 -c -
        tar -xzf "$tmp/jdk.tar.gz" -C "$tmp"
        rm -rf "$T/jdk" && mv "$tmp"/jdk-21* "$T/jdk" && rm -rf "$tmp"
    fi
    if [ ! -x "$SDK/cmdline-tools/latest/bin/sdkmanager" ]; then
        read -r url sum < <(/usr/bin/python3 "$here/sdk_meta.py" cmdline)
        tmp=$(mktemp -d)
        curl -fL --retry 3 -o "$tmp/clt.zip" "$url"
        echo "$sum  $tmp/clt.zip" | shasum -a 1 -c -
        unzip -q "$tmp/clt.zip" -d "$tmp"
        mkdir -p "$SDK/cmdline-tools" && rm -rf "$SDK/cmdline-tools/latest"
        mv "$tmp/cmdline-tools" "$SDK/cmdline-tools/latest" && rm -rf "$tmp"
    fi
    yes | sm --licenses >/dev/null || true
    sm "platform-tools" "platforms;android-36" "build-tools;36.0.0" "ndk;28.2.13676358"
    "$T/flutter/bin/flutter" config --android-sdk "$SDK" --jdk-dir "$JAVA_HOME" >/dev/null
    "$JAVA_HOME/bin/java" -version 2>&1 | head -1
    echo ANDROID_BASE_READY ;;
emulator)
    for api in 36 35; do
        img="system-images;android-$api;google_apis;arm64-v8a"
        if sm "emulator" "$img"; then break; fi
    done
    echo no | "$SDK/cmdline-tools/latest/bin/avdmanager" create avd -n inbox-test -k "$img" -d pixel_7 --force
    echo "ANDROID_EMULATOR_READY $img" ;;
esac
