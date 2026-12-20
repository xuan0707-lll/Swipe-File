part of 'controller.dart';

/// Desktop settings: categories on the left, one screen of content on the
/// right. No page scrolls; the window keeps a desktop aspect ratio.
const _settingPages = [
  '设备连接',
  '浏览器扩展',
  '通用',
  '本地模型',
  '文案管理',
  '画面识别',
  '连接我的 AI',
  '使用引导',
  '关于',
];
const _settingsInk = Color(0xff232429);
const _settingsSlate = Color(0xff58595e);

String _webCaptureHint(bool mac) {
  final shortcut = mac ? 'Control + Shift + Y' : 'Ctrl + Shift + Y';
  return '在 Chrome 作品页按默认快捷键 $shortcut 即可收藏，无需复制链接。';
}

/// The prompt a user pastes into their own AI tool. It names the real path.
String connectionPrompt(String path) =>
    '我的灵感库文案保存在这台电脑的文件夹里：\n$path\n\n'
    '每篇笔记是一个 Markdown 文件，子文件夹是我的分类。文件开头的元数据记录了平台、作者和原链接，'
    '正文包括我的备注、发布文案和视频文案转写。\n\n'
    '请只读取这个文件夹里的文件，不要修改、移动或删除它们。引用内容时请注明笔记标题。';

class _DesktopSettings extends StatefulWidget {
  final LibraryModel model;
  final bool browserSetup;
  const _DesktopSettings(this.model, {required this.browserSetup});
  @override
  State<_DesktopSettings> createState() => _DesktopSettingsState();
}

class _DesktopSettingsState extends State<_DesktopSettings> {
  LibraryModel get m => widget.model;
  late String page = widget.browserSetup ? '浏览器扩展' : _settingPages.first;
  bool busy = false;
  Timer? _timer;
  String hint = '';
  String? code;
  DateTime? expiry;
  Set<String> paired = {};

  bool get _hotkeys =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;
  bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

