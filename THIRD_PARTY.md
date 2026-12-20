# 第三方组件与许可

本页适用于灵感库 0.4.6 公开预览版（构建 13）。[下载许可及署名文件](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-Notices-0.4.6.zip)可查看各平台随包提供的许可原文。对应源码和构建脚本与安装包一同发布，文件摘要见 [SHA-256 清单](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SHA256SUMS.txt)。

灵感库项目采用 [GPL-3.0-only](LICENSE)。[本地处理程序](worker/LICENSE)及其他单独标明许可的组件沿用原许可。

## 媒体处理

Mac 版通过独立进程调用 [FFmpeg 9.0](https://ffmpeg.org/) 处理音轨、封面和视频画面。该构建使用 LGPL 2.1 或后续版本，AV1 解码使用 BSD 两条款许可的 [dav1d 1.5.2](https://github.com/videolan/dav1d/tree/1.5.2)。[下载媒体工具源码](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-FFmpeg-Source-0.4.6.zip)可获得两份上游源码、许可证和构建脚本。将重新编译的工具放入本地应用的方式见 [Mac 构建说明](tool/mac/README.md#构建公开预览版)。

网页媒体读取使用 [yt-dlp 2026.12.12](https://github.com/yt-dlp/yt-dlp/tree/0a046790f7f0bbf3b8e8e5d518ed3e1d4f7beb2e)。Mac 版保留 Python 源码，打包时移除了无关平台的静态访问凭据，具体处理见 [media.sh](tool/mac/media.sh)。Windows 版按需下载的[媒体工具与模型](worker/README.md)由相应项目提供，版本及校验值见[下载清单](worker/windows_models.json)。

## iPhone 个人签名

Mac 和 Windows 使用独立的 [Sidelight 1.1.0 修改版](https://github.com/second-light/Sidelight/tree/b89b31853a2cf034b384c3b433de98310c48ce50)，沿用 [GPL-3.0-only](tool/signing/LICENSE) 及各依赖的原许可。[签名组件源码](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-Sidelight-Source-0.4.6.zip)包含修改后的源码、构建脚本、依赖清单和许可说明。有关账户验证、数据保存及本地构建方式，请参阅[签名组件说明](tool/signing/README.md)。

## 应用框架与音效

许可附件分平台收录了 Flutter 应用的第三方声明，以及桌面端随附的 Python、相关依赖与[本地处理程序](worker/LICENSE)的许可文本。安卓提示音取自 Kenney 的 [Interface Sounds 1.0](design/sounds/kenney-cc0/License.txt)，采用 CC0。桌面收藏提示音由[项目脚本](design/sounds/make_sounds.py)合成。

各项许可适用于对应组件。作品封面、标题及正文的权利归相应权利人所有，使用者应当在授权范围内处理作品。
