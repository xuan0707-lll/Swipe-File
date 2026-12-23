part of 'controller.dart';

Future<String?> _manualCode(BuildContext context) async {
  String value = '';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('输入一次性配对码'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('请在自己的电脑上生成配对码，点“复制配对码”后粘贴到这里。配对会同步两端的整个文案库。'),
            TextField(
              maxLength: 1024,
              autocorrect: false,
              enableSuggestions: false,
              obscureText: true,
              decoration: const InputDecoration(
                hintText: '粘贴配对码',
                counterText: '',
              ),
              onChanged: (input) => value = input.trim(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, value),
          child: const Text('连接'),
        ),
      ],
    ),
  );
}

extension DeviceLink on LibraryModel {
  Future<bool> pairPhone(String? code) async {
    if (paired) return true;
    final text = code ?? await native.invokeMethod<String>('scan');
    if (text == null || text.trim().isEmpty || _closed) return false;
    if (Platform.isIOS) library.archiveCompletedInbox(beforePairing: true);
    final client = await InboxClient.pair(text);
    if (_closed || paired) return false;
    await native.invokeMethod('saveKey', client.exportCredential());
    if (_closed) return false;
    _client = client;
    _notify();
    unawaited(syncNow());
    return true;
  }

  File _local(String name) => File(p.join(library.root.path, name));

  // Called by the authenticated transport. Acknowledge a durable insert
  // immediately; never make Control Center wait for a transcription.
  Future<Map<String, dynamic>> receiveFromDevice(
    Map<String, dynamic> data,
  ) async {
    // Use the existing authenticated, certificate-pinned /sync transport.
    // A setup request is never a capture and must not drain the queue.
    if (data['op'] == 'shortcut') {
      if (_closed || !library.desktop) throw const InboxTransportException(403);
      final reply = await _shortcutSigner.respond(data);
      final wasConnected = connected;
      _recordConnection();
      if (!wasConnected) _notify();
      return reply;
    }
    final reply = await library.serve(data);
    final wasConnected = connected;
    _recordConnection();
    if (data['op'] == 'analysis') unawaited(_analyze());
    if (data['op'] == 'submit' || data['op'] == 'status') {
      if (data['op'] == 'submit') unawaited(_process());
      final stage = _progress[reply['id']];
      if (stage != null && reply['discarded'] != true) {
        reply['progress'] = stage;
        reply['phase'] = 'queued';
        reply['error'] = '';
      }
    }
    if (data['op'] == 'status') {
      if (!wasConnected) _notify();
      return reply;
    }
    if (data['op'] == 'image'
        ? reply['stored'] == true
        : data['op'] != 'page' || data['write'] != null) {
      _load();
    } else if (!wasConnected) {
      _notify();
    }
    return reply;
  }

  // A launch or wake while Wi-Fi is absent must not permanently turn off
  // reception or leave the server pinned to a virtual bridge adapter.
  // Never re-enable the listener if the user turned it off.
  Future<void> _restoreListener() async {
    if (_checkingNetwork ||
        _closed ||
        preview ||
        !library.desktop ||
        !_local('receiver.enabled').existsSync())
      return;
    final epoch = _receiverEpoch;
    _checkingNetwork = true;
    try {
      final current = _server;
      if (current != null) {
        final preferred = await _preferredLanAddress();
        if (epoch != _receiverEpoch ||
            _closed ||
            !identical(_server, current))
          return;
        if (preferred != null && preferred.address == current.address.address) {
          return;
        }
        _server = null;
        await current.close();
        _connection?.cancel();
        _load();
      }
      if (!_closed &&
          epoch == _receiverEpoch &&
          _local('receiver.enabled').existsSync())
        await _listen();
    } catch (_) {
      // Offline. Only a previously enabled receiver will be retried.
    } finally {
      _checkingNetwork = false;
    }
  }

  Future<void> _listen() => _opening ??= _openReceiver(
    _receiverEpoch,
  ).whenComplete(() => _opening = null);

