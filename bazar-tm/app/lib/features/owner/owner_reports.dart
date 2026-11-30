import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/chat_remote.dart';
import '../../data/owner_remote.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/common.dart';
import '../../ui/photos.dart';
import '../chat/chat_media.dart';
import '../reviews/reviews_ui.dart' show StarsRow;
import 'owner_common.dart';

/// The words for a complaint reason code (the same list as in the complaint form).
String reasonLabel(AppLocalizations l, String code) => switch (code) {
  'fraud' => l.reasonFraud,
  'prohibited' => l.reasonProhibited,
  'wrong_info' => l.reasonWrongInfo,
  'spam' => l.reasonSpam,
  'rude' => l.reasonRude,
  'other' => l.reasonOther,
  _ => code,
};

String _aboutLabel(AppLocalizations l, String type) => switch (type) {
  'product' => l.reportAboutProduct,
  'review' => l.reportAboutReview,
  'shop' => l.reportAboutShop,
  'message' => l.reportAboutMessage,
  'conversation' => l.reportAboutChat,
  _ => l.reportAboutUser,
};

IconData _aboutIcon(String type) => switch (type) {
  'product' => Icons.inventory_2_outlined,
  'review' => Icons.rate_review_outlined,
  'shop' => Icons.storefront_outlined,
  'message' => Icons.chat_bubble_outline_rounded,
  'conversation' => Icons.forum_outlined,
  _ => Icons.person_outline_rounded,
};

String _resolutionLabel(AppLocalizations l, String? r) => switch (r) {
  'product_hidden' => l.resolutionProductHidden,
  'shop_blocked' => l.resolutionShopBlocked,
  'user_blocked' => l.resolutionUserBlocked,
  'review_hidden' => l.resolutionReviewHidden,
  _ => l.resolutionDismissed,
};

/// What the complaint is about, in a few words: the product, the shop, "shop — buyer" for chats.
String _targetTitle(AppLocalizations l, ReportInfo r) => switch (r.targetType) {
  'product' => r.productTitle ?? l.reportGone,
  'shop' => r.shopName ?? l.reportGone,
  'message' || 'conversation' => r.exists ? '${r.shopName ?? ''} — ${r.buyerName ?? ''}' : l.reportGone,
  'review' => r.exists ? '${l.starsLabel(r.reviewRating ?? 0)} · ${r.shopName ?? ''}' : l.reportGone,
  _ => r.userName ?? l.reportGone,
};

/// Complaints waiting for a decision (oldest first), or the decided ones.
class OwnerReportsTab extends StatefulWidget {
  const OwnerReportsTab({super.key});

  @override
  State<OwnerReportsTab> createState() => _OwnerReportsTabState();
}

class _OwnerReportsTabState extends State<OwnerReportsTab> with AutomaticKeepAliveClientMixin {
  bool _closed = false;
  int _version = 0;

  @override
  bool get wantKeepAlive => true;

