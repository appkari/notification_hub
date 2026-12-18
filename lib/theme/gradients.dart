import 'package:material_ui/material_ui.dart';

/// Brand gradients. One family (coral to pink to violet) is used everywhere
/// so the colour reads as a single system, not scattered decoration.
class AppGradients {
  AppGradients._();

  static const _light = [
    Color(0xFFFF6A3D),
    Color(0xFFF2306E),
    Color(0xFF7C4DFF),
  ];
  static const _dark = [
    Color(0xFFFF8A5C),
    Color(0xFFFF5C9A),
    Color(0xFF9C7BFF),
  ];

  static List<Color> colors(Brightness b) =>
      b == Brightness.dark ? _dark : _light;

  /// The main brand sweep, for buttons, markers and headline text.
  static LinearGradient brand(Brightness b) => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: colors(b),
  );

  /// Page wash: a soft glow in the top corners that fades into the surface.
  static BoxDecoration aurora(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = colors(scheme.brightness);
    final dark = scheme.brightness == Brightness.dark;
    final a = dark ? 0.26 : 0.20;
    return BoxDecoration(
      gradient: RadialGradient(
        center: const Alignment(-1.0, -1.1),
        radius: 1.25,
        colors: [
          c[0].withValues(alpha: a),
          scheme.surface.withValues(alpha: 0),
        ],
      ),
    );
  }

  /// Second glow, top right, layered over [aurora].
  static BoxDecoration auroraRight(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = colors(scheme.brightness);
    final dark = scheme.brightness == Brightness.dark;
    return BoxDecoration(
      gradient: RadialGradient(
        center: const Alignment(1.1, -0.9),
        radius: 1.0,
        colors: [
          c[2].withValues(alpha: dark ? 0.20 : 0.12),
          scheme.surface.withValues(alpha: 0),
        ],
      ),
    );
  }

  static const _pairs = [
    [Color(0xFFFF7A45), Color(0xFFF2306E)], // coral to pink
    [Color(0xFFF2306E), Color(0xFFB02EDB)], // pink to magenta
    [Color(0xFFB02EDB), Color(0xFF6D4CFF)], // magenta to violet
    [Color(0xFF6D4CFF), Color(0xFF2F7BFF)], // violet to blue
    [Color(0xFF2F7BFF), Color(0xFF12B5C9)], // blue to teal
    [Color(0xFFFF9A3D), Color(0xFFFF4F5E)], // amber to red
  ];

  /// A stable gradient per app, picked from the package name. Pairs stay in
  /// the brand family so the list never turns into a rainbow.
  static LinearGradient forKey(String key, Brightness b) {
    var h = 0;
    for (final u in key.codeUnits) {
      h = (h * 31 + u) & 0x7fffffff;
    }
    final pair = _pairs[h % _pairs.length];
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: pair,
    );
  }
}

/// Paints [child] with the brand gradient. For headline text and icons.
class GradientText extends StatelessWidget {
  const GradientText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (rect) => AppGradients.brand(b).createShader(rect),
      child: Text(text, style: style?.copyWith(color: Colors.white)),
    );
  }
}

/// A full-screen page background with the aurora glow behind [child].
class AuroraBackground extends StatelessWidget {
  const AuroraBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: DecoratedBox(
        decoration: AppGradients.aurora(context),
        child: DecoratedBox(
          decoration: AppGradients.auroraRight(context),
          child: child,
        ),
      ),
    );
  }
}