  Future<InternetAddress?> _preferredLanAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    return selectPreferredLanAddress(
      [
        for (final iface in interfaces)
          for (final addr in iface.addresses) (iface.name, addr),
      ],
      isMacOS: Platform.isMacOS,
      isWindows: Platform.isWindows,
    );
  }

  Future<void> _openReceiver(int epoch) async {
    if (_server != null || _closed) return;
    final chosen = await _preferredLanAddress();
    if (chosen == null) throw StateError('请先连接家庭局域网。');
    final cert = _local('receiver.pem'), key = _local('receiver.key');
    if ((!cert.existsSync() || !key.existsSync()) && !Platform.isMacOS) {
      // Windows ships no OpenSSL; generate the same RSA-2048 certificate in Dart.
      if (!Platform.isWindows)
        await Process.run('/bin/chmod', ['700', library.root.path]);
      try {
        await writeSelfSignedCertificate(certificate: cert, privateKey: key);
      } catch (_) {
        throw StateError('未能创建本地配对证书。');
      }
    }
    if (!cert.existsSync() || !key.existsSync()) {
      if (!Platform.isWindows)
        await Process.run('/bin/chmod', ['700', library.root.path]);
      final r =
          await Process.run(Platform.isMacOS ? '/usr/bin/openssl' : 'openssl', [
            'req',
            '-x509',
            '-newkey',
            'rsa:2048',
            '-nodes',
            '-days',
            '365',
            '-subj',
            '/CN=InspirationInbox',
            '-keyout',
            key.path,
            '-out',
            cert.path,
          ]);
      if (r.exitCode != 0) throw StateError('未能创建本地配对证书。');
    }
    final devices = _local('paired.json');
    final hashes = devices.existsSync()
        ? Map<String, String>.from(jsonDecode(devices.readAsStringSync()))
        : <String, String>{};
    if (_closed || epoch != _receiverEpoch) return;
    final receiver = await InboxServer.start(
      certificatePem: cert,
      privateKeyPem: key,
      bindAddress: chosen,
      port: 19867,
      deviceHashes: hashes,
      onDevicesChanged: _savePairs,
      onSync: receiveFromDevice,
    );
    if (_closed || epoch != _receiverEpoch) {
      await receiver.close();
      return;
    }
    _server = receiver;
    if (Platform.isMacOS || Platform.isWindows) {
      try {
        await native.invokeMethod('advertise', {
          'fingerprint': _server!.fingerprint,
          'port': _server!.port,
        });
      } on MissingPluginException {
      } on PlatformException {}
    }
    if (_closed || epoch != _receiverEpoch || !identical(receiver, _server))
      return;
    _local('receiver.enabled').writeAsStringSync('enabled', flush: true);
    _load();
  }

  void _savePairs(Map<String, String> hashes) {
    final f = _local('paired.json');
    final next = File('${f.path}.new');
    next.writeAsStringSync(jsonEncode(hashes), flush: true);
    next.renameSync(f.path);
    final previousCount = _server?.deviceHashes.length ?? 0;
    if (hashes.isEmpty) {
      _connection?.cancel();
    } else if (hashes.length > previousCount) {
      _recordConnection();
    }
    scheduleMicrotask(_notify);
  }

  Future<void> _stop() async {
    final flag = _local('receiver.enabled');
    if (flag.existsSync()) flag.deleteSync();
    _receiverEpoch++;
    final server = _server;
    _server = null;
    _connection?.cancel();
    final closing = server?.close();
    if (Platform.isMacOS || Platform.isWindows) {
      try {
        await native.invokeMethod('stopAdvertise');
      } on MissingPluginException {
      } on PlatformException {}
    }
    await closing;
    _load();
  }

  Future<Map<String, dynamic>> _requestShortcut(
    Map<String, dynamic> request,
  ) async {
    await _restorePairing();
    final client = _client;
    if (_closed || client == null) {
      throw StateError('首次添加需要连接 Mac。请先在“设置 → 连接电脑”中完成配对。');
    }
    void verifyPair() {
      if (_closed ||
          _client?.deviceId != client.deviceId ||
          _client?.fingerprint != client.fingerprint)
        throw StateError('设备配对已变更，请重试。');
    }

    try {
      final result = await client.sync(request);
      verifyPair();
      return result;
    } catch (e) {
      if (e is! SocketException && e is! TimeoutException) rethrow;
      // Resolve a changed address without initiating a whole library sync.
      verifyPair();
      final route = await native.invokeMapMethod<String, dynamic>(
        'discover',
        client.fingerprint,
      );
      verifyPair();
      if (route == null) throw StateError('未找到已配对的电脑，请检查局域网连接和电脑接收开关。');
      final moved = client.at(InternetAddress(route['host']), route['port']);
      final result = await moved.sync(request);
      verifyPair();
      await native.invokeMethod('saveKey', moved.exportCredential());
      _client = moved;
      return result;
    }
  }

  Future<bool> syncNow() async {
    final client = _client;
    if (preview || client == null || _closed) return false;
    if (_syncing) {
      _syncAgain = true;
      return false;
    }
    bool active() => !_closed && identical(_client, client);
    Future<Map<String, dynamic>> request(
      InboxClient target,
      Map<String, dynamic> data,
    ) async {
      if (!active()) throw StateError('已断开配对。');
      final response = await target.sync(data);
      if (!active()) throw StateError('已断开配对。');
      return response;
    }

    _syncing = true;
    try {
      try {
        await library.sync((data) => request(client, data), onDocuments: _load);
      } catch (e) {
        if (!active() ||
            !(Platform.isIOS || Platform.isAndroid) ||
            (e is! SocketException && e is! TimeoutException))
          rethrow;
        final route = await native.invokeMapMethod<String, dynamic>(
          'discover',
          client.fingerprint,
        );
        if (route == null || !active()) return false;
        final moved = client.at(InternetAddress(route['host']), route['port']);
        await library.sync((data) => request(moved, data), onDocuments: _load);
        if (!active()) return false;
        await native.invokeMethod('saveKey', moved.exportCredential());
        if (!active()) return false;
        _client = moved;
      }
      _recordConnection();
      return true;
    } catch (_) {
      _connection?.cancel();
      return false;
    } finally {
      _syncing = false;
      _load();
      if (_syncAgain) {
        _syncAgain = false;
        unawaited(syncNow());
      }
    }
  }
}

