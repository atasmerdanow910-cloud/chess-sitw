import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/owner_remote.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import '../../ui/photos.dart';
import '../shop/shop_screen.dart';
import 'owner_common.dart';

String _filterLabel(BuildContext context, ShopFilter f) {
  final l = context.l10n;
  return switch (f) {
    ShopFilter.all => l.filterAll,
    ShopFilter.paid => l.subStatePaid,
    ShopFilter.ending => l.subStateEnding,
    ShopFilter.grace => l.subStateGrace,
    ShopFilter.expired => l.subStateExpired,
    ShopFilter.blocked => l.subStateBlocked,
    ShopFilter.pending => l.subStatePending,
  };
}

/// "Оплачено до 30.12.2026 · осталось 3 дня" and the like, under a shop's name.
/// [withDate]: false where the paid-until date is already shown in large type above.
String subscriptionLine(BuildContext context, SubscriptionInfo s, {bool withDate = true}) {
  final l = context.l10n;
  final until = s.paidUntil == null || !withDate ? null : l.paidUntil(formatDate(s.paidUntil!));
  return switch (s.state) {
    SubscriptionState.paid || SubscriptionState.ending => [?until, if (s.daysLeft != null) l.daysLeft(s.daysLeft!)].join(' · '),
    SubscriptionState.grace => l.subGraceText(s.daysLeft ?? 0),
    SubscriptionState.expired || SubscriptionState.blocked => until ?? '',
    SubscriptionState.pending => '',
  };
}

/// All shops with their paying state; search by shop, trader or phone; filter by state.
class OwnerShopsTab extends StatefulWidget {
  const OwnerShopsTab({super.key, required this.filter});

  /// Set by the overview ("shops to pay" → the grace filter).
  final ValueNotifier<ShopFilter> filter;

  @override
  State<OwnerShopsTab> createState() => _OwnerShopsTabState();
}

class _OwnerShopsTabState extends State<OwnerShopsTab> with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  Timer? _debounce;
  List<AdminShop> _items = const [];
  int _total = 0;
  bool _loading = false;
  Object? _error;
  int _generation = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.filter.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.filter.removeListener(_load);
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.ownerApi.shops(filter: widget.filter.value, search: _search.text, offset: more ? _items.length : 0);
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = more ? [..._items, ...page.items] : page.items;
        _total = page.total;
      });
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = e);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _open(AdminShop shop) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => OwnerShopScreen(shopId: shop.id)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.l10n;
    final p = context.palette;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xs, AppSpace.lg, AppSpace.sm),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: l.searchShops, isDense: true),
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 400), _load);
            },
            onSubmitted: (_) => _load(),
          ),
        ),
        SizedBox(
          height: 40,
          child: ValueListenableBuilder(
            valueListenable: widget.filter,
            builder: (context, current, _) => ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
              children: [
                for (final f in ShopFilter.values) ...[
                  ChoiceChip(label: Text(_filterLabel(context, f)), selected: f == current, onSelected: (_) => widget.filter.value = f),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        Expanded(
          child: _error != null && _items.isEmpty
              ? EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: l.loadFailed,
                  hint: errorText(l, _error!),
                  actionLabel: l.retry,
                  onAction: _load,
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: ownerListPadding(context),
                    children: [
                      if (_loading && _items.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(AppSpace.xxl),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      if (!_loading && _items.isEmpty) EmptyState(icon: Icons.storefront_outlined, title: l.shopsEmpty),
                      for (final shop in _items) ...[_ShopRow(shop: shop, onTap: () => _open(shop)), const SizedBox(height: AppSpace.sm)],
                      if (_items.length < _total)
                        Center(
                          child: TextButton(onPressed: _loading ? null : () => _load(more: true), child: Text(l.showMore)),
                        ),
                      if (_items.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: AppSpace.sm),
                          child: Text(
                            '${formatNumber(_items.length)} / ${formatNumber(_total)}',
                            textAlign: TextAlign.center,
                            style: context.text.bodySmall?.copyWith(color: p.textTertiary),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _ShopLogo extends StatelessWidget {
  const _ShopLogo({required this.shop, this.size = 48});

  final AdminShop shop;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (shop.logoUrl != null) return SizedBox(width: size, height: size, child: NetPhoto(shop.logoUrl!, radius: 14));
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(14)),
      child: Text(shop.name.characters.first.toUpperCase(), style: context.text.titleMedium?.copyWith(color: p.accent)),
    );
  }
}

class _ShopRow extends StatelessWidget {
  const _ShopRow({required this.shop, required this.onTap});

  final AdminShop shop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final line = subscriptionLine(context, shop.subscription);
    final who = [?shop.ownerName, if (shop.ownerPhone != null) formatPhone(shop.ownerPhone!)].join(' · ');
    return Pressable(
      semanticLabel: shop.name,
      onTap: onTap,
      child: SurfaceCard(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ShopLogo(shop: shop),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(shop.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                      ),
                      if (shop.verified) ...[const SizedBox(width: 4), const VerifiedBadge()],
                    ],
                  ),
                  if (who.isNotEmpty)
                    Text(
                      who,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                    ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SubscriptionBadge(shop.subscription),
                      Text(shop.plan.name(context.locale), style: context.text.labelSmall?.copyWith(color: p.textSecondary)),
                      if (shop.founder) Text('· ${l.founderBadge}', style: context.text.labelSmall?.copyWith(color: p.textSecondary)),
                    ],
                  ),
                  if (line.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(line, style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: p.textTertiary),
          ],
        ),
      ),
    );
  }
}

