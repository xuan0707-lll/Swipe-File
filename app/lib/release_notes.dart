part of 'controller.dart';

// Ship this version's copy with the app. Remote latest.json may already
// describe another release by the time a device first opens this build.
const _notesVersion = '0.4.12';
const _seenVersionKey = 'update.seenVersion';

class _InstalledRelease extends StatelessWidget {
  const _InstalledRelease();

  @override
  Widget build(BuildContext context) {
    final change = switch (_updatePlatform) {
      'android' => '未更新前每次打开应用都会弹出更新提醒；“设置”“软件更新”和“检查更新”始终保留小红点提示。',
      'ios' => '未更新前每次打开应用都会弹出更新提醒，“设置”“软件更新”和“检查更新”保留小红点，并在软件更新页提供清晰的“去电脑更新（查看步骤）”指引。',
      _ => '电脑端现在也会在打开或切回前台时自动检查更新并弹出提醒，“设置”“关于”和“检查更新”始终保留小红点提示。',
    };
    const titleFix = '仓库地址更新为 Swipe-File（兼容旧版地址自动跳转），并完善单页版带标注说明教程。';
    final fix =
        titleFix +
        switch (_updatePlatform) {
          'android' => '点“稍后提醒”后不再压住后续启动时的更新提醒。',
          'ios' => '解决关闭提醒后在软件更新页找不到清晰电脑续签步骤的问题。',
          _ => '移除电脑端 24 小时检查缓存限制，避免新版发布当天收不到弹窗提醒。',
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