  @override
  void dispose() {
    _timer?.cancel();
    m._server?.cancelPairing();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      hint = '';
    });
    try {
      await action();
    } on PlatformException catch (e) {
      hint = e.message ?? '未完成授权，请重试。';
    } on StateError catch (e) {
      hint = e.message;
    } catch (_) {
      hint = '操作失败，请检查局域网权限与设备连接。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> issue() async {
    await m._listen();
    if (!mounted) return;
    final issuing = m._server;
    if (issuing == null) return;
    paired = issuing.deviceHashes.keys.toSet();
    code = m._server!.issuePairingCode();
    expiry = DateTime.now().add(const Duration(minutes: 2));
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      final server = m._server;
      if (!mounted || server == null || !identical(issuing, server)) {
        if (mounted) setState(() => code = null);
        t.cancel();
        return;
      }
      if (server.deviceHashes.keys.any((id) => !paired.contains(id))) {
        hint = '配对成功，手机可以同步文案了。';
        code = null;
        t.cancel();
      } else if (!DateTime.now().isBefore(expiry!)) {
        hint = '配对码已过期，请重新生成。';
        code = null;
        t.cancel();
      }
      setState(() {});
    });
  }

  Future<void> _reveal(String path) =>
      Process.run(Platform.isMacOS ? '/usr/bin/open' : 'explorer.exe', [path]);

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w600, color: _settingsInk),
    ),
  );

  Widget _note(String text) => Text(
    text,
    style: const TextStyle(fontSize: 13, color: _settingsSlate, height: 1.5),
  );

  // SelectableText would bring its own scroll view; pages never scroll.
  Widget _path() => SelectionArea(
    child: Text(
      m.library.documents.path,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 13, color: _settingsSlate),
    ),
  );

  List<Widget> _devices() => [
    _note('在同一局域网中，用手机端的“扫码配对”连接电脑。配对后，手机和电脑会共享这个文案库。'),
    const SizedBox(height: 14),
    if (code != null) ...[
      Center(
        child: QrImageView(
          data: code!,
          size: 196,
          backgroundColor: Colors.white,
        ),
      ),
      Center(
        child: Text(
          '仅供本人扫码，${expiry!.difference(DateTime.now()).inSeconds.clamp(0, 120)} 秒后失效',
        ),
      ),
      Center(
        child: TextButton(
          onPressed: () => run(() async {
            final token = code;
            if (token == null || !DateTime.now().isBefore(expiry!)) return;
            await Clipboard.setData(ClipboardData(text: token));
            hint = '配对码已复制。只在自己的手机上粘贴，请勿转发。';
          }),
          child: const Text('复制配对码'),
        ),
      ),
    ] else
      Wrap(
        spacing: 12,
        children: [
          FilledButton(
            onPressed: busy ? null : () => run(issue),
            child: const Text('生成配对码'),
          ),
          if (_hotkeys) IphoneInstallButton(m.iphone),
        ],
      ),
    if (m._server != null) ...[
      const SizedBox(height: 10),
      if (Platform.isMacOS) _note('接收开启时，关闭窗口后仍可接收。按 ⌘Q 退出或让电脑睡眠会暂停接收。'),
      if (Platform.isWindows)
        _note(
          '接收开启时，关闭窗口后程序留在通知区域继续接收。在通知区域图标的菜单中选择“退出”或让电脑睡眠会暂停接收。若手机连不上，请确认网络已设为“专用网络”，并在 Windows 防火墙允许灵感库通信（TCP 19867）。',
        ),
      Text('正在接收 · ${m._server!.address.address}'),
      if (m._server!.deviceHashes.isNotEmpty)
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final id in m._server!.deviceHashes.keys)
                Row(
                  children: [
                    Expanded(child: Text('设备 ${id.substring(0, 8)}')),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: InboxColors.alertText,
                      ),
                      onPressed: busy
                          ? null
                          : () => run(() async {
                              m._server!.revoke(id);
                            }),
                      child: const Text('解除配对'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: busy
              ? null
              : () => run(() async {
                  await m._stop();
                  code = null;
                }),
          child: const Text('关闭局域网接收'),
        ),
      ),
    ],
  ];

  List<Widget> _content() => switch (page) {
    '设备连接' => _devices(),
    '浏览器扩展' => [_BrowserSettings(m)],
    '通用' => [
      if (_hotkeys) ...[
        _heading('网页收藏'),
        _note('在“浏览器扩展”中完成安装和连接后，${_webCaptureHint(_mac)}'),
        const SizedBox(height: 10),
        _HotkeySettings(mac: _mac),
      ] else
        _note('快捷键收藏仅在 Mac 和 Windows 上可用。'),
      const _SoundSetting(),
    ],
    '本地模型' => [
      if (Platform.isMacOS || Platform.isWindows)
        _LocalModels(m)
      else
        _note('本地模型支持 Apple 芯片的 Mac 和 Windows x64。'),
    ],
    '文案管理' => [
      _heading('文案库位置'),
      _path(),
      _button('打开文案文件夹', () => run(() => _reveal(m.library.documents.path))),
      const SizedBox(height: 12),
      _button('按平台自动归档', () => m.rules(context)),
      _button('重新读取本地文案', () {
        m.refresh();
        hint = '已重新读取本地文案。';
        setState(() {});
      }),
    ],
    '画面识别' => [
      _note('在笔记的更多菜单中选择“加入画面识别”，电脑会提取代表性画面，简要记录场景、构图、色彩及画面变化，写入笔记的“画面识别”一节。'),
      const SizedBox(height: 8),
      _note('读取画面使用本机模型，可在“本地模型”中准备“按需读画面”。原视频不会上传。'),
    ],
    '连接我的 AI' => [
      _note('让你自己的 AI 工具直接读取文案库。复制下面的提示词，粘贴给支持读取本地文件的 AI。'),
      const SizedBox(height: 12),
      _heading('文案库路径'),
      _path(),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        children: [
          FilledButton(
            onPressed: () => run(() async {
              await Clipboard.setData(
                ClipboardData(text: connectionPrompt(m.library.documents.path)),
              );
              hint = '已复制连接提示词';
            }),
            child: const Text('复制连接提示词'),
          ),
          TextButton(
            onPressed: () => run(() => _reveal(m.library.documents.path)),
            child: Text(Platform.isWindows ? '在资源管理器中打开' : '在访达中打开'),
          ),
        ],
      ),
    ],
    '使用引导' => [
      _button('重新查看新手引导', () => m.tour(context)),
      _button(
        '恢复缺少的使用指南',
        busy
            ? null
            : () => run(() async {
                m.installGuide(restore: true);
                m.changed();
                hint = '已补回缺少的指南。已编辑的笔记保持原样。';
              }),
      ),
    ],
    _ => [
      _ProductInfo(m),
      const Divider(height: 20),
      ListenableBuilder(
        listenable: m,
        builder: (context, _) => _UpdateSection(m.updates),
      ),
      const SizedBox(height: 12),
      _button(
        '隐私说明',
        () => showDialog<void>(
          context: context,
          builder: (context) => const _PrivacyNotice(),
        ),
      ),
    ],
  };

  Widget _button(String label, VoidCallback? onPressed) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(onPressed: onPressed, child: Text(label)),
  );

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return Dialog(
      key: const ValueKey('设置窗口'),
      backgroundColor: const Color(0xfffbfbfa),
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: (screen.width - 48).clamp(560, 820),
        height: (screen.height - 48).clamp(400, 560),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              key: const ValueKey('设置分类'),
              width: 172,
              color: const Color(0xffeff0f2),
              padding: const EdgeInsets.fromLTRB(10, 22, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final name in _settingPages)
                    Material(
                      color: name == page
                          ? InboxColors.selectedNavigation
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(9),
                        onTap: () => setState(() {
                          page = name;
                          hint = '';
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  name,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _settingsInk,
                                    fontWeight: name == page
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                              if (name == '关于')
                                ListenableBuilder(
                                  listenable: m,
                                  builder: (_, _) => m.updates.offer != null
                                      ? const Badge(smallSize: 7)
                                      : const SizedBox.shrink(),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 18, 18, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            page,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: _settingsInk,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: busy ? null : () => Navigator.pop(context),
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Expanded(
                      child: DefaultTextStyle.merge(
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: Color(0xff32343b),
                        ),
                        child: Column(
                          key: const ValueKey('设置内容'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ..._content(),
                            if (busy) const LinearProgressIndicator(),
                            if (hint.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(hint),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The capture sound switch. Shown only when the native host stores it.
class _SoundSetting extends StatefulWidget {
  const _SoundSetting();
  @override
  State<_SoundSetting> createState() => _SoundSettingState();
}

class _SoundSettingState extends State<_SoundSetting> {
  bool? on;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final value = await native.invokeMethod<bool>('captureSoundEnabled');
      if (mounted && value != null) setState(() => on = value);
    } on MissingPluginException {
      // The host has no sound setting; leave the row out.
    } on PlatformException {
      // Leave the row out.
    }
  }

  Future<void> _set(bool value) async {
    setState(() => on = value);
    try {
      final saved = await native.invokeMethod<bool>('setCaptureSound', value);
      if (mounted) setState(() => on = saved ?? value);
    } on PlatformException {
      if (mounted) setState(() => on = !value);
    } on MissingPluginException {
      if (mounted) setState(() => on = !value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = on;
    if (value == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '提示音',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: _settingsInk,
                  ),
                ),
              ),
              Switch(
                key: const ValueKey('提示音开关'),
                value: value,
                onChanged: (v) => unawaited(_set(v)),
              ),
            ],
          ),
          const Text('用快捷键入库成功时播放提示音。'),
        ],
      ),
    );
  }
}

/// A shortcut as the native host stores it. keyCode is the platform's own
/// key code: a Mac virtual key code (kVK_*) or a Windows virtual-key code.
class _Combo {
  final int keyCode;
  final List<String> modifiers;
  final String label;
  const _Combo(this.keyCode, this.modifiers, this.label);

  static _Combo? parse(Object? raw) {
    if (raw is! Map) return null;
    final code = raw['keyCode'], mods = raw['modifiers'], label = raw['label'];
    if (code is! int || mods is! List || label is! String) return null;
    return _Combo(code, List<String>.from(mods), label);
  }

  Map<String, Object> get json => {
    'keyCode': keyCode,
    'modifiers': modifiers,
    'label': label,
  };

  static const _macSymbols = {
    'ctrl': '⌃',
    'alt': '⌥',
    'shift': '⇧',
    'cmd': '⌘',
  };
  static const _winNames = {
    'ctrl': 'Ctrl',
    'alt': 'Alt',
    'shift': 'Shift',
    'cmd': 'Win',
  };

  static String labelFor(
    List<String> modifiers,
    String key, {
    required bool mac,
  }) => mac
      ? '${modifiers.map((m) => _macSymbols[m]).join()}$key'
      : [...modifiers.map((m) => _winNames[m]!), key].join('+');
}

class _BrowserSettings extends StatefulWidget {
  final LibraryModel model;
  const _BrowserSettings(this.model);

  @override
  State<_BrowserSettings> createState() => _BrowserSettingsState();
}

class _BrowserSettingsState extends State<_BrowserSettings> {
  BrowserBridge get bridge => widget.model.browser;
  bool get mac => defaultTargetPlatform == TargetPlatform.macOS;
  String hint = '';
  bool busy = false, waiting = false;

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      hint = '';
      waiting = false;
    });
    try {
      await action();
    } on StateError catch (error) {
      hint = error.message;
    } catch (_) {
      hint = '操作未完成，请确认只打开了一个灵感库窗口再试。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _showExtension() async {
    final exe = File(Platform.resolvedExecutable).parent;
    final resources = mac ? p.join(exe.parent.path, 'Resources') : exe.path;
    final folder = prepareBrowserExtension(
      widget.model.library.root,
      Directory(p.join(resources, mac ? '灵感库网页扩展' : 'BrowserExtension')),
    );
    const manager = 'chrome://extensions/';
    var opened = false;
    try {
      if (mac) {
        final result = await Process.run('/usr/bin/open', [
          '-b',
          'com.google.Chrome',
          manager,
        ]);
        opened = result.exitCode == 0;
      } else if (Platform.isWindows) {
        for (final key in [
          'ProgramFiles',
          'ProgramFiles(x86)',
          'LOCALAPPDATA',
        ]) {
          final base = Platform.environment[key];
          if (base == null || !p.isAbsolute(base)) continue;
          final chrome = p.join(
            base,
            'Google',
            'Chrome',
            'Application',
            'chrome.exe',
          );
          if (!File(chrome).existsSync()) continue;
          await Process.start(chrome, [
            manager,
          ], mode: ProcessStartMode.detached);
          opened = true;
          break;
        }
      }
    } on ProcessException {
      // The manager can also be opened manually in another browser profile.
    }
    if (mac) {
      final result = await Process.run('/usr/bin/open', ['-R', folder.path]);
      if (result.exitCode != 0) throw StateError('请在访达中打开 ${folder.path}');
    } else {
      await Process.start('explorer.exe', [
        '/select,',
        folder.path,
      ], mode: ProcessStartMode.detached);
    }
    if (!opened) hint = '请在 Chrome 地址栏输入 chrome://extensions 打开扩展管理页。';
  }

  Future<void> _pair({bool copy = false}) async {
    final code = await bridge.issueCode();
    if (!mounted) return;
    if (copy) {
      await Clipboard.setData(ClipboardData(text: code));
      hint = '已复制，请在两分钟内粘贴到扩展中。';
    } else {
      bool opened;
      try {
        opened = await native.invokeMethod<bool>('connectChrome', code) == true;
      } on MissingPluginException {
        opened = false;
      } on PlatformException {
        opened = false;
      }
      hint = opened
          ? '正在等待扩展连接。若浏览器未打开，请点“复制连接码”手动配对。'
          : '未能打开浏览器，请点“复制连接码”并粘贴到扩展中。';
    }
    waiting = true;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final paired = bridge.paired;
      final pending = bridge.pairing;
      final connect = mac ? '连接 Chrome' : '连接浏览器';
      final status = waiting && !pending ? '' : hint;
      const heading = TextStyle(fontWeight: FontWeight.w600);
      const note = TextStyle(fontSize: 13, height: 1.5, color: _settingsSlate);
      final guide = [
        const Text('收藏当前作品', style: heading),
        const SizedBox(height: 5),
        Text('连接后，请保持电脑端运行。${_webCaptureHint(mac)}', style: note),
        const SizedBox(height: 12),
        const Text('导入历史收藏', style: heading),
        const SizedBox(height: 5),
        const Text(
          '在抖音、小红书或哔哩哔哩打开个人收藏夹，点击工具栏中的“灵感库”。可搜索并勾选部分作品，也可全部导入。确认数量后，所选作品将加入转写队列。',
          style: note,
        ),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (paired) ...[
            Text(bridge.running ? '已连接，可接收网页收藏' : '已配对，暂时无法接收', style: heading),
            const SizedBox(height: 14),
            ...guide,
            const SizedBox(height: 14),
            const Text('更换浏览器后，旧连接会失效。', style: note),
          ] else ...[
            const Text('首次安装扩展', style: heading),
            const SizedBox(height: 5),
            const Text(
              '点“显示扩展文件夹”，在 chrome://extensions 打开“开发者模式”，把选中的文件夹拖到页面里。安装后回到这里连接。',
              style: note,
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              OutlinedButton(
                onPressed: busy ? null : () => _run(_showExtension),
                child: const Text('显示扩展文件夹'),
              ),
              FilledButton(
                onPressed: busy ? null : () => _run(() => _pair()),
                child: Text(paired ? '重新连接' : connect),
              ),
              TextButton(
                onPressed: busy ? null : () => _run(() => _pair(copy: true)),
                child: const Text('复制连接码'),
              ),
              if (paired || pending)
                TextButton(
                  onPressed: busy ? null : () => _run(bridge.revoke),
                  child: Text(paired ? '解除浏览器配对' : '取消连接'),
                ),
            ],
          ),
          if (status.isNotEmpty) Text(status, style: note),
          if (!paired) ...[const SizedBox(height: 14), ...guide],
        ],
      );
    },
  );
}

