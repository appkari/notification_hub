import 'dart:typed_data' show Uint8List;

import 'package:material_ui/material_ui.dart';

import '../services/icon_cache_service.dart' show IconCacheService;
import '../theme/app_theme.dart' show AppRadius;
import '../theme/gradients.dart' show AppGradients;

/// An app's icon as a rounded square. Falls back to the first letter of the
/// app name when no icon is cached.
class AppIcon extends StatefulWidget {
  const AppIcon({
    super.key,
    required this.packageName,
    required this.label,
    this.fallbackBytes,
    this.size = 36,
  });

  final String packageName;
  final String label;
  final Uint8List? fallbackBytes;
  final double size;

  @override
  State<AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<AppIcon> {
  late Future<Uint8List?> _icon;

  @override
  void initState() {
    super.initState();
    _icon = IconCacheService().getIcon(widget.packageName);
  }

  @override
  void didUpdateWidget(AppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageName != widget.packageName) {
      _icon = IconCacheService().getIcon(widget.packageName);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(
      widget.size * 0.25 < AppRadius.sm ? AppRadius.sm : widget.size * 0.25,
    );
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: ClipRRect(
        borderRadius: radius,
        child: FutureBuilder<Uint8List?>(
          future: _icon,
          builder: (context, snapshot) {
            final bytes = snapshot.data ?? widget.fallbackBytes;
            if (bytes != null) {
              return Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => _monogram(scheme),
              );
            }
            return _monogram(scheme);
          },
        ),
      ),
    );
  }

  Widget _monogram(ColorScheme scheme) {
    final letter =
        widget.label.trim().isEmpty
            ? '?'
            : widget.label.trim().characters.first.toUpperCase();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: AppGradients.forKey(widget.packageName, scheme.brightness),
      ),
      child: Center(
        child: Text(
          letter,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            fontSize: widget.size * 0.42,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
