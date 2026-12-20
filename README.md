# 灵感库 · Swipe File

灵感库是一款本地运行的内容收藏与文案管理工具，支持将抖音、小红书、哔哩哔哩的视频及图文内容转换为可编辑、可检索的 Markdown 文档。

通过手机、电脑或浏览器收藏作品后，灵感库会自动提取发布信息、识别图片文字或转写视频语音，并根据需要生成内容概要、大纲及画面描述。手机与电脑之间通过局域网同步，文案及附件分别保存在本地设备中。

支持 macOS、Windows、iOS 和 Android。

制作者 [我萱布](https://github.com/xuan0707-lll)　·　[全部公开作品](https://github.com/xuan0707-lll?tab=repositories)　·　[GPL-3.0](LICENSE)

## 功能概览

- **快捷收藏**　通过系统快捷键、手机控制中心或分享菜单收藏作品。
- **网页收藏**　在支持的网站中直接按快捷键收藏当前作品，无需复制链接。
- **历史收藏导入**　读取平台收藏夹，支持全部导入、关键词筛选和指定作品导入。
- **视频转写**　优先提取视频字幕，无可用字幕时通过本地语音模型转写。
- **图文识别**　提取发布文案，并按照图片顺序识别其中的文字。
- **概要与大纲**　根据正文自动生成内容概要及结构大纲。
- **画面识别**　分析视频中的场景、构图、色彩及画面变化。
- **文案管理**　支持全文搜索、编辑、插图、备注、星标收藏及多级文件夹。
- **多设备同步**　支持手机与电脑之间同步文案、附件及待处理链接。
- **AI 工具接入**　支持其他具有本地文件读取能力的 AI 工具访问文案库。

视频转写支持抖音、小红书和哔哩哔哩，逐图文字识别适用于小红书图文作品。

**[下载 Mac 版](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.10/SwipeFile-Mac-arm64-0.4.10.zip)　·　[下载 Windows 版](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.10/SwipeFile-Windows-x64-0.4.10.zip)　·　[下载安卓 APK](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.10/SwipeFile-Android-0.4.10.apk)　·　[iPhone 安装指南](INSTALL.md#首次安装)**

[0.4.10 公开预览版](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.10)　·　[图文使用教程](docs/使用说明.md)　·　[安装与配对](INSTALL.md)　·　[离线手册](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.10/SwipeFile-Guide-0.4.10.html)　·　[更新说明](CHANGELOG.md)

<p align="center">
  <a href="docs/images/mac-library.png"><img src="docs/images/mac-library.png" width="960" alt="Mac 文案库中的抖音作品详情，右侧显示原封面、标题、发布文案与原视频链接"></a>
</p>

## 收藏与转写

### 手机收藏

首次打开手机端，轻点“欢迎使用灵感库”页面的“下一步”，按引导[连接电脑](docs/使用说明.md#连接手机与电脑)，再完成快捷收藏设置。配对后双方会同步整个文案库，请仅连接自己的设备。

**[安卓](docs/使用说明.md#android-收藏)**　轻点“添加灵感库快捷按钮”，按系统提示添加。复制作品链接后，下拉快捷设置并轻点“灵感库”。在“设置 → 下拉快捷收藏”开启转写通知后，可在通知栏查看进度。也可在系统分享菜单中直接选择“灵感库”。

**[iPhone](docs/使用说明.md#iphone-收藏)**　按引导添加“存到灵感库”快捷指令。复制作品链接后，在控制中心运行该指令，即可继续浏览原页面。

电脑休眠时，已完成设置的手机会先将链接保存在“待处理”中，恢复连接后再提交至电脑。转写完成后，可在手机上查看文案。

<p align="center">
  <a href="docs/images/mobile-article.png"><img src="docs/images/mobile-article.png" width="672" alt="同一篇视频文案在 iPhone 布局中的作品信息和安卓模拟器上的视频转写，右上角可复制正文"></a>
</p>

### 电脑网页收藏

首次使用时，请在电脑端“设置” > “浏览器扩展”中[安装并连接 Chrome 扩展](docs/使用说明.md#安装浏览器扩展)。保持灵感库运行，在抖音、小红书或哔哩哔哩的作品页按 **Control + Shift + Y**（Mac）或 **Ctrl + Shift + Y**（Windows），即可直接收藏当前作品，无需复制链接或切换窗口。

<p align="center">
  <a href="docs/images/extension-hotkey.png"><img src="docs/images/extension-hotkey.png" width="940" alt="在 Chrome 的作品页直接按 Ctrl + Shift + Y，扩展显示“已加入待处理”"></a>
</p>

电脑确认入队后，网页会显示“已加入待处理”。如已开启提示音，电脑会在新增任务时播放提示音。转写进度可在“待处理”中查看。

打开“全部文案”，点击作品标题即可查看原封面、发布信息和转写正文。向下滚动可查看已生成的概要与大纲。

<p align="center">
  <a href="docs/images/mac-transcript.png"><img src="docs/images/mac-transcript.png" width="716" alt="同一篇文案中的视频转写、概要和五条大纲，截取自 Mac 的两个滚动位置"></a>
</p>

## 使用说明

[下载与安装](docs/使用说明.md#01-下载与安装)　·　[首次使用](docs/使用说明.md#02-首次使用)　·　[收藏作品](docs/使用说明.md#03-收藏作品)　·　[浏览器扩展与历史收藏导入](docs/使用说明.md#04-浏览器扩展与历史收藏导入)

[转写与任务管理](docs/使用说明.md#05-转写与任务管理)　·　[阅读与编辑文案](docs/使用说明.md#06-阅读与编辑文案)　·　[分类与收藏管理](docs/使用说明.md#07-分类与收藏管理)　·　[概要与画面识别](docs/使用说明.md#08-概要与画面识别)

[连接其他 AI 工具](docs/使用说明.md#09-连接其他-ai-工具)　·　[数据存储与备份](docs/使用说明.md#10-数据存储与备份)　·　[软件更新与使用限制](docs/使用说明.md#11-软件更新与使用限制)

[安卓收藏](docs/使用说明.md#android-收藏)　·　[iPhone 收藏](docs/使用说明.md#iphone-收藏)　·　[网页快捷键收藏](docs/使用说明.md#收藏当前作品)　·　[其他应用中的剪贴板收藏](docs/使用说明.md#全局快捷键收藏)

[完整图文使用说明](docs/使用说明.md)　·　[安装与配对指南](INSTALL.md)　·　[浏览器扩展](browser/README.md)　·　[常见问题](docs/使用说明.md#常见问题)

仅处理有权访问和使用的作品。封面、标题和正文以平台可提供的内容为准。

<details>
<summary><strong>安装空间与运行内存</strong></summary>

各平台安装包大小见[下载页](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.10)。整理已有文案无需安装模型。Apple 芯片 Mac 上，应用、语音转写模型及依赖合计约 2.29 GB，另装概要和画面识别所需模型后合计约 5.48 GB。请为安装工具、独立 Python、临时下载和附件预留空间，原有运行环境会保留。

使用含 11 篇示例及指南的临时库实测，Mac 版应用空闲时占用的内存中位数约 128 MiB。处理约 36 秒的合成中文语音并生成概要时，应用与处理进程合计峰值约 2.84 GiB，任务结束后回到约 128 MiB。实际用量取决于模型、作品和设备。

</details>

<details>
<summary><strong>平台支持与验证范围</strong></summary>

[Mac 预览版](tool/mac/README.md)含媒体处理工具和独立 Python，尚未公证。Windows 预览包内置[本地处理程序](worker/README.md)，[Windows 测试机](https://github.com/xuan0707-lll/inspiration-next/actions/runs/50507067136)使用内置示例展示界面。[安卓](app/android/README.md)配图来自 Android 16 模拟器，iPhone 配图由应用实际界面按手机尺寸渲染。Chrome 配图在作品播放页演示扩展的成功提示。

[iOS](app/ios/README.md) 个人测试版仅供本人设备使用，未在 App Store 上架。免费个人签名通常有效 7 天，使用前请阅读[账户、签名和续签说明](INSTALL.md#首次安装)。签名不授予平台内容访问权，相关规则见 [Apple 开发者账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account/) 和 [App 审核指南第 5.2 节](https://developer.apple.com/app-store/review/guidelines/#intellectual-property)。

各平台的测试条件和限制详见[更新说明](CHANGELOG.md#构建-19-验证范围)。发布页同时提供[安装包校验值](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.10/SHA256SUMS.txt)与[第三方组件的许可及对应源码](THIRD_PARTY.md)。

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

## 开源协议

灵感库采用 [GNU 通用公共许可证第 3 版](LICENSE)（GPL-3.0-only）。单独标明许可的组件沿用各自的许可条款，详见[第三方组件与许可](THIRD_PARTY.md)。