/// Shared by onboarding and settings. Leaving the page before signing finishes
/// must never take the user into Shortcuts later.
class _ShortcutSetup extends StatefulWidget {
  const _ShortcutSetup(this.model, {this.connect, this.onImportReturn});
  final VoidCallback? onImportReturn;
  final LibraryModel model;
  final VoidCallback? connect;

  @override
  State<_ShortcutSetup> createState() => _ShortcutSetupState();
}

class _ShortcutSetupState extends State<_ShortcutSetup> {
  bool busy = false, canExport = false;
  String hint = '';

  // Opening a file and completing its import are separate events. Only an
  // actual round trip advances the guide. The last page remains reversible.
  AppLifecycleListener? _lifecycle;
  bool _opened = false, _left = false, _returned = false;

  void _stopTracking() {
    _lifecycle?.dispose();
    _lifecycle = null;
    _opened = _left = _returned = false;
  }

  void _importReturned() {
    if (!mounted || !_opened || !_returned) return;
    _stopTracking();
    if (ModalRoute.of(context)?.isCurrent == true)
      widget.onImportReturn?.call();
  }

  @override
  void dispose() {
    _stopTracking();
    super.dispose();
  }

  Future<void> _add({bool export = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      hint = '';
    });
    try {
      final setup = widget.model.captureShortcut;
      final bytes = await setup.prepare();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      canExport = true;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        hint = '指令已准备好，返回后请再次点按添加。';
        return;
      }
      _stopTracking();
      if (widget.onImportReturn != null && !export) {
        _lifecycle = AppLifecycleListener(
          onPause: () => _left = true,
          onResume: () {
            if (!_left) return;
            _returned = true;
            _importReturned();
          },
        );
      }
      hint = await setup.present(
        bytes,
        export: export,
        onOpened: () {
          if (!mounted || _lifecycle == null) return;
          _opened = true;
          _importReturned();
        },
      );
    } on StateError catch (e) {
      hint = e.message;
    } on PlatformException catch (e) {
      hint = e.message ?? '未能打开快捷指令，请重试。';
    } on MissingPluginException {
      hint = '请更新 iPhone 端的灵感库后重试。';
    } on TimeoutException {
      hint = '准备指令超时，请确认已配对的电脑正在运行灵感库且与手机在同一局域网后重试。';
    } catch (_) {
      hint = '无法连接已配对的电脑。请确认电脑端正在运行，两台设备已接入同一局域网。';
    } finally {
      if (!_opened) _stopTracking();
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      FilledButton.icon(
        onPressed: busy ? null : () => _add(),
        icon: busy
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.auto_fix_high_rounded, size: 19),
        label: Text(busy ? '正在准备快捷指令…' : '添加后台收藏快捷指令'),
      ),
      const SizedBox(height: 8),
      const Text(
        '首次添加需连接已配对的 Mac。Apple 会验证含应用标识的指令模板，模板不含剪贴板内容或文案。',
        style: TextStyle(
          fontSize: 13,
          height: 1.45,
          color: _SettingsState._slate,
        ),
      ),
      if (hint.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(hint, style: const TextStyle(fontSize: 14)),
        ),
      if (!busy &&
          hint.isNotEmpty &&
          widget.model._client == null &&
          !canExport)
        TextButton(
          onPressed: widget.connect ?? () => widget.model.settings(context),
          child: const Text('连接电脑'),
        ),
      if (canExport)
        TextButton(
          onPressed: busy ? null : () => _add(export: true),
          child: const Text('未显示添加页面？存到“文件”后打开'),
        ),
    ],
  );
}

