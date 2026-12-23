import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// A translucent "glass" surface: a very light black/white wash with a thin
/// border, optionally blurred behind. Used for every GUI block so the video
/// and the text stay the only solid things on screen.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = 16,
    this.blur = 0,
    this.padding,
    this.margin,
    this.color = AppTheme.glassLow,
    this.gradient,
    this.border,
    this.borderRadius,
  });

  final Widget child;

  /// Corner radius used when [borderRadius] is null.
  final double radius;

  /// Backdrop blur in logical pixels. 0 disables the blur.
  final double blur;

  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// Flat fill, ignored when [gradient] is set.
  final Color? color;
  final Gradient? gradient;

  /// Thin outline. Defaults to a hairline white border.
  final Border? border;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final br = borderRadius ?? BorderRadius.circular(radius);

    Widget content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: gradient == null ? color : null,
        gradient: gradient,
        borderRadius: br,
        border: border ?? Border.all(color: AppTheme.glassBorder, width: 0.6),
      ),
      child: child,
    );

    if (blur > 0) {
      content = BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: content,
      );
    }

    return Container(
      margin: margin,
      child: ClipRRect(borderRadius: br, child: content),
    );
  }
}

/// Small translucent pill with an icon and a label (like/share/quality...).
class GlassPill extends StatelessWidget {
  const GlassPill({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.active = false,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final fg = active ? AppTheme.accent : AppTheme.textPrimary;
    return GestureDetector(
      onTap: onTap,
      child: GlassPanel(
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        color: active ? const Color(0x33FF0000) : AppTheme.glassLow,
        border: Border.all(
          color: active ? const Color(0x4DFF0000) : AppTheme.glassBorder,
          width: 0.6,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: iconColor ?? fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