  Future<void> _open(ReportInfo report) async {
    final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => OwnerReportScreen(reportId: report.id)));
    if (changed == true && mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.l10n;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xs, AppSpace.lg, AppSpace.sm),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(l.reportsOpen)),
                ButtonSegment(value: true, label: Text(l.reportsClosed)),
              ],
              selected: {_closed},
              onSelectionChanged: (s) => setState(() => _closed = s.first),
            ),
          ),
        ),
        Expanded(
          child: OwnerLoader<({List<ReportInfo> items, int total, int open})>(
            key: ValueKey('$_closed/$_version'),
            load: () => context.ownerApi.reports(closed: _closed),
            builder: (context, page, reload) => RefreshIndicator(
              onRefresh: reload,
              child: ListView(
                padding: ownerListPadding(context),
                children: [
                  if (page.items.isEmpty) EmptyState(icon: Icons.verified_outlined, title: l.noReports),
                  for (final r in page.items) ...[_ReportRow(report: r, onTap: () => _open(r)), const SizedBox(height: AppSpace.sm)],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ReportRow extends StatelessWidget {
  const _ReportRow({required this.report, required this.onTap});

  final ReportInfo report;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final r = report;
    return Pressable(
      semanticLabel: _targetTitle(l, r),
      onTap: onTap,
      child: SurfaceCard(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: (r.open ? p.danger : p.textTertiary).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(_aboutIcon(r.targetType), color: r.open ? p.danger : p.textSecondary, size: 20),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_targetTitle(l, r), maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    '${_aboutLabel(l, r.targetType)} · ${reasonLabel(l, r.reason)}',
                    style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                  ),
                  Text(
                    [formatDate(r.createdAt), if (r.reporterName != null) l.reportFrom(r.reporterName!)].join(' · '),
                    style: context.text.bodySmall?.copyWith(color: p.textTertiary),
                  ),
                  if (r.open && r.sameTarget > 1)
                    Text(l.reportSame(r.sameTarget), style: context.text.labelSmall?.copyWith(color: p.danger)),
                  if (!r.open) Text(_resolutionLabel(l, r.resolution), style: context.text.labelSmall?.copyWith(color: p.textSecondary)),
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

/// One complaint: what was reported, a short piece of the chat for chat complaints (decision 3a
/// of day 7: the reported message and 20 around it), and the owner's decision.
class OwnerReportScreen extends StatefulWidget {
  const OwnerReportScreen({super.key, required this.reportId});

  final String reportId;

  @override
  State<OwnerReportScreen> createState() => _OwnerReportScreenState();
}

class _OwnerReportScreenState extends State<OwnerReportScreen> {
  final _note = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _decide(ReportInfo r, ReportAction action) async {
    final l = context.l10n;
    // Blocking is asked about first; dismissing and hiding a product are easy to undo.
    final question = switch (action) {
      ReportAction.blockShop => (l.blockShopQuestion, l.blockShopText, l.blockShop),
      ReportAction.blockUser => (l.blockUserQuestion(r.userName ?? ''), l.blockUserText, l.actionBlockUser),
      _ => null,
    };
    if (question != null && !await ownerConfirm(context, title: question.$1, text: question.$2, action: question.$3)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    final owner = context.ownerApi;
    final navigator = Navigator.of(context);
    final ok = await ownerAct(context, () => owner.resolve(r.id, action, note: _note.text), done: l.saved);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return PageScaffold(
      title: l.ownerReports,
      body: OwnerLoader<ReportDetail>(
        load: () => context.ownerApi.report(widget.reportId),
        builder: (context, detail, _) {
          final r = detail.report;
          return ListView(
            padding: ownerListPadding(context),
            children: [
              SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(_aboutIcon(r.targetType), color: p.textSecondary),
                        const SizedBox(width: AppSpace.sm),
                        Expanded(
                          child: Text(_aboutLabel(l, r.targetType), style: context.text.labelLarge?.copyWith(color: p.textSecondary)),
                        ),
                        Text(formatDate(r.createdAt), style: context.text.labelMedium?.copyWith(color: p.textTertiary)),
                      ],
                    ),
                    const SizedBox(height: AppSpace.md),
                    Text(reasonLabel(l, r.reason), style: context.text.titleLarge),
                    if (r.note.isNotEmpty) ...[const SizedBox(height: AppSpace.xs), Text('«${r.note}»', style: context.text.bodyLarge)],
                    const SizedBox(height: AppSpace.sm),
                    if (r.reporterName != null)
                      Text(l.reportFrom(r.reporterName!), style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
                    if (r.sameTarget > 1) Text(l.reportSame(r.sameTarget), style: context.text.bodySmall?.copyWith(color: p.danger)),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.md),
              _TargetCard(report: r),
              if (detail.messages != null) ...[
                const SizedBox(height: AppSpace.xl),
                Text(l.reportChatPiece, style: context.text.titleLarge),
                const SizedBox(height: AppSpace.sm),
                InfoNote(l.reportChatPrivacy, icon: Icons.privacy_tip_outlined),
                const SizedBox(height: AppSpace.md),
                for (final m in detail.messages!) _ExcerptBubble(message: m, focus: m.seq == detail.focusSeq),
              ],
              const SizedBox(height: AppSpace.xl),
              if (r.open) ...[
                Text(l.decision, style: context.text.titleLarge),
                const SizedBox(height: AppSpace.md),
                TextField(
                  controller: _note,
                  maxLength: 300,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(labelText: l.ownerNoteHint),
                ),
                const SizedBox(height: AppSpace.sm),
                for (final action in r.actions) ...[
                  _ActionButton(action: action, busy: _busy, onPressed: () => _decide(r, action)),
                  const SizedBox(height: AppSpace.sm),
                ],
              ] else
                InfoNote(
                  [
                    _resolutionLabel(l, r.resolution),
                    if (r.ownerNote.isNotEmpty) r.ownerNote,
                    if (r.resolvedAt != null) formatDate(r.resolvedAt!),
                  ].join(' · '),
                  icon: Icons.task_alt_rounded,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.action, required this.busy, required this.onPressed});

  final ReportAction action;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final (label, icon) = switch (action) {
      ReportAction.dismiss => (l.actionDismiss, Icons.close_rounded),
      ReportAction.hideProduct => (l.actionHideProduct, Icons.visibility_off_outlined),
      ReportAction.hideReview => (l.actionHideReview, Icons.visibility_off_outlined),
      ReportAction.blockShop => (l.blockShop, Icons.block_rounded),
      ReportAction.blockUser => (l.actionBlockUser, Icons.person_off_outlined),
    };
    final onTap = busy ? null : onPressed;
    if (action == ReportAction.dismiss) return OutlinedButton.icon(onPressed: onTap, icon: Icon(icon), label: Text(label));
    if (action == ReportAction.hideProduct || action == ReportAction.hideReview) {
      return FilledButton.icon(onPressed: onTap, icon: Icon(icon), label: Text(label));
    }
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(foregroundColor: p.danger),
      onPressed: onTap,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}

class _TargetCard extends StatelessWidget {
  const _TargetCard({required this.report});

  final ReportInfo report;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final r = report;
    if (!r.exists && r.productTitle == null && r.shopName == null) return InfoNote(l.reportGone, icon: Icons.delete_outline_rounded);
    final rows = <Widget>[
      if (r.productTitle != null)
        Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: r.productPhotoUrl == null
                  ? DecoratedBox(
                      decoration: BoxDecoration(color: p.surfaceRaised, borderRadius: BorderRadius.circular(12)),
                      child: Icon(Icons.image_outlined, color: p.textTertiary),
                    )
                  : NetPhoto(r.productPhotoUrl!, radius: 12),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.productTitle!, style: context.text.titleSmall),
                  if (r.productHidden) Text(l.moderatedLabel, style: context.text.labelSmall?.copyWith(color: p.danger)),
                  if (!r.exists) Text(l.reportGone, style: context.text.labelSmall?.copyWith(color: p.textTertiary)),
                ],
              ),
            ),
          ],
        ),
      if (r.reviewRating != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StarsRow(r.reviewRating!, size: 20),
            if ((r.reviewText ?? '').isNotEmpty) Text('«${r.reviewText}»', style: context.text.bodyMedium),
            if (r.reviewHidden) Text(l.resolutionReviewHidden, style: context.text.labelSmall?.copyWith(color: p.danger)),
          ],
        ),
      if (r.shopName != null) _Line(icon: Icons.storefront_outlined, text: r.shopName!, note: r.shopBlocked ? l.subStateBlocked : null),
      if (r.buyerName != null) _Line(icon: Icons.person_outline_rounded, text: '${l.sideBuyer}: ${r.buyerName}'),
      if (r.userName != null)
        _Line(icon: Icons.report_outlined, text: l.reportAgainst(r.userName!), note: r.userBlocked ? l.subStateBlocked : null),
    ];
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) const SizedBox(height: AppSpace.sm), rows[i]],
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text, this.note});

  final IconData icon;
  final String text;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        Icon(icon, size: 18, color: p.textSecondary),
        const SizedBox(width: AppSpace.sm),
        Expanded(child: Text(text, style: context.text.bodyMedium)),
        if (note != null) Text(note!, style: context.text.labelSmall?.copyWith(color: p.danger)),
      ],
    );
  }
}

