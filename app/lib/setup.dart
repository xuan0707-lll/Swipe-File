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

/// The library is not mounted until the phone has an actual pairing and the
/// platform has acknowledged a usable capture entry. A dismissed modal, a
/// permission prompt or an interrupted setup can never uncover it.
class PhoneStartup extends StatelessWidget {
  const PhoneStartup({super.key, required this.model, required this.child});
  final LibraryModel model;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    child: child,
    builder: (context, library) {
      if (!model._phoneRestored) return const Scaffold();
      if (model.phoneReady) return library!;
      return Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(
              child: ExcludeFocus(
                child: IgnorePointer(child: _Settings(model)),
              ),
            ),
            const ModalBarrier(dismissible: false, color: Color(0x87000000)),
            SafeArea(child: _Welcome(model, requiredSetup: true)),
          ],
        ),
      );
    },
  );
}

class _PairComputer extends StatefulWidget {
  const _PairComputer(this.model);
  final LibraryModel model;
  @override
  State<_PairComputer> createState() => _PairComputerState();
}

class _PairComputerState extends State<_PairComputer> {
  String hint = '';
  bool busy = false;

  Future<void> _connect(bool manual) async {
    if (busy) return;
    setState(() {
      busy = true;
      hint = '';
    });
    try {
      final code = manual ? await _manualCode(context) : null;
      if (!mounted || (manual && (code == null || code.isEmpty))) return;
      await widget.model.pairPhone(code);
    } on PlatformException catch (e) {
      hint = e.message ?? '扫码失败，请检查相机权限或输入配对码。';
    } on InboxTransportException catch (e) {
      hint = e.statusCode == 400 || e.statusCode == 403
          ? '配对码无效或已过期，请在电脑上重新生成。'
          : '配对未完成，请在电脑上重新生成配对码并重试。';
    } catch (_) {
      hint = '请确认两台设备连在同一局域网，电脑已开启接收，然后重新生成配对码。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FilledButton.icon(
        onPressed: busy ? null : () => _connect(false),
        icon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
        label: Text(busy ? '正在连接…' : '扫码配对'),
      ),
      TextButton(
        onPressed: busy ? null : () => _connect(true),
        child: const Text('输入配对码'),
      ),
      if (hint.isNotEmpty)
        Text(
          hint,
          style: const TextStyle(color: InboxColors.alertText, height: 1.45),
        ),
    ],
  );
}

class _CaptureConfiguration extends StatefulWidget {
  const _CaptureConfiguration({
    super.key,
    required this.ios,
    this.onVerified,
    this.verifications,
  });
  final bool ios;
  final ValueChanged<bool>? onVerified;
  final Stream<void>? verifications;

  @override
  State<_CaptureConfiguration> createState() => _CaptureConfigurationState();
}

