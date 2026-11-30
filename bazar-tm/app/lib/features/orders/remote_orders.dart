import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/api/api_client.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/catalog.dart' show Paged;
import '../../data/models.dart';
import '../../data/orders_remote.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/api_errors.dart';
import '../../ui/cards.dart' show LoadMoreFooter;
import '../../ui/common.dart';
import '../reviews/reviews_ui.dart';
import '../../ui/photos.dart';
import '../chat/chat_screen.dart';
import '../profile/login_screen.dart';
import 'orders_screen.dart' show OrderTimeline;

/// An order in a list: number, status, shop (or the customer, for the shop), first photo, total.
class RemoteOrderCard extends StatelessWidget {
  const RemoteOrderCard({super.key, required this.order, required this.onTap});

  final RemoteOrderSummary order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return Pressable(
      semanticLabel: l.orderNumber('${order.number}'),
      onTap: onTap,
      child: SurfaceCard(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(l.orderNumber('${order.number}'), style: context.text.titleSmall)),
                StatusChip(order.status),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${order.customerName ?? order.shopName} · ${relativeDay(context, order.createdAt)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall?.copyWith(color: p.textTertiary),
            ),
            const SizedBox(height: AppSpace.md),
            Row(
              children: [
                SizedBox(width: 44, height: 44, child: _Thumb(order.firstPhotoUrl, radius: AppRadii.sm)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    order.firstTitle ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    PriceText(order.total),
                    Text(l.productsCount(order.itemCount), style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A product photo of an order, or a calm placeholder when the product had none.
class _Thumb extends StatelessWidget {
  const _Thumb(this.url, {required this.radius});

  final String? url;
  final double radius;

  @override
  Widget build(BuildContext context) {
    if (url != null) return NetPhoto(url!, radius: radius);
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(color: p.surfaceRaised, borderRadius: BorderRadius.circular(radius)),
      child: Center(child: Icon(Icons.inventory_2_outlined, size: 20, color: p.textTertiary)),
    );
  }
}

/// The buyer's orders on the server, newest first, page by page. A guest is invited to sign in.
class RemoteOrdersPage extends StatefulWidget {
  const RemoteOrdersPage({super.key});

  @override
  State<RemoteOrdersPage> createState() => _RemoteOrdersPageState();
}

class _RemoteOrdersPageState extends State<RemoteOrdersPage> {
  late final _list = OrdersList(load: (offset) => context.app.ordersApi.mine(offset: offset));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.app.auth.signedIn) _list.reload();
    });
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final app = context.app;
    return PageScaffold(
      title: l.ordersTitle,
      body: ListenableBuilder(
        listenable: Listenable.merge([_list, app.auth]),
        builder: (context, _) {
          if (!app.auth.signedIn) {
            return EmptyState(
              icon: Icons.receipt_long_outlined,
              title: l.signInForOrders,
              actionLabel: l.signIn,
              onAction: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LoginScreen()));
                if (mounted && app.auth.signedIn) await _list.reload();
              },
            );
          }
          return _list.build(
            context,
            empty: EmptyState(
              icon: Icons.receipt_long_outlined,
              title: l.ordersEmpty,
              actionLabel: l.goToCatalog,
              onAction: () => context.openCatalog(),
            ),
            onOpen: (order) => openRemoteOrder(context, order.id, forShop: false, onChanged: _list.reload),
          );
        },
      ),
    );
  }
}

/// Opens an order's page; [onChanged] runs when the person comes back (the status may have moved).
Future<void> openRemoteOrder(BuildContext context, String id, {required bool forShop, Future<void> Function()? onChanged}) async {
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => RemoteOrderScreen(orderId: id, forShop: forShop),
    ),
  );
  await onChanged?.call();
}

/// Orders loaded page by page, with pull-to-refresh and "load more" at the end.
/// Used by the buyer's list and by the shop's tab.
class OrdersList extends ChangeNotifier {
  OrdersList({required this._load});

  Future<Paged<RemoteOrderSummary>> Function(int offset) _load;
  final List<RemoteOrderSummary> items = [];
  bool loading = false;
  bool loadingMore = false;
  bool moreFailed = false;
  bool hasMore = false;
  bool loaded = false;
  Object? error;
  int _generation = 0;
  bool _disposed = false;

  /// Another filter: the next [reload] uses it.
  set source(Future<Paged<RemoteOrderSummary>> Function(int offset) load) => _load = load;

  Future<void> reload() async {
    final generation = ++_generation;
    loading = true;
    error = null;
    _notify();
    try {
      final page = await _load(0);
      if (generation != _generation) return;
      items
        ..clear()
        ..addAll(page.items);
      hasMore = page.hasMore;
      loaded = true;
    } catch (e) {
      if (generation == _generation) error = e;
    } finally {
      if (generation == _generation) {
        loading = false;
        _notify();
      }
    }
  }

