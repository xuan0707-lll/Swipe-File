part of 'screens.dart';

// Desktop column widths, in logical pixels. Saved per device, never synced.
const _railWidth = 52.0;
const _sideDefault = 164.0, _sideMin = 120.0, _sideMax = 320.0;
const _listDefault = 300.0, _listMin = 200.0, _listMax = 520.0;
const _listCollapse = 140.0;

class _Columns {
  double side, list;
  bool listHidden;
  // Where the pointer would put the edge, before clamping or snapping.
  double _rawSide = 0, _rawList = 0;
  double _sideBefore = _sideDefault;
  bool _wasRail = false;
  _Columns(this.side, this.list, this.listHidden) {
    if (!rail) _sideBefore = side;
  }

  bool get rail => side <= _railWidth;

  factory _Columns.load(Library library) {
    double read(String key, double fallback, double min, double max) {
      final value = double.tryParse(library.setting(key) ?? '');
      return value == null ? fallback : value.clamp(min, max);
    }

    return _Columns(
      read('layout.side', _sideDefault, _railWidth, _sideMax),
      read('layout.list', _listDefault, _listMin, _listMax),
      library.setting('layout.list.hidden') == '1',
    );
  }

  void save(Library library) {
    library.setSetting('layout.side', side.toStringAsFixed(0));
    library.setSetting('layout.list', list.toStringAsFixed(0));
    library.setSetting('layout.list.hidden', listHidden ? '1' : '0');
  }

  void startSide() {
    _rawSide = side;
    _wasRail = rail;
    if (!rail) _sideBefore = side;
  }

  // Expand cleanly after a short drag from the narrow icon rail instead of
  // forcing a 68px blind drag, and add hysteresis so small wobbles never
  // strobe between the icon rail and the full sidebar.
  void dragSide(double dx) {
    _rawSide += dx;
    if (_wasRail) {
      if (_rawSide >= _railWidth + 24) {
        final target = _sideBefore.clamp(_sideMin, _sideMax);
        _rawSide = target;
        _wasRail = false;
        side = target;
      } else {
        side = _railWidth;
      }
      return;
    }
    if (_rawSide < 96) {
      side = _railWidth;
    } else {
      side = _rawSide.clamp(_sideMin, _sideMax);
    }
  }

  double _listBefore = _listDefault;
  bool _wasListHidden = false;
  void startList() {
    _rawList = listHidden ? 0 : list;
    _wasListHidden = listHidden;
    if (!listHidden) _listBefore = list;
  }

  // A collapsed list reopens cleanly after a short drag instead of forcing a
  // 140px blind pull, and tracks smoothly from its previous width.
  void dragList(double dx) {
    _rawList += dx;
    if (_wasListHidden) {
      if (_rawList >= 24) {
        final target = _listBefore.clamp(_listMin, _listMax);
        _rawList = target;
        _wasListHidden = false;
        listHidden = false;
        list = target;
      } else {
        listHidden = true;
      }
      return;
    }
    listHidden = _rawList < _listCollapse;
    list = listHidden ? _listBefore : _rawList.clamp(_listMin, _listMax);
  }
}

const _handleHitWidth = 14.0;

class _ColumnHandle extends StatefulWidget {
  const _ColumnHandle({
    super.key,
    required this.onStart,
    required this.onDrag,
    required this.onEnd,
  });

  final VoidCallback onStart;
  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;

  @override
  State<_ColumnHandle> createState() => _ColumnHandleState();
}

class _ColumnHandleState extends State<_ColumnHandle> {
  bool _hovered = false;
  bool _dragging = false;

  void _finish() {
    if (_dragging) setState(() => _dragging = false);
    widget.onEnd();
  }

