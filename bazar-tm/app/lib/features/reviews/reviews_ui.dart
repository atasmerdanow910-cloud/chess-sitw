import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/chat_remote.dart' show ReportTarget;
import '../../data/orders_remote.dart';
import '../../data/reviews_remote.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import '../../ui/report_sheet.dart';

extension ReviewsContext on BuildContext {
  ReviewsApi get reviewsApi => ReviewsApi(app.auth.api);
}

/// Five stars, [value] of them filled; an average like 4.7 shows four and a half. A whole number
/// is read as "Оценка: 4 из 5"; an average is printed next to the stars, so they stay silent.
class StarsRow extends StatelessWidget {
  const StarsRow(this.value, {super.key, this.size = 16});

  final num value;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          Icon(
            value >= i - 0.25
                ? Icons.star_rounded
                : value >= i - 0.75
                ? Icons.star_half_rounded
                : Icons.star_outline_rounded,
            size: size,
            color: value >= i - 0.75 ? p.warn : p.textTertiary,
          ),
      ],
    );
    final v = value;
    if (v is int) return Semantics(label: context.l10n.starsLabel(v), excludeSemantics: true, child: row);
    return ExcludeSemantics(child: row);
  }
}

/// One review: stars, who and when, the text, what was bought, the shop's answer.
class ReviewTile extends StatelessWidget {
  const ReviewTile({super.key, required this.review, this.reportable = false, this.trailing});

  final ReviewInfo review;

