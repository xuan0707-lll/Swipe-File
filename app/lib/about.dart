part of 'controller.dart';

const _creatorPage = 'https://github.com/xuan0707-lll';
const _repositoriesPage = '$_creatorPage?tab=repositories';
const _projectPage = 'https://github.com/$updateRepository';

String _feedbackUrl() {
  final platform = switch (_updatePlatform) {
    'macos' => 'macOS',
    'windows' => 'Windows',
    'ios' => 'iOS',
    'android' => 'Android',
    _ => _updatePlatform,
  };
  return Uri.https('github.com', '/$updateRepository/issues/new', {
    'template': 'feedback.yml',
    'version': appVersion,
    'platform': platform,
  }).toString();
}

/// These destinations are fixed, not taken from shared notes or a server.
class _ProductInfo extends StatelessWidget {
  final LibraryModel model;
  const _ProductInfo(this.model);

  Future<void> _open(BuildContext context, String url) async {
    try {
      if (model.library.desktop && _updatePlatform != 'windows') {
        await model.openDesktopUrl(Uri.parse(url));
      } else {
        final opened = await native.invokeMethod<bool>('openUrl', url);
        if (opened != true) throw const FormatException();
      }
    } catch (_) {
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('请在浏览器中打开'),
          content: SelectableText(url),
          actions: [
            TextButton(
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (context.mounted) Navigator.pop(context);
                } on PlatformException {
                  // Keep the selectable link visible for manual copying.
                }
              },
              child: const Text('复制链接'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = model.library.desktop;
    Widget destination(String label, String title, String url, String help) =>
        Row(
          mainAxisSize: desktop ? MainAxisSize.min : MainAxisSize.max,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(color: Color(0xff58595e), fontSize: 14),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Semantics(
                link: true,
                child: TextButton(
                  onPressed: () => _open(context, url),
                  style: TextButton.styleFrom(
                    foregroundColor: InboxColors.accentText,
                    minimumSize: Size(44, desktop ? 36 : 44),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          semanticsLabel: help,
                          style: const TextStyle(
                            color: InboxColors.accentText,
                            fontSize: 14,
                            decoration: TextDecoration.underline,
                            decorationColor: InboxColors.accentText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.north_east, size: 14),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(desktop ? 0 : 16, 6, desktop ? 0 : 12, 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: Image.asset('assets/icon.png', width: 44, height: 44),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '灵感库',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Swipe File',
                      style: TextStyle(fontSize: 14, color: Color(0xff58595e)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 20,
            children: [
              destination('制作者', '我萱布', _creatorPage, '我萱布的 GitHub 个人主页'),
              if (desktop)
                destination('GitHub', '项目仓库', _projectPage, '灵感库的 GitHub 项目仓库')
              else
                destination(
                  'GitHub',
                  '全部仓库',
                  _repositoriesPage,
                  '我萱布的 GitHub 全部仓库',
                ),
              destination(
                '反馈',
                '用户反馈',
                _feedbackUrl(),
                '提交灵感库问题或建议到 GitHub Issues',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