/// Refresh notification permission after returning from system settings.
/// Viewing this page never asks for permission or starts a capture.
class _CaptureAlerts extends StatefulWidget {
  const _CaptureAlerts();

  @override
  State<_CaptureAlerts> createState() => _CaptureAlertsState();
}

class _CaptureAlertsState extends State<_CaptureAlerts> {
  late final AppLifecycleListener lifecycle;
  String? status;
  bool busy = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: _refresh);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final id = ++generation;
    String? current;
    try {
      current = await native.invokeMethod<String>('captureFailureAlertStatus');
    } on PlatformException {
      // Keep the permission button available if the status cannot be read.
    } on MissingPluginException {
      // Older hosts only provide the explicit enable action.
    }
    if (mounted && generation == id) setState(() => status = current);
  }

  Future<void> _enable() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await native.invokeMethod<bool>('enableCaptureFailureAlerts');
      if (mounted) await _refresh();
    } on PlatformException {
      if (mounted) setState(() => status = 'settings');
    } on MissingPluginException {
      if (mounted) setState(() => status = 'settings');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final android = Theme.of(context).platform == TargetPlatform.android;
    final enabled = status == 'ready';
    final settings = status == 'settings';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Image.asset(
              'assets/icon.png',
              width: 32,
              height: 32,
              excludeFromSemantics: true,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                android ? '收藏和转写通知' : '保存失败通知',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          android
              ? (enabled
                    ? '已开启通知，收藏后可在通知栏查看电脑的转写状态。'
                    : '收藏后会短暂显示文字。允许通知后，还能在通知栏查看转写状态。')
              : enabled
              ? '已允许灵感库显示横幅。灵感库会提示失败原因。系统运行提示由“快捷指令”管理。'
              : settings
              ? '请在系统设置中允许灵感库发送通知，并选中“横幅”。否则，错误由“快捷指令”显示。'
              : '开启后，保存失败时由灵感库显示带 App 图标的横幅。未开启时由“快捷指令”提示。',
        ),
        if (!enabled)
          TextButton(
            onPressed: busy ? null : _enable,
            child: Text(
              settings
                  ? '前往通知设置'
                  : android
                  ? '开启转写通知'
                  : '开启保存失败通知',
            ),
          ),
      ],
    );
  }
}

