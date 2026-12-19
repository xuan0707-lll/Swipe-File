# 灵感库 · Swipe File

灵感库将抖音、小红书和哔哩哔哩的作品整理为可搜索、可编辑的本地 Markdown 文案。手机可以离线收藏，电脑负责提取字幕、转写语音，并按需生成概要和大纲。

**[下载 Mac 版](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-Mac-arm64-0.4.6.zip)　·　[下载 Windows 版](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-Windows-x64-0.4.6.zip)　·　[下载安卓 APK](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-Android-0.4.6.apk)　·　[iPhone 安装指南](INSTALL.md#首次安装)**

[0.4.6 公开预览版](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.6)　·　[图文使用教程](docs/使用说明.md)　·　[安装与配对](INSTALL.md)　·　[离线手册](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-Guide-0.4.6.html)　·　[更新说明](CHANGELOG.md)

<p align="center">
  <a href="docs/images/mac-library.png"><img src="docs/images/mac-library.png" width="960" alt="Mac 上的灵感库，左侧按来源和文件夹筛选，中间选择作品，右侧查看我萱布发布的《指着屏幕 跟 AI 说话》及原封面"></a>
</p>

## 从一条视频到一篇文案

以「我萱布」发布的《指着屏幕 跟 AI 说话》为例。打开文案即可查看原视频封面、发布标题和配文，点击来源链接可回到原作。向下滚动，能看到视频里说了什么，以及整理出的五条要点。

<p align="center">
  <a href="docs/images/mac-transcript.png"><img src="docs/images/mac-transcript.png" width="716" alt="同一篇文案中的视频转写、概要和五条大纲，截取自 Mac 的两个滚动位置"></a>
</p>

点击右上角的 **复制文案**，即可复制转写正文。如需同时保留来源、标题和个人备注，请在「…」中选择 **复制完整 Markdown**。

## 开始使用

选择与设备匹配的安装包。Mac 版适用于 Apple 芯片，Windows 版适用于 x64 电脑。手机端与电脑配合使用，首次安装 iPhone 个人测试版需在自己的电脑上完成签名。安装前请阅读[系统要求与使用限制](INSTALL.md#选择安装包)。

**在电脑上收藏**　Apple 芯片 Mac 和 Windows x64 可独立使用。点击文案列表右上角的写作图标，选择「收藏链接」，粘贴分享文字后点击「收藏」。[待处理](docs/使用说明.md#电脑端)显示处理进度。转写完成后，文案会自动出现在「全部文案」列表中，点击标题即可阅读。

**在网页上收藏**　连接 [Chrome 扩展](docs/使用说明.md#浏览器扩展)后，打开作品详情页，按 **Ctrl + Shift + Y** 即可收藏当前作品，无需复制链接。在平台收藏夹中还可以[选取部分作品或导入全部已读取的作品](docs/使用说明.md#历史收藏)。

**在手机上收藏**　[安卓](docs/使用说明.md#安卓手机)支持系统分享和快捷设置。[iPhone](docs/使用说明.md#iphone) 个人测试版需要签名，配对 Mac 后可添加后台收藏快捷指令。电脑休眠时，链接保存在手机「待处理」中。恢复连接后打开手机端同步，电脑会逐条处理并将结果传回手机。

<p align="center">
  <a href="docs/images/mobile-article.png"><img src="docs/images/mobile-article.png" width="672" alt="同一篇视频文案在 iPhone 布局中的作品信息和安卓模拟器上的视频转写，右上角可复制正文"></a>
</p>

浏览器扩展已随桌面端提供。需要单独安装时，可[下载扩展 ZIP](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-Browser-0.4.6.zip) 并按[首次连接说明](browser/README.md#首次连接)加载。

## 文案存放在哪里

电脑和手机分别保留本地副本。桌面端「设置 → 文案管理 → 打开文案文件夹」可直接查看 Markdown 文件和附件。[设备配对](docs/使用说明.md#扫码配对)后，双方通过局域网同步整个文案库。请另行[备份文案和附件](docs/使用说明.md#编辑与备份)。

读取作品需要联网，转写和整理在电脑本地完成。封面、标题和正文以平台可提供的内容为准，仅处理有权使用的作品。无法读取字幕或音轨时，请在[待处理](docs/使用说明.md#常见问题)查看原因。

<details>
<summary><strong>安装空间与运行内存</strong></summary>

各平台安装包大小见[下载页](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.6)。整理已有文案无需安装模型。Apple 芯片 Mac 上，应用、语音转写模型及依赖合计约 2.29 GB，另装概要和画面识别所需模型后合计约 5.48 GB。请为安装工具、独立 Python、临时下载和附件预留空间，原有运行环境会保留。

使用含 11 篇示例及指南的临时库实测，Mac 空闲内存中位数约 128 MiB。处理约 36 秒的合成中文语音并生成概要时，应用与处理进程合计峰值约 2.84 GiB，任务结束后回到约 128 MiB。实际用量取决于模型、作品和设备。

</details>

<details>
<summary><strong>平台支持与验证范围</strong></summary>

[Mac 预览版](tool/mac/README.md)含媒体处理工具和独立 Python，尚未公证。Windows 预览包内置[本地处理程序](worker/README.md)，[Windows 测试机](https://github.com/xuan0707-lll/inspiration-next/actions/runs/50507067136)使用内置示例展示界面。[安卓](app/android/README.md)配图来自 Android 16 模拟器，iPhone 配图由应用实际界面按手机尺寸渲染。

[iOS](app/ios/README.md) 个人测试版仅供本人设备使用，未在 App Store 上架。免费个人签名通常有效 7 天，使用前请阅读[账户、签名和续签说明](INSTALL.md#首次安装)。签名不授予平台内容访问权，相关规则见 [Apple 开发者账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account/) 和 [App 审核指南第 5.2 节](https://developer.apple.com/app-store/review/guidelines/#intellectual-property)。

各平台的测试条件和限制详见[更新说明](CHANGELOG.md#验证范围)。发布页同时提供[安装包校验值](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SHA256SUMS.txt)与[第三方组件的许可及对应源码](THIRD_PARTY.md)。

</details>

<details>
<summary><strong>开发与检查</strong></summary>

开发时使用 Flutter 3.50.3 及 Dart 3.14.4，进入本目录后准备依赖。根目录是纯 Dart 库，Flutter 工程位于 app。下列检查使用临时库。HTTPS 回环测试需要系统 OpenSSL。

```sh
dart pub get
(cd transport && dart pub get && dart run test/loopback.dart)
dart run test/plain_markdown.dart
dart run test/flow.dart --https
(cd worker && python3 -B -m unittest discover -s tests)
(cd app && flutter pub get && flutter test)
(cd apple && swift test)
(cd apple_discovery && swift test)
```

Swift 收藏到 Dart 端的完整校验可以通过 `CAPTURE_CLI` 指向 apple 包构建出的 capture-cli，再运行上述 flow 测试。iPhone 快捷指令的 HTTPS 回环测试见 [iOS 指南](app/ios/README.md)。预览包的构建与常规 Xcode 工程独立，只有预览构建脚本会将 Mac 转写处理程序及其媒体工具一起打包。

</details>