  /// Shows "Пожаловаться" (public lists, for signed-in people).
  final bool reportable;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final r = review;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.md, AppSpace.xs, AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    StarsRow(r.rating),
                    const SizedBox(height: 4),
                    Text(
                      [r.author ?? l.sideBuyer, formatDate(r.createdAt), if (r.edited) l.reviewEdited].join(' · '),
                      style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                    ),
                  ],
                ),
              ),
              ?trailing,
              if (reportable)
                IconButton(
                  tooltip: l.report,
                  icon: Icon(Icons.flag_outlined, size: 20, color: p.textTertiary),
                  onPressed: () => showReportSheet(context, target: ReportTarget.review, targetId: r.id, reasons: reviewReasons),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (r.text.isNotEmpty) ...[const SizedBox(height: AppSpace.sm), Text(r.text, style: context.text.bodyMedium)],
                if (r.products.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(l.reviewOrder(r.products.join(', ')), style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
                ],
                if (r.hidden) ...[
                  const SizedBox(height: 6),
                  Text(l.moderatedLabel, style: context.text.labelSmall?.copyWith(color: p.danger)),
                ],
                if (r.reply != null) ...[
                  const SizedBox(height: AppSpace.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpace.sm + 2),
                    decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(AppRadii.sm)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.shopReply, style: context.text.labelMedium?.copyWith(color: p.accent)),
                        const SizedBox(height: 2),
                        Text(r.reply!, style: context.text.bodyMedium),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Average stars with the count, and how many reviews gave each star (when known).
class RatingSummaryView extends StatelessWidget {
  const RatingSummaryView({super.key, required this.summary});

  final RatingSummary summary;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final s = summary;
    final most = s.stars.fold(0, (m, n) => n > m ? n : m);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.average?.toStringAsFixed(1) ?? '—', style: context.text.displaySmall?.copyWith(fontWeight: FontWeight.w700)),
            StarsRow(s.average ?? 0),
            const SizedBox(height: 4),
            Text(l.reviewsCount(s.count), style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
          ],
        ),
        if (s.stars.length == 5 && s.count > 0) ...[
          const SizedBox(width: AppSpace.xl),
          // Per star, 5 at the top: a short table with its bar (one hue, values printed).
          Expanded(
            child: Column(
              children: [
                for (var star = 5; star >= 1; star--)
                  Semantics(
                    label: '$star: ${s.stars[star - 1]}',
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 14,
                            child: Text('$star', style: context.text.labelSmall?.copyWith(color: p.textSecondary)),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: most == 0 ? 0 : (s.stars[star - 1] / most).clamp(0.0, 1.0),
                                child: Container(
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: p.chart1,
                                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 24,
                            child: Text(
                              '${s.stars[star - 1]}',
                              textAlign: TextAlign.end,
                              style: context.text.labelSmall?.copyWith(
                                color: p.textSecondary,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// The first reviews of a shop or a product, with "Все отзывы (N)". Shows nothing in the demo build.
class ReviewsSection extends StatefulWidget {
  const ReviewsSection({super.key, required this.title, required this.load});

  final String title;
  final Future<ReviewsPage> Function(int offset, int limit) load;

  @override
  State<ReviewsSection> createState() => _ReviewsSectionState();
}

class _ReviewsSectionState extends State<ReviewsSection> {
  ReviewsPage? _page;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!context.app.auth.serverConnected) return;
    try {
      final page = await widget.load(0, 3);
      if (mounted) setState(() => _page = page);
    } catch (_) {
      // Reviews are a bonus on this page: without them the rest still works.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final page = _page;
    if (page == null) return const SizedBox.shrink();
    final count = page.summary?.count ?? page.items.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.reviewsTitle, style: context.text.titleLarge),
          const SizedBox(height: AppSpace.md),
          if (page.items.isEmpty)
            Text(l.reviewsEmpty, style: context.text.bodyMedium?.copyWith(color: context.palette.textSecondary))
          else ...[
            if (page.summary != null) ...[RatingSummaryView(summary: page.summary!), const SizedBox(height: AppSpace.md)],
            for (final r in page.items) ...[
              ReviewTile(review: r, reportable: context.app.auth.signedIn),
              const SizedBox(height: AppSpace.sm),
            ],
            if (page.hasMore)
              OutlinedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => ReviewsScreen(title: widget.title, load: widget.load),
                  ),
                ),
                child: Text(l.allReviews(count)),
              ),
          ],
        ],
      ),
    );
  }
}

/// Every review of a shop or a product, page by page.
class ReviewsScreen extends StatefulWidget {
  const ReviewsScreen({super.key, required this.title, required this.load});

  final String title;
  final Future<ReviewsPage> Function(int offset, int limit) load;

  @override
  State<ReviewsScreen> createState() => _ReviewsScreenState();
}

class _ReviewsScreenState extends State<ReviewsScreen> {
  final List<ReviewInfo> _items = [];
  RatingSummary? _summary;
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || !_hasMore) return;
    setState(() => _loading = true);
    try {
      final page = await widget.load(_items.length, 20);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _summary ??= page.summary;
        _hasMore = page.hasMore;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PageScaffold(
      title: '${l.reviewsTitle} · ${widget.title}',
      body: _error != null && _items.isEmpty
          ? EmptyState(
              icon: Icons.cloud_off_rounded,
              title: l.loadFailed,
              hint: errorText(l, _error!),
              actionLabel: l.retry,
              onAction: _more,
            )
          : NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.pixels > n.metrics.maxScrollExtent - 400) _more();
                return false;
              },
              child: ListView(
                padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xxl + MediaQuery.paddingOf(context).bottom),
                children: [
                  if (_summary != null) ...[RatingSummaryView(summary: _summary!), const SizedBox(height: AppSpace.lg)],
                  if (!_loading && _items.isEmpty) EmptyState(icon: Icons.rate_review_outlined, title: l.reviewsEmpty),
                  for (final r in _items) ...[
                    ReviewTile(review: r, reportable: context.app.auth.signedIn),
                    const SizedBox(height: AppSpace.sm),
                  ],
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(AppSpace.lg),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                ],
              ),
            ),
    );
  }
}

/// The buyer rates their delivered order: 1 to 5 stars and an optional text.
Future<ReviewInfo?> showReviewSheet(BuildContext context, {required String orderId, ReviewInfo? existing}) =>
    showModalBottomSheet<ReviewInfo>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ReviewSheet(orderId: orderId, existing: existing),
    );

