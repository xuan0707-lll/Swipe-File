#!/usr/bin/env bash
# Local tests only. Use disposable databases, loopback, and simulated OS replies.
set -euo pipefail
cd "$(dirname "$0")/.."
tools_dir="${INSPIRATION_TOOLS:-$HOME/.local/share/inspiration-next-tools}"
export PATH="$tools_dir/flutter/bin:$tools_dir/bin:$PATH"
export FLUTTER_SUPPRESS_ANALYTICS=true DART_SUPPRESS_ANALYTICS=true
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

python3 -B tool/verify_brand.py "$@"
if grep -nE '已添加，验证并继续|把验证文字复制到剪贴板|重新检测控制中心|验证已有指令' \
    README.md INSTALL.md docs/使用说明.md app/ios/README.md app/lib/guide.dart; then
  echo '发现旧版的剪贴板验证步骤，请核对手机引导和说明。' >&2
  exit 1
fi
python3 -B test/test_update_sizes.py
python3 -B -m unittest discover -s worker/tests -p 'test_extractors.py'
python3 -B -m unittest discover -s worker/tests -p 'test_windows_models.py'
dart run test/capture_title.dart
dart run test/update.dart
(
  cd app
  flutter --no-version-check test --no-pub -r expanded \
    test/phone_startup_test.dart test/settings_phone_test.dart \
    test/platform_guide_test.dart test/capture_shortcut_test.dart \
    test/list_rows_test.dart test/settings_desktop_test.dart test/model_setup_test.dart \
    test/update_test.dart test/mobile_acceptance_test.dart
)
if [[ "$(uname -s)" == Darwin ]]; then
  bash app/ios/Checks/verify.sh
else
  echo '当前系统跳过 iOS 原生测试，请在 Mac 上另跑。'
fi
