import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/theme/tokens.dart';
import '../../data/owner_remote.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';

export '../../ui/charts.dart';

/// The owner panel's server calls, made with the signed-in owner's tokens.
extension OwnerContext on BuildContext {
  OwnerApi get ownerApi => OwnerApi(app.auth.api);
}

EdgeInsets ownerListPadding(BuildContext context) =>
    EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xxl + MediaQuery.paddingOf(context).bottom);

/// Runs a server action and shows its error as a message; returns true when it worked.
Future<bool> ownerAct(BuildContext context, Future<void> Function() action, {String? done}) async {
  try {
    await action();
    if (done != null && context.mounted) context.showMessage(done);
    return true;
  } catch (e) {
    if (context.mounted) context.showMessage(errorText(context.l10n, e));
    return false;
  }
}

/// Asks before something that is hard to undo (blocking, cancelling a payment, deleting).
Future<bool> ownerConfirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  bool danger = true,
}) async {
  final l = context.l10n;
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l.cancel)),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: context.palette.danger) : null,
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Loads something once, shows a spinner, an error with "retry", then the content.
class OwnerLoader<T> extends StatefulWidget {
  const OwnerLoader({super.key, required this.load, required this.builder});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;

  @override
  State<OwnerLoader<T>> createState() => _OwnerLoaderState<T>();
}

class _OwnerLoaderState<T> extends State<OwnerLoader<T>> {
  T? _data;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.load();
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final data = _data;
    if (data != null) {
      // A reload keeps the old content on screen, a little faded: no flash, no jump.
      return AnimatedOpacity(
        opacity: _loading ? 0.6 : 1,
        duration: AppMotion.of(context, AppMotion.fast),
        child: widget.builder(context, data, _reload),
      );
    }
    if (_error != null) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: l.loadFailed,
        hint: errorText(l, _error!),
        actionLabel: l.retry,
        onAction: _reload,
      );
    }
    return const Center(child: CircularProgressIndicator());
  }
}

/// A headline number: label, then the value in semibold proportional figures.
class OwnerStatTile extends StatelessWidget {
  const OwnerStatTile({super.key, required this.label, required this.value, this.caption, this.onTap});

  final String label;
  final String value;
  final String? caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tile = SurfaceCard(
      padding: const EdgeInsets.all(AppSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall?.copyWith(color: p.textSecondary),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, maxLines: 1, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.3)),
          ),
          if (caption != null) ...[
            const SizedBox(height: 4),
            Text(
              caption!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall?.copyWith(color: p.textTertiary),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      label: [label, value, ?caption].join(', '),
      excludeSemantics: true,
      button: onTap != null,
      child: onTap == null ? tile : Pressable(onTap: onTap!, child: tile),
    );
  }
}

/// Tiles two (or four, on a wide screen) to a row.
class OwnerTileGrid extends StatelessWidget {
  const OwnerTileGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final columns = c.maxWidth >= 560 ? 4 : 2;
        final width = (c.maxWidth - (columns - 1) * AppSpace.md) / columns;
        return Wrap(
          spacing: AppSpace.md,
          runSpacing: AppSpace.md,
          children: [for (final child in children) SizedBox(width: width, child: child)],
        );
      },
    );
  }
}

String subscriptionLabel(AppLocalizations l, SubscriptionState state) => switch (state) {
  SubscriptionState.paid => l.subStatePaid,
  SubscriptionState.ending => l.subStateEnding,
  SubscriptionState.grace => l.subStateGrace,
  SubscriptionState.expired => l.subStateExpired,
  SubscriptionState.blocked => l.subStateBlocked,
  SubscriptionState.pending => l.subStatePending,
};

/// A shop's paying state: icon + words + colour (never colour alone).
class SubscriptionBadge extends StatelessWidget {
  const SubscriptionBadge(this.subscription, {super.key});

  final SubscriptionInfo subscription;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final (icon, color) = switch (subscription.state) {
      SubscriptionState.paid => (Icons.check_circle_rounded, p.ok),
      SubscriptionState.ending => (Icons.schedule_rounded, p.warn),
      SubscriptionState.grace => (Icons.warning_amber_rounded, p.danger),
      SubscriptionState.expired => (Icons.visibility_off_rounded, p.danger),
      SubscriptionState.blocked => (Icons.block_rounded, p.danger),
      SubscriptionState.pending => (Icons.hourglass_empty_rounded, p.textSecondary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              subscriptionLabel(l, subscription.state),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall?.copyWith(color: p.text, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row with a leading icon, a title, an optional count and a chevron.
class OwnerMenuRow extends StatelessWidget {
  const OwnerMenuRow({super.key, required this.icon, required this.title, required this.onTap, this.trailing, this.color});

  final IconData icon;
  final String title;
  final String? trailing;
  final Color? color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Pressable(
      semanticLabel: [title, ?trailing].join(', '),
      onTap: onTap,
      child: SurfaceCard(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: color ?? p.textSecondary),
            const SizedBox(width: AppSpace.md),
            Expanded(child: Text(title, style: context.text.titleSmall)),
            if (trailing != null) ...[
              Text(trailing!, style: context.text.labelLarge?.copyWith(color: p.textSecondary)),
              const SizedBox(width: 4),
            ],
            Icon(Icons.chevron_right_rounded, color: p.textTertiary),
          ],
        ),
      ),
    );
  }
}
