# 灵感库 Android 宿主

入库有三个入口，名称和说明与 iOS 动作一致（“灵感库”，保存复制的作品链接，并发送到已配对的电脑）：快捷设置磁贴（在系统快捷设置的编辑面板添加）、长按桌面图标出现的“灵感库”快捷方式（可拖到桌面），以及系统分享面板里的“灵感库”（只取分享的文字，不读剪贴板）。复制抖音、小红书或 B 站作品链接后点击即直接入库，不弹确认框；Toast 显示状态，文案与 iOS 相同。链接存进手机（“已入库…”“已保存…”）时响提示音 `res/raw/capture.wav`（= design/sounds/kenney-cc0/confirmation_002.wav），规则表 design/sounds/earcon-cases.json 与 iOS 共用；铃声模式不是“响铃”或在设置 > 收藏 > 提示音关闭时不响（通道 `captureSoundEnabled` / `setCaptureSound`，存在 SharedPreferences `capture`）。随后留在原应用。批注在应用内“我的备注”填写。

磁贴服务本身不读剪贴板。点击后启动透明、无界面的 `CollectActivity`（不进最近任务），它在获得焦点时读一次剪贴板（安卓只允许前台应用读取），只提取作品链接，写入应用私有目录 `filesDir/Inbox/<uuid>.json`（格式与 iOS `Capture.encoded()` 一致），显示状态后关闭。读完剪贴板后窗口完全透明且不接收触摸。

已配对时，存好的那一条会立即提交给电脑（`PendingSync.kt`，iOS `PendingSync.swift` 的 Kotlin 版）：HTTPS 只信任配对时记录的叶子证书 SHA-256 指纹，不跟随重定向、不走代理，`POST /sync {v:1, op:"submit", entry}`，总时长不超过 8 秒。状态文案与 iOS 相同（“已入库，正在转写”“已入库，正在排队”“已保存，等待同步”“已保存，请检查配对”等）。电脑确认后在 `filesDir/InboxReceipts/<id>.ack` 写回执；原件保留，主应用回到前台仍会导入，并按同一编号补传，电脑按编号去重。安卓 13 起，没有通知权限的应用在后台发的 Toast 会被系统屏蔽，所以透明窗口要等状态出来、Toast 显示后才关闭：在线时约 0.1 秒，电脑离线时最多约 3 秒。安卓 12 起系统会另外提示“灵感库 pasted from your clipboard”，应用无法关闭这条提示。主应用下次回到前台会导入待处理队列，已配对的手机会尝试连接电脑。设备配对凭据使用 Android Keystore 的 AES-GCM 密钥加密，密文保存在 `noBackupFilesDir`。

电脑换了局域网地址时，主应用同步失败后会调用 `discover` 通道（`InboxDiscovery.kt`，NsdManager）：查找服务类型 `_inspire-inbox._tcp`、名称为 `Inbox-` 加证书指纹前 20 位的服务，只取私有 IPv4（优先）或 IPv6 ULA 地址和端口，5 秒内找不到就放弃。仍用原证书指纹连接，网络上的结果不会改变指纹。

磁贴图标 `res/drawable/ic_collect.xml` 取自 iOS 控制中心的品牌符号（四根竖线 + 三根横线）；桌面快捷方式用同一符号的彩色版 `ic_shortcut_capture`（图标里的蓝色与墨色，衬图标卡片底色）。桌面图标由 `python3 tool/android/icons.py` 从 `app/assets/icon.png` 生成（自适应图标 + 主题单色图层 + 旧版 PNG）。

## 发布签名与软件内更新

`app/build.gradle.kts` 读取环境变量 `INSPIRATION_KEY_PROPERTIES` 指向的 key.properties（`storeFile`、`storePassword`、`keyAlias`、`keyPassword`，`storeFile` 可相对该文件）；文件不存在时 release 退回 debug 签名。密钥和密码不进仓库。新旧安装包必须同一签名才能覆盖安装，用户数据才会保留。

Flutter 通道 `installUpdate(path)`（`UpdateInstall.kt`）只接受应用私有目录 `files/updates/` 或 `cache/updates/` 下的 `.apk`，并核对包名和签名证书与当前应用一致，再通过 FileProvider（`${applicationId}.updates`，只开放这两个目录）和 `ACTION_VIEW` 交给系统安装器；返回 `"installer"`。尚未允许“安装未知应用”时打开本应用的 `MANAGE_UNKNOWN_APP_SOURCES` 设置页，返回 `"settings"`，用户允许后需再调用一次。下载和 SHA-256 校验由 Dart 侧负责。

## 验证

工具链用 `tool/android/setup.sh base` 安装（JDK 21、Android SDK 36、NDK，不改动系统目录）。从 Flutter 应用目录运行 `flutter pub get` 后执行 `flutter build apk --debug`，再从本目录执行 `./gradlew :app:testDebugUnitTest`。首次构建时 Gradle 会自动补装插件需要的 Android SDK Platform 35。

真机验收时请覆盖 Android 14 前后的磁贴启动路径，检查锁屏解锁、手动粘贴、取消不入库，以及相机权限拒绝后再次扫码。电脑离线时暂存一条链接，恢复联网并打开主应用后确认只入库一次。关闭重启应用确认配对有效，解除配对后确认凭据不会恢复。
