import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../theme/gradients.dart' show AppGradients;

/// A round tick button that can be dragged anywhere on the screen. The spot is
/// remembered. Place it in the body of a screen; it fills the available space.
class DraggableClearButton extends StatefulWidget {
  const DraggableClearButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<DraggableClearButton> createState() => _DraggableClearButtonState();
}

class _DraggableClearButtonState extends State<DraggableClearButton>
    with SingleTickerProviderStateMixin {
  static const double size = 56;
  static const _prefsKey = 'clearButtonPosition';

  /// Position as a fraction of the free space, so it survives rotation.
  Offset _fraction = const Offset(0.9, 0.9);

  bool _shown = false;
  bool _pressed = false;
  bool _dragging = false;
  late final AnimationController _burst;

  @override
  void dispose() {
    _burst.dispose();
    super.dispose();
  }

  void _tap() {
    _burst.forward(from: 0);
    widget.onPressed();
  }

  @override
  void initState() {
    super.initState();
    _burst = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _restore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefsKey);
      if (saved == null || saved.length != 2) return;
      final dx = double.tryParse(saved[0]);
      final dy = double.tryParse(saved[1]);
      if (dx == null || dy == null || !mounted) return;
      setState(() => _fraction = Offset(dx.clamp(0, 1), dy.clamp(0, 1)));
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, [
        _fraction.dx.toString(),
        _fraction.dy.toString(),
      ]);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final freeW = (constraints.maxWidth - size).clamp(1.0, double.infinity);
        final freeH = (constraints.maxHeight - size).clamp(
          1.0,
          double.infinity,
        );
        return Stack(
          children: [
            Positioned(
              left: _fraction.dx * freeW,
              top: _fraction.dy * freeH,
              child: GestureDetector(
                onPanUpdate:
                    (d) => setState(() {
                      _fraction = Offset(
                        (_fraction.dx + d.delta.dx / freeW).clamp(0.0, 1.0),
                        (_fraction.dy + d.delta.dy / freeH).clamp(0.0, 1.0),
                      );
                    }),
                onPanStart: (_) => setState(() => _dragging = true),
                onPanEnd: (_) {
                  setState(() => _dragging = false);
                  _save();
                },
                child: Listener(
                  onPointerDown: (_) => setState(() => _pressed = true),
                  onPointerUp: (_) => setState(() => _pressed = false),
                  onPointerCancel: (_) => setState(() => _pressed = false),
                  child: Tooltip(
                    message: 'Clear all (drag to move)',
                    child: _buildButton(context),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildButton(BuildContext context) {
    final ring = AppGradients.colors(Theme.of(context).brightness)[1];
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: OverflowBox(
              maxWidth: double.infinity,
              maxHeight: double.infinity,
              child: AnimatedBuilder(
                animation: _burst,
                builder: (context, _) {
                  final t = Curves.easeOutCubic.transform(_burst.value);
                  if (_burst.value == 0 || _burst.isDismissed) {
                    return const SizedBox.shrink();
                  }
                  return Container(
                    width: size * (1 + t * 1.1),
                    height: size * (1 + t * 1.1),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: ring.withValues(alpha: (1 - t) * 0.7),
                        width: 3 * (1 - t) + 0.5,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        AnimatedScale(
          scale: !_shown ? 0 : (_dragging ? 1.12 : (_pressed ? 0.88 : 1)),
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutBack,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: AppGradients.brand(Theme.of(context).brightness),
              boxShadow: [
                BoxShadow(
                  color: AppGradients.colors(
                    Theme.of(context).brightness,
                  )[1].withValues(alpha: 0.45),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _tap,
                child: const SizedBox(
                  width: size,
                  height: size,
                  child: Icon(Icons.check, size: 28, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