class _ReviewSheet extends StatefulWidget {
  const _ReviewSheet({required this.orderId, this.existing});

  final String orderId;
  final ReviewInfo? existing;

  @override
  State<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<_ReviewSheet> {
  late int _rating = widget.existing?.rating ?? 0;
  late final _text = TextEditingController(text: widget.existing?.text);
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final review = await context.reviewsApi.write(widget.orderId, rating: _rating, text: _text.text);
      if (mounted) Navigator.pop(context, review);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      context.showMessage(errorText(context.l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.existing == null ? l.rateOrder : l.editReview, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 1; i <= 5; i++)
                  IconButton(
                    tooltip: l.starsLabel(i),
                    iconSize: 40,
                    onPressed: () => setState(() => _rating = i),
                    icon: Icon(
                      i <= _rating ? Icons.star_rounded : Icons.star_outline_rounded,
                      color: i <= _rating ? p.warn : p.textTertiary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpace.md),
            TextField(
              controller: _text,
              maxLength: 1000,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: l.reviewTextHint),
            ),
            const SizedBox(height: AppSpace.md),
            FilledButton(onPressed: _rating == 0 || _busy ? null : _send, child: Text(l.reviewSend)),
          ],
        ),
      ),
    );
  }
}

/// The shop's one answer to a review.
Future<ReviewInfo?> showReplySheet(BuildContext context, ReviewInfo review) => showModalBottomSheet<ReviewInfo>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _ReplySheet(review: review),
);

class _ReplySheet extends StatefulWidget {
  const _ReplySheet({required this.review});

  final ReviewInfo review;

  @override
  State<_ReplySheet> createState() => _ReplySheetState();
}

class _ReplySheetState extends State<_ReplySheet> {
  final _text = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final review = await context.reviewsApi.reply(widget.review.id, _text.text);
      if (mounted) Navigator.pop(context, review);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      context.showMessage(errorText(context.l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.replyAction, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            ReviewTile(review: widget.review),
            const SizedBox(height: AppSpace.md),
            TextField(
              controller: _text,
              maxLength: 1000,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: l.replyHint),
              onChanged: (_) => setState(() {}),
            ),
            InfoNote(l.replyOnce),
            const SizedBox(height: AppSpace.md),
            FilledButton(onPressed: _text.text.trim().isEmpty || _busy ? null : _send, child: Text(l.replyAction)),
          ],
        ),
      ),
    );
  }
}

/// On a delivered order: "Оценить заказ", or the review with its answer.
class OrderReviewBlock extends StatelessWidget {
  const OrderReviewBlock({super.key, required this.order, required this.forShop, required this.onChanged});

  final RemoteOrder order;
  final bool forShop;
  final Future<void> Function() onChanged;

  Future<void> _write(BuildContext context) async {
    final l = context.l10n;
    final saved = await showReviewSheet(context, orderId: order.id, existing: order.review);
    if (saved == null || !context.mounted) return;
    context.showMessage(l.reviewSaved);
    await onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final review = order.review;
    if (review == null) {
      if (forShop || !order.canReview) return const SizedBox.shrink();
      return SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.star_rounded, color: p.warn),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: Text(l.rateOrder, style: context.text.titleMedium)),
              ],
            ),
            const SizedBox(height: 4),
            Text(l.reviewWithin30, style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
            const SizedBox(height: AppSpace.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _write(context),
                icon: const Icon(Icons.rate_review_outlined),
                label: Text(l.rateOrder),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(forShop ? l.reviewsTitle : l.yourReview),
        ReviewTile(review: review),
        if (!forShop && review.canEdit)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => _write(context),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: Text(l.editReview),
            ),
          ),
        if (!forShop && !review.canEdit) ...[
          const SizedBox(height: 4),
          Text(l.reviewLockedHint, style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
        ],
      ],
    );
  }
}
