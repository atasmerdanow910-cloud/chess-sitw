import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app_scope.dart';
import '../../core/theme/tokens.dart';
import '../../ui/common.dart';

/// The shop's link on the site (`https://<site>/s/<code>`), built from the API's own address.
String shopLink(String apiBaseUrl, String code) => '${Uri.parse(apiBaseUrl).origin}/s/$code';

/// Android's share sheet for a text (Imo, WhatsApp, SMS…); false where there is none (the web preview).
Future<bool> shareText(String text, {String title = ''}) async {
  try {
    return await const MethodChannel('bazar/share').invokeMethod<bool>('text', {'text': text, 'title': title}) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// The shop's link and QR code (spec, section 11): the trader shows the code at the market or
/// sends the link; it opens the shop in the app, or offers to download the app.
class ShopLinkScreen extends StatelessWidget {
  const ShopLinkScreen({super.key, required this.shopName, required this.code});

  final String shopName;
  final String code;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final link = shopLink(context.app.auth.api.baseUrl, code);
    Future<void> copy() async {
      await Clipboard.setData(ClipboardData(text: link));
      if (context.mounted) context.showMessage(l.copied);
    }

    return PageScaffold(
      title: l.shopLinkTitle,
      body: ListView(
        padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xxl + MediaQuery.paddingOf(context).bottom),
        children: [
          SurfaceCard(
            child: Column(
              children: [
                Text(shopName, textAlign: TextAlign.center, style: context.text.titleLarge),
                const SizedBox(height: AppSpace.md),
                // Black on white in both themes: phone cameras read it best.
                Semantics(
                  label: l.qrSemantics,
                  image: true,
                  child: Container(
                    padding: const EdgeInsets.all(AppSpace.md),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadii.md)),
                    child: QrImageView(
                      data: link,
                      size: 232,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                      dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.md),
                SelectableText(
                  link,
                  textAlign: TextAlign.center,
                  style: context.text.bodyMedium?.copyWith(color: p.accent),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.md),
          InfoNote(l.shopLinkHint, icon: Icons.qr_code_2_rounded),
          const SizedBox(height: AppSpace.lg),
          FilledButton.icon(
            onPressed: () async {
              if (!await shareText(l.shareShopText(shopName, link), title: shopName)) await copy();
            },
            icon: const Icon(Icons.share_outlined),
            label: Text(l.shareLink),
          ),
          const SizedBox(height: AppSpace.sm),
          OutlinedButton.icon(onPressed: copy, icon: const Icon(Icons.copy_rounded), label: Text(l.copyLink)),
        ],
      ),
    );
  }
}
