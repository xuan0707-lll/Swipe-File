import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'iphone_install.dart';
import 'palette.dart';

class IphoneInstallButton extends StatelessWidget {
  final IphoneInstall service;
  const IphoneInstallButton(this.service, {super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: service,
    builder: (context, _) => TextButton.icon(
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => _InstallDialog(service),
      ),
      icon: Icon(
        service.attention ? Icons.warning_amber_rounded : Icons.phone_iphone,
        size: 17,
      ),
      style: service.attention
          ? TextButton.styleFrom(foregroundColor: InboxColors.alertText)
          : null,
      label: Text(
        service.attention
            ? '请检查 iPhone 续签'
            : service.installed
            ? '管理 iPhone 续签'
            : '安装 iPhone 测试版',
      ),
    ),
  );
}

class _InstallDialog extends StatefulWidget {
  final IphoneInstall service;
  const _InstallDialog(this.service);
  @override
  State<_InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<_InstallDialog> {
  bool consent = false, enableAfter = true;
  IphoneInstall get model => widget.service;

  Future<void> _forget() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('停止续签并清除本机登录记录？'),
        content: const Text('清除本机登录会话和签名材料。手机上的应用仍会到期，电脑和手机中的文案都会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: InboxColors.alertText),
            child: const Text('确认清除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => consent = false);
      await model.forget();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final expiry = model.expires?.toLocal();
      final style = Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(height: 1.5);
      return AlertDialog(
        scrollable: true,
        title: Text(model.installed ? 'iPhone 个人签名' : '安装 iPhone 测试版'),
        content: SizedBox(
          width: 445,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (expiry != null) ...[
                Text(
                  '设备尾号 ${model.suffix}  ·  到期时间 ${expiry.toString().substring(0, 16)}',
                  style: style,
                ),
                const SizedBox(height: 10),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: InboxColors.selectedRow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.phone_iphone,
                        size: 21,
                        color: InboxColors.accentText,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '仅 iPhone 个人测试版需要续签。安卓和只用电脑的用户可直接跳过，已装好手机端的用户可直接扫码配对。',
                          style: style,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '用数据线连接自己的 iPhone，解锁并点“信任”。安装后按提示开启开发者模式，再回到这里扫码配对。',
                  style: style,
                ),
                if (Platform.isWindows)
                  const Text('Windows 需要 Apple 设备服务，首次连接可在“Apple 设备”中确认。'),
              ],
              if (!model.available) ...[
                const SizedBox(height: 10),
                const Text('此电脑版本未配置 iPhone 测试包。已装好手机端可以直接扫码配对。'),
              ] else ...[
                const SizedBox(height: 6),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: model.installed ? model.automatic : enableAfter,
                  title: Text(model.installed ? '自动续签' : '安装成功后自动续签'),
                  subtitle: const Text(
                    '免费签名通常有效 7 天，提前 3 天自动尝试。请保持电脑端运行并联网。无线连接不上时，插上数据线并解锁手机即可。',
                  ),
                  onChanged: model.busy
                      ? null
                      : (v) {
                          if (model.installed) {
                            model.setAutomatic(v);
                          } else {
                            setState(() => enableAfter = v);
                          }
                        },
                ),
                if (!model.installed) ...[
                  const Divider(height: 24),
                  const Text(
                    '验证 Apple 账户前请注意',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '第三方签名组件 Sidelight 在独立窗口处理 Apple 账户密码和验证码。验证服务会收到 IP 和设备验证数据。首次验证时会自动选择可用服务。续签遇到网络故障会保留登录，稍后重试。本机加密保存登录凭据和签名私钥，供后续续签使用。',
                    style: style,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '只信任自己的电脑，建议用专用测试账户。签名占用开发额度，不会自动撤销已有证书。可在此清除本机登录记录。',
                    style: style,
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('我同意使用此组件为自己的设备签名'),
                    value: consent,
                    onChanged: model.busy
                        ? null
                        : (v) => setState(() => consent = v == true),
                  ),
                ],
              ],
              if (model.canRevalidate)
                TextButton(
                  onPressed: model.busy
                      ? null
                      : () => unawaited(model.verifyAndRenew()),
                  child: const Text('重新验证原账户并续签'),
                ),
              if (model.busy) const LinearProgressIndicator(),
              if (model.status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    model.status,
                    style: model.paused
                        ? const TextStyle(color: InboxColors.alertText)
                        : style,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (model.installed || model.status.isNotEmpty || model.hasComponent)
            TextButton(
              onPressed: model.busy ? null : _forget,
              child: const Text('清除本机登录记录'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          if (model.available)
            FilledButton(
              onPressed: model.busy || (!model.installed && !consent)
                  ? null
                  : () => unawaited(model.run(enableAfter: enableAfter)),
              child: Text(model.installed ? '手动续签' : '开始安装'),
            ),
        ],
      );
    },
  );
}