class _CaptureConfigurationState extends State<_CaptureConfiguration> {
  late final AppLifecycleListener lifecycle;
  bool busy = false, verified = false;
  String hint = '';
  StreamSubscription<void>? _verification;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: () => unawaited(_check()));
    _verification = widget.verifications?.listen((_) => unawaited(_check()));
    if (widget.onVerified != null) unawaited(_check(initial: true));
  }

  @override
  void dispose() {
    lifecycle.dispose();
    _verification?.cancel();
    super.dispose();
  }

  void _success({bool advance = true}) {
    if (!mounted || verified) return;
    setState(() {
      verified = true;
      hint = widget.ios ? '已确认快捷收藏入口。' : '已添加灵感库快捷按钮。';
    });
    widget.onVerified?.call(advance);
  }

  Future<void> _check({bool manual = false, bool initial = false}) async {
    if (verified || !mounted) return;
    final id = ++generation;
    try {
      final ok = await native
          .invokeMethod<bool>(
            widget.ios ? 'captureShortcutReady' : 'captureTileAdded',
          )
          .timeout(const Duration(seconds: 4));
      if (!mounted || verified || id != generation) return;
      if (ok == true) {
        _success(advance: !initial);
        return;
      }
    } on TimeoutException {
      // An unresponsive system panel must not trap the user.
    } on PlatformException {
      // Re-check when the protected data or system UI is available again.
    } on MissingPluginException {
      // A failed check is never evidence of setup.
    }
    if (manual && mounted && !verified && id == generation) {
      setState(
        () => hint = widget.ios
            ? '尚未检测到入口。已添加快捷指令时，请点“已添加，验证并继续”。'
            : '没有检测到添加记录。请在下拉面板中添加“灵感库”。已有按钮可复制普通文字后轻点一次，再返回检查。',
      );
    }
  }

  Future<void> _request() async {
    if (busy) return;
    setState(() {
      busy = true;
      hint = '';
    });
    try {
      if (widget.ios) {
        final opened = await native
            .invokeMethod<bool>('beginCaptureShortcutCheck')
            .timeout(const Duration(seconds: 6));
        if (!mounted || verified) return;
        hint = opened == true
            ? '请在“快捷指令”里允许运行，然后回到灵感库。若未运行，请在两分钟内手动点一次“存到灵感库”。'
            : '请打开“快捷指令”，在两分钟内手动运行一次“存到灵感库”，再返回。';
        await _check();
      } else {
        final result = await native
            .invokeMethod<String>('requestCaptureTile')
            .timeout(const Duration(seconds: 30));
        if (!mounted || verified) return;
        if (result == 'added' || result == 'alreadyAdded') {
          _success();
          return;
        }
        hint = switch (result) {
          'declined' => '还未添加。请重新点按，在系统窗口中选择“添加”。',
          'busy' => '系统正在处理上次请求，请稍后重试。',
          _ => '请下拉两次打开快捷设置，点“编辑”，把“灵感库”拖到常用区域，再返回检查。',
        };
      }
    } catch (_) {
      hint = widget.ios
          ? '未能打开快捷指令，请返回重试或在控制中心添加灵感库控件。'
          : '请在下拉面板的“编辑”中手动添加“灵感库”，再返回检查。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!verified || widget.onVerified == null) ...[
        if (widget.ios)
          OutlinedButton.icon(
            onPressed: busy ? null : _request,
            icon: const Icon(Icons.check_circle_outline, size: 18),
            label: const Text('已添加，验证并继续'),
          )
        else
          FilledButton.icon(
            onPressed: busy ? null : _request,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('添加灵感库快捷按钮'),
          ),
        if (widget.onVerified != null)
          TextButton(
            onPressed: busy ? null : () => _check(manual: true),
            child: Text(widget.ios ? '重新检测控制中心' : '检查是否已添加'),
          ),
      ],
      if (hint.isNotEmpty)
        Semantics(
          liveRegion: true,
          child: Text(hint, style: const TextStyle(height: 1.5, fontSize: 14)),
        ),
    ],
  );
}

