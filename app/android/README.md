# 灵感库 Android 宿主

## 首次设置

首次打开应用，先按使用引导与电脑配对，再添加下拉面板中的“灵感库”快捷按钮。Android 13 及以上可在引导中发起添加，按系统提示确认。Android 7 至 12 或系统未提供添加弹窗时，下拉展开快捷设置，进入“编辑”，将“灵感库”拖至常用区域并返回应用。

`inspiration.native` 的 `requestCaptureTile` 调用系统添加接口。只有 `added` 和 `alreadyAdded` 证明添加成功，拒绝、忙碌、失败或超时都不能直接完成引导。`captureTileAdded` 读取首次设置记录。系统的 `onTileAdded` 回调和实际点击也能确认按钮已添加。旧版本升级后，如果按钮已经在面板里，可以直接点一次再返回应用。若只想核验按钮，请先确保剪贴板中没有待收藏的作品链接。

新安装的设备在首次设置完成前，快捷入口会提示先完成相应步骤，不读取剪贴板，也不保存分享内容。升级前已配对的用户仍可使用长按和系统分享，应用内引导会核验下拉按钮。首次设置完成后，主动移除按钮不影响其他收藏方式。配对凭证存在但电脑离线或密钥暂时锁定时，保留本地收藏能力。

## 收藏

复制抖音、小红书或 B 站的作品链接后，下拉点“灵感库”，或长按桌面图标选择“灵感库”快捷方式。也可在系统分享面板中选择“灵感库”，此时只接收分享的文字，不读取剪贴板。收藏后仍停留在原应用，屏幕顶部会短暂显示结果。需要填写备注时，可在应用内编辑“我的备注”。

收藏后，屏幕顶部会短暂显示处理状态。想在通知栏看后续进度，请在“开始收藏”页点“开启转写通知”并允许通知。已完成引导的用户可以打开“设置 → 下拉快捷收藏”启用。电脑端也要更新到 0.4.9 或以上，通知才能跟随转写进度刷新。

系统通知只展示状态。后台任务通过配对通道按编号查询 `status`，不再发送链接，也不会重试失败的转写。手机系统决定后台任务的实际执行时间。查询最长持续 15 分钟，用户划掉通知或电脑确认处理完成后停止。未授权通知时仍显示屏幕顶部的文字提示。

链接存进手机后才会响提示音 `res/raw/capture.wav`（原文件为 `design/sounds/kenney-cc0/confirmation_002.wav`），对应规则见 `design/sounds/earcon-cases.json`。手机处于静音或振动模式，或在“设置 → 收藏”中关闭“提示音”时，不播放声音。通道 `captureSoundEnabled` 和 `setCaptureSound` 从 SharedPreferences `capture` 读取和保存设置。

磁贴服务本身不读剪贴板。点击后启动顶部的 `CollectActivity`（不进最近任务），它在获得焦点时读一次剪贴板（安卓只允许前台应用读取），只提取作品链接，写入应用私有目录 `filesDir/Inbox/<uuid>.json`（格式与 iOS `Capture.encoded()` 一致），显示状态后关闭。读取后窗口不再占用焦点，提示区域之外仍可操作。

已配对时，存好的那一条会立即提交给电脑（`PendingSync.kt`，iOS `PendingSync.swift` 的 Kotlin 版）：HTTPS 只信任配对时记录的叶子证书 SHA-256 指纹，不跟随重定向、不走代理，`POST /sync {v:1, op:"submit", entry}`，总时长不超过 8 秒。状态文案按接收回执显示（“已入库，正在转写”“已入库，正在排队”“已保存，等待同步”“已保存，请检查配对”等）。电脑确认后在 `filesDir/InboxReceipts/<id>.ack` 写回执；原件保留，主应用回到前台仍会导入，并按同一编号补传，电脑按编号去重。安卓 13 起，没有通知权限的应用在后台发的 Toast 会被系统屏蔽，所以透明窗口要等状态出来、Toast 显示后才关闭：在线时约 0.1 秒，电脑离线时最多约 3 秒。安卓 12 起系统会另外提示“灵感库 pasted from your clipboard”，应用无法关闭这条提示。主应用下次回到前台会导入待处理队列，已配对的手机会尝试连接电脑。设备配对凭据使用 Android Keystore 的 AES-GCM 密钥加密，密文保存在 `noBackupFilesDir`。

电脑换了局域网地址时，主应用同步失败后会调用 `discover` 通道（`InboxDiscovery.kt`，NsdManager）：查找服务类型 `_inspire-inbox._tcp`、名称为 `Inbox-` 加证书指纹前 20 位的服务，只取私有 IPv4（优先）或 IPv6 ULA 地址和端口，5 秒内找不到就放弃。仍用原证书指纹连接，网络上的结果不会改变指纹。

桌面图标、长按快捷方式和系统分享入口共用 `@mipmap/ic_launcher`。彩色图标由 `python3 tool/android/icons.py` 从 `app/assets/icon.png` 生成，保留白底、红色声波和深色文字线条。快捷设置磁贴和桌面主题图标使用同一组透明底单色路径，由系统着色。

## 发布签名与软件内更新

`app/build.gradle.kts` 读取环境变量 `INSPIRATION_KEY_PROPERTIES` 指向的 key.properties（`storeFile`、`storePassword`、`keyAlias`、`keyPassword`，`storeFile` 可相对该文件）；文件不存在时 release 退回 debug 签名。密钥和密码不进仓库。新旧安装包必须同一签名才能覆盖安装，用户数据才会保留。

Flutter 通道 `installUpdate(path)`（`UpdateInstall.kt`）只接受应用私有目录 `files/updates/` 或 `cache/updates/` 下的 `.apk`，并核对包名和签名证书与当前应用一致，再通过 FileProvider（`${applicationId}.updates`，只开放这两个目录）和 `ACTION_VIEW` 交给系统安装器；返回 `"installer"`。尚未允许“安装未知应用”时打开本应用的 `MANAGE_UNKNOWN_APP_SOURCES` 设置页，返回 `"settings"`，用户允许后需再调用一次。下载和 SHA-256 校验由 Dart 侧负责。

## 验证

工具链用 `tool/android/setup.sh base` 安装（JDK 21、Android SDK 36、NDK，不改动系统目录）。从 Flutter 应用目录运行 `flutter pub get` 后执行 `flutter build apk --debug`，再从本目录执行 `./gradlew :app:testDebugUnitTest`。首次构建时 Gradle 会自动补装插件需要的 Android SDK Platform 35。

真机验收时，先在未配对状态下从系统分享和长按快捷方式进入，确认不会读取或保存内容。配对后拒绝系统添加请求，重启应用应回到快捷按钮设置。分别检查手动添加、已有按钮、升级后点击验证以及 Android 14 前后的磁贴启动路径。

完成引导后，在电脑离线时暂存一条链接，恢复联网并打开主应用，确认只入库一次。重启后检查配对与首次设置记录，解除配对后再次尝试收藏应提示重新连接电脑。另需核验锁屏解锁和相机权限被拒绝后再次扫码。