/// A message of the reported piece: buyer on the left, shop on the right; the reported one marked.
class _ExcerptBubble extends StatelessWidget {
  const _ExcerptBubble({required this.message, required this.focus});

  final ExcerptMessage message;
  final bool focus;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final m = message;
    final media = m.media;
    Widget body = Text(m.text, style: context.text.bodyMedium);
    if (media != null && !media.deleted) {
      body = switch (m.kind) {
        ChatKind.photo => ChatPhoto(media: media, width: 200),
        ChatKind.voice => VoiceBody(media: media, color: p.accent),
        ChatKind.video => VideoBody(media: media, width: 200),
        ChatKind.text => body,
      };
    } else if (media != null) {
      body = Text(l.fileDeleted, style: context.text.bodySmall?.copyWith(color: p.textTertiary));
    }
    return Align(
      alignment: m.fromShop ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: m.fromShop ? p.accentSoft : p.surfaceRaised,
          borderRadius: BorderRadius.circular(14),
          border: focus ? Border.all(color: p.danger, width: 2) : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (focus) ...[Icon(Icons.flag_rounded, size: 14, color: p.danger), const SizedBox(width: 4)],
                Flexible(
                  child: Text(
                    '${m.fromShop ? l.sideShop : l.sideBuyer} · ${formatDate(m.createdAt)} ${formatTime(m.createdAt)}',
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelSmall?.copyWith(color: p.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            body,
          ],
        ),
      ),
    );
  }
}

