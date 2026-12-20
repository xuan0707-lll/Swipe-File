# 灵感库

**简体中文** · [English](README.en.md) · [Deutsch](README.de.md)

[**下载 Apple 芯片 Mac 版 ZIP**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Mac-arm64-0.4.11.zip) · [**下载 Windows x64 版 ZIP**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Windows-x64-0.4.11.zip) · [**下载 Android 版 APK**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Android-0.4.11.apk) · [**iPhone 安装与使用**](#iphone-安装与使用)

灵感库（Swipe File）是一款在本地运行的跨平台视频文案提取与管理软件，支持抖音、小红书和哔哩哔哩的视频及图文作品。复制作品链接并提交至待处理队列后，电脑端会自动提取平台发布信息并优先读取可用字幕，在没有字幕时调用本地语音模型将视频语音转写为文字，图文作品则按图片顺序执行本地文字识别。生成的原文、内容概要、结构大纲以及按需生成的画面描述均以标准 Markdown 文件保存在本地设备中，支持全文检索、在线编辑以及手机与电脑之间的局域网加密同步。

[自动提取文案与识别](#功能一自动提取视频文案与图文识别) · [整理、编辑与画面识别](#功能二本地整理编辑与画面识别) · [电脑端安装与设置](#电脑端安装与设置) · [Android 教程](#android-安装与使用) · [iPhone 教程](#iphone-安装与使用) · [浏览器扩展](#chrome-浏览器扩展与历史列表批量导入) · [本地存储](#本地保存路径与连接其他-ai-工具) · [用户反馈](#用户反馈与版本更新)

**[Mac v0.4.11](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.11)** · 适用于 Apple 芯片 Mac，要求 macOS 13 及以上版本。默认剪贴板提交快捷键为 **Control + Option + V**。

**[Windows v0.4.11](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.11)** · 适用于 Windows 10/11 x64，完整解压后运行 `inspiration_next.exe`。默认剪贴板提交快捷键为 **Ctrl + Alt + Space**。

**[Android v0.4.11](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.11)** · 直接下载 APK 安装，与电脑配对后可在其他应用内通过下拉快捷按钮或系统分享提交链接，并在应用内接收后续版本更新提醒。

**v0.4.11 新增应用内“用户反馈”入口**，可在电脑端或手机端的“设置 → 关于 → 用户反馈”直接跳转提交问题，同时修复了 Windows 局域网网卡排序、中文用户名下的本地模型路径、更新器文件占用回滚以及部分作品标题误识别为“第 1 张”的问题。点击上方版本号可查看各安装包的 SHA-256 校验值。

<p align="center">
  <a href="docs/images/mac-library.png"><img src="docs/images/mac-library.png" width="900" alt="灵感库 Mac 桌面端三栏主界面，左侧为分类导航，中间为文案列表，右侧展示作品信息与转写正文"></a>
</p>

## 功能一：自动提取视频文案与图文识别

复制抖音、小红书或哔哩哔哩的作品分享链接后，通过电脑全局快捷键、手机快捷入口或手动粘贴即可把任务提交到电脑端“待处理”队列。电脑端会优先读取视频自带的可用字幕，没有字幕时调用本地语音识别模型完成转写；对于小红书图文作品，软件会按图片顺序执行本地文字识别并将结果整理为连续正文。

<p align="center">
  <a href="docs/images/mac-reading.png"><img src="docs/images/mac-reading.png" width="880" alt="在全部文案列表中点击作品后，右侧展示原视频封面、作者、来源链接及转写正文"></a>
</p>

每条处理完成的作品都会保留原作封面、发布标题、作者名称、来源平台图标以及可点击的原作品链接。平台图标统一显示在作者名前方，不占用标题长度。转写正文下方会依据原文生成内容概要和结构大纲，方便写稿或复盘时快速定位段落，同时避免逐句照搬正文。

<p align="center">
  <a href="docs/images/mac-transcript.png"><img src="docs/images/mac-transcript.png" width="760" alt="视频转写正文与依据正文自动生成的内容概要及结构大纲"></a>
</p>

如果电脑当前处于关机、休眠或断开状态，手机端会把待处理的作品链接先行保存在本机队列中，待电脑恢复运行且双方重新回到同一局域网后自动补传并按顺序处理。

## 功能二：本地整理、编辑与画面识别

打开任意一篇文案后，点击标题、备注或正文即可直接修改并自动保存，也支持在正文中插入本地图片、使用顶部全文搜索定位某一句台词，或者通过“复制文案”快速取得不含个人备注与概要的纯正文。软件提供来源分类（抖音、小红书、哔哩哔哩）、星标标记、自定义多级文件夹以及本机回收站，删除文件夹时其中的文案会自动移回上级目录，不会连带丢失。

<p align="center">
  <a href="docs/images/mac-more.png"><img src="docs/images/mac-more.png" width="700" alt="文案顶部的更多操作菜单，可加入画面识别或重新生成概要与大纲"></a>
</p>

需要记录视频里的镜头构图、文字卡片或场景变化时，可将作品移入“画面识别”文件夹或在更多操作中选择“加入画面识别”。系统仅对用户手动加入的作品执行本地画面分析，并在原有分类保持不变的情况下补充画面描述，方便对照原链接回看细节。

## 电脑端安装与设置

Mac 和 Windows 的主窗口同样采用导航栏、文案列表和阅读区三栏布局，文案编辑、文件夹管理和本地检索的操作方式基本一致，以下仅针对系统安装、权限与快捷键等存在差异的部分分开说明。

### Mac 安装与配置

下载 `SwipeFile-Mac-arm64-0.4.11.zip`，解压后将应用拖入“应用程序”文件夹并打开。当前发行包使用本机签名，未经 Apple 公证，首次打开如遇系统拦截，请在“系统设置 → 隐私与安全性”中确认“仍要打开”。首次提示局域网访问权限时选择“允许”，默认剪贴板提交快捷键为 **Control + Option + V**。

<p align="center">
  <a href="docs/images/mac-settings.png"><img src="docs/images/mac-settings.png" width="740" alt="Mac 版左下角齿轮入口与通用设置中的快捷键设置项"></a>
</p>

### Windows 安装与配置

下载 `SwipeFile-Windows-x64-0.4.11.zip` 后务必**完整解压**到一个独立的、具备写入权限的文件夹中（建议放在桌面或文档目录，不要在压缩包预览窗口中直接双击，也不要放入受保护的系统目录），保留同目录下的全部随包文件，再运行 `inspiration_next.exe`。当前版本未使用商业代码签名，首次打开前请核对发布页提供的 SHA-256 校验值；若弹出安全提示，核对来源后点击“更多信息 → 仍要运行”。默认剪贴板提交快捷键为 **Ctrl + Alt + Space**，可在通用设置中修改或关闭提示音。

<p align="center">
  <a href="docs/images/windows-start.png"><img src="docs/images/windows-start.png" width="820" alt="Windows 桌面端首次打开后的主界面，展示全部文案、添加链接与设置入口"></a>
</p>

<p align="center">
  <a href="docs/images/windows-settings.png"><img src="docs/images/windows-settings.png" width="750" alt="Windows 版通用设置中的快捷键和提示音开关"></a>
</p>

与手机进行局域网配对前，请将当前 Wi-Fi 的网络配置文件设为“专用网络”，并在 Windows 防火墙弹窗中允许灵感库通过 TCP `19867` 端口通信。新版已优先选择物理局域网网卡并跳过常见的 WSL、Hyper-V、Docker 与虚拟网卡；若电脑上同时开启了隔离局域网的代理工具，请在配对时暂时允许局域网直连或关闭虚拟网卡后重试。

### 下载本地转写与分析模型

电脑端核心转写、概要生成和画面识别均支持使用本地模型运行，无需填写付费 API Key。首次使用时前往“设置 → 本地模型”，根据硬盘剩余空间按需点击对应行的“安装”或“安装组件”。Mac 版与 Windows 版均已针对带空格或中文的用户名路径做好兼容处理。

<p align="center">
  <a href="docs/images/mac-models.png"><img src="docs/images/mac-models.png" width="800" alt="电脑端本地模型管理界面，可按需安装语音转写等本地组件"></a>
</p>

### 开启手机局域网配对入口

在电脑端打开“设置 → 设备连接”，开启局域网接收后点击“生成配对码”，界面会同时显示二维码和短期配对码，供同一 Wi-Fi 下的安卓手机或 iPhone 连接使用。界面下方另有“安装 iPhone 测试版”入口，仅用于给 iPhone 完成个人签名安装和续签，安卓用户无需操作该入口。

<p align="center">
  <a href="docs/images/mac-devices.png"><img src="docs/images/mac-devices.png" width="800" alt="电脑端设备连接设置，区分生成配对码和安装 iPhone 测试版两个入口"></a>
</p>

<details>
<summary><strong>把安装与配对交给你的 AI Agent 一步步带你完成</strong></summary>

如果你不熟悉安装包解压、防火墙放行、手机配对或快捷入口配置，可以把下面这段提示词直接发给你的 AI Agent。它会读取仓库里的 [AGENT_SETUP.md](AGENT_SETUP.md)，先问清你的电脑和手机系统，再一次只带你完成一个小步骤，不会一次性丢给你大段终端命令。

```text
请先阅读 https://raw.githubusercontent.com/xuan0707-lll/inspiration-next/main/AGENT_SETUP.md ，然后先问清我的电脑系统（Mac 还是 Windows）和手机系统（Android 还是 iPhone）。接下来请严格按照一步一个操作的方式引导我下载安装灵感库、完成局域网配对和快捷提交配置，并带我测试提交第一条视频验证文案转写结果。每一步等我回复完成后再继续下一步，不要一次性给出大段命令。
```

</details>

## Android 安装与使用

Android 端可从上方下载按钮直接安装 APK，无需任何苹果账户或续签步骤。首次安装时，请按系统提示允许当前浏览器或文件管理器安装应用；后续发布新版本后，打开软件进入空闲主界面会自动弹出更新提醒，可在应用内确认下载并覆盖安装，无需重新卸载或扫码。

### 1. 首次引导与配对电脑

首次打开应用会进入“欢迎使用灵感库”引导页，请先确保手机与电脑处于同一路由器 Wi-Fi 下，点击下一步进入“连接电脑”，扫描电脑端“设置 → 设备连接”里的二维码，或手动输入短期配对码完成绑定。配对成功后，两端会双向同步整个文案库。

<p align="center">
  <a href="docs/images/mobile-connect.png"><img src="docs/images/mobile-connect.png" width="700" alt="手机端连接电脑页面，支持扫码配对与输入配对码"></a>
</p>

### 2. 添加下拉快捷按钮并开启转写通知

完成配对后，引导页会提示添加灵感库快捷按钮。支持系统直接添加的机型会弹出确认窗口，点击确认即可把“灵感库”放入顶部下拉快捷设置；若机型不支持弹窗添加，可手动下拉展开快捷设置并进入编辑界面，将“灵感库”磁贴拖入常用区域。

<p align="center">
  <a href="docs/images/android-quick-add.png"><img src="docs/images/android-quick-add.png" width="300" alt="Android 系统弹窗请求将灵感库添加到下拉快捷设置"></a>
</p>

<p align="center">
  <a href="docs/images/android-setup.png"><img src="docs/images/android-setup.png" width="700" alt="在 Android 快捷设置编辑页面将灵感库按钮拖动到常用位置"></a>
</p>

引导最后一页提供“转写通知”开关，开启后可在下拉通知栏中查看链接排队、转写进行中、已完成或具体失败原因，避免后台处理时缺少可见反馈。未开启通知权限时，轻点快捷按钮后仍会在当前页面显示短暂文字提示。

<p align="center">
  <a href="docs/images/android-alerts.png"><img src="docs/images/android-alerts.png" width="300" alt="Android 引导末页的转写通知开关"></a>
</p>

### 3. 在其他应用内提交链接并查看文案

使用抖音、小红书或哔哩哔哩时，复制作品分享链接后下拉快捷设置轻点“灵感库”，或者直接通过系统分享菜单选择灵感库即可提交，无需手动打开主界面再粘贴。电脑离线时会显示“已存到手机，等待同步”，待电脑上线并连回同一局域网后自动补传。

<p align="center">
  <a href="docs/images/android-capture.png"><img src="docs/images/android-capture.png" width="700" alt="Android 系统分享面板与下拉快捷设置中的灵感库入口"></a>
</p>

<p align="center">
  <a href="docs/images/android-offline.png"><img src="docs/images/android-offline.png" width="700" alt="Android 离线状态下的待处理列表，显示已保存到手机并等待同步"></a>
</p>

<p align="center">
  <a href="docs/images/phone-organize.png"><img src="docs/images/phone-organize.png" width="700" alt="手机端侧栏分类与长按多选后的全选、移动和删除工具栏"></a>
</p>

## iPhone 安装与使用

iPhone 端当前采用个人签名安装方式，尚未在 App Store 上架，需要通过本人信任的 Mac 或 Windows 电脑完成首次签名和安装。免费个人签名通常有效 7 天，到期前可在原电脑的“设置 → 设备连接”中开启自动续签，或在有效期内手动续签，已保存的文案和配对信息不会因为续签而丢失。

### 1. 通过电脑端安装并验证个人签名

在电脑端打开“设置 → 设备连接 → 安装 iPhone 测试版”，先阅读签名组件使用说明并勾选同意，再用数据线连接 iPhone 并按界面提示登录 Apple 账户和输入验证码。验证过程均在电脑端图形窗口中完成，账户密码与验证码不会写入日志、截图中或上传到作者服务器。

<p align="center">
  <a href="docs/images/mac-install.png"><img src="docs/images/mac-install.png" width="540" alt="电脑端安装 iPhone 测试版的确认窗口"></a>
</p>

<p align="center">
  <a href="docs/images/account.png"><img src="docs/images/account.png" width="700" alt="电脑端的 Apple 账户验证与验证码输入窗口示例"></a>
</p>

安装完成后，在 iPhone 的“设置 → 通用 → VPN 与设备管理”中信任对应开发者，并开启“开发者模式”后即可打开灵感库，按引导与电脑完成局域网配对。

### 2. 添加后台快捷指令并放入控制中心

配对 **Mac** 后，在引导页点击“添加后台收藏快捷指令”，按系统提示确认导入并离开灵感库；回到应用后会自动进入下一步，无需手动点验证，也不会改写剪贴板。配对 **Windows** 的用户当前无法由电脑直接签名快捷指令，请在 iPhone 的“快捷指令”应用中手动新建名为“存到灵感库”的指令，依次添加“获取剪贴板”和“灵感库”动作，并将“分享文本”参数关联到剪贴板输出。

<p align="center">
  <a href="docs/images/iphone-verify.png"><img src="docs/images/iphone-verify.png" width="300" alt="iPhone 引导页中添加后台快捷指令的界面"></a>
</p>

随后打开 iPhone 控制中心，添加“快捷指令”控件并绑定“存到灵感库”。日常复制作品链接后下拉控制中心轻点“存到灵感库”，手机会在后台保存任务并留在原视频页面；如果直接添加灵感库的原生控件，轻点时可能会切入主应用界面，说明图下方已标出两者的位置差别。

<p align="center">
  <a href="docs/images/iphone-control.png"><img src="docs/images/iphone-control.png" width="300" alt="iPhone 控制中心中的“存到灵感库”快捷指令按钮与原生入口对照"></a>
</p>

### 3. 手机端阅读、复制与管理文案

在 Android 或 iPhone 上点开任意一篇作品，均可在顶部查看封面、标题、来源图标与作者，向下滚动阅读转写正文、内容概要及结构大纲，并可使用右上角的“复制文案”和更多操作菜单。

<p align="center">
  <a href="docs/images/mobile-reader.png"><img src="docs/images/mobile-reader.png" width="710" alt="iPhone 与 Android 上的文案阅读详情页，展示复制文案和更多操作入口"></a>
</p>

## Chrome 浏览器扩展与历史列表批量导入

如果在电脑浏览器里浏览视频，可以在电脑端进入“设置 → 浏览器扩展”，按界面提示点击“显示扩展文件夹”，然后在 Chrome 的扩展管理页开启“开发者模式”并加载该文件夹，最后回到灵感库点击连接即可。Mac 和 Windows 的连接按钮名称略有不同，具体按下方两张截图对应操作。

<p align="center">
  <a href="docs/images/mac-browser.png"><img src="docs/images/mac-browser.png" width="750" alt="Mac 版浏览器扩展设置步骤"></a>
</p>

<p align="center">
  <a href="docs/images/windows-browser.png"><img src="docs/images/windows-browser.png" width="750" alt="Windows 版浏览器扩展设置步骤"></a>
</p>

连接完成后，保持灵感库处于运行状态，在抖音、小红书或哔哩哔哩的作品页按下 **Control + Shift + Y**（Mac）或 **Ctrl + Shift + Y**（Windows）即可把当前作品加入待处理队列，无需复制链接或切换窗口。

<p align="center">
  <a href="docs/images/extension-hotkey.png"><img src="docs/images/extension-hotkey.png" width="880" alt="在 Chrome 作品页直接按下快捷键后提示已加入待处理"></a>
</p>

在个人收藏夹页面按下同一组快捷键时，会弹出历史列表预览面板，支持读取更多记录、按关键词筛选、勾选指定作品或批量提交已读取的内容，重复项会自动跳过，且不会改动原平台上的任何数据。

<p align="center">
  <a href="docs/images/extension-import.png"><img src="docs/images/extension-import.png" width="740" alt="浏览器扩展的历史列表预览面板，支持勾选指定作品或批量导入"></a>
</p>

## 本地保存路径与连接其他 AI 工具

灵感库将所有文案保存为标准 Markdown 文件，图片附件与对应文档存放在一起，不强制依赖 Obsidian、iCloud、中心账号或付费模型。备份或迁移时直接复制对应数据目录即可，也支持从其他目录导入已有的 Markdown 文档。需要让其他支持本地文件读取的 AI 工具查阅这些文案时，只需将对应本地文件夹路径授权给对方即可。

- **局域网同步与隐私**：手机和电脑在同一局域网内加密传输文案与附件；联网仅发生在提取公开作品信息、按需下载本地模型、检查软件更新和 iPhone 个人签名过程中。
- **Mac 与 Windows 默认路径**：可在电脑端“设置 → 存储”或对应文件夹菜单中直接打开当前文案库目录，避免手工查找系统路径。

## 用户反馈与版本更新

使用过程中遇到报错、连接超时、转写异常或功能建议，可以在电脑端或手机端的 **“设置 → 关于 → 用户反馈”** 直接跳转填写反馈表单，也可以访问 [GitHub Issues 反馈页](https://github.com/xuan0707-lll/inspiration-next/issues/new?template=feedback.yml)。提交反馈前请务必确认未包含个人密码、配对码或私密文案。

- **应用内更新**：Android、Mac 和 Windows 会在启动后于空闲主界面自动提示新版本，弹窗中以删除线标注旧版本号，并列明新版展开体积与压缩下载量；覆盖升级完成后首次回到首页会弹出“本次更新”摘要。iPhone 个人测试版在发现新版本后会提示通过原配对电脑完成更新与续签。
- **完整更新记录**：各版本的改动与修复详情见 [CHANGELOG.md](CHANGELOG.md)。

## 已知限制与待验证范围

以下情况在当前 `v0.4.11` 中尚未完成商业化或真实环境全覆盖验证，使用前请知悉：

- Mac 发行包未经过 Apple 公证，Windows 发行包未使用商业代码签名，iPhone 为免费个人签名安装方式且通常每 7 天需要续签。
- Windows 版暂未接入 Mac 版的多语言长音频分段转写策略，目前语音识别默认按中文处理。
- 局域网自签名通信证书有效期为 365 天，到期自动轮换功能尚未实现。
- 真实个人 Windows 电脑环境（无开发依赖、含中文 OneDrive 路径及第三方安全软件）、Windows 连接实体 iPhone、以及完整的 7 天无线自动续签周期目前仍待真机实测验证。

<details>
<summary><strong>从源码运行与测试</strong></summary>

项目使用 Flutter 3.50.3 及 Dart 3.14.4。根目录为纯 Dart 核心库，Flutter 应用位于 `app/` 目录，以下命令均在临时目录中执行：

```sh
dart pub get
(cd transport && dart pub get && dart run test/loopback.dart)
dart run test/plain_markdown.dart
dart run test/flow.dart --https
(cd worker && python3 -B -m unittest discover -s tests)
(cd app && flutter pub get && flutter test)
```

</details>

## 开源许可

Copyright © 2026 xuan0707-lll

灵感库项目代码以 [GNU GPL 第 3 版](LICENSE)（GPL-3.0-only）发布。随包分发的 FFmpeg、Sidelight 等第三方组件继续适用各自的许可条款，详见 [THIRD_PARTY.md](THIRD_PARTY.md)。
