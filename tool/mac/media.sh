#!/bin/bash
# Embed only the two offline media dependencies, not a development venv or any model.
set -euo pipefail
media=${1:?expected isolated media directory}
contents=${2:?expected destination Contents directory}
site="$media/venv/lib/python3.13/site-packages"
worker="$contents/Resources/worker"
ffmpeg="$media/bin/ffmpeg"
if [[ -n "${SWIPE_FFMPEG_DIR:-}" ]]; then
    ffmpeg="$SWIPE_FFMPEG_DIR/ffmpeg"
    test -s "$SWIPE_FFMPEG_DIR/FFmpeg-LICENSE"
    test -s "$SWIPE_FFMPEG_DIR/dav1d-LICENSE"
elif [[ "${SWIPE_DISTRIBUTION_BUILD:-0}" == 1 ]]; then
    echo 'Set SWIPE_FFMPEG_DIR to the release FFmpeg directory with its license files' >&2
    exit 2
fi
test -x "$ffmpeg"
test -d "$site/yt_dlp"
# Include the relocatable, statically linked Python build. A fresh Mac
# cannot be assumed to have Xcode, uv, or the builder's home directory.
source_py=$(cd "${SWIPE_PYTHON_ROOT:?select the standalone Python 3.13 root}" && pwd -P)
py="$contents/Resources/python"
mkdir -p "$py/bin" "$py/lib/python3.13"
cp -L "$source_py/bin/python3.13" "$py/bin/python3.13"
if otool -L "$py/bin/python3.13" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)' ; then
    echo "Nonportable Python dependencies" >&2; exit 1
fi
rsync -r --exclude='__pycache__' --exclude='*.pyc' --exclude='*.so' --exclude='idlelib' \
    --exclude='tkinter' --exclude='turtledemo' --exclude='ensurepip' --exclude='config-*' \
    "$source_py/lib/python3.13/" "$py/lib/python3.13/"
/usr/bin/python3 -IB - "$py/lib/python3.13" "$source_py" <<'PY'
from pathlib import Path
import sys
for file in Path(sys.argv[1]).glob("_sysconfigdata*.py"):
    text = file.read_text()
    file.write_text("import sys as _sys\n" + text.replace(sys.argv[2], '{__SWIPE_PREFIX__}') +
                    '\nbuild_time_vars = {k: v.replace("{__SWIPE_PREFIX__}", _sys.prefix) if isinstance(v, str) else v for k,v in build_time_vars.items()}\n')
PY
codesign --force --sign - --timestamp=none "$py/bin/python3.13"
"$py/bin/python3.13" -IB -c 'import os,sys,sysconfig,pip,ssl,sqlite3,zipfile; assert os.path.samefile(sys.prefix, sys.argv[1]) and os.path.samefile(sysconfig.get_config_var("BINDIR"), sys.prefix + "/bin")' "$py"
mkdir -p "$contents/Helpers" "$worker/.tools" "$worker/python"
cp -L "$ffmpeg" "$contents/Helpers/ffmpeg"
chmod 755 "$contents/Helpers/ffmpeg"
codesign --force --sign - --timestamp=none "$contents/Helpers/ffmpeg"
cat > "$worker/.tools/ffmpeg" <<'LAUNCHER'
#!/bin/sh
exec "$(dirname "$0")/../../../Helpers/ffmpeg" "$@"
LAUNCHER
cat > "$worker/.tools/yt-dlp" <<'LAUNCHER'
#!/bin/sh
set -eu
python="$(dirname "$0")/../../python/bin/python3.13"
exec "$python" -IBS -c 'import sys; sys.path.insert(0, sys.argv.pop(1)); from yt_dlp import main; main()' "$(dirname "$0")/../python" "$@"
LAUNCHER
chmod 755 "$worker/.tools/"*
rsync -r --exclude='__pycache__' --exclude='*.pyc' "$site/yt_dlp" "$worker/python/"
# Keep the upstream extractor registry importable, but do not ship static
# API credentials for a service outside the three supported platforms.
/usr/bin/python3 -IB - "$worker/python/yt_dlp/extractor/shahid.py" <<'PY'
from pathlib import Path
import re
import sys
p = Path(sys.argv[1])
if p.is_file():
    text = p.read_text(encoding='utf-8')
    text = re.sub(r"""(?m)^(\s*(?:_AWS_API_KEY\s*=|['"](?:access_key|secret_key)['"]:)\s*)['"][^'"\r\n]+['"]""",
                  r"\g<1>''", text)
    if re.search('AKIA[A-Z0-9]{16}', text):
        raise ValueError('Unredacted third-party key in the media bundle')
    compile(text, str(p), 'exec')
    p.write_text(text, encoding='utf-8')
PY
cp "$site"/yt_dlp-*.dist-info/licenses/LICENSE "$worker/python/yt-dlp-LICENSE"
if [[ -n "${SWIPE_FFMPEG_DIR:-}" ]]; then
    cp "$SWIPE_FFMPEG_DIR/FFmpeg-LICENSE" "$SWIPE_FFMPEG_DIR/dav1d-LICENSE" "$worker/python/"
else
    cp "$site"/imageio_ffmpeg-*.dist-info/licenses/LICENSE "$worker/python/imageio-ffmpeg-LICENSE"
fi
"$worker/.tools/ffmpeg" -version | sed -n '1p'
"$worker/.tools/yt-dlp" --ignore-config --no-cache-dir --version