/// Products the owner hid; each can go back to the catalog.
class HiddenProductsScreen extends StatelessWidget {
  const HiddenProductsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return PageScaffold(
      title: l.hiddenProducts,
      body: OwnerLoader<List<HiddenProduct>>(
        load: () => context.ownerApi.hiddenProducts(),
        builder: (context, items, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(
            padding: ownerListPadding(context),
            children: [
              if (items.isEmpty) EmptyState(icon: Icons.visibility_outlined, title: l.hiddenProductsEmpty),
              for (final x in items) ...[
                SurfaceCard(
                  padding: const EdgeInsets.all(AppSpace.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SizedBox(
                            width: 48,
                            height: 48,
                            child: x.photoUrl == null
                                ? DecoratedBox(
                                    decoration: BoxDecoration(color: p.surfaceRaised, borderRadius: BorderRadius.circular(12)),
                                    child: Icon(Icons.image_outlined, color: p.textTertiary),
                                  )
                                : NetPhoto(x.photoUrl!, radius: 12),
                          ),
                          const SizedBox(width: AppSpace.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(x.title, style: context.text.titleSmall),
                                Text(
                                  '${x.shopName} · ${formatDate(x.hiddenAt)}',
                                  style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (x.reason.isNotEmpty) ...[
                        const SizedBox(height: AppSpace.sm),
                        Text(l.moderatedReason(reasonLabel(l, x.reason)), style: context.text.bodySmall),
                      ],
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () async {
                            if (await ownerAct(context, () => context.ownerApi.unhideProduct(x.id), done: l.saved)) await reload();
                          },
                          icon: const Icon(Icons.visibility_outlined),
                          label: Text(l.unhideProduct),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
