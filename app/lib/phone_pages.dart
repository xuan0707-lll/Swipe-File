part of 'screens.dart';

/// Keep the list mounted at its previous offset. Only the leading margin
/// participates in back swipes, leaving the editor's selection gestures alone.
class _PhonePages extends StatefulWidget {
  const _PhonePages({
    required this.list,
    required this.detail,
    required this.onBack,
  });
  final Widget list;
  final Widget? detail;
  final VoidCallback onBack;

  @override
  State<_PhonePages> createState() => _PhonePagesState();
}

class _PhonePagesState extends State<_PhonePages>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 195),
  );

  @override
  void didUpdateWidget(_PhonePages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.detail == null) {
      _offset.reset();
    } else if (oldWidget.detail == null) {
      _offset.value = 1;
      _offset.animateTo(0, curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  Future<void> _finish(double speed) async {
    final back = speed > 550 || (speed > -550 && _offset.value >= .30);
    try {
      await _offset.animateTo(back ? 1 : 0, curve: Curves.easeOut).orCancel;
      if (back && mounted && widget.detail != null) widget.onBack();
    } on TickerCanceled {
      // Another gesture took over the animation.
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final detail = widget.detail;
    return AnimatedBuilder(
      animation: _offset,
      builder: (_, _) => Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: detail != null && _offset.value == 0,
            child: IgnorePointer(ignoring: detail != null, child: widget.list),
          ),
          if (detail != null) ...[
            Transform.translate(
              offset: Offset(width * _offset.value, 0),
              child: Material(color: _paper, elevation: 4, child: detail),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 22,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                excludeFromSemantics: true,
                onHorizontalDragStart: (_) => _offset.stop(),
                onHorizontalDragUpdate: (d) =>
                    _offset.value += d.delta.dx / width,
                onHorizontalDragCancel: () => _offset.animateTo(0),
                onHorizontalDragEnd: (d) => _finish(d.primaryVelocity ?? 0),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Observe only swipes which start at the edge while there is a parent.
/// Check at pointer-down so opening the drawer cannot immediately close it.
class LeadingEdgeBack extends StatefulWidget {
  const LeadingEdgeBack({
    super.key,
    required this.enabled,
    required this.back,
    required this.child,
  });
  final bool Function() enabled;
  final VoidCallback back;
  final Widget child;
  @override
  State<LeadingEdgeBack> createState() => _LeadingEdgeBackState();
}

int _imagePreviews = 0;

class _LeadingEdgeBackState extends State<LeadingEdgeBack> {
  PointerDownEvent? start;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      start =
          _imagePreviews == 0 &&
              start == null &&
              event.position.dx <= 22 &&
              widget.enabled()
          ? event
          : null;
    },
    onPointerMove: (event) {
      final down = start;
      if (down == null || down.pointer != event.pointer) return;
      final delta = event.position - down.position;
      if (delta.dx < -10 || (delta.dy.abs() > 16 && delta.dy.abs() > delta.dx))
        start = null;
    },
    onPointerCancel: (_) => start = null,
    onPointerUp: (event) {
      final down = start;
      start = null;
      if (down == null || down.pointer != event.pointer) return;
      final delta = event.position - down.position;
      if (delta.dx >= 65 && delta.dx > delta.dy.abs() * 1.5 && widget.enabled())
        widget.back();
    },
    child: widget.child,
  );
}
