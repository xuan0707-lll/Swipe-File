import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:inspiration_core/inspiration_core.dart';

import 'controller.dart';
import 'palette.dart';

part 'article.dart';
part 'inline_editor.dart';
part 'folder_views.dart';
part 'platform_icon.dart';
part 'columns.dart';
part 'phone_pages.dart';

// Logical pixels at default system scale. Flutter still applies the user's
// accessibility text scale. Resizing the reader only changes the line length.
const _bodySize = 16.0;
// One step below the 0.3 title (25.9), which competed with the cover.
const _titleSize = 22.0;
// Every toolbar control shares this height and its vertical center.
const _toolHeight = 36.0;
// The Mac window uses this empty strip for its traffic lights and dragging.
const _desktopTop = 32.0;
const _bodyLeading = 1.5;
const _navSize = 13.0;
const _uiSmall = 12.0;
const _uiMedium = 15.0;
const _uiLarge = 20.0;

const _paper = Color(0xfffbfbfa);
const _ink = Color(0xff232429);
const _slate = Color(0xff58595e);
const _accent = InboxColors.accent;
const _accentText = InboxColors.accentText;
const _danger = InboxColors.alert;
const _dangerText = InboxColors.alertText;
const _line = Color(0xffe0e2e6);
const _selection = InboxColors.selectedRow;
const _main = ['全部文案', '最近收藏', '待处理'];
const _icons = [
  CupertinoIcons.doc_text,
  CupertinoIcons.star,
  CupertinoIcons.clock,
];

TextStyle _type(
  double size, {
  Color color = _ink,
  FontWeight weight = FontWeight.w400,
  double height = 1.4,
}) => TextStyle(
  fontSize: size,
  fontWeight: weight,
  color: color,
  height: height,
  letterSpacing: 0,
);

Widget _button(
  IconData icon,
  String label,
  VoidCallback? action, {
  double size = 22,
  Color color = _slate,
  bool tool = false,
}) => IconButton(
  tooltip: label,
  onPressed: action,
  iconSize: size,
  color: color,
  disabledColor: const Color(0xffbcbec3),
  padding: tool ? EdgeInsets.zero : null,
  constraints: tool
      ? const BoxConstraints.tightFor(width: _toolHeight, height: _toolHeight)
      : null,
  icon: Icon(icon),
);

String _origin(Entry value) => [
  value.platform,
  value.author,
].where((e) => e.trim().isNotEmpty).join(' · ');

Widget _queueStatus(Entry item, {bool compact = false}) {
  final size = compact ? 14.0 : 17.0;
  final color = item.processing || item.canRetry ? _dangerText : _slate;
  return Semantics(
    liveRegion: !compact,
    child: Row(
      children: [
        if (item.processing)
          SizedBox.square(
            dimension: size - 2,
            child: const CircularProgressIndicator(
              strokeWidth: 1.8,
              color: _danger,
            ),
          )
        else
          Icon(
            item.canRetry
                ? CupertinoIcons.exclamationmark_circle
                : CupertinoIcons.clock,
            size: size,
            color: color,
          ),
        SizedBox(width: compact ? 6 : 9),
        Expanded(
          child: Text(
            item.status,
            style: _type(compact ? _navSize : _uiMedium, color: color),
            maxLines: compact ? 1 : null,
            overflow: compact ? TextOverflow.ellipsis : null,
          ),
        ),
      ],
    ),
  );
}

