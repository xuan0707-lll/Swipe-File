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
  _Columns(this.side, this.list, this.listHidden);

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

  void startSide() => _rawSide = side;
  void dragSide(double dx) {
    _rawSide += dx;
    side = _rawSide < _sideMin
        ? _railWidth
        : _rawSide.clamp(_sideMin, _sideMax);
  }

  double _listBefore = _listDefault;
  void startList() {
    _rawList = listHidden ? 0 : list;
    _listBefore = list;
  }

  // A collapsed list reopens at the width it had before the drag.
  void dragList(double dx) {
    _rawList += dx;
    listHidden = _rawList < _listCollapse;
    list = listHidden ? _listBefore : _rawList.clamp(_listMin, _listMax);
  }
}

Widget _columnHandle(
  Key key, {
  required VoidCallback onStart,
  required ValueChanged<double> onDrag,
  required VoidCallback onEnd,
  bool line = true,
}) => MouseRegion(
  cursor: SystemMouseCursors.resizeColumn,
  child: GestureDetector(
    key: key,
    behavior: HitTestBehavior.opaque,
    onHorizontalDragStart: (_) => onStart(),
    onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
    onHorizontalDragEnd: (_) => onEnd(),
    child: SizedBox(
      width: 7,
      height: double.infinity,
      child: line
          ? const Center(
              child: VerticalDivider(width: 1, thickness: 1, color: _line),
            )
          : null,
    ),
  ),
);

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