/// Pick the best private IPv4 address for LAN pairing/sync, preferring real
/// Wi-Fi/Ethernet interfaces over Parallels/VMware/VPN/TUN virtual adapters.
@visibleForTesting
InternetAddress? selectPreferredLanAddress(
  List<(String name, InternetAddress address)> candidates, {
  required bool isMacOS,
  required bool isWindows,
}) {
  bool isPrivate(InternetAddress addr) {
    final b = addr.rawAddress;
    if (b.length != 4) return false;
    return b[0] == 10 ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31);
  }

  final private = [
    for (final entry in candidates)
      if (isPrivate(entry.$2)) entry,
  ];
  if (private.isEmpty) return null;

  int interfaceRank(String rawName) {
    final name = rawName.toLowerCase();
    if (isMacOS) {
      if (name == 'en0') return 0;
      if (RegExp(r'^en\d+$').hasMatch(name)) return 1;
      if (RegExp(
        r'^(bridge|vmenet|utun|tun|tap|awdl|llw|ap|docker|vmware|vbox|lo)',
      ).hasMatch(name)) {
        return 3;
      }
      return 2;
    }
    if (isWindows) {
      if (RegExp(
        r'vethernet|wsl|hyper-v|docker|vmware|virtualbox|vbox|tap|tun|clash|mihomo|wireguard|tailscale|zerotier|vpn|bluetooth|loopback|teredo|isatap',
      ).hasMatch(name)) {
        return 3;
      }
      if (RegExp(r'wi-?fi|wlan|无线').hasMatch(name)) return 0;
      if (RegExp(r'ethernet|以太网').hasMatch(name)) return 1;
      return 2;
    }
    return 0;
  }

  int subnetRank(InternetAddress addr) {
    final b = addr.rawAddress;
    if (b[0] == 192 && b[1] == 168) return 0;
    if (isMacOS) {
      if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return 1;
      return 2;
    }
    if (b[0] == 10) return 1;
    return 2;
  }

  private.sort((a, b) {
    final r = interfaceRank(a.$1).compareTo(interfaceRank(b.$1));
    if (r != 0) return r;
    return subnetRank(a.$2).compareTo(subnetRank(b.$2));
  });
  return private.first.$2;
}

class _Settings extends StatefulWidget {
  final LibraryModel model;
  const _Settings(this.model);
  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  LibraryModel get m => widget.model;
  bool busy = false;
  String hint = '';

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

  Future<void> pair() => acceptPair(null);
  Future<void> acceptPair(String? text) async {
    if (await m.pairPhone(text)) {
      hint = '已配对。电脑连接后会自动同步文案。';
    }
  }

  Future<void> manualPair() async {
    final entry = await _manualCode(context);
    if (entry == null || entry.isEmpty) return;
    if (mounted) await run(() => acceptPair(entry));
  }

  // Phone settings follow Obsidian mobile: a grouped list, then one level of
  // detail pages. Sizes are logical and follow the system text size.
  static const _itemSize = 16.0, _descriptionSize = 12.8, _secondarySize = 15.0;
  static const _rowHeight = 44.0, _iconSize = 20.0;
  static const _paper = Color(0xfffbfbfa), _ink = Color(0xff232429);
  static const _slate = Color(0xff58595e), _gray = Color(0xff8b8b90);
  static const _line = Color(0xffe0e2e6);
  String? page;
  List<TrashedDocument> _trashed = [];
  void _back() => setState(() {
    page = page == '回收站' ? '文案管理' : null;
    hint = '';
  });
  bool? sound;

  @override
  void initState() {
    super.initState();
    unawaited(_readSound());
  }

  Future<void> _readSound() async {
    try {
      final on = await native.invokeMethod<bool>('captureSoundEnabled');
      if (mounted && on != null) setState(() => sound = on);
    } on MissingPluginException {
      // Older native hosts have no sound setting.
    } on PlatformException {
      // Leave the row out.
    }
  }

