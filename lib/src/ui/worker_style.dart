import 'package:flutter/material.dart';

/// The worker app's colours. Amber marks the action to take and the
/// delivery point, green "online" and the pick-up point, blue only the
/// worker's own position.
abstract final class WorkerColors {
  static const ink = Color(0xFF111614);
  static const background = Color(0xFFF3F4F1);
  static const surface = Color(0xFFFFFFFF);
  static const muted = Color(0xFF545D59);
  static const line = Color(0xFFDADDD8);
  static const divider = Color(0xFFEEF0EC);
  static const green = Color(0xFF0F7B50);
  static const greenText = Color(0xFF0B6B45);
  static const greenTint = Color(0xFFE2F1E9);
  static const amber = Color(0xFFFFB61E);
  static const amberTint = Color(0xFFFFF1D2);
  static const red = Color(0xFFB3261E);
  static const you = Color(0xFF1A73E8);

  /// The job offer's dark takeover.
  static const night = Color(0xFF111614);
  static const nightCard = Color(0xFF1C2421);
  static const nightMuted = Color(0xFFA9B2AE);
}

/// A theme for the worker screens, built on these colours.
ThemeData workerTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: WorkerColors.green,
    primary: WorkerColors.ink,
    onPrimary: Colors.white,
    surface: WorkerColors.surface,
    error: WorkerColors.red,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: WorkerColors.background,
    textTheme: const TextTheme(
      headlineLarge: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.5, color: WorkerColors.ink),
      headlineMedium: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: WorkerColors.ink),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: WorkerColors.ink),
      bodyLarge: TextStyle(fontSize: 16, height: 1.5, color: WorkerColors.ink),
      bodyMedium: TextStyle(fontSize: 14, color: WorkerColors.ink),
      bodySmall: TextStyle(fontSize: 13, color: WorkerColors.muted),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: WorkerColors.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: WorkerColors.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: WorkerColors.line)),
    ),
  );
}

/// The round "P" (pick-up) or "D" (delivery) badge.
class PlaceBadge extends StatelessWidget {
  const PlaceBadge.pickup({super.key, this.size = 24}) : delivery = false;
  const PlaceBadge.delivery({super.key, this.size = 24}) : delivery = true;

  final bool delivery;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: delivery ? WorkerColors.amber : WorkerColors.green,
          shape: BoxShape.circle,
        ),
        child: Text(
          delivery ? 'D' : 'P',
          style: TextStyle(
            color: delivery ? WorkerColors.ink : Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: size * 0.45,
          ),
        ),
      );
}

/// A full-width pill button: [filled] for the main action, outlined for
/// the secondary one.
class WorkerButton extends StatelessWidget {
  const WorkerButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.filled = true,
    this.color = WorkerColors.ink,
    this.foreground,
    this.height = 64,
    this.busy = false,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool filled;
  final Color color;
  final Color? foreground;
  final double height;
  final bool busy;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final fg = foreground ?? (filled ? Colors.white : color);
    final child = busy
        ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: fg))
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[icon!, const SizedBox(width: 10)],
              Text(label),
            ],
          );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(height / 2));
    final textStyle = TextStyle(fontSize: height >= 60 ? 18 : 16, fontWeight: FontWeight.w700);
    final size = Size.fromHeight(height);
    return filled
        ? FilledButton(
            onPressed: busy ? null : onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: color,
              foregroundColor: fg,
              disabledBackgroundColor: color.withValues(alpha: 0.5),
              disabledForegroundColor: fg,
              minimumSize: size,
              shape: shape,
              textStyle: textStyle,
            ),
            child: child,
          )
        : OutlinedButton(
            onPressed: busy ? null : onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: fg,
              side: BorderSide(color: color, width: 2),
              minimumSize: size,
              shape: shape,
              textStyle: textStyle,
            ),
            child: child,
          );
  }
}

/// A floating white pill over the map.
class MapChip extends StatelessWidget {
  const MapChip({super.key, required this.child, this.color = WorkerColors.surface});

  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) => Material(
        color: color,
        elevation: 3,
        shadowColor: Colors.black26,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(mainAxisSize: MainAxisSize.min, children: [child]),
        ),
      );
}