/// One shop: its paying state, payments, plan, founder price, blocking.
class OwnerShopScreen extends StatefulWidget {
  const OwnerShopScreen({super.key, required this.shopId});

  final String shopId;

  @override
  State<OwnerShopScreen> createState() => _OwnerShopScreenState();
}

class _OwnerShopScreenState extends State<OwnerShopScreen> {
  AdminShop? _shop;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final shop = await context.ownerApi.shop(widget.shopId);
      if (mounted) setState(() => _shop = shop);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _change(Future<AdminShop> Function() action, {String? done}) async {
    setState(() => _busy = true);
    await ownerAct(context, () async {
      final shop = await action();
      if (mounted) setState(() => _shop = shop);
    }, done: done);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pay(AdminShop shop) async {
    final l = context.l10n;
    final updated = await showModalBottomSheet<AdminShop>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PaymentSheet(shop: shop),
    );
    if (updated != null && mounted) {
      setState(() => _shop = updated);
      context.showMessage(l.paymentSaved);
    }
  }

  Future<void> _cancel(AdminShop shop, PaymentInfo payment) async {
    final l = context.l10n;
    if (!await ownerConfirm(context, title: l.cancelPaymentQuestion, text: l.cancelPaymentText, action: l.cancelPayment)) return;
    if (mounted) await _change(() => context.ownerApi.cancelPayment(shop.id, payment.id));
  }

  Future<void> _block(AdminShop shop) async {
    final l = context.l10n;
    if (!shop.blocked && !await ownerConfirm(context, title: l.blockShopQuestion, text: l.blockShopText, action: l.blockShop)) return;
    if (mounted) await _change(() => context.ownerApi.updateShop(shop.id, blocked: !shop.blocked));
  }

