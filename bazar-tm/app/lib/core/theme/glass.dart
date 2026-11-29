import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Frosted glass: blurs what is behind, tints it, adds a 1 px rim and a soft top highlight.
/// Used only for floating layers (navigation bar, bars over content) — cards in lists stay
/// translucent without blur so weak phones scroll smoothly.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = AppRadii.lg,
    this.padding = EdgeInsets.zero,
    this.blur = 14,
    this.shadow = true,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: shadow ? [BoxShadow(color: p.shadow, blurRadius: 30, offset: const Offset(0, 12))] : null,
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.glass,
              borderRadius: shape,
              border: Border.all(color: p.lineStrong),
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Flat page background. A plain solid fill — no glow, no gradient: cleaner, firmer, and cheaper
/// to paint on weak phones. Kept as a widget so screens need no change.
class GlowBackground extends StatelessWidget {
  const GlowBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(color: AppPalette.of(context).background, child: child);
  }
}
