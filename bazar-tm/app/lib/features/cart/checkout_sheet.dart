import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/api/api_client.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../core/util/uuid.dart';
import '../../data/models.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import '../../ui/favorite_button.dart';
import '../chat/chat_screen.dart';
import '../orders/orders_screen.dart';

/// Normalizes a Turkmen phone number to "+993 XX XXXXXX".
/// Accepts 8 local digits ("65 123456") or the full form with 993. Returns null if invalid.
String? normalizeTmPhone(String input) {
  final digits = input.replaceAll(RegExp(r'\D'), '');
  final local = digits.length == 11 && digits.startsWith('993') ? digits.substring(3) : (digits.length == 8 ? digits : null);
  if (local == null || local.startsWith('0')) return null;
  return '+993 ${local.substring(0, 2)} ${local.substring(2)}';
}

/// The form the server stores: "+99365123456".
String? canonicalTmPhone(String input) => normalizeTmPhone(input)?.replaceAll(' ', '');

/// What the confirmation shows: the order number and the total the server counted.
class _Placed {
  const _Placed({required this.number, required this.total, required this.cartTotal, required this.remote, this.orderId});

  final String number;

  /// The order on the server (for the "about this order" card in the chat).
  final String? orderId;
  final num total;
  final num cartTotal;
  final bool remote;
}

/// Checkout of one shop's items: contact, address, note on cash payment, confirmation.
/// With a server, ordering needs an account (decision of Day 4).
Future<void> showCheckoutSheet(BuildContext context, Shop shop) async {
  final app = context.app;
  if (app.catalog.remote && !app.auth.signedIn) {
    askToSignIn(context, context.l10n.signInToOrder);
    return;
  }
  final placed = await showModalBottomSheet<_Placed>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CheckoutSheet(shop: shop),
  );
  if (placed == null || !context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    builder: (_) => _OrderPlaced(placed: placed, shop: shop),
  );
}

class _CheckoutSheet extends StatefulWidget {
  const _CheckoutSheet({required this.shop});

  final Shop shop;

  @override
  State<_CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends State<_CheckoutSheet> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController(text: '+993 ');
  final _address = TextEditingController();
  final _comment = TextEditingController();