class _Welcome extends StatefulWidget {
  final LibraryModel model;
  final bool requiredSetup;
  const _Welcome(this.model, {this.requiredSetup = false});
  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  int index = 0;
  bool verified = false;
  late bool wasPaired;
  LibraryModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    wasPaired = m.paired;
    m.addListener(_onPair);
  }

  void _onPair() {
    if (!mounted || m.library.desktop || !widget.requiredSetup) return;
    if (wasPaired == m.paired) return;
    wasPaired = m.paired;
    if (m.paired && index == 1) setState(() => index = 2);
    if (!m.paired && index > 1)
      setState(() {
        index = 1;
        verified = false;
      });
  }

  void _back() {
    if (index > 0) setState(() => index--);
  }

  @override
  void dispose() {
    m.removeListener(_onPair);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = m.library.desktop;
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final requiredSetup = widget.requiredSetup;
    final steps = <(String, String, IconData, Widget?)>[
      (
        '欢迎使用灵感库',
        desktop
            ? '电脑会将收藏的作品整理为可编辑的 Markdown 笔记。连接手机后，也可以在手机上收藏并查看文案。'
            : '看到值得留存的作品，复制分享链接就能收藏。电脑处理好后，你会得到一篇可以直接修改的 Markdown 笔记。',
        Icons.auto_stories_outlined,
        null,
      ),
      if (!desktop) ...[
        (
          '连接电脑',
          m.paired
              ? '本机已配对，电脑暂时离线时仍可收藏。恢复连接后，手机会继续同步。'
              : '请将手机和电脑连到同一 Wi-Fi，在电脑端灵感库的“设置”中打开“设备连接”，点击“生成配对码”。配对后会双向同步整个文案库，请使用自己的设备。',
          Icons.devices_rounded,
          m.paired ? null : _PairComputer(m),
        ),
        (
          ios ? '从控制中心收藏' : '设置下拉快捷收藏',
          ios
              ? '在控制中心添加“快捷指令”，选取“存到灵感库”。已有指令可直接验证，验证会替换剪贴板并打开快捷指令，不会添加文案。'
              : '将“灵感库”添加到下拉快捷设置，复制作品分享链接后轻点这个按钮，就能留在原页面收藏。',
          ios
              ? Icons.control_point_duplicate_rounded
              : Icons.dashboard_customize_outlined,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (ios && !verified) ...[
                _ShortcutSetup(m),
                const SizedBox(height: 8),
              ],
              _CaptureConfiguration(
                key: const ValueKey('shortcut-step'),
                ios: ios,
                verifications: ios ? m._shortcutVerified.stream : null,
                onVerified: requiredSetup
                    ? (advance) {
                        if (mounted && m.paired && index == 2) {
                          setState(() {
                            verified = true;
                            if (advance) index = 3;
                          });
                        }
                      }
                    : null,
              ),
              if (ios && !verified)
                const ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    '使用 Windows 或手动添加',
                    style: TextStyle(fontSize: 14),
                  ),
                  children: [
                    Text(
                      '在“快捷指令”中新建“存到灵感库”，添加“获取剪贴板”和灵感库的“灵感库”动作，将分享文本设为剪贴板的结果。也可在 iOS 18 及以上的控制中心直接添加灵感库控件，此方式会打开应用。',
                      style: TextStyle(height: 1.5, fontSize: 14),
                    ),
                  ],
                ),
            ],
          ),
        ),
        (
          '开始收藏',
          ios
              ? '在作品页复制分享链接，从控制中心运行“存到灵感库”。确认已保存后，收起控制中心就能继续看视频。电脑离线时，链接保存在“待处理”中。'
              : '复制一条作品分享链接，下拉快捷设置并轻点“灵感库”。在支持系统分享的应用中，也可以直接分享给灵感库。电脑离线时，链接保存在“待处理”中。',
          Icons.check_circle_outline_rounded,
          const _CaptureAlerts(),
        ),
      ] else ...[
        if (mac || Platform.isWindows)
          (
            '准备本地模型',
            '在电脑上选择语音转写模型，需要时再下载。手机无需安装模型。',
            Icons.cloud_download_outlined,
            _LocalModels(m),
          ),
        (
          '连接你的设备',
          '需要从手机收藏时，让两台设备连上同一 Wi-Fi。在“设备连接”中生成配对码，再用手机里的灵感库扫码。只在电脑上使用可以跳过。',
          Icons.devices_rounded,
          OutlinedButton.icon(
            icon: const Icon(Icons.qr_code_scanner_outlined, size: 18),
            label: const Text('打开配对设置'),
            onPressed: () => m.settings(context),
          ),
        ),
        (
          '浏览器扩展',
          '连接 Chrome 扩展后，在电脑的作品页按 ${mac ? "Control" : "Ctrl"} + Shift + Y 即可收藏当前作品，无需复制链接。',
          Icons.extension_outlined,
          OutlinedButton(
            onPressed: () => m.settings(context, browserSetup: true),
            child: const Text('设置浏览器扩展'),
          ),
        ),
        (
          '让文案自动归档',
          '可以按平台或按选题分类，也可以关闭自动归档。把某篇加入“${NoteFormat.folder("visual")}”后，电脑才会额外为它整理画面。',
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
      ],
    ];
    final (title, description, icon, extra) = steps[index];
    final last = index == steps.length - 1;
    final canContinue =
        !requiredSetup ||
        index == 0 ||
        (index == 1 && m.paired) ||
        (index >= 2 && m.paired && verified);
    final dialog = Dialog(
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
                  if (requiredSetup && index == 2)
                    TextButton(onPressed: _back, child: const Text('取消'))
                  else if (!requiredSetup)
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
                    TextButton(onPressed: _back, child: const Text('上一步')),
                  const Spacer(),
                  if (canContinue)
                    FilledButton(
                      onPressed: () {
                        if (last && requiredSetup) {
                          if (verified && m.paired) m._finishPhoneSetup();
                        } else if (last) {
                          Navigator.pop(context);
                        } else {
                          setState(() => index++);
                        }
                      },
                      child: Text(
                        last ? (requiredSetup ? '进入灵感库' : '进入文案库') : '下一步',
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!requiredSetup) return dialog;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: dialog,
    );
  }
}