  Future<void> _plan(AdminShop shop) async {
    final plans = await context.ownerApi.plans().catchError((Object e) {
      if (mounted) context.showMessage(errorText(context.l10n, e));
      return <PlanInfo>[];
    });
    if (!mounted || plans.isEmpty) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => RadioGroup<String>(
        groupValue: shop.plan.id,
        onChanged: (id) => Navigator.pop(sheet, id),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.sm),
              child: Text(context.l10n.changePlan, style: context.text.titleMedium),
            ),
            for (final plan in plans.where((p) => p.isActive))
              RadioListTile<String>(value: plan.id, title: Text(plan.name(context.locale)), subtitle: Text(_planLine(context, plan))),
          ],
        ),
      ),
    );
    if (chosen != null && chosen != shop.plan.id && mounted) await _change(() => context.ownerApi.updateShop(shop.id, planId: chosen));
  }

  Future<void> _openPage(AdminShop shop) async {
    final navigator = Navigator.of(context);
    await ownerAct(context, () async {
      final page = await context.app.catalog.shop(shop.id);
      await navigator.push(MaterialPageRoute<void>(builder: (_) => ShopScreen(shop: page)));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final shop = _shop;
    if (shop == null) {
      return PageScaffold(
        title: l.ownerShops,
        body: _error != null
            ? EmptyState(
                icon: Icons.cloud_off_rounded,
                title: l.loadFailed,
                hint: errorText(l, _error!),
                actionLabel: l.retry,
                onAction: _load,
              )
            : const Center(child: CircularProgressIndicator()),
      );
    }
    final s = shop.subscription;
    final latest = shop.payments.where((x) => !x.cancelled).firstOrNull;
    final limit = shop.plan.productLimit;
    return PageScaffold(
      title: shop.name,
      body: AbsorbPointer(
        absorbing: _busy,
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: ownerListPadding(context),
            children: [
              SurfaceCard(
                child: Row(
                  children: [
                    _ShopLogo(shop: shop, size: 56),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(shop.name, style: context.text.titleMedium),
                          if (shop.ownerName != null) Text('${l.shopOwner}: ${shop.ownerName}', style: context.text.bodyMedium),
                          if (shop.ownerPhone != null)
                            InkWell(
                              onTap: () async {
                                await Clipboard.setData(ClipboardData(text: shop.ownerPhone!));
                                if (context.mounted) context.showMessage(l.copied);
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(formatPhone(shop.ownerPhone!), style: context.text.bodyMedium?.copyWith(color: p.accent)),
                                    const SizedBox(width: 4),
                                    Icon(Icons.copy_rounded, size: 14, color: p.accent),
                                  ],
                                ),
                              ),
                            ),
                          Text(
                            limit == null ? l.productsCount(shop.productCount) : l.productsOfLimit(shop.productCount, limit),
                            style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.md),
              SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Align(alignment: Alignment.centerLeft, child: SubscriptionBadge(s)),
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Text(shop.plan.name(context.locale), style: context.text.labelLarge?.copyWith(color: p.textSecondary)),
                      ],
                    ),
                    const SizedBox(height: AppSpace.md),
                    if (s.paidUntil != null) Text(l.paidUntil(formatDate(s.paidUntil!)), style: context.text.titleLarge),
                    if (subscriptionLine(context, s, withDate: false).isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(subscriptionLine(context, s, withDate: false), style: context.text.bodyMedium?.copyWith(color: p.textSecondary)),
                    ],
                    const SizedBox(height: AppSpace.lg),
                    if (!shop.blocked && shop.status != 'pending')
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => _pay(shop),
                          icon: const Icon(Icons.payments_outlined),
                          label: Text(l.acceptPayment),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.xl),
              Text(l.paymentHistory, style: context.text.titleLarge),
              const SizedBox(height: AppSpace.md),
              if (shop.payments.isEmpty) InfoNote(l.paymentsEmpty),
              for (final pay in shop.payments) ...[
                _PaymentRow(payment: pay, canCancel: pay.id == latest?.id, onCancel: () => _cancel(shop, pay)),
                const SizedBox(height: AppSpace.sm),
              ],
              const SizedBox(height: AppSpace.lg),
              SurfaceCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.swap_vert_rounded),
                        title: Text(l.changePlan),
                        subtitle: Text(_planLine(context, shop.plan)),
                        onTap: () => _plan(shop),
                      ),
                      _FounderTile(
                        shop: shop,
                        onChanged: (v) => _change(() => context.ownerApi.updateShop(shop.id, founder: v)),
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.verified_outlined),
                        title: Text(l.verifiedSeller),
                        subtitle: Text(l.verifiedHint),
                        value: shop.verified,
                        onChanged: (v) => _change(() => context.ownerApi.updateShop(shop.id, verified: v)),
                      ),
                      if (s.state != SubscriptionState.pending)
                        ListTile(leading: const Icon(Icons.open_in_new_rounded), title: Text(l.openShopPage), onTap: () => _openPage(shop)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.lg),
              OutlinedButton.icon(
                style: shop.blocked ? null : OutlinedButton.styleFrom(foregroundColor: p.danger),
                onPressed: () => _block(shop),
                icon: Icon(shop.blocked ? Icons.lock_open_rounded : Icons.block_rounded),
                label: Text(shop.blocked ? l.unblockShop : l.blockShop),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _planLine(BuildContext context, PlanInfo plan) {
  final l = context.l10n;
  final limit = plan.productLimit == null ? l.noLimit : l.productsCount(plan.productLimit!);
  return '${l.perMonth(formatTmt(plan.price))} · $limit';
}

/// The "founder" price for the first traders, with how many of its places are taken.
class _FounderTile extends StatelessWidget {
  const _FounderTile({required this.shop, required this.onChanged});

  final AdminShop shop;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final owner = context.ownerApi;
    return OwnerLoader<(PlatformSettings, int)>(
      // Reloaded with the shop: the count changes when this switch does.
      key: ValueKey(shop.founder),
      load: () async {
        final results = await Future.wait([owner.settings(), owner.shops()]);
        return (results[0] as PlatformSettings, (results[1] as ({List<AdminShop> items, int total, int founders})).founders);
      },
      builder: (context, data, _) {
        final (settings, used) = data;
        return SwitchListTile(
          secondary: const Icon(Icons.workspace_premium_outlined),
          title: Text(l.founderPrice),
          subtitle: Text(l.founderHint(formatTmt(settings.founderPrice), settings.founderMonths, used, settings.founderSlots)),
          value: shop.founder,
          onChanged: onChanged,
        );
      },
    );
  }
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({required this.payment, required this.canCancel, required this.onCancel});

  final PaymentInfo payment;
  final bool canCancel;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final muted = payment.cancelled;
    final style = context.text.bodyMedium?.copyWith(
      decoration: muted ? TextDecoration.lineThrough : null,
      color: muted ? p.textTertiary : null,
    );
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.md, AppSpace.xs, AppSpace.md),
      child: Row(
        children: [
          Icon(
            payment.method == PaymentMethod.cash ? Icons.payments_outlined : Icons.account_balance_outlined,
            color: muted ? p.textTertiary : p.textSecondary,
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${formatTmt(payment.amount)} · ${l.monthsShort(payment.months)}',
                  style: style?.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(
                  '${formatDate(payment.createdAt)} · ${payment.method == PaymentMethod.cash ? l.paymentCash : l.paymentTransfer}',
                  style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                ),
                Text(
                  '${formatDate(payment.paidFrom)} – ${formatDate(payment.paidUntil)}',
                  style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                ),
                if (payment.note.isNotEmpty) Text(payment.note, style: context.text.bodySmall),
                if (muted) Text(l.paymentCancelled, style: context.text.labelSmall?.copyWith(color: p.danger)),
              ],
            ),
          ),
          if (canCancel)
            TextButton(
              onPressed: onCancel,
              child: Text(l.cancelPayment, style: TextStyle(color: p.danger)),
            ),
        ],
      ),
    );
  }
}