/// Keep the first line for the title and date. A note being
/// transcribed shows a small red dot and 转写中, never a percentage.
List<Widget> _rowLines(Entry e, bool mobile) {
  final source = _entrySource(e);
  final small = _type(mobile ? 14 : _navSize, color: _slate);
  return [
    Row(
      children: [
        Expanded(
          child: Text(
            e.title,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: _type(
              mobile ? _bodySize : _uiMedium,
              weight: FontWeight.w600,
            ),
          ),
        ),
        if (!mobile) ...[
          const SizedBox(width: 8),
          Text(e.timeLabel, style: _type(_uiSmall, color: _slate)),
        ],
      ],
    ),
    const SizedBox(height: 4),
    Row(
      children: [
        if (source.isNotEmpty) ...[
          _platformIcon(source, size: mobile ? 15 : 14),
          const SizedBox(width: 5),
        ],
        if (e.pending && !e.processing)
          Expanded(child: _queueStatus(e, compact: true))
        else ...[
          if (!e.processing || e.author.isNotEmpty)
            Flexible(
              child: Text(
                e.author,
                style: small,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (e.pending && e.processing) ...[
            if (e.author.isNotEmpty) const SizedBox(width: 8),
            Container(
              key: const ValueKey('转写中标记'),
              width: 5.5,
              height: 5.5,
              decoration: const BoxDecoration(
                color: _danger,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text('转写中', style: _type(small.fontSize!, color: _dangerText)),
          ],
        ],
      ],
    ),
  ];
}

enum _DeleteChoice { once, always }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.model});
  final LibraryModel model;
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with WidgetsBindingObserver {
  LibraryModel get model => widget.model;
  final query = TextEditingController();
  final searchFocus = FocusNode();
  final listScroll = ScrollController();
  final _marked = <String>{};
  final _scaffold = GlobalKey<ScaffoldState>();

  // Android intercepts touches at the edge before a Drawer sees them.
  // Accept the left-hand predictive gesture only at the library root.
  bool get _atAndroidHome =>
      mounted &&
      Platform.isAndroid &&
      compact &&
      ModalRoute.isCurrentOf(context) == true &&
      !reading &&
      section == _main.first &&
      _marked.isEmpty &&
      query.text.isEmpty &&
      _scaffold.currentState?.isDrawerOpen == false;

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) =>
      !backEvent.isButtonEvent &&
      backEvent.swipeEdge == SwipeEdge.left &&
      _atAndroidHome;

  @override
  void handleCommitBackGesture() {
    if (_atAndroidHome) _scaffold.currentState?.openDrawer();
  }

  final _previousSections = <String>[];
  final _collapsed = <String>{};
  GlobalKey<_ArticleEditorState> _editor = GlobalKey();
  String? _editorId, _autofocus;
  GlobalKey<_ArticleEditorState> _editorFor(String id) {
    if (_editorId != id) {
      _editorId = id;
      _editor = GlobalKey();
    }
    return _editor;
  }

  Entry? _openTask;
  late final _columns = _Columns.load(model.library);
  String section = _main.first;
  String? selected;
  bool reading = false;
  bool get compact => MediaQuery.sizeOf(context).width < 860;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_considerUpdate);
    model.addListener(_followTask);
    if (model.takeGuideStart()) section = guideFolder;
    _afterLibraryFrame();
  }

  @override
  void didUpdateWidget(LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != model) {
      oldWidget.model.removeListener(_followTask);
      _marked.clear();
      _previousSections.clear();
      _openTask = null;
      section = model.takeGuideStart() ? guideFolder : _main.first;
      selected = null;
      reading = false;
      model.addListener(_followTask);
      _afterLibraryFrame();
    }
  }

  // A capture keeps its own ID until the file has landed. Follow that exact
  // file, even if other captures finish first or several share the same URL.
  void _followTask() {
    final task = _openTask;
    if (task == null || section != '待处理' || (compact && !reading)) return;
    if (selected != null && selected != task.id) return;
    if (model.items.any((e) => e.id == task.id)) return;
    final result = model.items
        .where((e) => !e.pending && e.id == task.documentId)
        .firstOrNull;
    if (result == null) return;
    setState(() {
      _openTask = null;
      section = _main.first;
      selected = result.id;
      query.clear();
    });
    if (listScroll.hasClients) listScroll.jumpTo(0);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_considerUpdate);
    WidgetsBinding.instance.removeObserver(this);
    model.removeListener(_followTask);
    query.dispose();
    searchFocus.dispose();
    listScroll.dispose();
    super.dispose();
  }

  bool _backgrounded = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _backgrounded = true;
    if (state != AppLifecycleState.resumed) return;
    // System overlays briefly set the app inactive. Only a real background
    // transition counts as a new visit to the library.
    if (_backgrounded) model.updates.returnedToForeground();
    _backgrounded = false;
    _considerUpdate();
  }

  // PhoneStartup mounts this screen only after pairing and shortcut setup.
  void _afterLibraryFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) model.updates.mainScreenReady();
    });
  }

  final _pointers = <int>{};
  int _scrolls = 0;
  void _endPointer(PointerEvent event) {
    _pointers.remove(event.pointer);
    _considerUpdate();
  }

  // Wait for any route above the library and for an active edit to finish.
  bool _updateScheduled = false;
  void _considerUpdate() {
    if (!mounted || _updateScheduled || !model.updates.promptPending) return;
    _updateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      if (!mounted ||
          !model.updates.promptPending ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.isCurrentOf(context) != true ||
          (compact && reading) ||
          section == guideFolder ||
          _pointers.isNotEmpty ||
          _scrolls > 0 ||
          searchFocus.hasFocus ||
          query.text.isNotEmpty ||
          _editor.currentState?._picking == true ||
          _editor.currentState?._bodyFocus.hasFocus == true ||
          _editor.currentState?._titleFocus.hasFocus == true ||
          _editor.currentState?._remarkFocus.hasFocus == true ||
          _marked.isNotEmpty ||
          _scaffold.currentState?.isDrawerOpen == true ||
          _editor.currentState?._dirty == true ||
          FocusManager.instance.primaryFocus?.context
                  ?.findAncestorWidgetOfExactType<EditableText>() !=
              null)
        return;
      unawaited(model.updates.showPrompt(context));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> run(Future<void> Function() action, {String? success}) async {
    try {
      await action();
      if (success != null) message(success);
    } catch (error) {
      message(_reason(error));
    }
  }

  void _toggleTree(String path) {
    setState(() {
      if (!_collapsed.remove(path)) _collapsed.add(path);
    });
    model.changed(sync: false);
  }

  void _afterMove() {
    setState(() {
      _marked.clear();
      if (selected != null && !entries.any((e) => e.id == selected)) {
        selected = null;
        reading = false;
      }
    });
  }

  void _toggleSelected(Entry item) {
    if (item.pending || item.builtInGuide) return;
    setState(() {
      if (!_marked.remove(item.id)) _marked.add(item.id);
    });
  }

  Future<_DeleteChoice?> _confirmDelete({
    required String title,
    required String explanation,
    required String action,
    bool allowSkip = false,
  }) {
    var skip = false;
    return showDialog<_DeleteChoice>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: SizedBox(
            width: 390,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(explanation),
                if (allowSkip)
                  CheckboxListTile(
                    title: const Text('不再提示'),
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: skip,
                    onChanged: (v) => update(() => skip = v == true),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _dangerText,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(
                ctx,
                skip ? _DeleteChoice.always : _DeleteChoice.once,
              ),
              child: Text(action),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteEntry(Entry item) async {
    // Save only the editor that belongs to the row being removed. A
    // secondary click can target a different row from the open document.
    final editor = _editorId == item.id ? _editor.currentState : null;
    final target = editor?.flush() ?? item;
    if (editor?._dirty == true) {
      message('还有修改未保存，请先处理编辑区的提示。');
      return;
    }
    final skipKey = item.pending
        ? 'delete.skipPendingPrompt'
        : 'delete.skipDocumentPrompt';
    final library = model.library;
    final choice = library.setting(skipKey) == '1'
        ? _DeleteChoice.once
        : await _confirmDelete(
            title: item.pending ? '删除这条待处理任务？' : '删除这篇文案？',
            explanation: item.pending
                ? '“${target.title}”将从本机待处理列表移除。其他设备已经接收的任务可能仍会完成。'
                : '“${target.title}”将移入文案库旁的回收站，其他设备上已保存的文案会保留。',
            action: item.pending ? '删除任务' : '移入回收站',
            allowSkip: true,
          );
    if (choice == null || !mounted || library != model.library) return;
    await run(() async {
      if (target.pending) {
        library.deletePending(target.id);
      } else {
        library.deleteDocument(target.id, target.revision);
      }
      _afterDelete({target.id});
      if (choice == _DeleteChoice.always) library.setSetting(skipKey, '1');
    });
  }

  Future<void> _deleteMarked() async {
    final library = model.library;
    final editor = _marked.contains(_editorId) ? _editor.currentState : null;
    final saved = editor?.flush();
    if (editor?._dirty == true) {
      message('还有修改未保存，请先处理编辑区的提示。');
      return;
    }
    final targets = {
      for (final item in entries)
        if (!item.pending && _marked.contains(item.id))
          item.id: saved?.id == item.id ? saved!.revision : item.revision,
    };
    if (targets.isEmpty) return;
    final choice = await _confirmDelete(
      title: '删除选中的 ${targets.length} 篇文案？',
      explanation: '选中的文案将移入本机回收站，其他设备上已保存的文案会保留。',
      action: '移入回收站',
    );
    if (choice == null || !mounted || library != model.library) return;
    await run(() async {
      library.deleteDocuments(targets);
      _afterDelete(targets.keys.toSet());
    });
  }

  Future<void> _clearPending() async {
    final library = model.library;
    final ids = {
      for (final item in model.items)
        if (item.pending) item.id,
    };
    if (ids.isEmpty) return;
    final hidden = ids.length - entries.length;
    final scope = hidden > 0 ? '其中 $hidden 条未显示在当前搜索结果中。' : '';
    final choice = await _confirmDelete(
      title: '清空全部 ${ids.length} 条待处理任务？',
      explanation:
          '${scope}清空后，本机将不再处理这批任务，未完成的内容需要重新收藏。'
          '已生成的文案会保留，其他设备已接收的任务仍可能完成。',
      action: '确认清空',
    );
    if (choice == null || !mounted || library != model.library) return;
    await run(() async {
      final removed = library.clearPending(ids);
      _afterDelete(removed);
      if (removed.length < ids.length) {
        message(
          '清除了 ${removed.length} 条，跳过了 ${ids.length - removed.length} 条已完成或已移除的任务。',
        );
      }
    });
  }

  void _afterDelete(Set<String> removed) {
    setState(() {
      _marked.removeAll(removed);
      if (removed.contains(_openTask?.id)) _openTask = null;
      if (removed.contains(selected)) {
        selected = null;
        reading = false;
        _autofocus = null;
      }
    });
    model.changed(sync: false);
  }

  Future<void> compose({bool link = false}) async {
    _editor.currentState?.flush();
    String? id;
    if (link) {
      id = await showDialog<String>(
        context: context,
        builder: (_) => _Composer(model),
      );
    } else {
      try {
        final dest =
            section != guideFolder &&
                model.library.folderPaths.contains(section)
            ? section
            : '';
        id = model.library.create('未命名', '', folder: dest);
        _autofocus = id;
        model.changed();
      } catch (e) {
        message(_reason(e));
        return;
      }
    }
    if (id == null || !mounted) return;
    final item = model.items.where((e) => e.id == id).firstOrNull;
    setState(() {
      _marked.clear();
      selected = id;
      _openTask = item?.pending == true ? item : null;
      section = item?.pending == true
          ? '待处理'
          : section != guideFolder &&
                model.library.folderPaths.contains(section)
          ? section
          : '全部文案';
      query.clear();
      reading = item != null && !item.pending;
    });
    if (listScroll.hasClients) listScroll.jumpTo(0);
    if (link) message('已保存链接，可在“待处理”查看进度');
  }

  Widget _status(Entry item) {
    final lib = model.library;
    final rows = <Widget>[];
    if (item.folder == '冲突备份') return const SizedBox.shrink();
    for (final kind in ['digest', 'visual']) {
      final state = lib.analysis(item.id, kind);
      final visual = kind == 'visual';
      final incomplete =
          !visual &&
          item.url.isNotEmpty &&
          (!item.markdown.contains(_heading('summary')) ||
              !item.markdown.contains(_heading('outline')) ||
              item.markdown.contains('> 根据原文摘录。'));
      if (state == null && !incomplete) continue;
      final text = switch (state?['phase']) {
        'queued' => visual ? '画面已排队，等待电脑处理' : '等待电脑整理概要和大纲',
        'running' => visual ? '电脑正在读取画面' : '电脑正在整理概要和大纲',
        'retry' => state?['error'] as String,
        _ => incomplete ? '还没有完整的概要和大纲' : '',
      };
      if (text.isEmpty) continue;
      rows.add(
        Row(
          children: [
            Expanded(
              child: Text(text, style: _type(_navSize, color: _slate)),
            ),
            if (state?['phase'] == 'retry' ||
                state == null ||
                state['phase'] == 'ready')
              TextButton(
                onPressed: () => _generate(item, kind),
                child: Text(state == null ? '生成' : '重试'),
              ),
          ],
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
  }

  Future<void> _generate(Entry item, String kind) async {
    final fresh = _editor.currentState?.flush() ?? item;
    final visual = kind == 'visual';
    final target = visual
        ? NoteFormat.name('visual')
        : '${NoteFormat.name('summary')}和${NoteFormat.name('outline')}';
    final replaced = visual
        ? fresh.markdown.contains(_heading('visual'))
        : RegExp(
            '^## (?:${[NoteFormat.pattern(NoteFormat.digest), ...NoteFormat.retiredDigest.map(RegExp.escape)].join('|')})\\s*\$',
            multiLine: true,
          ).hasMatch(fresh.markdown);
    if (replaced &&
        !await _ask(
          '重新生成$target？',
          '生成成功后将替换已有的$target，包括你对这部分的修改。其余正文保持不变。',
          '重新生成',
        ))
      return;
    await run(() async {
      model.request([fresh.id], kind);
      message(model.library.desktop ? '已安排电脑整理$target' : '已加入队列，将在同步后由电脑整理');
    });
  }

  Widget _more(Entry item, GlobalKey<_ArticleEditorState> editor) {
    final marked = model.library.isVisual(item.id);
    final linked =
        item.url.isNotEmpty && !item.pending && item.folder != '冲突备份';
    return PopupMenuButton<String>(
      tooltip: '更多操作',
      position: PopupMenuPosition.under,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(_toolHeight),
        minimumSize: const Size.square(_toolHeight),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: const Icon(CupertinoIcons.ellipsis, size: 24, color: _slate),
      onSelected: (choice) {
        switch (choice) {
          case 'image':
            editor.currentState?.insertImage();
          case 'undo':
            editor.currentState?.undo();
          case 'redo':
            editor.currentState?.redo();
          case 'move':
            _move([item.id]);
          case 'digest':
            _generate(item, 'digest');
          case 'visual':
            _generate(item, 'visual');
          case 'unmark':
            model.library.unmarkVisual(item.id);
            model.changed();
            _afterMove();
          case 'copySource':
            run(
              () => Clipboard.setData(ClipboardData(text: item.url)),
              success: '已复制原链接',
            );
          case 'copyMd':
            final fresh = editor.currentState?.flush() ?? item;
            run(
              () => Clipboard.setData(ClipboardData(text: fresh.markdown)),
              success: '已复制完整 Markdown',
            );
          case 'file':
            run(() => model.showFile(item));
          case 'refresh':
            model.refresh();
          case 'delete':
            _deleteEntry(item);
        }
      },
      itemBuilder: (_) => [
        if (!item.pending) ...[
          _option('image', '插入图片', CupertinoIcons.photo),
          _option('move', '移动到文件夹', CupertinoIcons.folder),
          if (linked) ...[
            _option(
              'visual',
              marked ? '重新读取画面' : '加入$_visualFolder',
              CupertinoIcons.film,
            ),
            if (marked)
              _option(
                'unmark',
                '移出$_visualFolder',
                CupertinoIcons.minus_circle,
              ),
            _option('digest', '重新生成概要和大纲', CupertinoIcons.text_alignleft),
          ],
          const PopupMenuDivider(),
          _option('undo', '撤销', CupertinoIcons.arrow_uturn_left),
          _option('redo', '重做', CupertinoIcons.arrow_uturn_right),
          const PopupMenuDivider(),
          _option('copyMd', '复制完整 Markdown', CupertinoIcons.doc_on_doc),
        ],
        if (item.url.isNotEmpty)
          _option('copySource', '复制原链接', CupertinoIcons.link),
        if (model.library.desktop && !item.pending)
          _option('file', '显示所在文件夹', CupertinoIcons.folder),
        _option('refresh', '刷新文案库', CupertinoIcons.refresh),
        const PopupMenuDivider(),
        _deleteOption(item),
      ],
    );
  }

  void _listBack() {
    if (_marked.isNotEmpty) {
      setState(_marked.clear);
    } else if (query.text.isNotEmpty) {
      searchFocus.unfocus();
      setState(query.clear);
    } else {
      filter(
        _previousSections.isEmpty
            ? _main.first
            : _previousSections.removeLast(),
        returning: true,
      );
    }
  }

  void filter(String value, {bool returning = false}) {
    if (!returning && compact && value != section) {
      if (value == _main.first) {
        _previousSections.clear();
      } else {
        _previousSections.add(section);
      }
    }
    _editor.currentState?.flush();
    _marked.clear();
    _autofocus = null;
    searchFocus.unfocus();
    if (value == _main.first && _columns.listHidden) {
      _columns.listHidden = false;
      _columns.save(model.library);
    }
    setState(() {
      // A link or setting saved by an older version may use the old name.
      section = NoteFormat.folderLegacy('visual').contains(value)
          ? _visualFolder
          : value;
      selected = null;
      _openTask = null;
      query.clear();
      reading = false;
    });
    if (listScroll.hasClients) listScroll.jumpTo(0);
  }

  List<Entry> get entries {
    final words = query.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final candidates = section == guideFolder
        ? guideEntries(model.items)
        : model.items;
    final rows = candidates.where((e) {
      if (section == _main.first && isGuideCopy(e)) return false;
      if (section == '待处理') {
        if (!e.pending) return false;
      } else if (e.pending ||
          (section == '最近收藏' && !e.favorite) ||
          (section == _visualFolder && !model.library.isVisual(e.id)) ||
          (_sourceOf(section) != null &&
              _entrySource(e) != _sourceOf(section)) ||
          (!_main.contains(section) &&
              section != _visualFolder &&
              _sourceOf(section) == null &&
              e.folder != section &&
              !e.folder.startsWith('$section/'))) {
        return false;
      }
      if (words.first.isEmpty) return true;
      final text = [
        e.title,
        e.author,
        e.platform,
        e.note,
        e.body,
        e.url,
        if (words.first.isNotEmpty) e.markdown,
      ].join('\n').toLowerCase();
      return words.every(text.contains);
    }).toList();
    return rows;
  }

  void select(Entry item) {
    if (_marked.isNotEmpty) {
      _toggleSelected(item);
      return;
    }
    _autofocus = null;
    _editor.currentState?.flush();
    searchFocus.unfocus();
    setState(() {
      selected = item.id;
      _openTask = item.pending ? item : null;
      reading = true;
    });
  }

  void _returnToList() {
    _editor.currentState?.flush();
    setState(() {
      reading = false;
      _autofocus = null;
    });
  }

  void focusSearch() {
    if (compact && reading) _returnToList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      searchFocus.requestFocus();
      query.selection = TextSelection(
        baseOffset: 0,
        extentOffset: query.text.length,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final mobile = compact;
    final body = CallbackShortcuts(
      bindings: {
        for (final key in [LogicalKeyboardKey.keyF, LogicalKeyboardKey.keyN])
          for (final meta in [true, false])
            SingleActivator(key, meta: meta, control: !meta):
                key == LogicalKeyboardKey.keyF ? focusSearch : () => compose(),
      },
      child: ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          if (model.updates.promptPending &&
              ModalRoute.isCurrentOf(context) == true) {
            _considerUpdate();
          }
          if (!_main.contains(section) &&
              section != _visualFolder &&
              !Library.sources.contains(_sourceOf(section)) &&
              !_folders.contains(section))
            section = _main.first;
          final rows = entries;
          if (_marked.isNotEmpty) {
            _marked.retainAll(
              model.items.where((e) => !e.pending).map((e) => e.id),
            );
          }
          final listBack =
              mobile &&
              (_marked.isNotEmpty ||
                  query.text.isNotEmpty ||
                  section != _main.first);
          final found = rows.indexWhere(
            (e) => e.id == (selected ?? _openTask?.id),
          );
          final i = found < 0 ? 0 : found;
          final item = rows.isEmpty ? null : rows[i];
          final pending = model.items.where((e) => e.pending).length;
          final showDetail = mobile && reading && item != null;
          if (item != null && (!mobile || showDetail)) selected = item.id;
          _openTask = (!mobile || showDetail) && item?.pending == true
              ? item
              : null;
          if (mobile && !showDetail) _editorId = null;
          final page = mobile && !showDetail
              ? const SizedBox.shrink()
              : reader(rows, i, item, mobile);
          return PopScope(
            canPop: !showDetail && !listBack && !(mobile && Platform.isAndroid),
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (_scaffold.currentState?.isDrawerOpen == true) {
                _scaffold.currentState?.closeDrawer();
              } else if (showDetail) {
                _returnToList();
              } else if (listBack) {
                _listBack();
              } else if (mobile && Platform.isAndroid) {
                // Keep hardware Back and the right edge available to leave.
                unawaited(SystemNavigator.pop());
              }
            },
            child: Scaffold(
              key: _scaffold,
              onDrawerChanged: (open) {
                if (!open) _considerUpdate();
              },
              drawer: mobile && !showDetail ? _phoneDrawer() : null,
              drawerEnableOpenDragGesture: !listBack && !showDetail,
              drawerScrimColor: const Color(0x30000000),
              backgroundColor: _paper,
              body: ColoredBox(
                color: mobile ? _paper : const Color(0xffeff0f2),
                child: SafeArea(
                  child: ColoredBox(
                    color: _paper,
                    child: mobile
                        ? _PhonePages(
                            detail: showDetail ? page : null,
                            onBack: _returnToList,
                            list: LeadingEdgeBack(
                              enabled: () => listBack,
                              back: _listBack,
                              child: Column(
                                children: [
                                  Expanded(child: list(rows, item, true)),
                                  Container(
                                    decoration: const BoxDecoration(
                                      border: Border(
                                        top: BorderSide(color: _line),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: tab(
                                            CupertinoIcons.doc_text_fill,
                                            '文案库',
                                            _accentText,
                                            () => filter(_main.first),
                                          ),
                                        ),
                                        Expanded(
                                          child: tab(
                                            CupertinoIcons.gear,
                                            '设置',
                                            _slate,
                                            () => model.settings(context),
                                            dot: model.updates.offer != null,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              void save() => _columns.save(model.library);
                              final listEdge =
                                  _columns.side +
                                  (_columns.listHidden ? 0 : _columns.list);
                              final maxLeft = (constraints.maxWidth -
                                      _handleHitWidth)
                                  .clamp(0.0, double.infinity);
                              return Stack(
                                children: [
                                  Row(
                                    children: [
                                      SizedBox(
                                        key: const ValueKey('侧栏'),
                                        width: _columns.side,
                                        child: _columns.rail
                                            ? rail(pending)
                                            : side(pending),
                                      ),
                                      if (!_columns.listHidden)
                                        SizedBox(
                                          key: const ValueKey('文案列表'),
                                          width: _columns.list,
                                          child: list(rows, item, false),
                                        ),
                                      Expanded(child: page),
                                    ],
                                  ),
                                  Positioned(
                                    left: (_columns.side - _handleHitWidth / 2)
                                        .clamp(0.0, maxLeft),
                                    top: 0,
                                    bottom: 0,
                                    child: _ColumnHandle(
                                      key: const ValueKey('侧栏分隔线'),
                                      onStart: _columns.startSide,
                                      onDrag: (dx) => setState(
                                        () => _columns.dragSide(dx),
                                      ),
                                      onEnd: save,
                                    ),
                                  ),
                                  Positioned(
                                    left: (listEdge - _handleHitWidth / 2)
                                        .clamp(0.0, maxLeft),
                                    top: 0,
                                    bottom: 0,
                                    child: _ColumnHandle(
                                      key: const ValueKey('列表分隔线'),
                                      onStart: _columns.startList,
                                      onDrag: (dx) => setState(
                                        () => _columns.dragList(dx),
                                      ),
                                      onEnd: save,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    return Listener(
      onPointerDown: (event) => _pointers.add(event.pointer),
      onPointerCancel: _endPointer,
      onPointerUp: _endPointer,
      child: NotificationListener<ScrollNotification>(
        onNotification: (event) {
          if (event is ScrollStartNotification) _scrolls++;
          if (event is ScrollEndNotification) {
            if (_scrolls > 0) _scrolls--;
            _considerUpdate();
          }
          return false;
        },
        child: body,
      ),
    );
  }

  Widget tab(
    IconData icon,
    String text,
    Color color,
    VoidCallback onTap, {
    bool dot = false,
  }) => Semantics(
    label: dot ? '$text，有新版本' : null,
    excludeSemantics: dot,
    button: dot,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Badge(
              isLabelVisible: dot,
              smallSize: 7,
              child: Icon(icon, size: 25, color: color),
            ),
            const SizedBox(height: 3),
            Text(
              text,
              style: _type(13, color: color, weight: FontWeight.w500),
            ),
          ],
        ),
      ),
    ),
  );

  Widget brand(double size) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [Text('灵感库', style: _type(_uiLarge, weight: FontWeight.w700))],
  );

  Widget side(int pending) {
    return Material(
      color: const Color(0xffeff0f2),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, _desktopTop, 12, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 11, bottom: 21),
              child: SizedBox(
                height: _toolHeight,
                child: FittedBox(fit: BoxFit.scaleDown, child: brand(38)),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (var i = 0; i < _main.length; i++)
                    nav(_main[i], _icons[i], badge: i == 2 ? pending : 0),
                  _folderList(),
                ],
              ),
            ),
            if (model.updates.offer != null)
              TextButton(
                onPressed: () => model.settings(context),
                child: Text('有新版本 ${model.updates.offer!.version}'),
              ),
            if (model.library.desktop)
              ListenableBuilder(
                listenable: model.iphone,
                builder: (context, _) {
                  final phone = model.iphone;
                  if (!phone.attention || phone.busy) {
                    return const SizedBox.shrink();
                  }
                  return TextButton(
                    onPressed: () => model.settings(context),
                    style: TextButton.styleFrom(foregroundColor: _dangerText),
                    child: Text(
                      phone.paused
                          ? 'iPhone 续签已暂停'
                          : phone.canRevalidate
                          ? 'iPhone 验证服务暂不可用'
                          : '请连接 iPhone 续签',
                      style: const TextStyle(fontSize: 12),
                    ),
                  );
                },
              ),
            // The sync status is plain text; only the gear opens settings.
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 0, 4),
              child: Row(
                children: [
                  Icon(
                    Icons.circle,
                    size: 8,
                    color: model.connected
                        ? const Color(0xff42b654)
                        : const Color(0xff9ca0a9),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      model.deviceStatus,
                      key: const ValueKey('同步状态'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      // Status, not navigation: the section-title size keeps
                      // the longest status whole at the default width.
                      style: _type(12, color: _slate),
                    ),
                  ),
                  Badge(
                    isLabelVisible: model.updates.offer != null,
                    smallSize: 7,
                    offset: const Offset(-6, 6),
                    child: _button(
                      CupertinoIcons.gear,
                      '设置',
                      () => model.settings(context),
                      size: 18,
                      tool: true,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget nav(String label, IconData icon, {int badge = 0}) {
    final active = label == section;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: active ? InboxColors.selectedNavigation : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => filter(label),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 17, color: active ? _accent : _slate),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _type(
                      _navSize,
                      weight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (badge > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 1,
                    ),
                    margin: const EdgeInsets.only(left: 13),
                    decoration: BoxDecoration(
                      color: active
                          ? Colors.white
                          : InboxColors.alertBackground,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$badge',
                      style: _type(
                        _uiSmall,
                        color: _dangerText,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget search() {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderSide: BorderSide(color: color),
      borderRadius: BorderRadius.circular(9),
    );
    return TextField(
      controller: query,
      focusNode: searchFocus,
      style: _type(compact ? _bodySize : _navSize),
      onChanged: (_) {
        setState(() {
          selected = null;
          _openTask = null;
        });
        if (listScroll.hasClients) listScroll.jumpTo(0);
      },
      onSubmitted: (_) {
        if (entries.isNotEmpty) select(entries.first);
      },
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        filled: true,
        fillColor: const Color(0xfff5f5f6),
        hintText: '搜索文案',
        hintStyle: _type(compact ? _bodySize : _navSize, color: _slate),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          vertical: 10,
          horizontal: 10,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 36,
          minHeight: 34,
        ),
        prefixIcon: const Icon(CupertinoIcons.search, color: _slate, size: 17),
        suffixIcon: query.text.isEmpty
            ? null
            : _button(CupertinoIcons.xmark_circle_fill, '清除搜索', () {
                setState(() => query.clear());
                searchFocus.requestFocus();
              }, size: 17),
        enabledBorder: border(const Color(0xffd9dbde)),
        focusedBorder: border(_accent),
      ),
    );
  }

  Widget addMenu(bool mobile) => PopupMenuButton<String>(
    tooltip: '添加',
    position: PopupMenuPosition.under,
    icon: Icon(
      mobile ? CupertinoIcons.plus : CupertinoIcons.square_pencil,
      color: mobile ? _ink : _slate,
      size: mobile ? 23 : 19,
    ),
    onSelected: (choice) {
      if (choice == 'browser') {
        model.settings(context, browserSetup: true);
        return;
      }
      if (choice == 'folder') {
        _manage('', 'new');
        return;
      }
      if (choice == 'select') {
        final first = entries.where((e) => !e.builtInGuide).firstOrNull;
        if (first != null) _toggleSelected(first);
        return;
      }
      compose(link: choice == 'link');
    },
    itemBuilder: (_) => [
      _option('link', '收藏链接', CupertinoIcons.link),
      if (!mobile && model.library.desktop)
        _option('browser', '导入历史收藏', CupertinoIcons.tray_arrow_down),
      _option('new', '新建文案', CupertinoIcons.square_pencil),
      _option('folder', '新建文件夹', CupertinoIcons.folder_badge_plus),
      if (section != '待处理' && entries.any((e) => !e.builtInGuide))
        _option('select', '多选', CupertinoIcons.checkmark_circle),
    ],
  );

  Widget list(List<Entry> rows, Entry? current, bool mobile) {
    final pendingCount = model.items.where((item) => item.pending).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            mobile ? 20 : 21,
            mobile ? 16 : _desktopTop,
            12,
            mobile ? 16 : 10,
          ),
          child: Row(
            children: [
              if (mobile)
                Expanded(
                  child: Tooltip(
                    message: '打开侧栏',
                    child: InkWell(
                      onTap: () => _scaffold.currentState?.openDrawer(),
                      child: Row(
                        children: [
                          const Icon(
                            CupertinoIcons.sidebar_left,
                            size: 22,
                            color: _slate,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              section == _main.first
                                  ? '灵感库'
                                  : _sectionName(section),
                              style: _type(_uiLarge, weight: FontWeight.w700),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                Expanded(
                  child: Tooltip(
                    message: _sourceOf(section) ?? section,
                    child: Text(
                      _sectionName(section),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _type(_uiLarge, weight: FontWeight.w700),
                    ),
                  ),
                ),
              if (mobile && section != '待处理' && pendingCount > 0)
                TextButton(
                  key: const ValueKey('mobilePendingShortcut'),
                  onPressed: () => filter('待处理'),
                  style: TextButton.styleFrom(
                    foregroundColor: _dangerText,
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text('待处理 $pendingCount'),
                ),
              if (section == '待处理' && pendingCount > 0)
                Tooltip(
                  message: '清空全部待处理任务',
                  child: TextButton(
                    onPressed: _clearPending,
                    style: TextButton.styleFrom(
                      foregroundColor: _dangerText,
                      minimumSize: Size(44, mobile ? 44 : _toolHeight),
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('清空'),
                  ),
                ),
              SizedBox(
                height: mobile ? null : _toolHeight,
                child: addMenu(mobile),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: mobile ? 20 : 16),
          child: search(),
        ),
        if (section == _visualFolder)
          Padding(
            padding: EdgeInsets.fromLTRB(
              mobile ? 20 : 18,
              12,
              mobile ? 20 : 16,
              4,
            ),
            child: Text(
              _visualIntro,
              style: _type(_uiSmall + 1, color: _slate, height: 1.55),
            ),
          ),
        if (_marked.isNotEmpty &&
            rows.where((e) => _marked.contains(e.id)).length < _marked.length)
          const Text('只处理当前列表中勾选的文案'),
        if (_marked.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => setState(() => _marked.clear()),
                  child: Text(
                    '取消 (${rows.where((e) => _marked.contains(e.id)).length})',
                  ),
                ),
                TextButton(
                  onPressed: () => setState(
                    () => _marked.addAll(
                      rows.where((e) => !e.builtInGuide).map((e) => e.id),
                    ),
                  ),
                  child: const Text('全选'),
                ),
                TextButton(
                  onPressed: rows.any((e) => _marked.contains(e.id))
                      ? () => _move(
                          rows
                              .where((e) => _marked.contains(e.id))
                              .map((e) => e.id)
                              .toList(),
                        )
                      : null,
                  child: const Text('移动'),
                ),
                TextButton(
                  onPressed: rows.any((e) => _marked.contains(e.id))
                      ? _deleteMarked
                      : null,
                  style: TextButton.styleFrom(
                    foregroundColor: _dangerText,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(48, 44),
                  ),
                  child: const Text('删除'),
                ),
              ],
            ),
          ),
        SizedBox(height: mobile ? 14 : 11),
        Expanded(
          child: rows.isEmpty
              ? empty()
              : ListView.builder(
                  controller: listScroll,
                  padding: EdgeInsets.symmetric(horizontal: mobile ? 12 : 8),
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final e = rows[i];
                    final chosen = _marked.isNotEmpty
                        ? _marked.contains(e.id)
                        : !mobile && current?.id == e.id;
                    final heading =
                        mobile &&
                        section != guideFolder &&
                        (i == 0 || rows[i - 1].timeLabel != e.timeLabel);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (heading)
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              13,
                              i == 0 ? 5 : 16,
                              8,
                              9,
                            ),
                            child: Text(
                              e.timeLabel,
                              style: _type(
                                _uiMedium,
                                color: _slate,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                        _rowActions(
                          e,
                          mobile,
                          Material(
                            color: chosen ? _selection : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                            child: InkWell(
                              onTap: () => select(e),
                              onLongPress: e.pending || e.builtInGuide || mobile
                                  ? null
                                  : () => _toggleSelected(e),
                              borderRadius: BorderRadius.circular(9),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: mobile ? 12 : 11,
                                ),
                                child: Row(
                                  children: [
                                    if (_marked.isNotEmpty && !e.builtInGuide)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 8,
                                        ),
                                        child: Icon(
                                          chosen
                                              ? CupertinoIcons
                                                    .checkmark_circle_fill
                                              : CupertinoIcons.circle,
                                          color: chosen ? _accent : _slate,
                                          size: 17,
                                        ),
                                      ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [..._rowLines(e, mobile)],
                                      ),
                                    ),
                                    if (mobile)
                                      const Icon(
                                        CupertinoIcons.chevron_forward,
                                        size: 17,
                                        color: _slate,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (!chosen)
                          const Divider(
                            height: 1,
                            indent: 14,
                            endIndent: 10,
                            color: _line,
                          ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  bool get isNewLibrary =>
      query.text.isEmpty &&
      section == _main.first &&
      model.items.every(isGuideCopy);

  Widget welcome() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(25),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            'assets/icon.png',
            width: 90,
            height: 90,
            filterQuality: FilterQuality.high,
          ),
          const SizedBox(height: 18),
          Text('灵感库', style: _type(_uiLarge, weight: FontWeight.w700)),
          const SizedBox(height: 11),
          Text(
            '从一条视频链接开始，或写下自己的文案。',
            textAlign: TextAlign.center,
            style: _type(compact ? _uiMedium : _navSize, color: _slate),
          ),
          const SizedBox(height: 25),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.icon(
                onPressed: () => compose(link: true),
                icon: const Icon(CupertinoIcons.link, size: 18),
                label: const Text('收藏链接'),
              ),
              OutlinedButton.icon(
                onPressed: () => compose(),
                icon: const Icon(CupertinoIcons.square_pencil, size: 18),
                label: const Text('新建文案'),
              ),
            ],
          ),
          const SizedBox(height: 13),
          TextButton(
            onPressed: () => run(() async {
              if (!model.library.hasSetting('guide.v2')) {
                model.installGuide(restore: true);
              }
              if (mounted) filter(guideFolder);
            }),
            child: Text(
              model.library.hasSetting('guide.v2') ? '打开使用指南' : '恢复使用指南',
              style: _type(14, color: _slate),
            ),
          ),
        ],
      ),
    ),
  );

  Widget empty() => isNewLibrary && compact
      ? welcome()
      : Center(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    query.text.isNotEmpty
                        ? CupertinoIcons.search
                        : CupertinoIcons.doc_text,
                    size: 32,
                    color: const Color(0xff878b94),
                  ),
                  const SizedBox(height: 13),
                  Text(
                    query.text.isNotEmpty
                        ? '没有找到相关文案'
                        : switch (section) {
                            '待处理' => '没有待处理的文案',
                            '最近收藏' => '给喜欢的文案加星后，就能在这里找到它。',
                            _ => '这里还没有文案',
                          },
                    textAlign: TextAlign.center,
                    style: _type(compact ? _uiMedium : _navSize, color: _slate),
                  ),
                  if (query.text.isEmpty && section == '全部文案' && !isNewLibrary)
                    TextButton(
                      onPressed: () => compose(link: true),
                      child: const Text('收藏第一条链接'),
                    ),
                ],
              ),
            ),
          ),
        );

  Widget reader(List<Entry> rows, int index, Entry? item, bool mobile) {
    if (item == null) {
      if (isNewLibrary) return welcome();
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/icon.png', width: 56, height: 56),
            const SizedBox(height: 15),
            Text('灵感库', style: _type(_uiLarge, weight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              '打开文案后，可以在这里阅读和复制。',
              style: _type(compact ? _uiMedium : _navSize, color: _slate),
            ),
          ],
        ),
      );
    }
    final editor = _editorFor(item.id);
    Future<void> copy() => run(() async {
      final text = (editor.currentState?.flush() ?? item).body;
      if (text.trim().isEmpty) throw StateError('还没有可复制的文字');
      await Clipboard.setData(ClipboardData(text: text));
    }, success: '已复制纯文案');
    void move(int next) {
      select(rows[next]);
      if (listScroll.hasClients) {
        final y = next * 89.0;
        final position = listScroll.position;
        if (y < position.pixels ||
            y + 90 > position.pixels + position.viewportDimension) {
          listScroll.animateTo(
            (y - 60).clamp(0.0, position.maxScrollExtent),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          );
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            mobile ? 6 : 19,
            mobile ? 6 : _desktopTop,
            mobile ? 10 : 22,
            mobile ? 6 : 10,
          ),
          child: Row(
            children: [
              if (mobile)
                _button(
                  CupertinoIcons.chevron_back,
                  '返回文案库',
                  _returnToList,
                  color: _accent,
                  tool: true,
                )
              else ...[
                _button(
                  CupertinoIcons.chevron_back,
                  '上一篇',
                  index == 0 ? null : () => move(index - 1),
                  tool: true,
                ),
                _button(
                  CupertinoIcons.chevron_forward,
                  '下一篇',
                  index + 1 >= rows.length ? null : () => move(index + 1),
                  tool: true,
                ),
              ],
              // Left: previous, next, favorite, more. Right: copy only.
              if (!item.pending && !item.builtInGuide)
                _button(
                  item.favorite
                      ? CupertinoIcons.star_fill
                      : CupertinoIcons.star,
                  item.favorite ? '取消收藏' : '加入收藏',
                  () => model.toggleFavorite(item),
                  color: item.favorite ? _accent : _slate,
                  tool: true,
                ),
              if (!item.builtInGuide) _more(item, editor),
              const Spacer(),
              if (!item.pending) ...[
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.standard,
                    minimumSize: const Size(0, _toolHeight),
                    fixedSize: const Size.fromHeight(_toolHeight),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  onPressed: copy,
                  icon: const Icon(CupertinoIcons.doc_on_doc, size: 17),
                  label: Text(
                    '复制文案',
                    style: _type(
                      mobile ? _uiMedium : _navSize,
                      color: Colors.white,
                      weight: FontWeight.w500,
                      height: 1.2,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Divider(
          height: 1,
          color: _line,
          indent: mobile ? 0 : 26,
          endIndent: mobile ? 0 : 23,
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final gutter = mobile
                  ? 22.0
                  : (bounds.maxWidth * .064).clamp(24, 55).toDouble();
              return SingleChildScrollView(
                key: ValueKey(item.id),
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  mobile ? 25 : 40,
                  gutter,
                  68,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (item.builtInGuide) ...[
                          SelectableText(
                            item.title,
                            style: _type(_titleSize, weight: FontWeight.w700),
                          ),
                          const SizedBox(height: 12),
                          Text('内置指南 · 只读', style: _type(13, color: _slate)),
                          const SizedBox(height: 20),
                          SelectableText(
                            item.body,
                            style: _type(16, height: 1.55),
                          ),
                        ] else if (!item.pending)
                          _ArticleEditor(
                            key: editor,
                            model: model,
                            item: item,
                            mobile: mobile,
                            message: message,
                            status: _status(item),
                            autofocus: _autofocus == item.id,
                          )
                        else ...[
                          SelectableText(
                            item.title,
                            style: _type(
                              _titleSize,
                              height: 1.3,
                              weight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 13),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 22,
                            runSpacing: 6,
                            children: [
                              if (_origin(item).isNotEmpty)
                                Text(
                                  _origin(item),
                                  style: _type(
                                    mobile ? 14 : _navSize,
                                    color: _slate,
                                  ),
                                ),
                              if (item.url.isNotEmpty)
                                InkWell(
                                  onTap: () =>
                                      run(() => model.openSource(item)),
                                  borderRadius: BorderRadius.circular(5),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '原视频',
                                          style: _type(
                                            mobile ? 14 : _navSize,
                                            color: _slate,
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        Icon(
                                          CupertinoIcons.arrow_up_right,
                                          size: mobile ? 14 : _navSize,
                                          color: _slate,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (item.pending && item.note.isNotEmpty) ...[
                            SizedBox(height: mobile ? 16 : 19),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xffeff6ff),
                                borderRadius: BorderRadius.circular(9),
                                border: const Border(
                                  left: BorderSide(width: 3, color: _accent),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 11,
                                  horizontal: 18,
                                ),
                                child: SelectableText.rich(
                                  TextSpan(
                                    style: _type(
                                      mobile ? _uiMedium : 14,
                                      color: _ink,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: '我的备注    ',
                                        style: _type(
                                          mobile ? _uiMedium : 14,
                                          color: _accentText,
                                          weight: FontWeight.w600,
                                        ),
                                      ),
                                      TextSpan(text: item.note),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          SizedBox(height: mobile ? 20 : 23),
                          if (item.pending) ...[
                            _queueStatus(item),
                            const SizedBox(height: 16),
                            SelectableText(
                              item.url,
                              style: _type(15, color: _slate),
                            ),
                            if (item.canRetry && !item.processing) ...[
                              const SizedBox(height: 24),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: OutlinedButton.icon(
                                  onPressed: () => run(() => model.retry(item)),
                                  icon: const Icon(
                                    CupertinoIcons.refresh,
                                    size: 18,
                                  ),
                                  label: const Text('重试'),
                                ),
                              ),
                            ],
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

String _reason(Object error) {
  if (error is PlatformException && error.message != null)
    return error.message!;
  if (error is FormatException) return error.message;
  if (error is StateError) return error.message;
  return error.toString().replaceFirst(RegExp(r'^Exception: '), '');
}

PopupMenuItem<String> _deleteOption(Entry item) => _option(
  'delete',
  item.pending ? '删除任务' : '删除文案',
  CupertinoIcons.trash,
  destructive: true,
);

PopupMenuItem<String> _option(
  String value,
  String title,
  IconData icon, {
  bool destructive = false,
}) => PopupMenuItem(
  value: value,
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 19, color: destructive ? _dangerText : _slate),
      const SizedBox(width: 12),
      Flexible(
        child: Text(
          title,
          style: _type(16, color: destructive ? _dangerText : _ink),
        ),
      ),
    ],
  ),
);

class _Composer extends StatefulWidget {
  final LibraryModel model;
  const _Composer(this.model);
  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  String text = '', note = '';
  String? error;
  bool busy = false;
  Future<void> submit() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final id = await widget.model.capture(text, note.trim());
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = _reason(e);
        });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('收藏链接'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              onChanged: (v) => text = v,
              decoration: const InputDecoration(
                labelText: '分享链接',
                hintText: '粘贴抖音、小红书、哔哩哔哩或公众号的分享内容',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              minLines: 1,
              maxLines: 4,
              onChanged: (v) => note = v,
              decoration: const InputDecoration(
                labelText: '我的备注（选填）',
                hintText: '例如，我喜欢开头的构图',
              ),
            ),
            if (error != null)
              Text(error!, style: const TextStyle(color: _dangerText)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: busy ? null : submit, child: const Text('收藏')),
    ],
  );
}
