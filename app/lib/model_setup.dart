part of 'controller.dart';

// Keep an explicitly started download alive if the user dismisses the
// welcome sheet and opens settings. Both views observe the same process.
final _modelSessions = Expando<_ModelSession>();
String _diskSize(num bytes) => bytes < 1000000000
    ? '${(bytes / 1000000).ceil()} MB'
    : '${(bytes / 1000000000).toStringAsFixed(2)} GB';

@visibleForTesting
void setModelProcessForTesting(
  LibraryModel model,
  Future<Process> Function(String? kind) start,
) {
  _modelSessions[model] = _ModelSession(model, start);
}

class _ModelSession extends ChangeNotifier {
  final LibraryModel model;
  final Future<Process> Function(String? kind)? _start;
  _ModelSession(this.model, [this._start]);
  Json? inventory;
  Process? _process;
  bool busy = false, needsTools = false, _paused = false;
  String? active, failed;
  String status = '', error = '';
  String _installError = '';
  static const _pauseMessage = '下载已暂停，点继续即可接着下载。';
  double? progress;
  bool get canPause =>
      active != null && _process != null && progress != null && progress! < 1;

  void pause() {
    if (canPause && _process!.kill()) _paused = true;
  }

  Future<void> installTools() async {
    try {
      final result = await Process.run('/usr/bin/xcode-select', ['--install']);
      status = result.exitCode == 0
          ? '请在系统窗口完成安装，再点重新检查。'
          : '请在系统设置中完成命令行工具安装，再点重新检查。';
    } on ProcessException {
      status = '请先安装 Apple 命令行工具，完成后重新检查。';
    }
    notifyListeners();
  }

  Future<Process?> _startWorker(String? kind) async {
    final worker = model._worker();
    if (worker.python == '/usr/bin/python3' &&
        (await Process.run('/usr/bin/xcode-select', [
              '--print-path',
            ])).exitCode !=
            0) {
      needsTools = true;
      status = '本地处理需要 Apple 命令行工具提供的 Python。安装后请重新检查。';
      return null;
    }
    final path = p.join(p.dirname(p.absolute(worker.script)), 'models.py');
    if (!File(path).existsSync()) {
      error = '安装包缺少模型管理组件，请重新安装应用。';
      return null;
    }
    return Process.start(
      worker.python,
      [
        '-IB',
        path,
        if (kind != null) ...['--install', kind],
      ],
      environment: const {'PYTHONIOENCODING': 'utf-8'},
    );
  }

  Future<void> run([String? kind]) async {
    if ((!Platform.isMacOS && !Platform.isWindows) || busy) return;
    active = kind;
    // Reopening settings refreshes the inventory. A successful check does
    // not imply a previous download completed.
    if (kind != null) {
      failed = null;
      _installError = '';
      _paused = false;
    }
    error = '';
    progress = null;
    busy = true;
    needsTools = false;
    status = kind == null ? '正在检查本机模型' : '正在准备本地环境';
    notifyListeners();
    try {
      final proc = await (_start?.call(kind) ?? _startWorker(kind));
      if (proc == null) return;
      _process = proc;
      final errors = proc.stderr.drain<void>();
      await proc.stdin.close();
      var reported = false;
      await for (final line
          in proc.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        final message = jsonDecode(line) as Json;
        if (message['models'] is Json) {
          reported = true;
          inventory = message;
        } else if (message['error'] is String) {
          error = message['error'];
        } else if (message['message'] is String) {
          status = message['message'];
          if (message['done'] is num && message['total'] is num) {
            final done = message['done'] as num,
                total = message['total'] as num;
            progress = (done / total).clamp(0.0, 1.0).toDouble();
            status += ' · ${(progress! * 100).floor()}%';
          }
          notifyListeners();
        }
      }
      await errors;
      final exit = await proc.exitCode;
      if (kind != null && _paused) {
        error = '';
        status = _pauseMessage;
      } else if (exit != 0 || !reported) {
        if (error.isEmpty) error = '未能完成本地模型检查，请核对安装目录和磁盘权限后重试。';
      } else if (failed != null &&
          inventory?['models'][failed]?['ready'] != true) {
        error = _installError;
        status = _paused ? _pauseMessage : '';
      } else {
        status = kind == null ? '' : '模型已准备好，之前失败的文案可在原处重试。';
        failed = null;
        _paused = false;
        _installError = '';
      }
    } catch (_) {
      error = '无法运行模型管理组件，请检查安装包是否完整。';
    } finally {
      if (kind != null && (_paused || error.isNotEmpty)) {
        failed = kind;
        _installError = error;
      }
      _process = null;
      progress = null;
      active = null;
      busy = false;
      notifyListeners();
    }
  }
}

