import 'package:material_ui/material_ui.dart';

/// Fades and lifts [child] in once, when it first appears. [index] staggers
/// siblings; it is capped so long lists do not feel slow. Uses a single
/// controller with an interval, so no timers are left running.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  static const _step = 45; // ms between siblings
  static const _base = 360; // ms for one item
  late final AnimationController _c;
  late final Animation<double> _t;

  @override
  void initState() {
    super.initState();
    final delay = widget.index.clamp(0, 8) * _step;
    final total = delay + _base;
    _c = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: total),
    )..forward();
    _t = CurvedAnimation(
      parent: _c,
      curve: Interval(delay / total, 1, curve: Curves.easeOutCubic),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder:
          (context, child) => Opacity(
            opacity: _t.value,
            child: Transform.translate(
              offset: Offset(0, (1 - _t.value) * 14),
              child: child,
            ),
          ),
    );
  }
}

/// Slides a saved-notification group off to the right as [sweep] runs from
/// 0 to 1. Each [index] starts a little later, so the list peels away.
class SweepOut extends StatelessWidget {
  const SweepOut({
    super.key,
    required this.sweep,
    required this.index,
    required this.child,
  });

  final Animation<double>? sweep;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = sweep;
    if (s == null) return child;
    final width = MediaQuery.sizeOf(context).width;
    final start = (index * 0.10).clamp(0.0, 0.5);
    final curve = Interval(start, 1, curve: Curves.easeInCubic);
    return AnimatedBuilder(
      animation: s,
      child: child,
      builder: (context, child) {
        final t = curve.transform(s.value);
        if (t == 0) return child!;
        return Opacity(
          opacity: 1 - t,
          child: Transform.translate(
            offset: Offset(t * width * 0.7, 0),
            child: child,
          ),
        );
      },
    );
  }
}
