part of 'controller.dart';

// Ship this version's copy with the app. Remote latest.json may already
// describe another release by the time a device first opens this build.
const _notesVersion = '0.4.13';
const _seenVersionKey = 'update.seenVersion';

class _InstalledRelease extends StatelessWidget {
  const _InstalledRelease();

  @override
  Widget build(BuildContext context) {
    final change = switch (_updatePlatform) {
      'android' => '未更新前每次打开应用都会弹出更新提醒；“设置”“软件更新”和“检查更新”始终保留小红点提示。',
      'ios' => '电脑端升级到新版后，只要开启了自动续签且两台设备在同一 Wi-Fi，电脑会自动将新版无线推送到 iPhone（无需等到 7 天到期）。',
      _ => '电脑端升级到新版后，只要开启了 iPhone 自动续签，就会自动检测到新版 iPhone 组件并无线同步推送到已配对手机。',
    };
    const titleFix = '修复电脑端更新后误将 iPhone 自动续签暂停、且签名未到期时无法覆盖升级新版的问题。';
    final fix =
        titleFix +
        switch (_updatePlatform) {
          'android' => '保留下载自动重试与浏览器下载兜底。',
          'ios' => '保留清晰的两步更新指引与持续小红点提示。',
          _ => '恢复无线发现已配对手机，确保跨版本升级后无需手动解除暂停。',
        };
    const heading = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
    const body = TextStyle(fontSize: 15, height: 1.55);
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 420),
      title: Row(
        children: [
          Image.asset('assets/icon.png', width: 48, height: 48),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '本次更新',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 2),
                Text(
                  '灵感库 $appVersion',
                  style: TextStyle(fontSize: 14, color: Color(0xff616269)),
                ),
              ],
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('新增功能', style: heading),
          const SizedBox(height: 5),
          Text(change, style: body),
          const SizedBox(height: 16),
          const Text('问题修复', style: heading),
          const SizedBox(height: 5),
          Text(fix, style: body),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('知道了'),
        ),
      ],
    );
  }
}