  /// One key for this checkout: if the connection drops and the person taps again, the server
  /// recognises the repeat and makes one order, not two.
  final _key = uuidV4();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final user = AppScope.of(context).auth.user;
    if (user != null) {
      _name.text = user.name;
      if (user.phone != null) _phone.text = formatPhone(user.phone!);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _comment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final app = context.app;
    final cartTotal = app.cart.totalFor(widget.shop.id);
    if (!app.catalog.remote) {
      final lines = app.cart.takeShop(widget.shop.id);
      final order = app.orders.place(shopId: widget.shop.id, lines: lines, name: _name.text.trim(), phone: normalizeTmPhone(_phone.text)!);
      Navigator.pop(context, _Placed(number: order.id, total: order.total, cartTotal: cartTotal, remote: false));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final order = await app.ordersApi.place(
        lines: app.cart.lines.where((l) => l.product.shopId == widget.shop.id).toList(),
        name: _name.text.trim(),
        phone: canonicalTmPhone(_phone.text)!,
        address: _address.text.trim(),
        comment: _comment.text.trim(),
        key: _key,
      );
      app.cart.takeShop(widget.shop.id);
      if (mounted) {
        Navigator.pop(
          context,
          _Placed(number: '${order.number}', total: order.total, cartTotal: cartTotal, remote: true, orderId: order.id),
        );
      }
    } on ApiException catch (e) {
      if (mounted) _refused(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The server refused: fix the cart where it can, and say why in the form.
  void _refused(ApiException e) {
    final app = context.app;
    final l = context.l10n;
    var message = errorText(l, e);
    switch (e.code) {
      case 'product_unavailable':
        app.cart.removeProducts({...(e.details['productIds'] as List? ?? const []).cast<String>()});
      case 'out_of_stock':
        final available = (e.details['available'] as num?)?.toInt() ?? 0;
        app.cart.limitProduct(e.details['productId'] as String? ?? '', available);
        message = l.errOutOfStock(available);
    }
    if (app.cart.lines.every((l) => l.product.shopId != widget.shop.id)) {
      // Nothing of this shop is left to order: back to the cart, with the reason.
      Navigator.pop(context);
      context.showMessage(message);
      return;
    }
    setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final total = context.app.cart.totalFor(widget.shop.id);
    String? required(String? v) => (v == null || v.trim().isEmpty) ? l.requiredField : null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpace.xl, 0, AppSpace.xl, AppSpace.xl),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.checkoutTitle, style: context.text.titleLarge),
              const SizedBox(height: 2),
              Text(widget.shop.name, style: context.text.bodyMedium?.copyWith(color: p.textSecondary)),
              const SizedBox(height: AppSpace.xl),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.name],
                decoration: InputDecoration(labelText: l.yourName),
                validator: required,
              ),
              const SizedBox(height: AppSpace.md),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.telephoneNumber],
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ \-()]')), LengthLimitingTextInputFormatter(18)],
                decoration: InputDecoration(labelText: l.phone, hintText: '+993 6X XXXXXX'),
                validator: (v) => normalizeTmPhone(v ?? '') == null ? l.invalidPhone : null,
              ),
              const SizedBox(height: AppSpace.md),
              TextFormField(
                controller: _address,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: l.deliveryAddress, hintText: l.addressHint),
                validator: required,
              ),
              const SizedBox(height: AppSpace.md),
              TextFormField(
                controller: _comment,
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                decoration: InputDecoration(labelText: l.comment, helperText: l.optional),
              ),
              const SizedBox(height: AppSpace.sm),
              InfoNote(l.paymentNote, icon: Icons.payments_outlined),
              if (_error != null) ...[
                const SizedBox(height: AppSpace.md),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpace.md),
                  decoration: BoxDecoration(color: p.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadii.sm)),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline_rounded, size: 18, color: p.danger),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Text(_error!, style: context.text.bodySmall?.copyWith(color: p.text)),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpace.lg),
              Row(
                children: [
                  Text(l.total, style: context.text.titleMedium?.copyWith(color: p.textSecondary)),
                  const Spacer(),
                  PriceText(total, style: context.text.titleLarge),
                ],
              ),
              const SizedBox(height: AppSpace.lg),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: _busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : Text(l.placeOrder),
                ),
              ),
              // The platform is a mall, not a seller (owner's decision, day 10): the deal is between the buyer and the shop.
              // Under the button, like terms at a checkout, so it never pushes the button off a small screen.
              const SizedBox(height: AppSpace.sm),
              Text(
                l.dealNotice,
                textAlign: TextAlign.center,
                style: context.text.bodySmall?.copyWith(color: p.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrderPlaced extends StatelessWidget {
  const _OrderPlaced({required this.placed, required this.shop});

  final _Placed placed;
  final Shop shop;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.xl, 0, AppSpace.xl, AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: p.accentSoft, shape: BoxShape.circle),
              child: Icon(Icons.check_rounded, color: p.accent, size: 36),
            ),
            const SizedBox(height: AppSpace.lg),
            Text(l.orderPlaced, style: context.text.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: AppSpace.xs),
            Text(l.orderNumber(placed.number), style: context.text.titleMedium?.copyWith(color: p.accent)),
            const SizedBox(height: AppSpace.sm),
            Text(
              l.orderPlacedHint,
              textAlign: TextAlign.center,
              style: context.text.bodyMedium?.copyWith(color: p.textSecondary),
            ),
            if (placed.remote) ...[const SizedBox(height: AppSpace.md), InfoNote(l.stockReservedNote, icon: Icons.inventory_2_outlined)],
            // The shop changed a price while the product sat in the cart: the order uses the new one.
            if (placed.remote && (placed.total - placed.cartTotal).abs() >= 0.01) ...[
              const SizedBox(height: AppSpace.sm),
              InfoNote(l.priceChangedNote(formatTmt(placed.total)), icon: Icons.sell_outlined),
            ],
            const SizedBox(height: AppSpace.xl),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.pop(context);
                      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const OrdersScreen()));
                    },
                    child: Text(l.ordersTitle),
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(context);
                      final id = placed.orderId;
                      openChatWith(
                        context,
                        shop.id,
                        card: id == null ? null : ChatDraftCard.order(id: id, number: int.parse(placed.number), price: placed.total),
                      );
                    },
                    child: Text(l.openChat),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
