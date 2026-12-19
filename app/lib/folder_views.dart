part of 'screens.dart';

final _visualFolder = NoteFormat.folder('visual');

const _visualIntro =
    '画面识别：将需要保留视觉参考的作品添加至此，灵感库会提取代表性画面，简要记录场景、构图、色彩及画面变化，便于日后检索与创作参考。每篇笔记均保留作品原链接，需要深入分析时，可通过原链接查看完整作品，或交由支持视频读取的 AI 进一步分析。';

/// The Markdown line of section [id], e.g. `\n## 概要\n`.
String _heading(String id) => '\n## ${NoteFormat.name(id)}\n';
String _parentOf(String path) =>
    path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';
String _leaf(String path) => path.split('/').last;

extension _FolderViews on _LibraryScreenState {
  List<String> get _folders => [
    ...model.library.myFolders,
    if (!model.library.myFolders.contains(guideFolder) &&
        model.library.hasSetting('guide.v2'))
      guideFolder,
    if (model.items.any((e) => e.folder == '冲突备份')) '冲突备份',
  ];
  Future<void> _manage(String folder, String action) async {
    _editor.currentState?.flush();
    await run(() async {
      final lib = model.library;
      final parent = _parentOf(folder);
      final siblings = lib.myFolders
          .where((f) => _parentOf(f) == parent)
          .toList();
      var target = section;
      if (action == 'color') {
        final color = await _pickColor(folder);
        if (!mounted || color == null) return;
        lib.setFolderColor(folder, color);
      } else if (action == 'rename' || action == 'new') {
        var name = action == 'rename' ? _leaf(folder) : '';
        final result = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              action == 'rename'
                  ? '重命名文件夹'
                  : folder.isEmpty
                  ? '新建文件夹'
                  : '新建子文件夹',
            ),
            content: SizedBox(
              width: 310,
              child: TextFormField(
                autofocus: true,
                initialValue: name,
                maxLength: 64,
                decoration: InputDecoration(
                  labelText: '文件夹名称',
                  helperText: action == 'new' && folder.isNotEmpty
                      ? '位于 $folder'
                      : null,
                ),
                onChanged: (s) => name = s,
                onFieldSubmitted: (s) => Navigator.pop(ctx, s),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, name),
                child: Text(action == 'new' ? '创建' : '确定'),
              ),
            ],
          ),
        );
        if (!mounted || result == null) return;
        if (action == 'new') {
          target = lib.createFolder(result, parent: folder);
          _collapsed.remove(folder);
        } else if (_leaf(folder) != result.trim()) {
          final next = lib.renameFolder(folder, result);
          if (section == folder || section.startsWith('$folder/'))
            target = next + section.substring(folder.length);
        }
      } else if (action == 'delete') {
        if (!await _ask(
          '删除“${_leaf(folder)}”？',
          '里面的笔记和子文件夹会移到上一级。配对的设备也会同步这项修改。',
          '删除文件夹',
          destructive: true,
        ))
          return;
        lib.deleteFolder(folder);
        if (section == folder || section.startsWith('$folder/'))
          target = parent.isEmpty ? _main.first : parent;
      } else {
        // Sibling order also counts hidden platform folders.
        final all = lib.folderPaths
            .where((f) => _parentOf(f) == parent)
            .toList();
        final next = siblings.indexOf(folder) + (action == 'up' ? -1 : 1);
        lib.reorderFolder(folder, all.indexOf(siblings[next]));
      }
      if (mounted && target != section) filter(target);
      model.changed();
    });
  }

  Future<String?> _pickColor(String folder) {
    final current = model.library.folderColors[folder] ?? 'gray';
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${_leaf(folder)}的颜色'),
        content: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final MapEntry(key: name, value: (label, color))
                in _folderPalette.entries)
              Tooltip(
                message: label,
                child: InkResponse(
                  onTap: () => Navigator.pop(ctx, name),
                  radius: 20,
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: name == current ? _ink : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      CupertinoIcons.folder,
                      size: 22,
                      color: color ?? _slate,
                    ),
                  ),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  Future<bool> _ask(
    String title,
    String explanation,
    String action, {
    bool destructive = false,
  }) async =>
      await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(title),
              content: Text(explanation),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: destructive
                      ? FilledButton.styleFrom(backgroundColor: _dangerText)
                      : null,
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(action),
                ),
              ],
            ),
          ) ==
          true &&
      mounted;

  Future<void> _move(Iterable<String> ids, [String? folder]) async {
    _editor.currentState?.flush();
    final chosen = ids.toList();
    final dest =
        folder ??
        await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text('移动 ${chosen.length} 篇文案'),
            children: [
              for (final path in ['', ...model.library.myFolders])
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, path),
                  child: Row(
                    children: [
                      const Icon(CupertinoIcons.folder, size: 18),
                      const SizedBox(width: 12),
                      Expanded(child: Text(path.isEmpty ? '文案库根目录' : path)),
                    ],
                  ),
                ),
              if (model.items.any(
                (e) => chosen.contains(e.id) && e.url.isNotEmpty,
              )) ...[
                const Divider(),
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, _visualFolder),
                  child: Text('加入$_visualFolder，保留原位置'),
                ),
              ],
            ],
          ),
        );
    if (dest == null || !mounted) return;
    await run(() async {
      if (dest == _visualFolder) {
        final available = model.items
            .where(
              (e) =>
                  chosen.contains(e.id) &&
                  e.url.isNotEmpty &&
                  e.folder != '冲突备份',
            )
            .toList();
        final eligible = available
            .where((e) => !model.library.isVisual(e.id))
            .toList();
        if (eligible.isEmpty) {
          message(available.isEmpty ? '请选有原始链接的文案' : '所选文案已在$_visualFolder中');
          return;
        }
        model.request(eligible.map((e) => e.id), 'visual');
        message('已加入 ${eligible.length} 篇$_visualFolder，原位置不变');
      } else {
        model.library.moveDocuments(chosen, dest);
        model.changed();
        message('已移到${dest.isEmpty ? "文案库根目录" : "“$dest”"}');
      }
      if (mounted) _afterMove();
    });
  }

  Widget _folderList({bool mobile = false}) {
    final paths = _folders;
    void choose(String path) {
      if (mobile) _scaffold.currentState?.closeDrawer();
      filter(path);
    }

    final tree = <_TreeRow>[];
    for (final path in paths) {
      if (_collapsed.any((p) => path.startsWith('$p/'))) continue;
      final siblings = paths
          .where((p) => p != '冲突备份' && _parentOf(p) == _parentOf(path))
          .toList();
      tree.add(
        _TreeRow(
          path,
          paths.any((p) => p.startsWith('$path/')),
          siblings.indexOf(path),
          siblings.length,
        ),
      );
    }
    // Section titles stay on one line, however narrow the sidebar is dragged.
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(left: 13),
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: _type(mobile ? 15 : 12, color: _slate, weight: FontWeight.w500),
      ),
    );
    // Header tools use the same width as a folder row's ··· so the + lines up
    // with the column of ··· below it.
    Widget tool(IconData icon, String tip, VoidCallback onTap, double size) =>
        IconButton(
          tooltip: tip,
          onPressed: onTap,
          iconSize: size,
          color: _slate,
          padding: EdgeInsets.zero,
          // Without this the button reserves a 48pt tap area and sits 9.5pt
          // left of the ··· column.
          style: const ButtonStyle(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          constraints: BoxConstraints.tightFor(
            width: mobile ? 42 : 29,
            height: mobile ? 40 : 30,
          ),
          icon: Icon(icon),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _folderRow(_TreeRow(_visualFolder, false, -1, 0), choose, mobile),
        const SizedBox(height: 16),
        SizedBox(
          key: const ValueKey('来源标题'),
          height: mobile ? 40 : 30,
          child: Align(alignment: Alignment.centerLeft, child: label('来源')),
        ),
        for (final source in Library.sources)
          _sourceRow(source, choose, mobile),
        const SizedBox(height: 16),
        SizedBox(
          key: const ValueKey('我的文件夹标题'),
          height: mobile ? 40 : 30,
          child: Row(
            children: [
              Expanded(child: label('我的文件夹')),
              tool(
                CupertinoIcons.slider_horizontal_3,
                '按平台自动归档',
                () => model.rules(context),
                mobile ? 19 : 15,
              ),
              tool(
                CupertinoIcons.plus,
                '新建文件夹',
                () => _manage('', 'new'),
                mobile ? 19 : 16,
              ),
            ],
          ),
        ),
        for (final row in tree) _folderRow(row, choose, mobile),
      ],
    );
  }

  Widget _sourceRow(String source, ValueChanged<String> choose, bool mobile) {
    final id = _sourceSection(source), active = section == id;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: active ? InboxColors.selectedNavigation : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: () => choose(id),
          borderRadius: BorderRadius.circular(9),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: mobile ? 48 : 35),
            child: Row(
              children: [
                const SizedBox(width: 13),
                _platformIcon(
                  source,
                  size: mobile ? 19 : 17,
                  color: active ? _accent : _slate,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    source,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _type(
                      mobile ? 16 : _navSize,
                      weight: active ? FontWeight.w600 : FontWeight.w400,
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

  List<PopupMenuEntry<String>> _folderMenu(_TreeRow row) => [
    _option('color', '更改颜色', CupertinoIcons.paintbrush),
    _option('new', '新建子文件夹', CupertinoIcons.folder_badge_plus),
    _option('rename', '重命名', CupertinoIcons.pencil),
    if (row.index > 0) _option('up', '上移', CupertinoIcons.arrow_up),
    if (row.index < row.count - 1)
      _option('down', '下移', CupertinoIcons.arrow_down),
    _option('delete', '删除文件夹', CupertinoIcons.trash, destructive: true),
  ];

  Future<void> _folderContext(_TreeRow row, Offset position) async {
    final size = MediaQuery.sizeOf(context);
    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        size.width - position.dx,
        size.height - position.dy,
      ),
      items: _folderMenu(row),
    );
    if (mounted && value != null) await _manage(row.path, value);
  }

  Widget _folderRow(_TreeRow row, ValueChanged<String> choose, bool mobile) {
    final path = row.path,
        active = section == row.path,
        visual = path == _visualFolder;
    final mutable =
        !visual &&
        path != '冲突备份' &&
        (path != guideFolder || model.library.myFolders.contains(path));
    final color = active ? _accent : _slate;
    final tint = _folderPalette[model.library.folderColors[path]]?.$2;
    return DragTarget<List<String>>(
      onWillAcceptWithDetails: (_) => mutable || visual,
      onAcceptWithDetails: (details) => _move(details.data, path),
      builder: (ctx, candidates, _) => GestureDetector(
        onSecondaryTapDown: mutable
            ? (d) => _folderContext(row, d.globalPosition)
            : null,
        onLongPressStart: mutable && mobile
            ? (d) => _folderContext(row, d.globalPosition)
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Material(
            color: candidates.isNotEmpty
                ? InboxColors.dragTarget
                : active
                ? InboxColors.selectedNavigation
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              onTap: () => choose(path),
              borderRadius: BorderRadius.circular(9),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: mobile ? 48 : 35),
                child: Row(
                  children: [
                    SizedBox(
                      width: ((path.split('/').length - 1) * 13.0).clamp(
                        0.0,
                        mobile ? 96.0 : 36.0,
                      ),
                    ),
                    if (row.children)
                      IconButton(
                        onPressed: () => _toggleTree(path),
                        tooltip: _collapsed.contains(path) ? '展开' : '收起',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 25,
                          height: 30,
                        ),
                        icon: Icon(
                          _collapsed.contains(path)
                              ? CupertinoIcons.chevron_right
                              : CupertinoIcons.chevron_down,
                          size: 11,
                          color: color,
                        ),
                      )
                    else
                      const SizedBox(width: 13),
                    RepaintBoundary(
                      key: ValueKey('文件夹图标:$path'),
                      child: Icon(
                        visual ? CupertinoIcons.film : CupertinoIcons.folder,
                        size: mobile ? 19 : 17,
                        color: tint ?? color,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Tooltip(
                        // Long press on a phone opens the folder menu instead.
                        triggerMode: mobile ? TooltipTriggerMode.manual : null,
                        message: path,
                        child: Text(
                          _leaf(path),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: _type(
                            mobile ? 16 : _navSize,
                            weight: active ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                    if (mutable)
                      PopupMenuButton<String>(
                        tooltip: '管理${_leaf(path)}',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 155),
                        onSelected: (s) => _manage(path, s),
                        itemBuilder: (_) => _folderMenu(row),
                        child: SizedBox(
                          width: mobile ? 42 : 29,
                          height: mobile ? 44 : 34,
                          child: Icon(
                            CupertinoIcons.ellipsis,
                            size: mobile ? 20 : 15,
                            color: const Color(0xff85868c),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _phoneDrawer() => Drawer(
    width: (MediaQuery.sizeOf(context).width * .84).clamp(0.0, 420.0),
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    shape: const RoundedRectangleBorder(),
    child: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 22),
        children: [
          for (var i = 0; i < _main.length; i++)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 13),
              minTileHeight: 48,
              minLeadingWidth: 24,
              horizontalTitleGap: 12,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              leading: Icon(_icons[i], size: 21),
              title: Text(_main[i]),
              selectedColor: _accentText,
              selectedTileColor: InboxColors.selectedNavigation,
              selected: section == _main[i],
              trailing: i == 2
                  ? Text('${model.items.where((e) => e.pending).length}')
                  : null,
              onTap: () {
                _scaffold.currentState?.closeDrawer();
                filter(_main[i]);
              },
            ),
          _folderList(mobile: true),
        ],
      ),
    ),
  );

  Future<void> _entryMenu(Entry item, Offset position) async {
    final size = MediaQuery.sizeOf(context);
    final value = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        size.width - position.dx,
        size.height - position.dy,
      ),
      items: [
        if (!item.pending) ...[
          if (item.favorite)
            _option('unstar', '取消收藏', CupertinoIcons.star_slash),
          _option('move', '移动到文件夹', CupertinoIcons.folder),
          _option('select', '多选', CupertinoIcons.checkmark_circle),
          if (item.url.isNotEmpty &&
              item.folder != '冲突备份' &&
              !model.library.isVisual(item.id))
            _option('visual', '加入$_visualFolder', CupertinoIcons.film),
          const PopupMenuDivider(),
        ],
        _deleteOption(item),
      ],
    );
    if (!mounted || value == null) return;
    switch (value) {
      case 'delete':
        await _deleteEntry(item);
      case 'unstar':
        model.toggleFavorite(item);
        _afterMove();
      case 'select':
        _toggleSelected(item);
      case 'move':
      case 'visual':
        await _move([item.id], value == 'visual' ? _visualFolder : null);
    }
  }

  Widget _rowActions(Entry item, bool mobile, Widget child) {
    if (item.builtInGuide) return child;
    final tile = GestureDetector(
      onSecondaryTapDown: (d) => _entryMenu(item, d.globalPosition),
      onLongPressStart: mobile
          ? (d) => _entryMenu(item, d.globalPosition)
          : null,
      child: child,
    );
    if (mobile) {
      if (_marked.isNotEmpty) return tile;
      return Dismissible(
        key: ValueKey(item.id),
        direction: DismissDirection.endToStart,
        dismissThresholds: const {DismissDirection.endToStart: .30},
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 22),
          decoration: BoxDecoration(
            color: _danger,
            borderRadius: BorderRadius.circular(9),
          ),
          child: const Icon(CupertinoIcons.trash, color: Colors.white),
        ),
        confirmDismiss: (_) async {
          // The library removes the row on success. Let the tile slide
          // back into place if cancelled, changed, or unavailable on disk.
          await _deleteEntry(item);
          return false;
        },
        child: tile,
      );
    }
    if (item.pending) return tile;
    final ids = _marked.contains(item.id) ? _marked.toList() : [item.id];
    return Draggable<List<String>>(
      data: ids,
      feedback: Material(
        color: _selection,
        elevation: 3,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 220),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Text(
            ids.length > 1 ? '${ids.length} 篇文案' : item.title,
            style: _type(14),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: .4, child: tile),
      child: tile,
    );
  }
}

class _TreeRow {
  final String path;
  final bool children;
  final int index, count;
  const _TreeRow(this.path, this.children, this.index, this.count);
}