class _LocalModels extends StatefulWidget {
  final LibraryModel model;
  const _LocalModels(this.model);
  @override
  State<_LocalModels> createState() => _LocalModelsState();
}

class _LocalModelsState extends State<_LocalModels> {
  late final _ModelSession session;
  @override
  void initState() {
    super.initState();
    session = _modelSessions[widget.model] ??= _ModelSession(widget.model);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !session.busy) unawaited(session.run());
    });
  }

  Future<void> prepare(String kind, Json data) async {
    final missing = !data['packages'] || session.inventory?['media'] == false;
    final install = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('准备 ${_names[kind]}'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Text(
            [
              if (!data['present'])
                '将从 Hugging Face 下载 ${data['name']}，大小约 ${_diskSize(data['size'])}，完成后在本机校验。',
              if (missing && Platform.isWindows)
                '还需要从 GitHub 下载并校验缺少的本地处理工具，保存在当前用户目录。'
              else if (missing)
                '还需要从 PyPI 或 GitHub 安装缺少的运行组件，包括${session.inventory?['uv'] == false ? ' uv、' : ''} Python 3.13 和本地处理依赖。组件单独存放，不修改系统 Python。',
              '建议预留 ${_diskSize(data['needed'] + 300000000)} 可用空间。准备好后，处理文案无需向模型服务发送内容。',
            ].join('\n\n'),
            style: const TextStyle(height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(data['present'] ? '安装组件' : '开始下载'),
          ),
        ],
      ),
    );
    if (install == true && mounted) await session.run(kind);
  }

  static const _names = {'speech': '语音转写', 'text': '概要与大纲', 'vision': '按需读画面'};
  static const _detail = TextStyle(
    fontSize: 12.5,
    color: Color(0xff65666c),
    height: 1.4,
  );
  Widget row(String kind, Json data) {
    final present = data['present'] == true, ready = data['ready'] == true;
    final working = session.active == kind;
    final name = (data['name'] as String).replaceFirst('whisper-', 'Whisper ');
    final action = session.failed == kind
        ? (session._paused ? '继续' : '重试')
        : present
        ? '安装组件'
        : '下载';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _names[kind]!,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '$name${present ? '' : ' · ${_diskSize(data['size'])}'}',
                  style: _detail,
                ),
              ],
            ),
          ),
          if (ready)
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 16,
                  color: Color(0xff26804b),
                ),
                SizedBox(width: 4),
                Text('已就绪', style: _detail),
              ],
            )
          else if (working) ...[
            if (session.canPause)
              TextButton(onPressed: session.pause, child: const Text('暂停'))
            else
              const Text('准备中', style: _detail),
          ] else
            TextButton(
              onPressed: session.busy ? null : () => prepare(kind, data),
              child: Text(action),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final data = session.inventory;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '本地模型',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
              ),
              if (data != null)
                Text('可用空间 ${_diskSize(data['free'])}', style: _detail),
              IconButton(
                onPressed: session.busy ? null : session.run,
                tooltip: '重新检查',
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          if (session.needsTools)
            OutlinedButton(
              onPressed: session.installTools,
              child: const Text('安装 Apple 命令行工具'),
            )
          else if (data != null)
            if (!data['supported'])
              const Text(
                '本地模型安装支持搭载 Apple 芯片的 Mac 和 Windows x64。',
                style: _detail,
              )
            else ...[
              for (final kind in _names.keys) row(kind, data['models'][kind]),
              if (data['media'] == false)
                const Text('本机缺少媒体处理工具，准备模型时会一并安装。', style: _detail),
            ],
          if (session.busy) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: session.progress),
          ],
          if (session.error.isNotEmpty || session.status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                session.error.isNotEmpty ? session.error : session.status,
                style: session.error.isNotEmpty
                    ? _detail.copyWith(color: const Color(0xffbb3024))
                    : _detail,
              ),
            ),
        ],
      );
    },
  );
}
