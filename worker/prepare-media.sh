#!/bin/sh
# Separate, repeatable macOS dependency setup. Does not change system Python or the old installation.
set -eu
root=${1:?请传入新版媒体工具的独立绝对路径}
case "$root" in /*) ;; *) echo "需要绝对路径。" >&2; exit 1;; esac
if [ "$root" = / ] || [ -L "$root" ]; then
    echo "需要独立的普通目录。" >&2
    exit 1
fi
source_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$root/bin"
if [ ! -e "$root/venv/pyvenv.cfg" ]; then
    uv --cache-dir "$root/cache" venv --no-config --no-project \
        --no-python-downloads --python "${INSPIRATION_PYTHON:-3.13}" "$root/venv"
fi
uv --cache-dir "$root/cache" pip install --python "$root/venv/bin/python" \
    --no-config --only-binary :all: -r "$source_dir/media-requirements.txt"
ffmpeg=$("$root/venv/bin/python" -IB -c 'import pathlib, imageio_ffmpeg
files = [p for p in (pathlib.Path(imageio_ffmpeg.__file__).parent / "binaries").glob("ffmpeg-*") if p.is_file()]
if len(files) != 1:
    raise ValueError("未取得独立 ffmpeg")
print(files[0])')
link_tool() {
    source_file=$1
    destination=$2
    if [ ! -e "$destination" ]; then
        ln -s "$source_file" "$destination"
    elif [ ! -L "$destination" ] || [ "$(readlink "$destination")" != "$source_file" ]; then
        echo "目录中存在其他工具，请选用新目录。" >&2
        exit 1
    fi
}
link_tool "$ffmpeg" "$root/bin/ffmpeg"
link_tool "$root/venv/bin/yt-dlp" "$root/bin/yt-dlp"
"$root/bin/ffmpeg" -version | head -1
"$root/bin/yt-dlp" --ignore-config --no-cache-dir --version
printf 'INSPIRATION_MEDIA_ROOT=%s\n' "$root"
