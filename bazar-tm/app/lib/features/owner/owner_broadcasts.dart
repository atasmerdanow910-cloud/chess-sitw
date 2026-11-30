import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/owner_remote.dart';
import '../../ui/common.dart';
import 'owner_common.dart';

/// How many accounts each group has, and when it may get the next message (null: now).
typedef BroadcastAudiences = Map<String, ({int accounts, DateTime? nextAt})>;

String _audienceLabel(BuildContext context, String audience) =>
    audience == 'sellers' ? context.l10n.broadcastToSellers : context.l10n.broadcastToBuyers;

IconData _audienceIcon(String audience) => audience == 'sellers' ? Icons.storefront_outlined : Icons.person_outline_rounded;

/// Messages from the platform to all sellers or all buyers (spec, section 4): a push and a line
/// in "Сообщения площадки". One a day for each group at most — the server checks it as well.
class OwnerBroadcastsScreen extends StatefulWidget {
  const OwnerBroadcastsScreen({super.key});

  @override
  State<OwnerBroadcastsScreen> createState() => _OwnerBroadcastsScreenState();
}

class _OwnerBroadcastsScreenState extends State<OwnerBroadcastsScreen> {
  int _version = 0;

  Future<void> _new(BroadcastAudiences audiences) async {
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => BroadcastSheet(audiences: audiences),
    );
    if (sent == true && mounted) {
      context.showMessage(context.l10n.broadcastSent);
      setState(() => _version++);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PageScaffold(
      title: l.ownerBroadcasts,
      body: OwnerLoader(
        key: ValueKey(_version),
        load: () => context.ownerApi.broadcasts(),
        builder: (context, data, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(
            padding: ownerListPadding(context),
            children: [
              FilledButton.icon(
                onPressed: () => _new(data.audiences),
                icon: const Icon(Icons.campaign_outlined),
                label: Text(l.newBroadcast),
              ),
              const SizedBox(height: AppSpace.md),
              InfoNote(l.broadcastHint),
              const SizedBox(height: AppSpace.md),
              if (data.items.isEmpty) EmptyState(icon: Icons.campaign_outlined, title: l.broadcastsEmpty),
              for (final b in data.items) ...[_BroadcastCard(broadcast: b), const SizedBox(height: AppSpace.sm)],
            ],
          ),
        ),
      ),
    );
  }
}

class _BroadcastCard extends StatelessWidget {
  const _BroadcastCard({required this.broadcast});

  final BroadcastInfo broadcast;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final b = broadcast;
    final muted = context.text.bodySmall?.copyWith(color: p.textSecondary);
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_audienceIcon(b.audience), size: 18, color: p.textSecondary),
              const SizedBox(width: AppSpace.xs),
              Expanded(
                child: Text(_audienceLabel(context, b.audience), style: context.text.labelLarge?.copyWith(color: p.textSecondary)),
              ),
              Text('${formatDate(b.createdAt)} ${formatTime(b.createdAt)}', style: muted),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Text(b.title, style: context.text.titleSmall),
          const SizedBox(height: 4),
          Text(b.body, style: context.text.bodyMedium),
          const SizedBox(height: AppSpace.sm),
          Text(l.broadcastStats(b.recipients, b.pushed), style: muted),
        ],
      ),
    );
  }
}

/// Writes one message: whom to (sellers or buyers), a title and a text; asks before sending.
class BroadcastSheet extends StatefulWidget {
  const BroadcastSheet({super.key, required this.audiences});

  final BroadcastAudiences audiences;

  @override
  State<BroadcastSheet> createState() => _BroadcastSheetState();
}

class _BroadcastSheetState extends State<BroadcastSheet> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  String _audience = 'sellers';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(_changed);
    _body.addListener(_changed);
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  ({int accounts, DateTime? nextAt}) get _group => widget.audiences[_audience] ?? (accounts: 0, nextAt: null);

  /// When this group may get the next message; null when it may now.
  DateTime? get _waitUntil {
    final next = _group.nextAt;
    return next != null && next.isAfter(DateTime.now()) ? next : null;
  }

  bool get _ready => !_busy && _waitUntil == null && _title.text.trim().isNotEmpty && _body.text.trim().isNotEmpty;

  Future<void> _send() async {
    final l = context.l10n;
    final owner = context.ownerApi;
    final asked = await ownerConfirm(
      context,
      title: l.broadcastSendQuestion(_group.accounts),
      text: '${_audienceLabel(context, _audience)}\n\n${_title.text.trim()}\n${_body.text.trim()}',
      action: l.send,
      danger: false,
    );
    if (!asked || !mounted) return;
    setState(() => _busy = true);
    final ok = await ownerAct(context, () => owner.sendBroadcast(audience: _audience, title: _title.text, body: _body.text));
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final wait = _waitUntil;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.newBroadcast, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            SegmentedButton<String>(
              segments: [
                for (final a in const ['sellers', 'buyers'])
                  ButtonSegment(value: a, icon: Icon(_audienceIcon(a)), label: Text(_audienceLabel(context, a))),
              ],
              selected: {_audience},
              onSelectionChanged: (s) => setState(() => _audience = s.first),
            ),
            const SizedBox(height: AppSpace.sm),
            Text(l.broadcastRecipients(_group.accounts), style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
            if (wait != null) ...[
              const SizedBox(height: AppSpace.xs),
              Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 16, color: p.warn),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      l.broadcastNextAt('${formatDate(wait)} ${formatTime(wait)}'),
                      style: context.text.bodySmall?.copyWith(color: p.text),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppSpace.md),
            TextField(
              controller: _title,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: l.broadcastTitleField),
            ),
            const SizedBox(height: AppSpace.sm),
            TextField(
              controller: _body,
              maxLength: 1000,
              minLines: 3,
              maxLines: 8,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: l.broadcastBodyField, alignLabelWithHint: true),
            ),
            const SizedBox(height: AppSpace.md),
            FilledButton.icon(onPressed: _ready ? _send : null, icon: const Icon(Icons.send_rounded), label: Text(l.send)),
          ],
        ),
      ),
    );
  }
}
