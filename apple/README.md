# iPhone 离线收藏

快捷指令把“获取剪贴板”的文本和可选批注传给“收藏到灵感库”。动作只提取第一条受支持的链接，周围的分享文案不会进入队列。写入成功后动作才会提示已存到本机，此时电脑可能仍然离线。要从控制中心直接投递到电脑，请使用 [Runner 提供的“灵感库”动作](../app/ios/README.md)。

## 与新版 App 连接

新版 iOS Runner 已链接本地 Swift Package 的 `InspirationCapture` 库，并将 `iOS/SaveInspirationIntent.swift` 加入主 App target。离线收藏动作无需启动 Flutter 界面，它接收系统提供的文本并保存在本机。独立的投递动作由 Runner 实现。

独立创建一条测试快捷指令，串联“获取剪贴板”和“收藏到灵感库”。把剪贴板传到“分享文本”，快速收藏时留空批注，需要提示时让“显示通知”使用动作返回值。将这条新指令加入控制中心，不覆盖原指令。真机需要验证首次授权、冷启动、锁屏、飞行模式和电脑离线时的行为。

## 交接给同步层

主 App 容器的 `Library/Application Support/Inbox/<id>.json` 每次新增一条 UTF-8 记录。共享层扫描已完成的 JSON 文件，按 id 去重。原件保留在 Inbox，Runner 成功提交后在同级 InboxReceipts 中记录回执，便于应用下次打开时再取回 Markdown。离线收藏动作本身不触发网络请求。

```json
{"version":1,"id":"fc7492b1-013b-47a4-bd02-5581969815c5","url":"https://b23.tv/OfflineDemo","note":"示例批注","createdAt":"2026-12-18T07:30:00.000Z"}
```

支持抖音、B 站和小红书的 HTTPS 分享地址。仅对 xhslink.com 和 xhslink.cn 的 HTTP 短链升级到 HTTPS 后写入。分享文本最多 32 KiB，链接和批注分别最多 4096 字节。

## 隔离验收

在该目录运行 `./verify.sh`。脚本使用独立临时目录运行 Swift Testing、Mac SDK 的 App Intent 类型检查和命令行冒烟测试，结束后清理临时文件。该检查不覆盖 iPhone 真机或快捷指令注册。需要 Swift 6 和 Apple SDK。

单独生成一条给 Dart 同步层的离线样本时，可以使用以下命令。输出目录直接指向测试收件箱。CLI 成功时向标准输出打印与文件内容一致的一行 JSON，失败则输出单条错误 JSON，并以非零状态退出。

```sh
sample=$(mktemp -d)
swift run capture-cli --output "$sample/Inbox" '分享 https://b23.tv/OfflineDemo' '示例批注'
```
