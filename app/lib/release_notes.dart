part of 'controller.dart';

// Ship this version's copy with the app. Remote latest.json may already
// describe another release by the time a device first opens this build.
const _notesVersion = '0.4.11';
const _seenVersionKey = 'update.seenVersion';

class _InstalledRelease extends StatelessWidget {
  const _InstalledRelease();

  @override
  Widget build(BuildContext context) {
    final change = switch (_updatePlatform) {
      'android' => '“设置 → 关于”新增“用户反馈”入口，遇到问题可直接提交。优化局域网重连与转写进度通知。',
      'ios' => '“设置 → 关于”新增“用户反馈”入口，并在“从控制中心收藏”中补齐 Windows 手动配置说明。',
      _ => '“设置 → 关于”新增“用户反馈”入口。Windows 优化网卡优先级并补充防火墙提示。',
    };
    const titleFix = '修复部分无标题图文误显示为“第 1 张”的问题，并改善局域网多网卡环境下的设备发现。';
    final fix =
        titleFix +
        switch (_updatePlatform) {
          'android' => '完善通知权限与断连状态提示，修正快速添加按钮的超时重试冲突。',
          'ios' => '放宽电脑唤醒时的后台同步超时，并修正配置快捷指令时的连接报错提示。',
          _ => '修复 Windows 中文用户名下的本地模型路径处理、外部链接误报及更新回滚问题。',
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
