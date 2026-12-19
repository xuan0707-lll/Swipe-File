# 灵感库的个人签名组件

**安卓手机和只用电脑的用户可以直接跳过续签。** 只有在自己的 iPhone 上使用个人签名测试应用时才需要这个组件。这里写给构建和检查安装包的人，日常使用请看[安装说明](../../INSTALL.md)。

签名组件由 [Sidelight 1.1.0 源码](https://github.com/second-light/Sidelight/tree/b89b31853a2cf034b384c3b433de98310c48ce50) 构建，沿用上游的 [GPL-3.0-only](LICENSE) 及各子模块原许可证。`prepare.py` 仅修改指定版本的独立源码副本。分发修改过的组件时请同时提供对应源码、许可证和构建说明。直接下载的上游可执行文件没有下面的改动，不能代替本组件。

公开预览版使用上游已有的远程 v3 验证服务。构建时移除了依赖外部 Android 库的可选加载器，未包含该加载器及其专用依赖。具体修改和锁定的依赖版本见[同版组件源码](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.6/SwipeFile-Sidelight-Source-0.4.6.zip)。

## 验证窗口

如果账户、密码或验证码输入有误，点“返回重新输入”即可回到同一个窗口的第一步。窗口保留可修改的账号，清空密码、验证码和短信号码。请核对后再点“继续验证”。网络故障也可以这样重试，操作不会自动重新提交密码。Apple 明确锁定账户时，请按提示先恢复账户。

首次登录使用 `--swipe-login`。用户手动点“重新验证原账户并续签”时，灵感库改用 `--swipe-revalidate`，无需清除本机登录记录。组件先核对已保存的账户邮箱，登录后再比对 Apple 账户标识和开发团队标识。只有原账户和原团队都匹配时才会更新加密会话并尝试续签。

打开验证窗口时，灵感库只向校验过的组件传入对应的固定参数，关闭标准输入并丢弃输出，以退出状态和加密文件检查为准。窗口由修改版 Sidelight 在独立进程中提供，复用上游的 Iced、账户登录和双重认证流程。第三方签名需要账户密码，这与苹果为普通应用提供的用户登录功能不同。窗口不会通过灵感库传递账号、密码或验证码。诊断只使用结果类别，取消、超时和拒绝均停止安装。

首次登录时，Sidelight 自动选择可用的验证服务，用户无需指定服务器。保存会话后，续签只检查并使用原验证服务，不把旧会话交给其他服务。开启自动续签后，如果安装前遇到验证服务返回 502 等明确的临时故障，电脑端会保留登录记录，每隔 15 分钟重试。账户验证被拒或安装结果不明时会暂停。只有用户主动打开验证窗口，组件才可重新选择验证服务。

`cargo test --release --locked -p sidelight-cli --bin sidelight-cli swipe_login` 使用模拟值验证输入、错误映射和取消操作。测试不发起 Apple 登录。只有在真实账户签发并核对安装结果后才能确认首次安装通过。

## 保存哪些信息

账户会话和开发私钥由签名程序直接加密，写入同目录临时文件后再原子替换。Mac 通过 [系统钥匙串](https://developer.apple.com/documentation/security/keychain-services) 保管随机密钥，使用 ring 的 AES-256-GCM。Windows 调用[当前用户范围的 DPAPI](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata)。会话与私钥使用不同的用途标识。磁盘上仍有续签日期、设备尾号、配对服务配置等普通状态，加密范围不包括全部配置或用户文案。

验证失败或文件损坏时不会写回明文。旧版的 accounts.json 和 key.pem 会阻止安装，需要本人清除后重新验证。删除本机记录不能撤回以前被复制到其他位置的文件。同一个已解锁的系统账户仍能使用这些凭据，不能把它当成共享电脑的隔离措施。签名时接触 Apple 和第三方验证服务，具体流程见[上游说明](https://github.com/second-light/Sidelight/blob/v1.1.0/docs/sign-in.md)。

## 构建和检查

以下命令从灵感库项目根目录执行，使用新的临时目录。命令不登录 Apple，不连接手机。`--swipe-self-test` 只用虚构数据，钥匙串测试使用单独标识，结束后删除测试密钥。

```sh
set -eu
work=$(mktemp -d)
git clone -c core.autocrlf=false --depth 1 --branch v1.1.0 https://github.com/second-light/Sidelight.git "$work/source"
python3 tool/signing/prepare.py "$work/source"
mkdir -p "$work/source/apps/sidelight-cli/src/bin"
cp tool/signing/check_store.rs "$work/source/apps/sidelight-cli/src/bin/swipe-store-probe.rs"
(
  cd "$work/source"
  export RUSTFLAGS="--remap-path-prefix=$HOME=/build --remap-path-prefix=$work/source=/signer -C link-arg=-mmacosx-version-min=13.0"
  cargo build --release --locked -p sidelight-cli --bin sidelight-cli --bin swipe-store-probe
  target/release/sidelight-cli --swipe-self-test
  SWIPE_SYNTHETIC_DIRECTORY="$work/synthetic" target/release/swipe-store-probe --swipe-self-test
)
export IPHONE_SIGNER="$work/source/target/release/sidelight-cli"
export IPHONE_SIGNER_SHA256=$(shasum -a 256 "$IPHONE_SIGNER" | cut -d' ' -f1)
```

Mac 版用 `IPHONE_IPA` 指向由 `tool/ios/companion.py` 生成的未签名包，按 `tool/mac/build.sh` 的要求准备 Flutter 和媒体工具。构建脚本在复制组件前校验摘要，重新进行本机代码签名后再把最终摘要编入应用。

Windows 原生测试见 [windows-app.yml](../../.github/workflows/windows-app.yml) 的 signer 任务。普通 Windows CI 包只测桌面功能。制作带 iPhone 安装功能的版本需要另备同一版未签名 IPA 和 Windows 组件，给 Flutter 构建传入 `--dart-define=IPHONE_IPA_SHA256=…` 和 `--dart-define=IPHONE_SIGNER_SHA256=…`。打包时将两个绝对路径和对应摘要分别通过 `IPHONE_IPA`、`IPHONE_SIGNER`、`IPHONE_IPA_SHA256` 和 `IPHONE_SIGNER_SHA256` 传给 `tool/windows/package.ps1`，不使用个人证书构建分发包。

也可以在 Windows 上用 <code>-AttachIpaLocally</code> 暂缓加入 iPhone 文件。仍需编译时绑定同一份未签名 IPA 和组件的 SHA-256，验证 Windows 暂存包后，在 Mac 上用 <code>python3 tool/windows/complete_preview.py 暂存.zip 未签名.ipa 完整.zip --signer-sha256 组件摘要</code> 核对并组装。暂存包不能直接用于安装手机应用。

## 真机验收

本次 Mac 通过数据线和真实 Apple 账户完成了安装、自动续签及新版本覆盖更新。测试只提前了调度器的时钟，设备系统时间保持不变，尚未自然经过一周。主程序与扩展的描述文件有效期均已延长，自动续签和新版本覆盖后，测试数据仍可读取。

Mac 的备用无线连接使用完整 Xcode 提供的 `devicectl`，只查找已配对的原 iPhone。原服务返回 502 时，直接换服务会使原会话被拒绝。现在自动续签固定登录时的验证服务，手动重新验证原账户时允许签名组件重新协商服务。完成一次原账户验证后，提前触发的续签检查已经通过 Wi-Fi 在原 iPhone 上签发并安装，设备回执及较早的到期日均已核对。测试没有等待完整的七天，Windows 暂无实体 iPhone 结果。

复测时，请用单独的测试账户和已信任的手机核对签发前后的应用标识、文案和到期时间。首次个人签名可能产生独立的应用目录，请保留已有应用。在第二次签发后，只有手机安装成功，且主程序与扩展中更早的到期时间确实延长，才算续签通过。断开 USB 后再单独检查无线发现。模拟时钟和合成凭据不能证明这些操作成功。
