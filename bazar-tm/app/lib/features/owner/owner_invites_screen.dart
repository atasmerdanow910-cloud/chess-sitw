import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/owner_remote.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import '../cart/checkout_sheet.dart';

/// Owner: invite a trader after meeting them. The code is shown once; the trader enters it in
/// Profile → «Я торговец» and their shop opens with a free month.
class OwnerInvitesScreen extends StatefulWidget {
  const OwnerInvitesScreen({super.key});

  @override
  State<OwnerInvitesScreen> createState() => _OwnerInvitesScreenState();
}

class _OwnerInvitesScreenState extends State<OwnerInvitesScreen> {
  late final OwnerInvitesStore _store = OwnerInvitesStore(context.app.auth.api);
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController(text: '+993 ');
  final _shop = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _store.load());
  }

  @override
  void dispose() {
    _store.dispose();
    for (final c in [_name, _phone, _shop]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _create() async {
    if (!_form.currentState!.validate()) return;
    final l = context.l10n;
    setState(() => _busy = true);
    try {
      final phone = _phone.text.replaceAll(RegExp(r'\D'), '').length <= 3 ? null : canonicalTmPhone(_phone.text);
      final code = await _store.create(sellerName: _name.text.trim(), sellerPhone: phone, shopName: _shop.text.trim());
      if (!mounted) return;
      _name.clear();
      _shop.clear();
      _phone.text = '+993 ';
      await showDialog<void>(
        context: context,
        builder: (_) => _CodeDialog(code: code),
      );
    } catch (e) {
      if (mounted) context.showMessage(errorText(l, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    String? required(String? v) => (v == null || v.trim().isEmpty) ? l.requiredField : null;
    return PageScaffold(
      title: l.inviteSeller,
      body: ListenableBuilder(
        listenable: _store,
        builder: (context, _) => RefreshIndicator(
          onRefresh: _store.load,
          child: ListView(
            padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xxl + MediaQuery.paddingOf(context).bottom),
            children: [
              SurfaceCard(
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(l.inviteCodeHint, style: context.text.bodyMedium?.copyWith(color: p.textSecondary)),
                      const SizedBox(height: AppSpace.lg),
                      TextFormField(
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        maxLength: 80,
                        decoration: InputDecoration(labelText: l.sellerName, counterText: ''),
                        validator: required,
                      ),
                      const SizedBox(height: AppSpace.md),
                      TextFormField(
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        decoration: InputDecoration(labelText: l.sellerPhoneOptional),
                        validator: (v) {
                          final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
                          if (digits.length <= 3) return null;
                          return canonicalTmPhone(v!) == null ? l.invalidPhone : null;
                        },
                      ),
                      const SizedBox(height: AppSpace.md),
                      TextFormField(
                        controller: _shop,
                        maxLength: 80,
                        decoration: InputDecoration(labelText: l.shopName, counterText: ''),
                        validator: required,
                      ),
                      const SizedBox(height: AppSpace.lg),
                      FilledButton.icon(
                        onPressed: _busy ? null : _create,
                        icon: const Icon(Icons.key_rounded, size: 20),
                        label: Text(l.createInvite),
                      ),
                    ],
                  ),
                ),
              ),
              SectionHeader(l.invitesTitle),
              if (_store.loading && _store.invites.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(AppSpace.xl),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_store.error != null && _store.invites.isEmpty)
                EmptyState(icon: Icons.cloud_off_rounded, title: errorText(l, _store.error!), actionLabel: l.retry, onAction: _store.load)
              else if (_store.invites.isEmpty)
                EmptyState(icon: Icons.mark_email_unread_outlined, title: l.invitesEmpty)
              else
                for (final invite in _store.invites) ...[_InviteRow(invite: invite, store: _store), const SizedBox(height: AppSpace.sm)],
            ],
          ),
        ),
      ),
    );
  }
}

class _InviteRow extends StatelessWidget {
  const _InviteRow({required this.invite, required this.store});

  final InviteInfo invite;
  final OwnerInvitesStore store;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final (label, color) = switch (invite.status) {
      InviteStatus.active => (l.inviteActive, p.ok),
      InviteStatus.used => (l.inviteUsed, p.info),
      InviteStatus.expired => (l.inviteExpired, p.textTertiary),
      InviteStatus.revoked => (l.inviteRevoked, p.danger),
    };
    final details = [
      if (invite.sellerPhone != null) formatPhone(invite.sellerPhone!),
      if (invite.status == InviteStatus.active) l.validUntil(formatDate(invite.expiresAt)),
    ].join(' · ');
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.md, AppSpace.xs, AppSpace.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(invite.shopName, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(invite.sellerName, style: context.text.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (details.isNotEmpty) Text(details, style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
            child: Text(label, style: context.text.labelSmall?.copyWith(color: color, fontSize: 12, letterSpacing: 0)),
          ),
          if (invite.status == InviteStatus.active)
            IconButton(
              tooltip: l.revokeInvite,
              icon: Icon(Icons.block_rounded, color: p.danger),
              onPressed: () async {
                try {
                  await store.revoke(invite);
                } catch (e) {
                  if (context.mounted) context.showMessage(errorText(l, e));
                }
              },
            ),
        ],
      ),
    );
  }
}

class _CodeDialog extends StatelessWidget {
  const _CodeDialog({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return AlertDialog(
      title: Text(l.inviteCode),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
            decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(AppRadii.md)),
            child: SelectableText(
              code,
              textAlign: TextAlign.center,
              style: context.text.headlineSmall?.copyWith(
                color: p.accent,
                letterSpacing: 2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Text(l.inviteCodeHint, style: context.text.bodyMedium),
        ],
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (context.mounted) context.showMessage(l.copied);
          },
          icon: const Icon(Icons.copy_rounded, size: 18),
          label: Text(l.copy),
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(l.continueButton)),
      ],
    );
  }
}
