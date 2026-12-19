# Apple Silicon Mac 本机预览

这个脚本用 Flutter 的 macOS 资源构建目标生成 App.framework 和 FlutterMacOS.framework，再用系统 Swift 编译一个最小的原生宿主。窗口内容来自 app/lib/main.dart。此方案适合没有原生 Flutter 插件的本地开发版，后续引入此类插件需要注册插件并链接相应框架。iOS 构建仍需完整版 Xcode。

## 使用方式

在新版仓库根目录设置 FLUTTER_ROOT 和 PUB_CACHE。使用独立媒体环境时，INSPIRATION_MEDIA_ROOT 指向按 worker/README.md 准备好的目录。下列命令中的环境变量指向已准备好的本机目录。

```sh
(cd app && "$FLUTTER_ROOT/bin/flutter" pub get)
tool/mac/build.sh
```

构建脚本只从项目读取源码，使用临时副本离线解析依赖。默认编译 Release，调试需要时可以运行 `BUILD_MODE=debug tool/mac/build.sh`。输出为 `dist/灵感库·预览版.app`，拥有专用标识符 `com.inspirationinbox.next.dev`，重新打包前应退出正在使用的预览版。成功签名和校验后才会替换同名、同标识符的构建产物。不会自动启动、安装或登记登录项。

## 验收范围

在已打开预览窗口且允许屏幕录制的环境中，可以用 `tool/mac/snapshot.sh /private/tmp/inspiration-preview.png` 保存预览图。必须提供尚未使用的文件名，脚本只选取指定标识符的应用窗口。

指定媒体环境后，桌面包会包含独立的 Python 3.13、yt-dlp 和 FFmpeg。模型在用户首次使用相关功能时另行安装。构建脚本会在隔离环境中检查媒体工具并处理离线样本，安装包不记录开发机的模型路径。

## 构建公开预览版

Mac 版采用本机签名，未经 Apple 公证。使用 [0.4.6 版媒体工具源码](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-FFmpeg-Source-0.4.6.zip)时，解压后按随附说明编译 FFmpeg，再将可执行文件与许可证放在同一目录。以下命令在项目根目录运行，`media_src` 指向解压后的源码目录。

```sh
export SWIPE_FFMPEG_DIR="$(mktemp -d)"
cp "$media_src/ffmpeg-9.0/ffmpeg" "$SWIPE_FFMPEG_DIR/ffmpeg"
cp "$media_src/COPYING.LGPLv2.1" "$SWIPE_FFMPEG_DIR/FFmpeg-LICENSE"
cp "$media_src/dav1d-LICENSE" "$SWIPE_FFMPEG_DIR/dav1d-LICENSE"
export SWIPE_DISTRIBUTION_BUILD=1
tool/mac/build.sh
```

请先设置 `INSPIRATION_MEDIA_ROOT` 和 `SWIPE_PYTHON_ROOT`，分别指向[媒体工具环境](../../worker/README.md#mac-独立媒体工具)和可独立运行的 Python 3.13 根目录。若要包含 iPhone 安装功能，构建前还需准备[签名组件和未签名的 iPhone 包](../signing/README.md#构建和检查)。仅构建桌面端时可省略这一步。
