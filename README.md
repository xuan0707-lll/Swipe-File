# 灵感库 · Swipe File

简体中文　·　[English](README.en.md)　·　[Deutsch](README.de.md)

灵感库是一款本地运行的跨平台内容收藏与文案管理工具，支持将抖音、小红书和哔哩哔哩的视频及图文作品转换为可编辑、可检索的 Markdown 文档。复制作品链接或通过浏览器快捷键提交后，桌面端会自动提取发布信息、识别图片文字或转写视频语音，并按需生成内容概要、大纲与画面描述。所有文案、附件与待处理记录均保存在用户本地设备中，手机与电脑通过局域网加密同步。

支持 **macOS（Apple 芯片）**、**Windows（x64）**、**iOS** 和 **Android**。

制作者 [我萱布](https://github.com/xuan0707-lll)　·　[全部公开作品](https://github.com/xuan0707-lll?tab=repositories)　·　[用户反馈](https://github.com/xuan0707-lll/inspiration-next/issues/new?template=feedback.yml)　·　[GPL-3.0](LICENSE)

## 下载与入口

**[下载 Mac 版](https://github.com/xuan0707-lll/inspiration-next/releases/latest)**　·　**[下载 Windows 版](https://github.com/xuan0707-lll/inspiration-next/releases/latest)**　·　**[下载 Android APK](https://github.com/xuan0707-lll/inspiration-next/releases/latest)**　·　**[iPhone 安装指南](INSTALL.md#首次安装)**

[图文使用教程](docs/使用说明.md)　·　[安装与配对](INSTALL.md)　·　[AI Agent 引导说明](AGENT_SETUP.md)　·　[更新说明](CHANGELOG.md)　·　[第三方组件与许可](THIRD_PARTY.md)

> **让你的 AI Agent 一步步带你装好**：如果你不熟悉安装包、配对或快捷收藏配置，可以把下面这段话直接发给你的 AI Agent（它会自动读取仓库里的引导说明，一次只带你完成一个小步骤）：
>
> ```text
> 请阅读 https://raw.githubusercontent.com/xuan0707-lll/inspiration-next/main/AGENT_SETUP.md ，先问清我的电脑和手机系统，再一步步引导我下载安装灵感库、完成局域网配对和快捷收藏设置，并带我测试收藏第一条视频。不要一次性丢给我一大段命令，每一步等我确认后再继续。
> ```

<p align="center">
  <a href="docs/images/mac-library.png"><img src="docs/images/mac-library.png" width="960" alt="Mac 文案库中的作品详情与正文预览"></a>
</p>

## 核心功能

| 功能 | 说明 |
| --- | --- |
| 快捷收藏 | 通过电脑全局快捷键、手机快捷设置按钮、iPhone 控制中心或系统分享菜单提交作品链接。 |
| 网页直接收藏 | 安装 Chrome 扩展后，在抖音、小红书或哔哩哔哩作品页按快捷键即可提交当前作品，无需复制链接或切换窗口。 |
| 历史收藏导入 | 读取个人收藏夹列表，支持关键词筛选、勾选指定作品或批量导入已读取的全部作品。 |
| 自动转写与识别 | 优先提取视频字幕，无可用字幕时调用本地语音模型转写；小红书图文作品按图片顺序执行本地文字识别。 |
| 概要、大纲与画面分析 | 基于正文生成内容概要及结构大纲，并可按需分析视频场景、构图、色彩与画面变化。 |
| 本地整理与检索 | 提供全文检索、在线编辑、插图、备注、星标收藏、多级文件夹与本机回收站。 |
| 局域网同步与离线队列 | 手机与电脑在本地网络内加密同步文案与附件；电脑离线或休眠时，手机会先保存链接并在恢复连接后补传。 |
| AI 工具接入 | 文案以标准 Markdown 文件存储，可由其他具备本地文件读取能力的 AI 工具直接访问。 |

## 使用方式

### 手机端收藏

首次打开手机端会进入“欢迎使用灵感库”引导页，按提示完成电脑配对与快捷收藏配置。

- **Android**：按引导点击“添加灵感库快捷按钮”，在系统弹窗中确认添加到下拉快捷设置。复制作品链接后下拉并轻点“灵感库”，在“设置 → 下拉快捷收藏”开启通知后可查看转写进度；也可以通过系统分享菜单直接提交。详细图文步骤见 [Android 收藏说明](docs/使用说明.md#android-收藏)。
- **iPhone**：配对 Mac 后可按引导一键添加“存到灵感库”后台快捷指令并放入控制中心；配对 Windows 时可在快捷指令中手动创建并关联灵感库动作。详细图文步骤见 [iPhone 收藏说明](docs/使用说明.md#iphone-收藏)。

<p align="center">
  <a href="docs/images/mobile-article.png"><img src="docs/images/mobile-article.png" width="672" alt="iPhone 与 Android 上的文案阅读界面"></a>
</p>

### 浏览器扩展与批量导入

在电脑端“设置 → 浏览器扩展”中安装并连接 Chrome 扩展后，保持灵感库处于运行状态，在抖音、小红书或哔哩哔哩作品页按 **Control + Shift + Y**（macOS）或 **Ctrl + Shift + Y**（Windows）即可将当前作品加入待处理队列；在个人收藏夹页面按同一快捷键可打开预览面板，用于搜索、筛选和批量导入。

<p align="center">
  <a href="docs/images/extension-hotkey.png"><img src="docs/images/extension-hotkey.png" width="940" alt="在 Chrome 作品页使用快捷键直接加入待处理"></a>
</p>

## 用户反馈

使用过程中遇到报错、连接异常、转写问题或功能建议，可在电脑端或手机端的 **“设置 → 关于 → 用户反馈”** 中直接提交，也可以在 [GitHub Issues](https://github.com/xuan0707-lll/inspiration-next/issues/new?template=feedback.yml) 填写反馈表单。提交前请确认未包含个人密码、配对码或私密文案。

## 安装前说明

- **macOS**：支持 Apple 芯片及 macOS 13 及以上版本。当前发行包采用本机签名，未经 Apple 公证。
- **Windows**：提供 x64 便携压缩包，请完整解压至具备写入权限的独立文件夹后运行 `inspiration_next.exe`。当前版本未使用商业代码签名。局域网配对时请将网络设为“专用网络”，并允许程序通过 Windows 防火墙（TCP `19867`）。
- **Android**：下载 APK 直接安装即可。
- **iPhone**：为个人签名测试版，未在 App Store 上架，需通过本人信任的 Mac 或 Windows 电脑完成签名和安装；免费个人签名通常有效 7 天，详见 [安装与续签说明](INSTALL.md#首次安装)。

<details>
<summary><strong>开发与本地测试</strong></summary>

工程使用 Flutter 3.50.3 及 Dart 3.14.4。根目录为纯 Dart 核心库，Flutter 应用位于 `app/` 目录。以下命令均使用临时目录：

```sh
dart pub get
(cd transport && dart pub get && dart run test/loopback.dart)
dart run test/plain_markdown.dart
dart run test/flow.dart --https
(cd worker && python3 -B -m unittest discover -s tests)
(cd app && flutter pub get && flutter test)
```

</details>

## 开源协议

灵感库采用 [GNU 通用公共许可证第 3 版](LICENSE)（GPL-3.0-only）。随包分发的第三方组件继续适用各自的许可条款，详见 [第三方组件与许可](THIRD_PARTY.md)。