  Future<void> loadMore() async {
    if (!hasMore || loading || loadingMore) return;
    final generation = _generation;
    loadingMore = true;
    moreFailed = false;
    _notify();
    try {
      final page = await _load(items.length);
      if (generation != _generation) return;
      items.addAll(page.items);
      hasMore = page.hasMore;
    } catch (_) {
      if (generation == _generation) moreFailed = true;
    } finally {
      if (generation == _generation) {
        loadingMore = false;
        _notify();
      }
    }
  }

  Widget build(BuildContext context, {required Widget empty, required void Function(RemoteOrderSummary order) onOpen, Widget? header}) {
    final l = context.l10n;
    if (!loaded && error == null) return const Center(child: CircularProgressIndicator());
    if (!loaded && error != null) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: l.loadFailed,
        hint: errorText(l, error!),
        actionLabel: l.retry,
        onAction: reload,
      );
    }
    return RefreshIndicator(
      onRefresh: reload,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.extentAfter < 400) loadMore();
          return false;
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xxl + MediaQuery.paddingOf(context).bottom),
          children: [
            ?header,
            if (loading) const LinearProgressIndicator(minHeight: 2),
            if (items.isEmpty && !loading) empty,
            for (final order in items) ...[RemoteOrderCard(order: order, onTap: () => onOpen(order)), const SizedBox(height: AppSpace.md)],
            LoadMoreFooter(loading: loadingMore, failed: moreFailed, onRetry: loadMore),
          ],
        ),
      ),
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// One order from the server. The buyer sees the shop and may cancel while the order is new;
/// the shop sees the customer's contacts and moves the order on (cancel needs a reason).
/// Buttons come from the order's [RemoteOrder.actions]: the server decides what is allowed.
class RemoteOrderScreen extends StatefulWidget {
  const RemoteOrderScreen({super.key, required this.orderId, required this.forShop});

  final String orderId;
  final bool forShop;

  @override
  State<RemoteOrderScreen> createState() => _RemoteOrderScreenState();
}

class _RemoteOrderScreenState extends State<RemoteOrderScreen> {
  RemoteOrder? _order;
  Object? _error;
  bool _busy = false;

