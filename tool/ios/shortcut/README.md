# 一键安装的灵感库快捷指令

这份脚本在本机生成两步快捷指令：获取剪贴板 → 灵感库。它不会访问已有快捷指令，也不会读取剪贴板。

在新版项目根目录执行以下命令，把示例路径换成已签名的真机包。

```sh
python3 -B tool/ios/shortcut/draft.py dist/ios/personal-XXXXXX/Runner.app --sign
```

脚本读取这个 App 的包标识、签名团队和动作元数据，先输出未签名的 `dist/ios/shortcut/灵感库.unsigned.shortcut`，再用 `shortcuts sign --mode anyone` 签成 `灵感库.shortcut`。把签名后的文件用隔空投送或“文件”发到 iPhone，点开即可添加。目标文件已存在时脚本停止，不覆盖。不加 `--sign` 时只生成未签名文件。`--out` 可以指定其他输出目录。

文件含开发团队标识，请留在本机。[苹果的命令行指南](https://support.apple.com/guide/shortcuts-mac/run-shortcuts-from-the-command-line-apd455c82f02/10.0/mac/27)说明签名时苹果会收到一份副本用于验证。这里用 anyone 模式，不会附上个人联系信息。序列化结构参考 [ShortcutKit 的格式说明](https://github.com/frontboat/shortcutkit/blob/main/docs/shortcut-file-format.md)。

可以用一个已签名的真机包检查生成结果。加 `--sign` 时会同时检查签名。

```sh
python3 -B tool/ios/shortcut/test_draft.py dist/ios/personal-XXXXXX/Runner.app --sign
```
