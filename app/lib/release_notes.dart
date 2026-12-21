part of 'controller.dart';

// Ship this version's copy with the app. Remote latest.json may already
// describe another release by the time a device first opens this build.
const _notesVersion = '0.4.14';
const _seenVersionKey = 'update.seenVersion';

class _InstalledRelease extends StatelessWidget {
  const _InstalledRelease();

  @override
  Widget build(BuildContext context) {
    final change = switch (_updatePlatform) {
      'android' => '支持通过系统下载管理器在锁屏或后台下载更新包，并在通知栏显示进度；未更新前继续保留红点提示。',
      'ios' => '电脑端升级到新版后，只要开启了自动续签且两台设备在同一 Wi-Fi，电脑会自动将新版无线推送到 iPhone（无需等到 7 天到期）。',
      _ => '桌面端双栏拖动热区加宽至 14px 并增加悬停高亮，收起侧栏后新增“展开侧栏”按钮；窄栏同步保留 iPhone 自动续签状态提醒图标。',
    };
    final fix = switch (_updatePlatform) {
      'android' => '修复后台下载中断后需重头开始的问题，保留浏览器下载兜底与自动重试。',
      'ios' => '修复电脑端跨版本无线推送新版 iPhone 包时的预检版本拦截问题。',
      _ => '修复从旧版跨版本无线升级 iPhone 时预检误拦导致自动续签暂停的问题，并去掉双栏收起后的盲拉死区。',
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