class _HotkeySettings extends StatefulWidget {
  final bool mac;
  const _HotkeySettings({required this.mac});
  @override
  State<_HotkeySettings> createState() => _HotkeySettingsState();
}

class _HotkeySettingsState extends State<_HotkeySettings> {
  final _focus = FocusNode();
  bool loaded = false, enabled = false, recording = false, busy = false;
  _Combo? combo, fallback;
  String hint = '';

  static final _macCodes = {
    for (final e in kMacOsToPhysicalKey.entries) e.value: e.key,
  };
  static final _windowsCodes = {
    for (final e in kWindowsToLogicalKey.entries) e.value: e.key,
  };
  static final _modifierKeys = {
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.capsLock,
    LogicalKeyboardKey.fn,
  };

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    try {
      final status = await native.invokeMapMethod<String, dynamic>(
        'hotkeyStatus',
      );
      if (!mounted || status == null) return;
      setState(() {
        loaded = true;
        enabled = status['enabled'] == true;
        combo = _Combo.parse(status['combo']);
        fallback = _Combo.parse(status['defaultCombo']);
      });
    } on MissingPluginException {
      // No native host (tests, previews).
    } on PlatformException {
      // Reported as unavailable below.
    }
  }

  Future<bool> _set(Map<String, Object> args, String failed) async {
    setState(() => busy = true);
    try {
      final reply = await native.invokeMapMethod<String, dynamic>(
        'setHotkey',
        args,
      );
      final ok = reply?['ok'] == true;
      if (!ok) {
        hint = reply?['reason'] == 'taken' ? failed : '未能设置快捷键，请换一个组合。';
      }
      await _read();
      return ok;
    } on PlatformException catch (e) {
      hint = e.message ?? '未能设置快捷键，请换一个组合。';
      return false;
    } on MissingPluginException {
      hint = '全局快捷键暂不可用。';
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _choose(_Combo next) async {
    final before = combo?.label ?? '';
    final ok = await _set({
      'combo': next.json,
    }, '${next.label} 已被其他程序占用，仍使用 $before');
    if (ok && mounted) setState(() => hint = '已改用 ${next.label}');
  }

  void _start() {
    if (busy || !loaded) return;
    setState(() {
      recording = true;
      hint = '';
    });
    _focus.requestFocus();
  }

  void _stop() {
    setState(() => recording = false);
    _focus.unfocus();
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (!recording) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _stop();
      return KeyEventResult.handled;
    }
    if (_modifierKeys.contains(key)) return KeyEventResult.handled;
    final keyboard = HardwareKeyboard.instance;
    final modifiers = [
      if (keyboard.isControlPressed) 'ctrl',
      if (keyboard.isAltPressed) 'alt',
      if (keyboard.isShiftPressed) 'shift',
      if (keyboard.isMetaPressed) 'cmd',
    ];
    _stop();
    if (!modifiers.any((m) => m != 'shift')) {
      setState(
        () => hint = widget.mac
            ? '组合键至少要包含 ⌃、⌥ 或 ⌘ 中的一个'
            : '组合键至少要包含 Ctrl、Alt 或 Win 中的一个',
      );
      return KeyEventResult.handled;
    }
    final code = widget.mac ? _macCodes[event.physicalKey] : _windowsCodes[key];
    if (code == null) {
      setState(() => hint = '不支持这个按键，请换一个');
      return KeyEventResult.handled;
    }
    final name = key == LogicalKeyboardKey.space
        ? 'Space'
        : key.keyLabel.toUpperCase();
    unawaited(
      _choose(
        _Combo(
          code,
          modifiers,
          _Combo.labelFor(modifiers, name, mac: widget.mac),
        ),
      ),
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final current = combo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '全局快捷键收藏',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: _settingsInk,
                ),
              ),
            ),
            Switch(
              key: const ValueKey('快捷键开关'),
              value: enabled,
              onChanged: busy || !loaded || current == null
                  ? null
                  : (on) => unawaited(
                      on
                          ? _choose(current)
                          : _set({'enabled': false}, '').then((ok) {
                              if (ok && mounted) {
                                setState(() => hint = '已关闭全局快捷键');
                              }
                            }),
                    ),
            ),
          ],
        ),
        const Text('全局快捷键读取剪贴板。未安装扩展或使用其他应用时，可先复制作品链接，再按下方组合键收藏。'),
        const SizedBox(height: 10),
        if (!loaded)
          const Text(
            '全局快捷键暂不可用。',
            style: TextStyle(fontSize: 13, color: _settingsSlate),
          )
        else
          Row(
            children: [
              Focus(
                focusNode: _focus,
                onKeyEvent: _key,
                child: InkWell(
                  key: const ValueKey('快捷键录制'),
                  onTap: recording ? _stop : _start,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 150),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: recording
                            ? InboxColors.accent
                            : const Color(0xffd9dbde),
                      ),
                    ),
                    child: Text(
                      recording ? '按下新的组合键，Esc 取消' : (current?.label ?? '未设置'),
                      style: TextStyle(
                        fontSize: 14,
                        color: enabled || recording
                            ? _settingsInk
                            : _settingsSlate,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed:
                    busy ||
                        fallback == null ||
                        fallback?.label == current?.label
                    ? null
                    : () => unawaited(_choose(fallback!)),
                child: const Text('恢复默认'),
              ),
            ],
          ),
        if (hint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              hint,
              style: const TextStyle(fontSize: 13, color: _settingsSlate),
            ),
          ),
      ],
    );
  }
}
