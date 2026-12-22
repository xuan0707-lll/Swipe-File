part of 'screens.dart';

class _ArticleEditor extends StatefulWidget {
  const _ArticleEditor({
    super.key,
    required this.model,
    required this.item,
    required this.mobile,
    required this.message,
    this.status,
    this.autofocus = false,
  });

  final LibraryModel model;
  final Entry item;
  final bool mobile, autofocus;
  final ValueChanged<String> message;
  final Widget? status;

  @override
  State<_ArticleEditor> createState() => _ArticleEditorState();
}

// On desktop the system can send either a keyboard event or the native
// 'paste:' selector. Intercept the PasteTextIntent in just the body field.
// The platform reads the image only in response to the user's paste gesture.
class _PasteImageAction extends Action<PasteTextIntent> {
  final Future<bool> Function() pasteImage;
  _PasteImageAction(this.pasteImage);

  @override
  Object? invoke(PasteTextIntent intent) {
    final fallback = callingAction;
    return pasteImage().then((handled) {
      if (!handled && fallback != null && fallback.isActionEnabled) {
        fallback.invoke(intent);
      }
    });
  }
}

class _ArticleEditorState extends State<_ArticleEditor>
    with WidgetsBindingObserver {
  static const _images = MethodChannel('inspiration.editor');
  static _ArticleEditorState? _dropOwner;
  final _titleFocus = FocusNode(),
      _remarkFocus = FocusNode(),
      _bodyFocus = FocusNode();
  final _titleUndo = UndoHistoryController(),
      _remarkUndo = UndoHistoryController(),
      _bodyUndo = UndoHistoryController();
  final _bodyKey = GlobalKey();
  late UndoHistoryController _history = _bodyUndo;
  late Entry _saved = widget.item;
  late _NoteText _base = _NoteText.from(_saved);
  late final _title = TextEditingController(text: _base.title);
  late final _remark = TextEditingController(text: _base.remark);
  late final _body = _MarkdownController(widget.model, _base.body);
  Timer? _debounce;
  String? _error;
  bool _dirty = false, _conflict = false, _leaving = false, _picking = false;
  bool _titleOpen = false;
  bool get _desktop => widget.model.library.desktop;

  // Conflict drafts live outside the synced library. Never replace the user's
  // other copy until we can merge safely or they explicitly choose a version.
  File get _draft =>
      File('${widget.model.library.root.path}/.draft-${_saved.id}.json');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _titleFocus.addListener(_focused);
    // The fold toggle and two-line limit depend on whether the title is edited.
    _titleFocus.addListener(_report);
    _remarkFocus.addListener(_focused);
    _bodyFocus.addListener(_focused);
    if (_desktop) {
      _dropOwner = this;
      _images.setMethodCallHandler(_handleDrop);
    }
    _recover();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _titleFocus.requestFocus();
        _title.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _title.text.length,
        );
      });
    }
  }

  @override
  void didUpdateWidget(_ArticleEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    assert(
      widget.item.id == _saved.id,
      'A document editor must have a stable key',
    );
    final incoming = widget.item;
    if (incoming.revision == _saved.revision) {
      _saved = incoming;
      return;
    }
    // Ignore a stale widget snapshot between a synchronous save and the
    // next model notification. Reconcile actual remote changes on flush.
    if (oldWidget.item.revision == incoming.revision || _dirty) return;
    _accept(incoming);
  }

  bool _unreadableDraft = false;
  void _recover() {
    try {
      if (FileSystemEntity.typeSync(_draft.path, followLinks: false) !=
          FileSystemEntityType.file)
        return;
      final data = jsonDecode(_draft.readAsStringSync());
      if (data is! Map ||
          data['id'] != _saved.id ||
          data['title'] is! String ||
          data['remark'] is! String ||
          data['body'] is! String)
        throw const FormatException();
      _unreadableDraft = false;
      _title.text = data['title'] as String;
      _remark.text = data['remark'] as String;
      _body.text = data['body'] as String;
      _dirty = true;
      _conflict = data['revision'] != _saved.revision;
      _error = _conflict ? '这里显示的是本机草稿，另一处的修改已保留在原笔记中。' : '已恢复上次未能保存的草稿。';
    } on Object {
      _unreadableDraft = true;
      _error = '本机草稿无法打开，请先检查存储空间。';
    }
  }

  // A truncated draft can still contain the user's only copy of some text.
  // Keep the bytes outside the synced library before replacing the draft.
  void _preserveUnreadableDraft() {
    if (!_unreadableDraft) return;
    final path = _draft.path;
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      final dest = '$path.unreadable-${DateTime.now().microsecondsSinceEpoch}';
      if (FileSystemEntity.typeSync(dest, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FileSystemException('备份路径已占用');
      }
      _draft.renameSync(dest);
    } else if (type != FileSystemEntityType.notFound) {
      throw const FileSystemException('草稿路径已变更');
    }
    _unreadableDraft = false;
  }

  void _keepDraft() {
    try {
      final path = _draft.path;
      final tmp = File('$path.new');
      if (FileSystemEntity.isLinkSync(path) ||
          FileSystemEntity.isLinkSync(tmp.path)) {
        throw const FileSystemException();
      }
      tmp.writeAsStringSync(
        jsonEncode({
          'id': _saved.id,
          'revision': _saved.revision,
          'title': _title.text,
          'remark': _remark.text,
          'body': _body.text,
        }),
        flush: true,
      );
      _preserveUnreadableDraft();
      tmp.renameSync(path);
    } on Object {
      _error = '本机草稿未能写入，请先复制你的修改并检查存储空间。';
    }
  }

  void _clearDraft() {
    try {
      _preserveUnreadableDraft();
      if (FileSystemEntity.typeSync(_draft.path, followLinks: false) ==
          FileSystemEntityType.file) {
        _draft.deleteSync();
      }
    } on FileSystemException {
      _error = '文案已保存，但之前的草稿无法清除。';
    }
  }

  void _replace(TextEditingController field, String text) {
    if (field.text == text) return;
    final selection = field.selection;
    int offset(int index) {
      if (index < 0) return index;
      final after = field.text.substring(index);
      return text.endsWith(after)
          ? text.length - after.length
          : index.clamp(0, text.length);
    }

    field.value = TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: offset(selection.baseOffset),
        extentOffset: offset(selection.extentOffset),
      ),
    );
  }

  void _accept(Entry fresh) {
    _saved = fresh;
    _base = _NoteText.from(fresh);
    _replace(_title, _base.title);
    _replace(_remark, _base.remark);
    _replace(_body, _base.body);
  }

  void _focused() {
    if (_leaving) return;
    if (_titleFocus.hasFocus) {
      _history = _titleUndo;
    } else if (_remarkFocus.hasFocus) {
      _history = _remarkUndo;
    } else if (_bodyFocus.hasFocus) {
      _history = _bodyUndo;
    } else if (_dirty) {
      flush();
    }
  }

  void undo() => _history.undo();
  void redo() => _history.redo();

  void _changed(String _) {
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      if (!mounted || _leaving) return;
      if ([_title, _remark, _body].any(
        (c) => c.value.isComposingRangeValid && !c.value.composing.isCollapsed,
      )) {
        _changed('');
        return;
      }
      flush();
    });
  }

  void _report() {
    if (_leaving || !mounted) return;
    scheduleMicrotask(() {
      if (mounted && !_leaving) setState(() {});
    });
  }

  /// Save before navigation and toolbar actions. The library checks both
  /// index and disk revision atomically from the UI isolate.
  Entry flush() {
    _debounce?.cancel();
    if (!_dirty) return _saved;
    final oldError = _error;
    try {
      if (_conflict) throw StateError('同一段文字有两份修改，已将本机草稿单独保留。');
      final doc = widget.model.library.get(_saved.id);
      if (doc == null) throw StateError('找不到原笔记，已保留本机草稿。');
      final latest = Entry.doc(doc);
      final external = latest.revision != _saved.revision;
      final source = external ? _NoteText.from(latest) : _base;
      final title = _mergedText(_base.title, _title.text, source.title);
      final body = _mergedText(_base.body, _body.text, source.body);
      final note = _mergedText(_base.remark, _remark.text, source.remark);
      if (title == null || body == null || note == null) {
        _conflict = true;
        throw StateError('同一段文字有两份修改，已将本机草稿单独保留。');
      }
      final draft = _NoteText(
        source.meta,
        title.trim().isEmpty ? '未命名' : title.trim(),
        note,
        body,
        source.cover,
      );
      final markdown =
          body == source.body &&
              note == source.remark &&
              !_NoteText.hasCoverTitle(latest)
          ? latest.markdown
          : draft.markdown;
      final fresh = draft.title == latest.title && markdown == latest.markdown
          ? latest
          : widget.model.saveInline(latest, draft.title, markdown);
      if (external) {
        _accept(fresh);
      } else {
        // Do not reset the current insertion point or undo history. In
        // particular, don't trim trailing spaces/newlines during typing.
        _saved = fresh;
        _base = _NoteText.from(fresh);
        if (!_titleFocus.hasFocus) _replace(_title, _base.title);
      }
      _dirty = false;
      _error = null;
      if (oldError != null) _clearDraft();
    } on Object catch (error) {
      _error = _reason(error);
      _keepDraft();
    }
    if (_error != oldError) _report();
    return _saved;
  }

  void _keepBoth() {
    try {
      final library = widget.model.library;
      final draft = _NoteText(
        _base.meta,
        _title.text,
        _remark.text,
        _body.text,
        _base.cover,
      );
      final latest = library.get(_saved.id);
      if (latest == null) throw StateError('无法读取原笔记，请刷新后再试。');
      library.create('${draft.title} · 本机修改', draft.markdown, folder: '冲突备份');
      _accept(Entry.doc(latest));
      _dirty = false;
      _conflict = false;
      _error = null;
      _clearDraft();
      widget.model.refresh();
      widget.message('本机修改已存入“冲突备份”，当前显示同步后的原笔记');
      _report();
    } on Object catch (error) {
      widget.message(_reason(error));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) flush();
  }

  @override
  didRequestAppExit() {
    flush();
    return super.didRequestAppExit();
  }

  @override
  void dispose() {
    _leaving = true;
    flush();
    WidgetsBinding.instance.removeObserver(this);
    if (_dropOwner == this) {
      _images.setMethodCallHandler(null);
      _dropOwner = null;
    }
    for (final f in [_titleFocus, _remarkFocus, _bodyFocus]) {
      f.dispose();
    }
    for (final c in [_title, _remark, _body]) {
      c.dispose();
    }
    for (final c in [_titleUndo, _remarkUndo, _bodyUndo]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> insertImage() async {
    if (_picking) return;
    _picking = true;
    try {
      final path = await widget.model.pickImage(folder: _saved.folder);
      if (mounted && path != null) _insert(path);
    } on Object catch (error) {
      if (mounted) widget.message(_reason(error));
    } finally {
      _picking = false;
    }
  }

  Future<bool> _pasteImage() async {
    try {
      final bytes = await _images.invokeMethod<Uint8List>('pasteImage');
      if (!mounted || !_bodyFocus.hasFocus) return true;
      if (bytes == null) return false;
      _insert(widget.model.library.storeImage(bytes, folder: _saved.folder));
      return true;
    } on MissingPluginException {
      return !mounted;
    } on Object catch (error) {
      if (mounted) widget.message(_reason(error));
      return true;
    }
  }

  Future<Object?> _handleDrop(MethodCall call) async {
    if (!mounted ||
        _dropOwner != this ||
        ModalRoute.of(context)?.isCurrent != true)
      return null;
    final args = call.arguments as Map;
    final point = Offset(
      (args['x'] as num).toDouble(),
      (args['y'] as num).toDouble(),
    );
    final box = context.findRenderObject() as RenderBox?;
    if (box == null ||
        !box.hasSize ||
        !box.paintBounds.contains(box.globalToLocal(point)))
      return null;
    if (call.method == 'offerDrop') return _saved.id;
    if (call.method != 'dropImage' ||
        (args['id'] != null && args['id'] != _saved.id))
      return null;
    try {
      final bytes = args['bytes'];
      if (bytes is! Uint8List) throw const FormatException('无法插入这张图片，请选择其他文件。');
      int? offset;
      void locate(Element node) {
        if (offset != null) return;
        if (node is StatefulElement && node.state is EditableTextState) {
          final box = (node.state as EditableTextState).renderEditable;
          offset = box.getPositionForPoint(point).offset;
        } else {
          node.visitChildren(locate);
        }
      }

      _bodyKey.currentContext?.visitChildElements(locate);
      _insert(
        widget.model.library.storeImage(bytes, folder: _saved.folder),
        offset: offset,
      );
      return true;
    } on Object catch (error) {
      widget.message(_reason(error));
      return false;
    }
  }

  void _insert(String path, {int? offset}) {
    final text = _body.text;
    final caret =
        offset ?? (_body.selection.isValid ? _body.selection.end : text.length);
    final index = caret.clamp(0, text.length);
    final before = text.substring(0, index);
    final after = text.substring(index);
    final prefix = before.isEmpty || before.endsWith('\n\n')
        ? ''
        : before.endsWith('\n')
        ? '\n'
        : '\n\n';
    final suffix = after.startsWith('\n\n')
        ? ''
        : after.startsWith('\n')
        ? '\n'
        : '\n\n';
    final tag = '${prefix}![图片]($path)$suffix';
    _body.value = TextEditingValue(
      text: '$before$tag$after',
      selection: TextSelection.collapsed(offset: index + tag.length),
    );
    _bodyFocus.requestFocus();
    _history = _bodyUndo;
    _changed('');
    flush();
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    required FocusNode focus,
    required UndoHistoryController undo,
    required TextStyle style,
    required String hint,
    int minLines = 1,
    int? maxLines,
    bool title = false,
    Color hintColor = const Color(0xff8b8b90),
  }) => Semantics(
    label: label,
    child: TextField(
      key: ValueKey(label),
      controller: controller,
      focusNode: focus,
      undoController: undo,
      style: style,
      cursorColor: _accent,
      minLines: minLines,
      maxLines: maxLines,
      keyboardType: title ? TextInputType.text : TextInputType.multiline,
      textInputAction: title ? TextInputAction.next : TextInputAction.newline,
      inputFormatters: title
          ? [FilteringTextInputFormatter.singleLineFormatter]
          : null,
      onSubmitted: title ? (_) => _bodyFocus.requestFocus() : null,
      autocorrect: false,
      smartQuotesType: SmartQuotesType.disabled,
      smartDashesType: SmartDashesType.disabled,
      strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: false),
      scrollPhysics: const NeverScrollableScrollPhysics(),
      scrollPadding: const EdgeInsets.all(30),
      onChanged: _changed,
      decoration: InputDecoration.collapsed(
        hintText: hint,
        hintStyle: style.copyWith(color: hintColor),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final mobile = widget.mobile;
    final authorStyle = _type(
      _uiMedium,
      color: _slate,
      weight: FontWeight.w500,
    );
    final linkStyle = _type(mobile ? 14 : _navSize + 1, color: _accentText);
    final remarkSize = mobile ? _uiMedium : 14.0;
    final gallery =
        item.markdown.contains('## ${NoteFormat.name('ocr')}') ||
        item.markdown.contains('内容类型: "图文"');
    final article =
        item.markdown.contains('## ${NoteFormat.name('article')}') ||
        item.markdown.contains('内容类型: "文章"');
    final body = _field(
      label: '文案正文',
      controller: _body,
      focus: _bodyFocus,
      undo: _bodyUndo,
      hint: '在这里开始写作…',
      minLines: 10,
      style: _type(_bodySize, height: _bodyLeading),
    );
    final titleStyle = _type(_titleSize, height: 1.3, weight: FontWeight.w700);
    final titleBlock = LayoutBuilder(
      builder: (context, bounds) {
        // Long titles fold to two lines until the user expands or edits them.
        final painter = TextPainter(
          text: TextSpan(text: _title.text, style: titleStyle),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 2,
        )..layout(maxWidth: bounds.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        final folded = long && !_titleOpen && !_titleFocus.hasFocus;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _field(
              label: '笔记标题',
              controller: _title,
              focus: _titleFocus,
              undo: _titleUndo,
              hint: '未命名',
              title: true,
              maxLines: folded ? 2 : null,
              style: titleStyle,
            ),
            if (long && !_titleFocus.hasFocus)
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: _slate,
                ),
                onPressed: () => setState(() => _titleOpen = !_titleOpen),
                child: Text(_titleOpen ? '收起' : '展开'),
              ),
          ],
        );
      },
    );
    // Author (with the platform mark) above the title, the source link below.
    final platform = _entrySource(item);
    final byline = <Widget>[
      if (item.author.isNotEmpty) ...[
        Row(
          children: [
            if (platform.isNotEmpty) ...[
              _platformIcon(platform, size: 16),
              const SizedBox(width: 7),
            ],
            Flexible(
              child: Text(
                item.author,
                style: authorStyle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    ];
    final link = linkStyle.copyWith(
      decoration: TextDecoration.underline,
      decorationColor: _accentText,
    );
    final source = <Widget>[
      if (item.url.isNotEmpty) ...[
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: InkWell(
            borderRadius: BorderRadius.circular(5),
            onTap: () async {
              try {
                await widget.model.openSource(item);
              } on Object catch (e) {
                if (mounted) widget.message(_reason(e));
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${platform.isEmpty ? '打开' : '在$platform打开'}'
                    '${article ? '原文' : gallery ? '原图文' : '原视频'}',
                    style: link,
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    CupertinoIcons.arrow_up_right,
                    size: linkStyle.fontSize,
                    color: _accentText,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
    final cover = _base.coverPath;
    final picture = cover.isEmpty
        ? null
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: mobile ? 480 : 220),
            child: _Illustration(
              widget.model,
              cover,
              NoteFormat.coverLabels.firstWhere(
                (l) => _base.cover.startsWith('![$l]'),
                orElse: () => NoteFormat.cover('video'),
              ),
              cover: true,
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Desktop: cover on the left, title on the right. Phone: stacked.
        if (picture != null && !mobile)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              picture,
              const SizedBox(width: 22),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [...byline, titleBlock, ...source],
                ),
              ),
            ],
          )
        else ...[
          if (picture != null) ...[picture, const SizedBox(height: 16)],
          ...byline,
          titleBlock,
          ...source,
        ],
        // One line: the label and the placeholder share a size.
        Padding(
          key: const ValueKey('我的备注一行'),
          padding: const EdgeInsets.only(top: 12, bottom: 21),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Text(
                  '我的备注',
                  style: _type(
                    remarkSize,
                    color: _slate,
                    weight: FontWeight.w500,
                    height: 1.6,
                  ),
                ),
              ),
              Expanded(
                child: _field(
                  label: '我的备注',
                  controller: _remark,
                  focus: _remarkFocus,
                  undo: _remarkUndo,
                  style: _type(remarkSize, height: 1.6),
                  hint: '写下收藏的理由…',
                  hintColor: const Color(0xffb4b5ba),
                ),
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(_error!, style: _type(14, color: _dangerText)),
                TextButton(
                  onPressed: _unreadableDraft && !_dirty
                      ? () => setState(_recover)
                      : _conflict
                      ? _keepBoth
                      : flush,
                  child: Text(
                    _unreadableDraft && !_dirty
                        ? '重新读取草稿'
                        : _conflict
                        ? '保留两份'
                        : '重试保存',
                  ),
                ),
              ],
            ),
          ),
        if (widget.status != null) widget.status!,
        KeyedSubtree(
          key: _bodyKey,
          child: _desktop
              ? Actions(
                  actions: <Type, Action<Intent>>{
                    PasteTextIntent: _PasteImageAction(_pasteImage),
                  },
                  child: body,
                )
              : body,
        ),
      ],
    );
  }
}
