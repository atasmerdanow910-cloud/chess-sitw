import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import 'shop_screen.dart';

/// The code of a shop link route: "/s/3f9a2c1b" → "3f9a2c1b"; null for any other route.
String? shopCodeOf(String? route) {
  final m = RegExp(r'^/s/([0-9a-zA-Z]{8})/?$').firstMatch(route ?? '');
  return m?.group(1)?.toLowerCase();
}

/// Opens the shop of a link or QR code (`bazartm://open/s/<code>`): finds it on the server, then
/// shows its page in place of this one.
class ShopLinkOpener extends StatefulWidget {
  const ShopLinkOpener({super.key, required this.code});

  final String code;

  @override
  State<ShopLinkOpener> createState() => _ShopLinkOpenerState();
}

class _ShopLinkOpenerState extends State<ShopLinkOpener> {
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    setState(() => _error = null);
    final navigator = Navigator.of(context);
    try {
      final shop = await context.app.catalog.shopByCode(widget.code);
      if (mounted) await navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => ShopScreen(shop: shop)));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PageScaffold(
      title: l.appName,
      body: _error == null
          ? const Center(child: CircularProgressIndicator())
          : EmptyState(
              icon: Icons.storefront_outlined,
              title: l.shopLinkMissing,
              hint: errorText(l, _error!),
              actionLabel: l.retry,
              onAction: _open,
            ),
    );
  }
}