  Future<void> _setSound(bool on) async {
    setState(() => sound = on);
    try {
      final saved = await native.invokeMethod<bool>('setCaptureSound', on);
      if (mounted) setState(() => sound = saved ?? on);
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          sound = !on;
          hint = e.message ?? '未能修改提示音设置。';
        });
      }
    }
  }

  void _open(String name) => setState(() {
    page = name;
    hint = '';
  });

  Widget _group(String title, List<Widget> rows, {String? description}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: _gray,
                ),
              ),
            ),
            for (final (i, row) in rows.indexed) ...[
              if (i > 0) const Divider(height: 1, indent: 48, color: _line),
              row,
            ],
            if (description != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text(
                  description,
                  style: const TextStyle(
                    fontSize: _descriptionSize,
                    color: _gray,
                    height: 1.4,
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _row(
    IconData icon,
    String label, {
    String? secondary,
    VoidCallback? onTap,
    Widget? trailing,
  }) => Material(
    key: ValueKey('设置项:$label'),
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: MediaQuery.textScalerOf(context).scale(_rowHeight),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Icon(icon, size: _iconSize, color: _slate),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: _itemSize, color: _ink),
                ),
              ),
              if (secondary != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    secondary,
                    style: const TextStyle(
                      fontSize: _secondarySize,
                      color: _gray,
                    ),
                  ),
                ),
              if (trailing != null)
                trailing
              else if (onTap != null)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(
                    CupertinoIcons.chevron_forward,
                    size: 15,
                    color: _gray,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _list(bool ios) => ListView(
    padding: const EdgeInsets.only(top: 18, bottom: 24),
    children: [
      _group('设备', [
        _row(
          CupertinoIcons.desktopcomputer,
          '连接电脑',
          secondary: m.paired ? '已配对' : '未配对',
          onTap: () => _open('连接电脑'),
        ),
      ]),
      _group('收藏', [
        if (ios)
          _row(
            CupertinoIcons.square_grid_2x2,
            '从控制中心收藏',
            onTap: () => _open('从控制中心收藏'),
          ),
        if (!ios)
          _row(
            CupertinoIcons.square_grid_2x2,
            '下拉快捷收藏',
            onTap: () => _open('下拉快捷收藏'),
          ),
        if (sound != null)
          _row(
            CupertinoIcons.speaker_2,
            '提示音',
            trailing: Switch(
              value: sound!,
              onChanged: (on) => unawaited(_setSound(on)),
            ),
          ),
      ], description: sound != null ? '链接存进手机时播放提示音' : null),
      _group('文案', [
        _row(CupertinoIcons.doc_text, '文案管理', onTap: () => _open('文案管理')),
      ]),
      _group('关于', [
        _ProductInfo(m),
        _row(
          CupertinoIcons.arrow_down_circle,
          '软件更新',
          secondary: appVersion,
          trailing: m.updates.offer != null
              ? const Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: Badge(smallSize: 7),
                )
              : null,
          onTap: () => _open('软件更新'),
        ),
        _row(CupertinoIcons.book, '使用引导', onTap: () => m.tour(context)),
        _row(
          CupertinoIcons.lock,
          '隐私说明',
          onTap: () => showDialog<void>(
            context: context,
            builder: (context) => const _PrivacyNotice(),
          ),
        ),
      ]),
    ],
  );

  List<Widget> _pairing() => [
    if (m._client == null) ...[
      const Text('在同一局域网内，打开自己电脑上的灵感库，点左下角的齿轮，在“设备连接”中生成配对码。配对后会同步两端的整个文案库。'),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        children: [
          FilledButton(
            onPressed: busy ? null : () => run(pair),
            child: const Text('扫码配对'),
          ),
          TextButton(
            onPressed: busy ? null : manualPair,
            child: const Text('输入配对码'),
          ),
        ],
      ),
    ] else ...[
      const Text('已配对。收藏的链接会交给电脑处理，打开手机 App 后会取回文案。'),
      TextButton(
        onPressed: busy
            ? null
            : () => run(() async {
                m.refresh();
                hint = await m.syncNow() ? '已同步。' : '暂时连不上电脑，稍后再试。';
              }),
        child: const Text('立即同步'),
      ),
      TextButton(
        style: TextButton.styleFrom(foregroundColor: InboxColors.alertText),
        onPressed: busy
            ? null
            : () => run(() async {
                final previous = m._client;
                m._client = null;
                m._connection?.cancel();
                try {
                  await native.invokeMethod('forgetKey');
                  m.library.setSetting('phone.setup.v1', '0');
                } catch (_) {
                  m._client = previous;
                  rethrow;
                }
                m._load();
                if (mounted && !m.preview) Navigator.pop(context);
              }),
        child: const Text('忘记这台电脑'),
      ),
    ],
  ];

  List<Widget> _controlCenter() => [
    const Text('复制链接后，在控制中心运行“存到灵感库”快捷指令即可保存，原视频页面会保留。'),
    const SizedBox(height: 14),
    _ShortcutSetup(m, connect: () => _open('连接电脑')),
    const Divider(height: 32, color: _line),
    const Text('添加到控制中心', style: TextStyle(fontWeight: FontWeight.w600)),
    const SizedBox(height: 6),
    const Text(
      '在 iOS 18 及以上版本，轻点“＋” > “添加控制” > “快捷指令”，选取“存到灵感库”。已有指令可在“快捷指令”中直接修改名称和图标。',
    ),
    const SizedBox(height: 8),
    const Text('直接添加灵感库的原生按钮会打开 App。后台快捷指令的按钮和灵动岛图标由 iOS 管理。'),
    const SizedBox(height: 8),
    const ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.only(bottom: 8),
      title: Text(
        '使用 Windows 或手动添加',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      children: [
        Text(
          'Windows 无法签名 iPhone 快捷指令。请在“快捷指令”中新建“存到灵感库”，先添加“获取剪贴板”，再添加“灵感库”并将“分享文本”设为剪贴板输出。添加后即可在控制中心使用。',
          style: TextStyle(fontSize: 13, height: 1.45),
        ),
      ],
    ),
    const Divider(height: 32, color: _line),
    const _CaptureAlerts(),
    const SizedBox(height: 8),
    const Text('快捷指令成功结束表示链接已保存到手机。电脑离线时，可在“待处理”中查看，重新连接后会自动补传。'),
  ];

  List<Widget> _documents() => [
    const Text('文案会保存在此设备上。删除应用前请务必另存或同步。'),
    const SizedBox(height: 8),
    _row(
      CupertinoIcons.trash,
      '回收站',
      onTap: () {
        try {
          _trashed = m.library.trashedDocuments;
          _open('回收站');
        } on FileSystemException {
          setState(() => hint = '暂时无法读取回收站，请稍后重试。');
        }
      },
    ),
    TextButton(onPressed: () => m.rules(context), child: const Text('按平台自动归档')),
    TextButton(
      onPressed: busy
          ? null
          : () => run(() async {
              m.installGuide(restore: true);
              m.changed();
              hint = '已补回缺少的指南。已编辑的笔记保持原样。';
            }),
      child: const Text('恢复缺少的使用指南'),
    ),
    TextButton(
      onPressed: () {
        m.refresh();
        setState(() => hint = '已重新读取本地文案。');
      },
      child: const Text('重新读取本地文案'),
    ),
  ];

  void _restore(TrashedDocument item) {
    try {
      final restored = m.library.restoreDocument(item);
      m.changed();
      final folder = restored.folder.isEmpty ? '全部文案' : restored.folder;
      setState(() {
        _trashed.remove(item);
        hint = restored.id == item.id
            ? '已恢复到“$folder”。'
            : '已在“$folder”中恢复为副本，原文案仍保留。';
      });
    } on StateError catch (error) {
      setState(() => hint = error.message);
    } catch (_) {
      setState(() => hint = '恢复未完成，请检查本机空间和文案附件后重新打开回收站。');
    }
  }

  Widget _trashList() => Column(
    children: [
      if (hint.isNotEmpty)
        Padding(padding: const EdgeInsets.all(12), child: Text(hint)),
      if (_trashed.isEmpty)
        const Padding(padding: EdgeInsets.all(24), child: Text('没有可恢复的文案'))
      else
        Expanded(
          child: ListView.builder(
            itemCount: _trashed.length,
            itemBuilder: (context, index) {
              final item = _trashed[index];
              final folder = item.folder.isEmpty ? '全部文案' : item.folder;
              final date = item.modified.toLocal().toString().substring(0, 16);
              return ListTile(
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '$folder · 修改于 $date',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: TextButton(
                  onPressed: () => _restore(item),
                  child: const Text('恢复'),
                ),
              );
            },
          ),
        ),
    ],
  );

  Widget _detail(String name) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
    child: DefaultTextStyle.merge(
      style: const TextStyle(
        fontSize: _secondarySize,
        height: 1.5,
        color: Color(0xff32343b),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...switch (name) {
            '连接电脑' => _pairing(),
            '从控制中心收藏' => _controlCenter(),
            '下拉快捷收藏' => [
              const Text(
                '复制作品链接后，下拉快捷设置面板，轻点“灵感库”。如需重新添加，可点下方按钮，或在快捷设置的“编辑”中拖入常用区域。',
              ),
              const SizedBox(height: 16),
              const _CaptureConfiguration(ios: false),
              const SizedBox(height: 20),
              const _CaptureAlerts(),
            ],
            '文案管理' => _documents(),
            _ => [
              ListenableBuilder(
                listenable: m,
                builder: (context, _) => _UpdateSection(m.updates),
              ),
            ],
          },
          if (busy) const LinearProgressIndicator(),
          if (hint.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(hint)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final current = page;
    return PopScope(
      canPop: current == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && current != null) _back();
      },
      child: Dialog.fullscreen(
        backgroundColor: _paper,
        child: SafeArea(
          child: Column(
            children: [
              SizedBox(
                height: MediaQuery.textScalerOf(context).scale(_rowHeight),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Text(
                      current ?? '设置',
                      key: const ValueKey('设置标题'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: _itemSize,
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                    if (current != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          tooltip: '返回',
                          onPressed: _back,
                          icon: const Icon(
                            CupertinoIcons.chevron_back,
                            size: 22,
                            color: _slate,
                          ),
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: busy ? null : () => Navigator.pop(context),
                        child: const Text(
                          '完成',
                          style: TextStyle(fontSize: _itemSize),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _line),
              Expanded(
                child: current == null
                    ? _list(ios)
                    : current == '回收站'
                    ? _trashList()
                    : _detail(current),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrivacyNotice extends StatelessWidget {
  const _PrivacyNotice();
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('隐私说明'),
    content: const SizedBox(
      width: 390,
      child: SingleChildScrollView(
        child: Text(
          '灵感库把文案和待处理链接保存在设备上。应用没有自建云端账号，也不向开发者发送文案或使用记录。设备自己的备份设置可能包含本机文件。\n\n'
          '只有你主动粘贴或运行收藏快捷指令时，才会处理你提供的分享文字。快捷收藏只保留识别出的链接和你填写的批注。链接有时带有平台生成的访问参数，请勿随意转发。\n\n'
          '相机用于识别配对码，扫码画面不会保存。允许局域网权限并完成配对后，设备通过加密连接同步整个文案库和待处理链接。请只与自己的电脑配对。\n\n'
          '电脑处理链接时会向原平台和它的媒体服务请求资源，平台可能收到链接和网络地址。语音转写在电脑本地完成。\n\n'
          '可以在电脑端解除配对或关闭局域网接收。断开连接不会清除已同步的副本。清理文件时请分别检查各设备和备份。',
          style: TextStyle(fontSize: 15, height: 1.5),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('我知道了'),
      ),
    ],
  );
}

class _UpdateSection extends StatelessWidget {
  final AppUpdates u;
  const _UpdateSection(this.u);
  @override
  Widget build(BuildContext context) {
    final offer = u.offer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('软件更新', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        if (offer == null)
          Text('当前版本 $appVersion')
        else
          _VersionSummary(offer, settings: true),
        if (_updatePlatform == 'ios') ...[
          const SizedBox(height: 8),
          const Text(
            '用电脑端安装的个人测试版，请在原电脑的“设置 → 设备连接”里管理续签。通过其他渠道安装的版本，请沿用原渠道更新。',
            style: TextStyle(fontSize: 14, height: 1.5),
          ),
        ],
        if (offer != null) ...[
          const SizedBox(height: 6),
          if (offer.notes.isNotEmpty)
            Text(
              offer.notes,
              style: const TextStyle(fontSize: 13, color: Color(0xff5b5d63)),
            ),
          if (u.downloading) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: u.progress),
            Text(u.transferLabel),
            TextButton(onPressed: u.cancel, child: const Text('取消')),
          ] else if (u.canInstall)
            FilledButton(onPressed: u.install, child: const Text('立即更新'))
          else ...[
            FilledButton(
              onPressed: () => u.showIosUpdateGuide(context),
              child: const Text('去电脑更新（查看步骤）'),
            ),
            TextButton(onPressed: u.openNotes, child: const Text('查看发布说明')),
          ],
        ] else if (u.upToDate)
          const Text('已是最新版本'),
        if (u.message.isNotEmpty) Text(u.message),
        if (!u.downloading && u.browserDownload != null)
          TextButton(
            onPressed: u.openBrowserDownload,
            child: const Text('用浏览器下载'),
          ),
        if (u.checker != null)
          TextButton(
            onPressed: u.checking || u.downloading ? null : u.checkNow,
            child: Badge(
              isLabelVisible: offer != null && !u.checking,
              smallSize: 7,
              offset: const Offset(6, -2),
              child: Text(u.checking ? '正在检查…' : '检查更新'),
            ),
          ),
      ],
    );
  }
}
