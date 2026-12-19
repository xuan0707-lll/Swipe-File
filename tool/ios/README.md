# iPhone 本地构建验证

在新版项目根目录运行。使用包含 iPhoneOS SDK、支持 Swift 6.2 的完整 Xcode，并将 Flutter 加入 PATH 或设置 `FLUTTER_ROOT`。脚本按 `--xcode`、`DEVELOPER_DIR`、系统已选 Xcode 的顺序选择开发环境，指定路径无效时停止。它只给子进程设置开发目录，保留系统原设置。

```sh
python3 tool/ios/build.py --xcode /Applications/Xcode.app --config-only
python3 tool/ios/build.py --xcode /Applications/Xcode.app
```

脚本在临时工程运行 `flutter pub get` 和 iOS Release 配置生成，核对 Flutter 插件注册表、SwiftPM 依赖和实际产品名。首次解析 Dart、Swift 包时可能需要联网。第二条命令还会编译无签名真机包，输出到 `dist/ios/unsigned-*/Runner.app`。它只能验证编译，不能直接安装。

### 可选的桌面安装预览

测试人员请看[按设备安装与配对](../../INSTALL.md)。本地打包时，将下面的路径替换为刚才构建输出的无签名 Runner.app。工具会检查应用和扩展的标识、真机平台和敏感文件，拒绝包含个人描述文件的包。输出目标必须是新文件。制作带个人安装功能的桌面包时，先按[签名组件构建说明](../signing/README.md)在目标平台构建带加密存储的签名程序，核对绝对路径和摘要。

```sh
python3 -B tool/ios/companion.py dist/ios/unsigned-XXXX/Runner.app dist/Inspiration-iPhone.ipa
export IPHONE_SIGNER="$work/source/target/release/sidelight-cli"
export IPHONE_SIGNER_SHA256="$(shasum -a 256 "$IPHONE_SIGNER" | cut -d' ' -f1)"
export IPHONE_IPA="$PWD/dist/Inspiration-iPhone.ipa"
export IPHONE_IPA_SHA256="$(shasum -a 256 "$IPHONE_IPA" | cut -d' ' -f1)"
PREVIEW_DEST="$PWD/dist/iphone-preview" bash tool/mac/build.sh
```

Windows 本地预览需要将通用未签名手机包和 Windows 签名组件的摘要分别写入 Flutter 构建参数 `--dart-define=IPHONE_IPA_SHA256=…` 和 `--dart-define=IPHONE_SIGNER_SHA256=…`。运行 `tool/windows/package.ps1` 时，提供同名的两个环境变量，用 `IPHONE_IPA`、`IPHONE_SIGNER` 指定对应的绝对路径。在 Mac 加入手机包的方法见[签名组件构建说明](../signing/README.md)。

按需下载模式要在编译时固定 GitHub Release 中具体版本的 HTTPS 附件链接和 SHA-256，不能使用 latest。Mac 构建使用 `IPHONE_IPA_URL` 与 `IPHONE_IPA_SHA256` 环境变量，Windows Flutter 构建使用同名的两个 `--dart-define`。此模式不设置 `IPHONE_IPA`，只会在主动安装并检测到目标手机后下载。没有可公开分发的版本时保持这个入口未配置。

当前测试覆盖模拟设备、模拟安装进程及两份签名描述文件的核对。Mac 经 USB 连接 iPhone，完成了真实账户验证与安装，并用测试时钟提前触发两次真实自动续签。自然跨周续签、无线重连和 Windows 连接 iPhone 仍需在独立设备上验证。要检查安装前后的文案库和控制中心快捷动作，并用一条离线收藏确认重开后可以补传。不要把个人签名产物、登录文件或手机配对记录放进仓库。

### Xcode 签名归档

已在本机准备好对应 Bundle ID 的签名证书和描述文件后，显式指定自己的十位团队标识生成签名归档。

```sh
python3 tool/ios/build.py --xcode /Applications/Xcode.app --archive --team "$APPLE_TEAM_ID"
```

归档通过签名和团队校验后保存在 `dist/ios/archive-*/Runner.xcarchive`。脚本不申请证书、不上传构建。归档成功后仍需真机测试，参见 [iPhone 接入指南](../../app/ios/README.md)。

## 面向外部用户

公测时 GitHub 下载页链接到苹果生成的 TestFlight 公开邀请，正式版链接到 App Store。开发包、上传苹果用的 IPA 和个人试装快捷指令都不作为 iPhone 下载地址。[公测准备与新设备验收](TestFlight.md)包含审核说明草稿、外部测试流程和验收标准。

在已配置开发者计划团队、App ID 和分发凭据的 Mac 上，使用前面归档命令的实际输出路径导出。下面的命令仅在本地导出和检查，不会上传。也可用第二行复核从 Xcode 导出的 IPA。

```sh
python3 -B tool/ios/distribution.py --archive "$ARCHIVE_PATH" --team "$APPLE_TEAM_ID"
python3 -B tool/ios/distribution.py --check "$IPA_PATH" --team "$APPLE_TEAM_ID"
```

导出选择 `app-store-connect`，允许外部测试并保留工程中的构建号。脚本会校验主应用和控制中心扩展的签名、描述文件、版本及快捷动作，拒绝个人试装包和限制设备的分发包。用 `python3 -B tool/ios/test_distribution.py` 在离线环境测试判断逻辑。实际可用性以苹果处理结果及新用户的安装验证为准。

## 个人设备试装

打开 `app/ios/Runner.xcworkspace`，在 Runner 和 InspirationControl 的 Signing & Capabilities 中选择同一个团队并启用自动签名。控制中心的扩展使用主应用标识加 `.Control`，与主应用共用 Flutter 的版本号和构建号。扩展只负责展示按钮和请求主应用前台处理，无需额外的 App Group 或推送权限。保持 Flutter 在 PATH 中，并在 app 目录运行 `flutter pub get` 和 `flutter build ios --release --config-only --no-codesign`。

在 Xcode 27 和 iOS 27 或更高版本上，Mac 与 iPhone 连接同一 Wi-Fi 后，可在 Device Hub 的“+”中选择 Pair Nearby Device，按提示在 iPhone 的“设置” > “隐私与安全” > “开发者模式”中操作。开启后会降低设备的部分安全保护，需要重启、解锁并再次确认。按照屏幕提示核对目标设备，完成配对和信任。也可以用支持数据传输的线缆完成配对。详见苹果的[设备配对指南](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)和[开发者模式说明](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)。

在项目根目录运行 `python3 tool/ios/device.py` 只核对连接。获准试装后才使用 `python3 tool/ios/device.py --install`。后者会把 Xcode 当前唯一可用的 iPhone 注册至工程指定的开发团队，向苹果申请签名所需的资源并构建 Release 版。脚本核对签名、快捷指令和描述文件中的目标设备，再安装到同一台手机并请求启动。不会上传 App Store Connect。签名产物保留在本机的 `dist/ios/personal-*` 中，含有设备专属的开发描述文件，请勿分发。

设备已在个人团队注册且 Xcode 已取得描述文件时，如果构建在等待真机准备的阶段超时，可通过 `python3 tool/ios/device.py --install --generic` 使用通用 iOS 目标编译。安装前依然会核对签名和设备，安装和启动仍然使用 Xcode 的真机服务。遇到开发镜像挂载错误时，已签名的包会保留在本机，应以手机返回的安装记录为准。

可用 `python3 -B tool/ios/test_device.py` 离线检查设备选择逻辑。Xcode 配对只用于开发试装，安装后还需要在新版“灵感库”中单独配对来发送链接。