/// Calendar months, keeping the day when possible (31 Jan + 1 month = 28/29 Feb), like the server.
DateTime addMonths(DateTime date, int months) {
  final first = DateTime(date.year, date.month + months);
  final last = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, date.day > last ? last : date.day, date.hour, date.minute);
}

/// Records money the owner received from a trader: the plan, how many months, how much, how.
class PaymentSheet extends StatefulWidget {
  const PaymentSheet({super.key, required this.shop});

  final AdminShop shop;

  @override
  State<PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<PaymentSheet> {
  List<PlanInfo> _plans = const [];
  PlatformSettings? _settings;
  String? _planId;
  int _months = 1;
  PaymentMethod _method = PaymentMethod.cash;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  bool _amountEdited = false;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final owner = context.ownerApi;
      final results = await Future.wait([owner.plans(), owner.settings()]);
      final plans = (results[0] as List<PlanInfo>).where((p) => p.isActive && p.price > 0).toList();
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _settings = results[1] as PlatformSettings;
        _planId = plans.any((p) => p.id == widget.shop.plan.id) ? widget.shop.plan.id : plans.firstOrNull?.id;
      });
      _suggestAmount();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// The plan's price times the months (the founder price for founders), until the owner types their own.
  void _suggestAmount() {
    if (_amountEdited) return;
    final plan = _plans.where((p) => p.id == _planId).firstOrNull;
    if (plan == null) return;
    final perMonth = widget.shop.founder && _settings != null ? _settings!.founderPrice : plan.price;
    final total = perMonth * _months;
    _amount.text = total == total.roundToDouble() ? total.toStringAsFixed(0) : total.toStringAsFixed(2);
  }

  double? get _amountValue {
    final v = double.tryParse(_amount.text.trim().replaceAll(' ', '').replaceAll(',', '.'));
    if (v == null || v < 0 || (v * 100 - (v * 100).round()).abs() > 1e-6) return null;
    return v;
  }

  Future<void> _save() async {
    final amount = _amountValue;
    if (_planId == null || amount == null) return;
    setState(() => _busy = true);
    try {
      final shop = await context.ownerApi.pay(
        widget.shop.id,
        planId: _planId!,
        months: _months,
        amount: amount,
        method: _method,
        note: _note.text,
      );
      if (mounted) Navigator.pop(context, shop);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        context.showMessage(errorText(context.l10n, e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final now = DateTime.now();
    final until = widget.shop.subscription.paidUntil;
    final from = until != null && until.isAfter(now) ? until : now;
    final newUntil = addMonths(from, _months);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        child: _plans.isEmpty
            ? SizedBox(
                height: 200,
                child: _error != null
                    ? EmptyState(
                        icon: Icons.cloud_off_rounded,
                        title: l.loadFailed,
                        hint: errorText(l, _error!),
                        actionLabel: l.retry,
                        onAction: _load,
                      )
                    : const Center(child: CircularProgressIndicator()),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.acceptPayment, style: context.text.titleLarge),
                  Text(widget.shop.name, style: context.text.bodyMedium?.copyWith(color: p.textSecondary)),
                  const SizedBox(height: AppSpace.lg),
                  FieldLabel(l.paymentPlan),
                  DropdownButtonFormField<String>(
                    initialValue: _planId,
                    isExpanded: true,
                    items: [
                      for (final plan in _plans)
                        DropdownMenuItem(
                          value: plan.id,
                          child: Text(
                            '${plan.name(context.locale)} · ${l.perMonth(formatTmt(plan.price))}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() {
                      _planId = v;
                      _suggestAmount();
                    }),
                  ),
                  const SizedBox(height: AppSpace.lg),
                  FieldLabel(l.paymentMonths),
                  Row(
                    children: [
                      IconButton.filledTonal(
                        tooltip: '−1',
                        onPressed: _months > 1
                            ? () => setState(() {
                                _months--;
                                _suggestAmount();
                              })
                            : null,
                        icon: const Icon(Icons.remove_rounded),
                      ),
                      Expanded(
                        child: Text(l.monthsShort(_months), textAlign: TextAlign.center, style: context.text.titleMedium),
                      ),
                      IconButton.filledTonal(
                        tooltip: '+1',
                        onPressed: _months < 24
                            ? () => setState(() {
                                _months++;
                                _suggestAmount();
                              })
                            : null,
                        icon: const Icon(Icons.add_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.lg),
                  FieldLabel(l.paymentAmount),
                  TextField(
                    controller: _amount,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                    decoration: InputDecoration(errorText: _amount.text.isNotEmpty && _amountValue == null ? l.errValidation : null),
                    onChanged: (_) => setState(() => _amountEdited = true),
                  ),
                  if (widget.shop.founder && _settings != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${l.founderBadge}: ${l.perMonth(formatTmt(_settings!.founderPrice))}',
                      style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                    ),
                  ],
                  const SizedBox(height: AppSpace.lg),
                  SegmentedButton<PaymentMethod>(
                    segments: [
                      ButtonSegment(value: PaymentMethod.cash, icon: const Icon(Icons.payments_outlined), label: Text(l.paymentCash)),
                      ButtonSegment(
                        value: PaymentMethod.transfer,
                        icon: const Icon(Icons.account_balance_outlined),
                        label: Text(l.paymentTransfer),
                      ),
                    ],
                    selected: {_method},
                    onSelectionChanged: (s) => setState(() => _method = s.first),
                  ),
                  const SizedBox(height: AppSpace.lg),
                  TextField(
                    controller: _note,
                    maxLength: 300,
                    maxLines: 2,
                    minLines: 1,
                    decoration: InputDecoration(labelText: l.paymentNoteField),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  InfoNote(l.paymentNewUntil(formatDate(newUntil)), icon: Icons.event_available_rounded),
                  const SizedBox(height: AppSpace.lg),
                  FilledButton(
                    onPressed: _busy || _amountValue == null ? null : _save,
                    child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(l.save),
                  ),
                ],
              ),
      ),
    );
  }
}
