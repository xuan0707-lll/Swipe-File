part of 'controller.dart';

// Ship this version's copy with the app. Remote latest.json may already
// describe another release by the time a device first opens this build.
const _notesVersion = '0.4.15';
const _seenVersionKey = 'update.seenVersion';

class _InstalledRelease extends StatelessWidget {
  const _InstalledRelease();

  @override
  Widget build(BuildContext context) {
    final change = switch (_updatePlatform) {
      'android' => '支持在锁屏或后台通过系统下载管理器下载更新，并保留红点提示与浏览器下载兜底。',
      'ios' => '电脑端开启自动续签后，同一 Wi-Fi 下会自动将新版无线推送到 iPhone（无需等到 7 天到期）。',
      _ => 'B 站音轨抓取兼容 8082 端口与 edge.mountaintoys.cn 备用节点，并优先选择官方节点；iPhone 验证服务探测超时放宽至 12 秒。',
    };
    final fix = switch (_updatePlatform) {
      'android' => '保留下载校验与系统安装引导，更新期间不再因息屏中断。',
      'ios' => '区分验证服务暂时超时与手机断开提示，减少误报。',
      _ => '修复 B 站部分视频因音频节点过滤导致“平台没有返回可读的音轨或视频流”的报错，并区分验证服务超时与手机未连接提示。',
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
