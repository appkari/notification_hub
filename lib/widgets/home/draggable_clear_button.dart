import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A round tick button that can be dragged anywhere on the screen. The spot is
/// remembered. Place it in the body of a screen; it fills the available space.
class DraggableClearButton extends StatefulWidget {
  const DraggableClearButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<DraggableClearButton> createState() => _DraggableClearButtonState();
}

class _DraggableClearButtonState extends State<DraggableClearButton> {
  static const double size = 56;
  static const _prefsKey = 'clearButtonPosition';

  /// Position as a fraction of the free space, so it survives rotation.
  Offset _fraction = const Offset(0.9, 0.9);

  @override
  void initState() {
    super.initState();
    _restore();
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
                onPanEnd: (_) => _save(),
                child: Tooltip(
                  message: 'Clear all (drag to move)',
                  child: Material(
                    color: Theme.of(context).colorScheme.tertiary,
                    shape: const CircleBorder(),
                    elevation: 3,
                    shadowColor: Colors.black54,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: widget.onPressed,
                      child: SizedBox(
                        width: size,
                        height: size,
                        child: Icon(
                          Icons.check,
                          size: 26,
                          color: Theme.of(context).colorScheme.onTertiary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
