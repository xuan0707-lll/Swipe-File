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

预览包含 Flutter 运行环境和新版 worker 源码。传入独立媒体环境后，构建脚本一并打包 ffmpeg 和 yt-dlp 依赖，不将原始素材或模型装入包内。构建时检测到项目内的 `.runtime/whisper/bin/python` 和 `.runtime/whisper-model` 后，会记录这台 Mac 上运行环境的绝对路径。此环境使用 Python 3.13 和 mlx-whisper 0.4.3，模型目录包含 config.json 与 weights.safetensors。保留它们即可脱离 uv 临时缓存使用，移动项目后应重新构建。yt-dlp 默认使用用户目录中的 uv Python 3.13，可用 INSPIRATION_PYTHON 指向现有兼容解释器。

本机预览使用 ad-hoc 签名，未公证。公开分发前还要核实外部依赖许可、正式签名以及运行环境安装策略。
