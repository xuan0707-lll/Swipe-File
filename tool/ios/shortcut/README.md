# 灵感库后台收藏快捷指令

本工具面向安装包维护者，在 Mac 上生成可供 iPhone 导入的快捷指令。指令已配置“获取剪贴板” > “灵感库”两个动作，运行时由系统将剪贴板文字传给后台收藏动作，无需打开灵感库。模板使用默认图形，允许系统关联灵感库的应用图标。应用自带的控制中心按钮保留魔法棒。生成工具不会读取剪贴板、运行快捷指令或修改已有指令。模板结构参考 [ShortcutKit 文件格式说明](https://github.com/frontboat/shortcutkit/blob/main/docs/shortcut-file-format.md)。

## 从已签名的 iPhone 应用生成

在项目根目录执行以下命令，将示例路径替换为实际安装的主应用包。脚本会读取包标识、签名团队及动作元数据，核对后台收藏动作及其输入参数。

```sh
python3 -B tool/ios/shortcut/draft.py dist/ios/personal-XXXXXX/Runner.app --sign
```

## 仅使用团队标识和包标识生成

通过 Windows 安装 iPhone 测试版时，可在另一台 Mac 上使用目标应用的开发团队标识和完整包标识生成对应文件。此方式无需连接手机，也无需提供 IPA、Apple 账户密码、验证码、证书或私钥。请将示例中的虚构标识替换为实际值。

```sh
python3 -B tool/ios/shortcut/draft.py \
  --team ABCDEFGHIJ \
  --bundle com.inspirationinbox.inspirationNext.ABCDEFGHIJ \
  --sign
```

团队标识由 10 位大写英文字母或数字组成。原始包标识为 `com.inspirationinbox.inspirationNext`。使用 Sidelight 重签后，如包标识带有团队后缀，该后缀须与签名团队完全一致。请勿使用控制中心扩展的包标识。此方式仅校验所提供标识的格式和对应关系，无法核实设备上的实际安装版本或动作元数据。

## 签名与导入

默认仅生成 `dist/ios/shortcut/存到灵感库.unsigned.shortcut`，该文件供检查模板使用。显式指定 `--sign` 时，脚本会另行调用 Mac 的 `shortcuts sign --mode anyone` 生成 `存到灵感库.shortcut`。[苹果命令行指南](https://support.apple.com/guide/shortcuts-mac/run-shortcuts-from-the-command-line-apd455c82f02/10.0/mac/27)说明，签名时 Apple 会收到一份快捷指令副本用于验证。文件包含开发团队标识，仅应交付给对应应用的使用者。可通过 `--out` 指定其他输出目录，已有同名文件时脚本会停止以防覆盖。

在目标 iPhone 上打开已签名的 `存到灵感库.shortcut` 并确认添加。使用 iOS 18 或更高版本时，可在控制中心选择“添加控制” > “快捷指令” > “选取”，指定刚添加的指令。灵感库自带的前台控件会打开应用，需留在视频页时请选择“快捷指令”控件。

## 检查生成结果

以下测试使用虚构数据及模拟命令，覆盖原包、个人签名包、错误的团队后缀、后台动作参数和签名开关。测试不会访问真实凭据或执行签名。

```sh
python3 -B tool/ios/shortcut/test_identities.py -v
```

已有签名应用包时，可通过以下命令在临时目录检查模板。追加 `--sign` 会执行真实的快捷指令签名并检查输出文件头。

```sh
python3 -B tool/ios/shortcut/test_draft.py dist/ios/personal-XXXXXX/Runner.app
```

已有指令可以直接在引导页验证，无需删除或替换。应用内生成流程使用 v4 缓存，首次获取新版模板需要更新已配对的 Mac 客户端。新模板使用系统默认图形，让“快捷指令”关联 App 图标。若需保留已有魔法棒，请保留原指令。iOS 管理同一条快捷指令在控制中心和运行时的显示，应用不能分别覆盖两处图标。

模板和文件头检查无法证明 iPhone 导入及执行成功。真机验收时应使用测试链接，检查灵动岛显示的图标，确认用户无需手动组合动作，执行后仍停留在原页面，且“待处理”显示对应记录。首次运行时，iOS 可能要求确认相关权限。