  @override
  Widget build(BuildContext context) {
    final active = _hovered || _dragging;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) {
          setState(() => _dragging = true);
          widget.onStart();
        },
        onHorizontalDragUpdate: (d) => widget.onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) => _finish(),
        onHorizontalDragCancel: _finish,
        child: SizedBox(
          width: _handleHitWidth,
          height: double.infinity,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: active ? 3 : 1,
              height: double.infinity,
              decoration: BoxDecoration(
                color: active
                    ? _accent.withValues(alpha: _dragging ? 0.85 : 0.55)
                    : _line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

extension _Rail on _LibraryScreenState {
  /// The sidebar narrowed to icons. Each icon names its section in a tooltip.
  Widget rail(int pending) {
    Widget item(String id, String label, Widget icon, {bool dot = false}) {
      final active = section == id;
      return Tooltip(
        message: label,
        child: InkWell(
          onTap: () => filter(id),
          borderRadius: BorderRadius.circular(9),
          child: Container(
            height: 36,
            margin: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(
              color: active
                  ? InboxColors.selectedNavigation
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(child: icon),
                if (dot)
                  const Positioned(
                    right: 4,
                    top: 4,
                    child: SizedBox.square(
                      key: ValueKey('待处理红点'),
                      dimension: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: _danger,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    Color tone(String id) => section == id ? _accent : _slate;
    const gap = Padding(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Divider(height: 1, color: Color(0xffd8dade)),
    );
    final colors = model.library.folderColors;
    return Material(
      color: const Color(0xffeff0f2),
      child: Column(
        children: [
          const SizedBox(height: _desktopTop),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (var i = 0; i < _main.length; i++)
                  item(
                    _main[i],
                    _main[i],
                    Icon(_icons[i], size: 17, color: tone(_main[i])),
                    dot: i == 2 && pending > 0,
                  ),
                item(
                  _visualFolder,
                  _visualFolder,
                  Icon(
                    CupertinoIcons.film,
                    size: 17,
                    color: tone(_visualFolder),
                  ),
                ),
                gap,
                for (final source in Library.sources)
                  item(
                    _sourceSection(source),
                    source,
                    _platformIcon(
                      source,
                      size: 17,
                      color: tone(_sourceSection(source)),
                    ),
                  ),
                gap,
                for (final path in _folders)
                  if (!path.contains('/'))
                    item(
                      path,
                      path,
                      Icon(
                        CupertinoIcons.folder,
                        size: 17,
                        color: _folderPalette[colors[path]]?.$2 ?? tone(path),
                      ),
                    ),
              ],
            ),
          ),
          if (model.library.desktop)
            ListenableBuilder(
              listenable: model.iphone,
              builder: (context, _) {
                final phone = model.iphone;
                if (!phone.attention || phone.busy) {
                  return const SizedBox.shrink();
                }
                final label = phone.paused
                    ? 'iPhone 续签已暂停（点击查看）'
                    : phone.canRevalidate
                    ? 'iPhone 验证服务暂不可用（点击查看）'
                    : '请连接 iPhone 续签（点击查看）';
                return Tooltip(
                  message: label,
                  child: IconButton(
                    key: const ValueKey('窄栏iPhone续签提醒'),
                    onPressed: () => model.settings(context),
                    icon: const Badge(
                      smallSize: 7,
                      backgroundColor: _danger,
                      child: Icon(
                        CupertinoIcons.exclamationmark_triangle_fill,
                        size: 18,
                        color: _dangerText,
                      ),
                    ),
                  ),
                );
              },
            ),
          Tooltip(
            message: '展开侧栏',
            child: IconButton(
              onPressed: () {
                setState(() => _columns.side = _columns._sideBefore.clamp(_sideMin, _sideMax));
                _columns.save(model.library);
              },
              icon: const Icon(CupertinoIcons.sidebar_left, size: 17, color: _slate),
            ),
          ),
          Tooltip(
            message: '设置',
            child: IconButton(
              onPressed: () => model.settings(context),
              icon: const Icon(CupertinoIcons.gear, size: 18, color: _slate),
            ),
          ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }
}
