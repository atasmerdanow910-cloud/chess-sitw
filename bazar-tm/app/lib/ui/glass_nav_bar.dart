import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../core/theme/tokens.dart';

class NavItem {
  const NavItem({required this.icon, required this.activeIcon, required this.label, this.badgeSource, this.badgeCount});

  final IconData icon;
  final IconData activeIcon;
  final String label;

  /// Optional counter (cart items, unread chats); only the badge rebuilds when [badgeSource] changes.
  final Listenable? badgeSource;
  final int Function()? badgeCount;
}

/// Solid bottom tab bar, docked to the edge with a firm top line — not a floating pill.
/// A capsule slides under the active tab with a spring. No blur: lighter on weak phones.
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({super.key, required this.items, required this.index, required this.onTap});

  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.glass,
        border: Border(top: BorderSide(color: p.lineStrong)),
        boxShadow: [BoxShadow(color: p.shadow, blurRadius: 18, offset: const Offset(0, -6))],
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: SizedBox(
          height: 62,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth / items.length;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: AppMotion.of(context, AppMotion.slow),
                    curve: AppMotion.spring,
                    left: w * index + 10,
                    top: 9,
                    bottom: 9,
                    width: w - 20,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(AppRadii.md)),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          child: _Tab(item: items[i], selected: i == index, onTap: () => onTap(i)),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.item, required this.selected, required this.onTap});

  final NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = selected ? p.accent : p.textTertiary;
    final icon = AnimatedScale(
      scale: selected ? 1.08 : 1,
      duration: AppMotion.of(context, AppMotion.normal),
      curve: AppMotion.easeOut,
      child: Icon(selected ? item.activeIcon : item.icon, color: color, size: 24),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            item.badgeSource == null
                ? icon
                : ListenableBuilder(
                    listenable: item.badgeSource!,
                    builder: (context, child) {
                      final n = item.badgeCount!();
                      return Badge(isLabelVisible: n > 0, label: Text(n > 99 ? '99+' : '$n'), child: child);
                    },
                    child: icon,
                  ),
            const SizedBox(height: 3),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall?.copyWith(
                color: selected ? p.accent : p.textTertiary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