  OrdersApi get _api => context.app.ordersApi;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final order = widget.forShop ? await _api.shopOrder(widget.orderId) : await _api.mineOne(widget.orderId);
      if (mounted) setState(() => _order = order);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Runs a change on the server; if the order moved meanwhile (the other side acted), reloads it.
  Future<void> _change(Future<RemoteOrder> Function() action) async {
    final l = context.l10n;
    final watch = context.app.sellerOrders;
    setState(() => _busy = true);
    try {
      final order = await action();
      if (!mounted) return;
      setState(() => _order = order);
      if (widget.forShop) await watch.refresh();
    } on ApiException catch (e) {
      if (!mounted) return;
      context.showMessage(errorText(l, e));
      if (e.code == 'invalid_status_change') await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel(RemoteOrder order) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _CancelDialog(reasonRequired: widget.forShop),
    );
    if (reason == null || !mounted) return;
    await _change(() => widget.forShop ? _api.move(order.id, OrderStatus.cancelled, reason: reason) : _api.cancel(order.id, reason));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final order = _order;
    return PageScaffold(
      title: order == null ? l.ordersTitle : l.orderNumber('${order.number}'),
      body: order == null
          ? (_error == null
                ? const Center(child: CircularProgressIndicator())
                : EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: l.loadFailed,
                    hint: errorText(l, _error!),
                    actionLabel: l.retry,
                    onAction: _load,
                  ))
          : RefreshIndicator(onRefresh: _load, child: _body(context, order)),
    );
  }

  Widget _body(BuildContext context, RemoteOrder order) {
    final l = context.l10n;
    final p = context.palette;
    final moves = order.actions.where((a) => a != OrderStatus.cancelled).toList();
    final canCancel = order.actions.contains(OrderStatus.cancelled);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xxl + MediaQuery.paddingOf(context).bottom),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${formatDate(order.createdAt)}, ${formatTime(order.createdAt)} · ${widget.forShop ? order.customerName : order.shopName}',
                style: context.text.bodySmall?.copyWith(color: p.textTertiary),
              ),
            ),
            StatusChip(order.status),
          ],
        ),
        const SizedBox(height: AppSpace.lg),
        OrderTimeline(status: order.status),
        if (order.status == OrderStatus.cancelled) ...[
          const SizedBox(height: AppSpace.md),
          InfoNote(
            [
              order.cancelledByShop == true ? l.cancelledByShop : l.cancelledByBuyer,
              if ((order.cancelReason ?? '').isNotEmpty) order.cancelReason!,
            ].join(': '),
            icon: Icons.block_rounded,
          ),
        ],
        // Day 8: after the order is handed over the buyer rates it; both sides see the review.
        if (order.status == OrderStatus.delivered && (order.canReview || order.review != null)) ...[
          const SizedBox(height: AppSpace.lg),
          OrderReviewBlock(order: order, forShop: widget.forShop, onChanged: _load),
        ],
        const SizedBox(height: AppSpace.lg),
        FieldLabel(widget.forShop ? l.customer : l.deliveryContact),
        SurfaceCard(
          padding: const EdgeInsets.all(AppSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(order.customerName, style: context.text.titleSmall),
              const SizedBox(height: 2),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      formatPhone(order.customerPhone),
                      style: context.text.bodyMedium?.copyWith(color: p.textSecondary),
                    ),
                  ),
                  if (widget.forShop)
                    IconButton(
                      tooltip: l.copy,
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: order.customerPhone));
                        if (context.mounted) context.showMessage(l.copied);
                      },
                    ),
                ],
              ),
              const SizedBox(height: AppSpace.xs),
              Text(order.address, style: context.text.bodyMedium),
              if (order.comment.isNotEmpty) ...[
                const SizedBox(height: AppSpace.xs),
                Text(order.comment, style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        FieldLabel(l.productsTab),
        for (final item in order.items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                SizedBox(width: 48, height: 48, child: _Thumb(item.photoUrl, radius: AppRadii.md)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.bodyMedium),
                      Text(
                        [item.color, item.size, '${formatTmt(item.price)} × ${item.qty}'].whereType<String>().join(' · '),
                        style: context.text.bodySmall?.copyWith(color: p.textTertiary),
                      ),
                    ],
                  ),
                ),
                Text(formatTmt(item.total), style: context.text.titleSmall),
              ],
            ),
          ),
        const Divider(height: AppSpace.xl),
        Row(
          children: [
            Text(l.total, style: context.text.titleMedium?.copyWith(color: p.textSecondary)),
            const Spacer(),
            PriceText(order.total, style: context.text.titleLarge),
          ],
        ),
        const SizedBox(height: AppSpace.lg),
        for (final to in moves) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : () => _change(() => _api.move(order.id, to)),
              child: Text(switch (to) {
                OrderStatus.confirmed => l.markConfirmed,
                OrderStatus.shipping => l.markShipping,
                _ => l.markDelivered,
              }),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
        ],
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => widget.forShop
                ? openChatForOrder(context, orderId: order.id, number: order.number, total: order.total)
                : openChatWith(
                    context,
                    order.shopId,
                    card: ChatDraftCard.order(id: order.id, number: order.number, price: order.total),
                  ),
            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
            label: Text(widget.forShop ? l.writeToBuyer : l.chatWithSeller),
          ),
        ),
        if (canCancel)
          SizedBox(
            width: double.infinity,
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: p.danger),
              onPressed: _busy ? null : () => _cancel(order),
              child: Text(l.markCancelled),
            ),
          ),
        const SizedBox(height: AppSpace.lg),
        FieldLabel(l.orderHistory),
        for (final e in order.events.reversed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: orderStatusColor(p, e.status.index), shape: BoxShape.circle),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    [
                      '${_statusLabel(l, e.status)} · ${e.byShop ? l.byShop : l.byBuyer}',
                      '${formatDate(e.at)}, ${formatTime(e.at)}',
                      if ((e.note ?? '').isNotEmpty) e.note!,
                    ].join('\n'),
                    style: context.text.bodySmall,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static String _statusLabel(AppLocalizations l, OrderStatus s) => switch (s) {
    OrderStatus.created => l.statusNew,
    OrderStatus.confirmed => l.statusConfirmed,
    OrderStatus.shipping => l.statusShipping,
    OrderStatus.delivered => l.statusDelivered,
    OrderStatus.cancelled => l.statusCancelled,
  };
}

/// "Cancel the order?" with a reason: required for the shop (the buyer must know why), optional for the buyer.
class _CancelDialog extends StatefulWidget {
  const _CancelDialog({required this.reasonRequired});

  final bool reasonRequired;

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return AlertDialog(
      title: Text(l.cancelOrderQuestion),
      content: Form(
        key: _form,
        child: TextFormField(
          controller: _reason,
          autofocus: true,
          maxLength: 300,
          minLines: 1,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: widget.reasonRequired ? l.cancelReasonLabel : l.cancelReasonOptional,
            helperText: widget.reasonRequired ? l.cancelReasonShopHint : null,
          ),
          validator: (v) => widget.reasonRequired && (v == null || v.trim().isEmpty) ? l.requiredField : null,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.keepOrder)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: p.danger),
          onPressed: () {
            if (_form.currentState!.validate()) Navigator.pop(context, _reason.text.trim());
          },
          child: Text(l.markCancelled),
        ),
      ],
    );
  }
}
