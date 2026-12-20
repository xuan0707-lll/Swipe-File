# 灵感库 iPhone 测试版接入

目标系统为 iOS 16 及以上。工程使用 Flutter 的 UIScene 宿主，连接本地 [InspirationCapture](../../apple) 与 [InboxDiscovery](../../apple_discovery) Swift 包，需要支持 Swift 6.2 的完整 Xcode 和 iOS SDK。开发测试需要独立的签名和设备授权。这里的说明适用于新版 Runner，已有 Obsidian 快捷指令和旧后台可以保持原状。

## 第一次使用

先在电脑端打开“设置” > “设备连接”，点“生成配对码”。两端接入可相互访问的局域网后，在手机端“设置” > “连接电脑”中选择“扫码配对”，根据系统提示允许相机和本地网络访问。如果手机不支持系统扫码或不方便授权相机，可以从自己的电脑复制一次性配对码，在手机选择“输入配对码”。配对码两分钟内有效，请勿分享。配对会同步两端文案库中的全部文案，请确认是自己的设备。

## 控制中心一键收藏

在抖音、小红书或哔哩哔哩复制作品链接，打开控制中心，点一次“灵感库”即可收藏。两种入口都会先把这一条存到手机，再尝试发送到电脑。电脑合盖时也能连续收藏，打开手机应用的“待处理”可以查看尚未同步的链接。想立即转写时，请让电脑保持唤醒，打开灵感库并启用局域网接收。

### 留在当前页面收藏

从 iPhone 的“设置” > “从控制中心收藏”或首次使用引导中选择“添加后台收藏快捷指令”。首次生成需要已配对的 Mac 运行新版灵感库并联网。系统显示导入预览后，请确认添加。若系统无法直接接收文件，请选择“快捷指令”打开，或将文件存入“文件”后打开。系统接收文件不代表用户已完成添加。

