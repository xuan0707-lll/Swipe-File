part of 'controller.dart';

class _FilingRules extends StatelessWidget {
  final LibraryModel model;
  const _FilingRules(this.model);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('按平台自动归档'),
    content: SizedBox(
      width: 385,
      child: SingleChildScrollView(
        child: ListenableBuilder(
          listenable: model,
          builder: (context, _) {
            final library = model.library;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '为新收藏选择文件夹。关闭后，新笔记会保存在文案库根目录，已归档的内容不会移动。',
                  style: TextStyle(height: 1.55, color: Color(0xff68696e)),
                ),
                for (final rule in library.autoFolders.entries) ...[
                  const SizedBox(height: 18),
                  Text(
                    rule.key,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  DropdownButton<String>(
                    isExpanded: true,
                    value: rule.value,
                    menuMaxHeight: 320,
                    items: [
                      const DropdownMenuItem(value: '', child: Text('不自动归档')),
                      for (final path in library.folderPaths)
                        DropdownMenuItem(
                          value: path,
                          child: Text(
                            path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      library.setAutoFolder(rule.key, value);
                      model.changed();
                    },
                  ),
                ],
              ],
            );
          },
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('完成'),
      ),
    ],
  );
}

class _Welcome extends StatefulWidget {
  final LibraryModel model;
  const _Welcome(this.model);
  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  int index = 0;
  @override
  Widget build(BuildContext context) {
    final m = widget.model, desktop = m.library.desktop;
    final steps = <(String, String, IconData, Widget?)>[
      (
        '欢迎使用灵感库',
        desktop
            ? '在“设置”中连接 Chrome 浏览器扩展后，打开作品页，按 ${Platform.isMacOS ? 'Control' : 'Ctrl'} + Shift + Y 即可直接收藏。电脑会将作品整理为可编辑的 Markdown 笔记。'
            : '在手机上收藏分享链接，连接电脑后即可同步。电脑会将作品整理为可编辑的 Markdown 笔记。',
        Icons.auto_stories_outlined,
        null,
      ),
      if (Platform.isMacOS)
        (
          '准备本地模型',
          '先查看这台 Mac 已有的模型。需要时再下载，手机不需要安装模型。',
          Icons.cloud_download_outlined,
          _LocalModels(m),
        ),
      (
        '连接你的设备',
        desktop
            ? '需要从手机收藏时，让两台设备连上同一 Wi-Fi。点下方按钮生成配对码，再用手机里的灵感库扫码。只在电脑上使用可以跳过。'
            : '在电脑上打开灵感库，点左下角的齿轮，在 设置 > 设备连接 中生成配对码，然后用本机扫码。配对后会同步两端的整个文案库，请只与自己的电脑连接。',
        Icons.devices_rounded,
        OutlinedButton.icon(
          icon: const Icon(Icons.qr_code_scanner_outlined, size: 18),
          label: Text(desktop ? '打开配对设置' : '连接电脑'),
          onPressed: () => m.settings(context),
        ),
      ),
      if (Platform.isIOS)
        (
          '从控制中心收藏',
          '在系统页面确认添加后，前往控制中心，选择“添加控制 → 快捷指令”，指定“灵感库”。复制作品链接后运行这条指令，即可留在原视频页面完成收藏。',
          Icons.control_point_duplicate_rounded,
          _ShortcutSetup(m),
        ),
      (
        '让文案自动归档',
        '三大平台各有一个文件夹。你可以按自己的习惯改成按选题分类，或关闭自动归档。把某篇加入“${NoteFormat.folder('visual')}”后，电脑才会额外为它整理画面。',
        Icons.folder_open_rounded,
        OutlinedButton(
          onPressed: () => m.rules(context),
          child: const Text('自定义归档位置'),
        ),
      ),
      (
        '从第一篇笔记开始',
        '在文案列表点添加按钮，可以收藏链接或写一篇新笔记。点文字就能改，修改会自动保存。“使用指南”里还有操作说明和两篇可动手修改的示例。',
        Icons.edit_note_rounded,
        null,
      ),
    ];
    final (title, description, icon, extra) = steps[index];
    final last = index == steps.length - 1;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 30),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 462, maxHeight: 610),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(23, 14, 23, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  for (int i = 0; i < steps.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 170),
                      height: 5,
                      width: i == index ? 23 : 6,
                      margin: const EdgeInsets.only(right: 5),
                      decoration: BoxDecoration(
                        color: i == index
                            ? InboxColors.accent
                            : const Color(0xffd6d8dd),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      last ? '关闭' : '跳过',
                      style: const TextStyle(color: Color(0xff65666c)),
                    ),
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  key: ValueKey(index),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (index == 0)
                          Image.asset('assets/icon.png', width: 70, height: 70)
                        else
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(15),
                              color: InboxColors.selectedRow,
                            ),
                            padding: const EdgeInsets.all(13),
                            child: Icon(
                              icon,
                              size: 32,
                              color: InboxColors.accent,
                            ),
                          ),
                        const SizedBox(height: 22),
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          description,
                          style: const TextStyle(
                            fontSize: 15,
                            height: 1.65,
                            color: Color(0xff505056),
                          ),
                        ),
                        if (extra != null) ...[
                          const SizedBox(height: 20),
                          extra,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (index > 0)
                    TextButton(
                      onPressed: () => setState(() => index--),
                      child: const Text('上一步'),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () {
                      if (last) {
                        Navigator.pop(context);
                      } else {
                        setState(() => index++);
                      }
                    },
                    child: Text(last ? '进入文案库' : '下一步'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
