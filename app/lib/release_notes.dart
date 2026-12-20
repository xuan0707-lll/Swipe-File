part of 'controller.dart';

// Ship this version's copy with the app. Remote latest.json may already
// describe another release by the time a device first opens this build.
const _notesVersion = '0.4.10';
const _seenVersionKey = 'update.seenVersion';

class _InstalledRelease extends StatelessWidget {
  const _InstalledRelease();

  @override
  Widget build(BuildContext context) {
    final change = switch (_updatePlatform) {
      'android' => '更新前可以查看下载量和新版大小。下载遇到网络问题时，可改用浏览器下载。',
      'ios' => '打开文案库就能收到新版本提醒，点“立即更新”可查看电脑更新步骤。',
      _ => '更新前可以查看下载量和新版大小。平台图标移到作者名前，给标题留出更多空间。',
    };
    const titleFix = '修复了部分作品有标题，转写后却显示“未命名”的问题。';
    final fix =
        titleFix +
        switch (_updatePlatform) {
          'android' => '重新打开应用能查到当天发布的新版。“全部仓库”会打开作者的项目列表。',
          'ios' => '从快捷指令返回后会继续引导，保留剪贴板内容。“全部仓库”会打开作者的项目列表。',
          _ => '',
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