在 iOS 18 及以上版本，按[苹果的控制中心说明](https://support.apple.com/zh-cn/guide/shortcuts/apd06a9201d4/ios)添加“快捷指令”控件，并选取导入的“灵感库”。系统的“获取剪贴板”动作将分享文本交给 `SaveAndSendInspirationIntent`。该动作在后台执行，保存完成后返回，不主动打开应用。

升级应用会保留已添加的快捷指令。若灵动岛仍显示红底魔法棒，请更新 Mac 和 iPhone 上的灵感库，再次选择“添加后台收藏快捷指令”，在系统提示时确认替换同名指令，无需先删除原指令。新版模板允许系统使用灵感库的应用图标，实际显示由 iOS 决定。

应用仅在用户发起添加时，才会按安装标识经已配对的加密通道请求模板。个人签名版本可能带团队后缀。Mac 根据主包标识及团队标识生成固定的两个动作，调用 [shortcuts sign --mode anyone](https://support.apple.com/zh-cn/guide/shortcuts-mac/apd455c82f02/mac) 交由 Apple 验证。模板不含剪贴板、登录凭据和文案。手机在应用私有目录按安装标识缓存返回文件，控制中心上运行收藏时不依赖签名服务。

Windows 暂不支持调用系统签名工具。使用 Windows 安装测试版时，可由有权限的维护者在 Mac 上[按对应安装标识生成签名文件](../../tool/ios/shortcut/README.md)，在 iPhone 上打开并确认添加。不同团队的个人签名包不能共用一份文件。

### 用应用自带的魔法棒按钮

iOS 18 及以上可在控制中心长按空白处，点“添加控制”，搜索“灵感库”并选择带魔法棒的按钮。将控件拉宽即可显示名称。点按时系统会打开灵感库，应用进入前台后读取这一次复制的链接并自动保存，应用内提示约两秒后消失，点一下屏幕也能立即收起。如果 iOS 询问是否允许粘贴，请按需授权。普通打开应用时不会读取剪贴板。

这两个入口有不同的系统限制。[原生控制中心按钮](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system)可以显示定制符号，而“快捷指令”控件的图标由系统管理。苹果的 [RunSystemShortcutIntent](https://developer.apple.com/documentation/appintents/runsystemshortcutintent) 仅适用于普通小组件中的 SwiftUI Button，不能用它让原生控制中心按钮在后台调用已有快捷指令。

### 怎样读懂入库状态

快捷指令成功表示手机已经保存并读回这条链接。若剪贴板为空、链接无法识别或手机未能保存，动作会中止。已开启失败提醒时，由应用发出本地通知或在前台显示带原图标的提示。无权限或通知提交失败时，保留快捷指令原有报错，图标由系统控制。系统的运行提示不一定展示动作返回的文字，可以在“待处理”查看每条收藏的进度。

动作返回“已保存到手机，等待同步”时，链接还在手机上。电脑收到链接后会返回“已入库，正在排队”或“已入库，正在转写”，完成后到对应的文件夹或“全部文案”查看。

## 回家时提交收藏

电脑恢复可用后，iOS 允许后台刷新时，手机会尝试补交未确认的收藏。后台执行时间由系统决定。下次用快捷指令收藏时，手机会优先提交刚保存的链接，收到电脑确认后再从最早未确认的条目开始补传。也可以直接打开手机应用或运行“同步待处理收藏”。

如果想在接入家里的 Wi-Fi 时主动提交，可以在“快捷指令 → 自动化”中创建个人自动化，选择“无线局域网”，指定对应网络并运行“同步待处理收藏”。系统提供“立即运行”时可以打开它。

这条自动化只在接入该网络时触发。Mac 当时还在睡眠、手机重启后尚未解锁、本地网络权限未授予，或者系统暂缓执行时，都可能没能提交。桌面端地址变更后也可能需要打开 App，让 Bonjour 重新发现电脑。稍后可再次运行同步动作，或打开 App 使用“立即同步”。手机 App 打开后才会取回生成的 Markdown 正文。有关条件可查阅苹果的[无线局域网自动化说明](https://support.apple.com/zh-cn/guide/shortcuts/apde31e9638b/ios)及[本地网络权限说明](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)。

## 文件和凭据

- “灵感库”（原“收藏并发送到电脑”）和“收藏到灵感库”把每条分享原子写入本地 `Library/Application Support/Inbox/<id>.json`，核对读回的内容后才通知手机应用。原始剪贴板中与分享无关的文字不会写入文件。“灵感库”会先投递当前链接，再用短时间补交至多 8 条积压的收藏。
- “同步待处理收藏”读取本机钥匙串中的凭据，按已保存的证书指纹验证电脑，只向 `/sync` 发送 `submit` 消息。它不上传视频、不回传正文。每次最多提交 25 条，约十秒后停止发起新请求。只有电脑明确返回相同编号和有效状态时，才会在同级 `InboxReceipts` 写入回执。同步会保留收件箱原件，重复发送由电脑按编号去重。电脑确认接收不代表转写已经成功。
- 在手机上删除待处理收藏后，收件箱原件会移至“回收站”中的“待处理”目录。快捷指令在批量同步时会跳过已移走的条目，已发往电脑的请求无法撤回。
- Flutter 通过 `inspiration.native` 的 `support`、`documents` 获取系统目录。完整 Markdown 文案位于“文件” > “我的 iPhone” > “灵感库” > “文案库”，私有队列和数据库保留在 Application Support。钥匙串条目使用 `AfterFirstUnlockThisDeviceOnly` 且关闭同步，不随 Markdown 文件共享。
- 配对完成后，手机后台只使用已有凭据和地址，不自行查找或信任陌生设备。若怀疑凭据泄露，需在电脑端解除配对。仅在手机删除凭据不会撤销电脑端授权。

## 验证范围

在新版项目根目录准备好 Dart 包后，可用下列脚本检查 Swift 原生动作到 Dart 桌面端的投递和 Markdown 生成。测试使用随机的本机回环端口、临时证书和临时文案库，处理程序仅读取离线字幕样本。配对凭据通过标准输入传入测试程序，不访问真实钥匙串。

```sh
app/ios/Checks/verify.sh
```

在配置了本地媒体和 Whisper 的 Mac 上，还可以验证接收动作是否会自动唤起转写。该测试在独立目录里用合成中文语音代替平台视频，其余步骤使用真实的本机 HTTPS、Flutter 收件处理与 Markdown 同步。

```sh
CHECK_BUNDLED_WORKER="$PWD/dist/灵感库·预览版.app/Contents/Resources/worker" app/ios/Checks/verify.sh --speech
```

编译 Runner 后，可检查 Xcode 写入的动作元数据：动作名、描述、不打开应用，以及 AppShortcuts。

```sh
xcodebuild build -workspace app/ios/Runner.xcworkspace -scheme Runner -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/inspiration-dd
python3 -B tool/ios/check_intent.py /tmp/inspiration-dd/Build/Products/Debug-iphonesimulator/Runner.app
```

本机检查覆盖无效输入和写入失败时的错误反馈，并验证连续三次离线收藏后手机能读回全部链接、下一次收藏时按编号补交，以及后台分批提交和撤销配对后的行为。RunnerTests 包含状态文案和本机保存逻辑的 XCTest，可在完整 Xcode 中选 Runner 方案执行 Test。真机验收需另外检查两种控制中心入口的首次授权、提示显示、冷启动投递，以及电脑睡眠后的补传。应用图标由 `swift tool/ios/BuildIcons.swift` 使用 1024 像素的原始图标制作，去掉 Mac 图标专用的透明留白。原生控制中心控件使用系统符号 `wand.and.stars`。
