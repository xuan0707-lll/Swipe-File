part of 'controller.dart';

// Ship this version's copy with the app. Remote latest.json may already
// describe another release by the time a device first opens this build.
const _notesVersion = '0.4.16';
const _seenVersionKey = 'update.seenVersion';

class _InstalledRelease extends StatelessWidget {
  const _InstalledRelease();

  @override
  Widget build(BuildContext context) {
    final change = switch (_updatePlatform) {
      'android' => '支持收藏微信公众号文章，公众号配图、小红书与抖音图文均可按顺序嵌入笔记并与电脑同步。',
      'ios' => '支持收藏微信公众号文章，公众号配图、小红书与抖音图文均可按顺序嵌入笔记并与电脑同步；继续支持同一 Wi-Fi 下自动续签与无线更新（无需等到 7 天到期）。',
      _ => '新增微信公众号文章收藏并按原位保留加粗与配图（跳过语音转写）；小红书和抖音图文同步保存原图。',
    };
    final fix = switch (_updatePlatform) {
      'android' => '优化手机端对公众号链接的识别与原位图文展示，纯文字复制仍会自动忽略图片链接。',
      'ios' => '优化手机端对公众号链接的识别与原位图文展示，纯文字复制仍会自动忽略图片链接。',
      _ => '修复 Mac 端在唤醒或开启虚拟机时误绑虚拟网卡并长期停留在不可达地址的问题，优先绑定并自动切回真实 Wi-Fi。',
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
