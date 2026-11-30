import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/api/api_client.dart';
import '../../core/format/money.dart';
import '../../core/platform/device_files.dart';
import '../../core/theme/glass.dart';
import '../../core/theme/tokens.dart';
import '../../data/chat_hub.dart';
import '../../data/chat_outbox.dart';
import '../../data/chat_remote.dart';
import '../../data/models.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import '../../ui/favorite_button.dart' show askToSignIn;
import '../../ui/photos.dart';
import '../orders/remote_orders.dart' show openRemoteOrder;
import '../product/product_screen.dart';
import '../shop/shop_screen.dart';
import 'chat_attach.dart';
import 'chat_media.dart';

/// "About this product / order": a card the next message carries.
@immutable
class ChatDraftCard {
  const ChatDraftCard.product({required String id, required this.title, this.price, this.photoUrl})
    : productId = id,
      orderId = null,
      orderNumber = null;

  const ChatDraftCard.order({required String id, required int number, this.price})
    : orderId = id,
      orderNumber = number,
      productId = null,
      title = '',
      photoUrl = null;

  final String? productId;
  final String? orderId;
  final int? orderNumber;
  final String title;
  final num? price;
  final String? photoUrl;
}

/// A buyer opens the conversation with a shop (from a product, the shop or an order page).
Future<void> openRemoteChat(BuildContext context, {required String shopId, ChatDraftCard? card}) async {
  final app = context.app;
  final l = context.l10n;
  if (!app.auth.signedIn) {
    askToSignIn(context, l.signInToChat);
    return;
  }
  final navigator = Navigator.of(context);
  try {
    final thread = await app.chatHub.api.openWithShop(shopId);
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => RemoteChatScreen(thread: thread, card: card),
      ),
    );
  } on ApiException catch (e) {
    if (context.mounted) context.showMessage(errorText(l, e));
  }
}

/// The shop writes to the buyer of one of its orders (writing first is allowed only so).
Future<void> openChatForOrder(BuildContext context, {required String orderId, required int number, num? total}) async {
  final l = context.l10n;
  final navigator = Navigator.of(context);
  try {
    final thread = await context.app.chatHub.api.openForOrder(orderId);
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => RemoteChatScreen(
          thread: thread,
          card: ChatDraftCard.order(id: orderId, number: number, price: total),
        ),
      ),
    );
  } on ApiException catch (e) {
    if (context.mounted) context.showMessage(errorText(l, e));
  }
}

/// Opens a conversation from the chats list or a notification.
Future<void> openThread(BuildContext context, ChatThread thread) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => RemoteChatScreen(thread: thread)));

/// Round picture of the other side: the shop's logo, or initials on a colour.
class PeerAvatar extends StatelessWidget {
  const PeerAvatar({super.key, required this.name, this.logoUrl, this.size = 44});

  final String name;
  final String? logoUrl;
  final double size;

  static const _colors = [Color(0xFF1F7A4D), Color(0xFF2D5FA8), Color(0xFF8A4FB8), Color(0xFFB86A1F), Color(0xFF2B8C8C), Color(0xFFA8423F)];

  @override
  Widget build(BuildContext context) {
    if (logoUrl != null) {
      return SizedBox(
        width: size,
        height: size,
        child: NetPhoto(logoUrl!, radius: size * 0.32),
      );
    }
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final initials = words.isEmpty ? '?' : words.take(2).map((w) => w.characters.first.toUpperCase()).join();
    final color = _colors[name.hashCode.abs() % _colors.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(size * 0.32)),
      child: Text(
        initials,
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.36),
      ),
    );
  }
}

/// One conversation with the server behind it: messages, ticks, "typing", photos, videos, voice.
class RemoteChatScreen extends StatefulWidget {
  const RemoteChatScreen({super.key, required this.thread, this.card});

  final ChatThread thread;

  /// A product or order card for the first message (when opened from its page).
  final ChatDraftCard? card;

  @override
  State<RemoteChatScreen> createState() => _RemoteChatScreenState();
}

class _RemoteChatScreenState extends State<RemoteChatScreen> {
  final _input = TextEditingController();
  late final ChatHub _hub = context.app.chatHub;
  late final DeviceFiles _files = context.app.files;
  late final ConversationFeed _feed = _hub.open(widget.thread);
  late final VoiceRecorder _recorder = VoiceRecorder(_files)..onLimit = _sendVoice;
  late final AppLifecycleListener _lifecycle;
  late ChatDraftCard? _card = widget.card;
  bool _sendingVoice = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _feed.visible = true;
        _feed.markRead();
      },
      onHide: () => _feed.visible = false,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _feed.visible = true;
      _feed.loaded ? unawaited(_feed.catchUp()) : unawaited(_feed.load());
    });
  }

  @override
  void dispose() {
    _feed.visible = false;
    _hub.release(_feed);
    _lifecycle.dispose();
    _recorder.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final card = _card;
    if (text.isEmpty && card == null) return;
    _input.clear();
    setState(() => _card = null);
    await _feed.sendText(
      text,
      productId: card?.productId,
      productTitle: card?.productId == null ? null : card!.title,
      orderId: card?.orderId,
      orderNumber: card?.orderNumber,
    );
  }

  Future<void> _startVoice() async {
    final l = context.l10n;
    if (kIsWeb) {
      context.showMessage(l.voiceOnPhoneOnly);
      return;
    }
    try {
      if (!await _recorder.start() && mounted) context.showMessage(l.micPermission);
    } catch (_) {
      if (mounted) context.showMessage(l.micPermission);
    }
  }

  Future<void> _sendVoice() async {
    if (_sendingVoice) return;
    _sendingVoice = true;
    try {
      final voice = await _recorder.finish();
      if (voice == null) return;
      await _feed.sendFile(
        kind: ChatKind.voice,
        filePath: voice.path,
        fileName: 'voice.m4a',
        contentType: 'audio/mp4',
        durationMs: voice.durationMs,
      );
    } catch (_) {
      if (mounted) context.showMessage(context.l10n.errUnknown);
    } finally {
      _sendingVoice = false;
    }
  }

  Future<void> _report() async {
    final l = context.l10n;
    final why = await showModalBottomSheet<ReportWhy>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.reportTitle, style: context.text.titleLarge),
              const SizedBox(height: AppSpace.sm),
              for (final (why, label) in [
                (ReportWhy.fraud, l.reasonFraud),
                (ReportWhy.spam, l.reasonSpam),
                (ReportWhy.rude, l.reasonRude),
                (ReportWhy.prohibited, l.reasonProhibited),
                (ReportWhy.other, l.reasonOther),
              ])
                ListTile(title: Text(label), onTap: () => Navigator.pop(sheet, why)),
            ],
          ),
        ),
      ),
    );
    if (why == null || !mounted) return;
    try {
      await _feed.report(why);
      if (mounted) context.showMessage(l.reportSent);
    } on ApiException catch (e) {
      if (mounted) context.showMessage(errorText(l, e));
    }
  }

  Future<void> _toggleBlock() async {
    final l = context.l10n;
    final blocking = !_feed.thread.blockedByMe;
    if (blocking) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.blockChatQuestion),
          content: Text(l.blockChatHint),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l.cancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l.blockChat)),
          ],
        ),
      );
      if (sure != true) return;
    }
    try {
      await _feed.setBlocked(blocking);
    } on ApiException catch (e) {
      if (mounted) context.showMessage(errorText(l, e));
    }
  }

  Future<void> _openShop(String shopId) async {
    final navigator = Navigator.of(context);
    try {
      final shop = await context.app.catalog.shop(shopId);
      await navigator.push(MaterialPageRoute<void>(builder: (_) => ShopScreen(shop: shop)));
    } on ApiException catch (e) {
      if (mounted) context.showMessage(errorText(context.l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: Listenable.merge([_feed, _hub.socket]),
      builder: (context, _) {
        final thread = _feed.thread;
        return PageScaffold(
          leading: const BackButton(),
          titleWidget: _Header(thread: thread, typing: _feed.peerTyping, online: _hub.socket.online),
          actions: [
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'shop' => _openShop(thread.shopId!),
                'block' => _toggleBlock(),
                _ => _report(),
              },
              itemBuilder: (_) => [
                if (thread.shopId != null) PopupMenuItem(value: 'shop', child: Text(l.openShop)),
                PopupMenuItem(value: 'block', child: Text(thread.blockedByMe ? l.unblockChat : l.blockChat)),
                PopupMenuItem(value: 'report', child: Text(l.report)),
              ],
            ),
          ],
          body: Column(
            children: [
              Expanded(
                child: _Messages(feed: _feed, files: _files),
              ),
              if (!thread.shopActive)
                _Banner(text: l.shopBlockedChat)
              else if (thread.blockedByMe)
                _Banner(text: l.blockedByMe, action: l.unblockChat, onAction: _toggleBlock)
              else if (thread.blockedByPeer)
                _Banner(text: l.blockedByPeer)
              else ...[
                if (_card != null) _DraftCardBar(card: _card!, onRemove: () => setState(() => _card = null)),
                ListenableBuilder(
                  listenable: _recorder,
                  builder: (context, _) => _recorder.recording
                      ? _ComposerFrame(
                          child: RecordingBar(recorder: _recorder, onCancel: _recorder.cancel, onSend: _sendVoice),
                        )
                      : _Composer(
                          controller: _input,
                          onSend: _send,
                          onAttach: () => showAttachSheet(context, _feed, _files),
                          onVoice: _startVoice,
                          onTyping: _feed.typed,
                          hasCard: _card != null,
                        ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.thread, required this.typing, required this.online});

  final ChatThread thread;
  final bool typing;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final subtitle = typing
        ? Text(l.typingNow, style: context.text.bodySmall?.copyWith(color: p.accent))
        : !online
        ? Text(l.connecting, style: context.text.bodySmall?.copyWith(color: p.textTertiary))
        : thread.side == ChatSide.shop
        ? Text(l.customer, style: context.text.bodySmall?.copyWith(color: p.textSecondary))
        : null;
    return Row(
      children: [
        PeerAvatar(name: thread.peerName, logoUrl: thread.peerLogoUrl, size: 38),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(thread.peerName, style: context.text.titleMedium, overflow: TextOverflow.ellipsis),
              ?subtitle,
            ],
          ),
        ),
      ],
    );
  }
}

/// A chronological line of the conversation: a day label, a message, or a message waiting to go.
sealed class _Line {}

class _DayLine extends _Line {
  _DayLine(this.label);
  final String label;
}

class _MessageLine extends _Line {
  _MessageLine(this.message);
  final ChatMessageRemote message;
}

class _PendingLine extends _Line {
  _PendingLine(this.item);
  final OutboxItem item;
}

class _Messages extends StatelessWidget {
  const _Messages({required this.feed, required this.files});

  final ConversationFeed feed;
  final DeviceFiles files;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: feed.outbox,
      builder: (context, _) {
        if (!feed.loaded && feed.loading) return const Center(child: CircularProgressIndicator());
        if (!feed.loaded && feed.error != null) {
          return EmptyState(
            icon: Icons.cloud_off_rounded,
            title: l.loadError,
            hint: errorText(l, feed.error!),
            actionLabel: l.retry,
            onAction: feed.load,
          );
        }
        final lines = _lines(context);
        final reversed = lines.reversed.toList();
        final waiting = feed.outbox.waitingForNetwork && feed.pending.isNotEmpty;
        return Column(
          children: [
            Expanded(
              child: ListView.builder(
                reverse: true,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.md, AppSpace.md),
                itemCount: reversed.length + 1,
                itemBuilder: (context, i) {
                  if (i == reversed.length) {
                    if (feed.hasOlder) {
                      WidgetsBinding.instance.addPostFrameCallback((_) => feed.loadOlder());
                      return const Padding(
                        padding: EdgeInsets.all(AppSpace.md),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.md),
                      child: InfoNote(l.chatProtected, icon: Icons.lock_outline_rounded),
                    );
                  }
                  return switch (reversed[i]) {
                    _DayLine(:final label) => _DaySeparator(label),
                    _MessageLine(:final message) => _MessageBubble(
                      message: message,
                      tick: message.fromMe ? feed.tickOf(message) : null,
                      asShop: feed.thread.side == ChatSide.shop,
                    ),
                    _PendingLine(:final item) => _PendingBubble(item: item, files: files, outbox: feed.outbox),
                  };
                },
              ),
            ),
            if (waiting)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(l.waitingForNetwork, style: context.text.labelSmall?.copyWith(color: context.palette.textTertiary)),
              ),
          ],
        );
      },
    );
  }

  List<_Line> _lines(BuildContext context) {
    final out = <_Line>[];
    DateTime? lastDay;
    void day(DateTime t) {
      final d = DateTime(t.year, t.month, t.day);
      if (d == lastDay) return;
      lastDay = d;
      final now = DateTime.now();
      out.add(_DayLine(d == DateTime(now.year, now.month, now.day) ? context.l10n.today : relativeDay(context, t)));
    }

    for (final m in feed.messages) {
      day(m.createdAt);
      out.add(_MessageLine(m));
    }
    // Messages the server already has are not shown twice while their answer is on its way.
    final arrived = {for (final m in feed.messages) ?m.clientId};
    for (final item in feed.pending) {
      if (arrived.contains(item.clientId)) continue;
      day(item.createdAt);
      out.add(_PendingLine(item));
    }
    return out;
  }
}

class _DaySeparator extends StatelessWidget {
  const _DaySeparator(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
    child: Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: context.palette.surface, borderRadius: BorderRadius.circular(99)),
        child: Text(label, style: context.text.labelSmall?.copyWith(color: context.palette.textSecondary)),
      ),
    ),
  );
}

/// The frame of a message: own messages on the right in the accent colour.
class _BubbleFrame extends StatelessWidget {
  const _BubbleFrame({required this.mine, required this.children, required this.meta, this.tight = false});

  final bool mine;
  final List<Widget> children;
  final Widget meta;

  /// Photos and videos fill the bubble almost to the edge.
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: EdgeInsets.all(tight ? 4 : 10),
          decoration: BoxDecoration(
            color: mine ? p.accentFill : p.surfaceRaised,
            border: mine ? null : Border.all(color: p.line),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(mine ? 18 : 6),
              bottomRight: Radius.circular(mine ? 6 : 18),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ...children,
              const SizedBox(height: 3),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: EdgeInsets.only(right: tight ? 6 : 0, bottom: tight ? 2 : 0),
                  child: meta,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.time, required this.mine, this.tick});

  final DateTime time;
  final bool mine;
  final Tick? tick;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = mine ? p.onAccent : p.text;
    final icon = switch (tick) {
      Tick.waiting => Icons.schedule_rounded,
      Tick.failed => Icons.error_outline_rounded,
      Tick.sent => Icons.done_rounded,
      Tick.delivered || Tick.read => Icons.done_all_rounded,
      null => null,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(formatTime(time), style: context.text.labelSmall?.copyWith(color: fg.withValues(alpha: 0.7), letterSpacing: 0)),
        if (icon != null) ...[
          const SizedBox(width: 3),
          Icon(
            icon,
            size: 15,
            color: tick == Tick.failed
                ? p.danger
                : tick == Tick.read
                ? fg
                : fg.withValues(alpha: 0.6),
            semanticLabel: tick?.name,
          ),
        ],
      ],
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, this.tick, required this.asShop});

  final ChatMessageRemote message;
  final Tick? tick;

  /// The viewer is the shop: an order card opens the shop's view of the order.
  final bool asShop;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final m = message;
    final mine = m.fromMe;
    final fg = mine ? p.onAccent : p.text;
    final media = m.media;
    final tight = media != null && !media.deleted && media.kind != ChatKind.voice;
    return _BubbleFrame(
      mine: mine,
      tight: tight && m.text.isEmpty,
      meta: _Meta(time: m.createdAt, mine: mine, tick: tick),
      children: [
        if (m.product != null) _ProductCardView(card: m.product!, mine: mine),
        if (m.order != null) _OrderCardView(card: m.order!, mine: mine, asShop: asShop),
        if (media != null)
          if (media.deleted)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.hide_image_outlined, size: 18, color: fg.withValues(alpha: 0.7)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(l.fileDeleted, style: context.text.bodyMedium?.copyWith(color: fg.withValues(alpha: 0.8))),
                ),
              ],
            )
          else
            switch (media.kind) {
              ChatKind.photo => ChatPhoto(media: media),
              ChatKind.video => VideoBody(media: media),
              ChatKind.voice => VoiceBody(media: media, color: fg),
              ChatKind.text => const SizedBox.shrink(),
            },
        if (m.text.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(tight ? 6 : 0, (m.product ?? m.order ?? media) != null ? 6 : 0, tight ? 6 : 0, 0),
            child: Text(m.text, style: context.text.bodyLarge?.copyWith(color: fg)),
          ),
      ],
    );
  }
}

class _ProductCardView extends StatelessWidget {
  const _ProductCardView({required this.card, required this.mine});

  final ChatProductCard card;
  final bool mine;

  Future<void> _open(BuildContext context) async {
    final navigator = Navigator.of(context);
    try {
      final Product product = await context.app.catalog.product(card.id);
      await navigator.push(MaterialPageRoute<void>(builder: (_) => ProductScreen(product: product)));
    } on ApiException {
      if (context.mounted) context.showMessage(context.l10n.notForSale);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = mine ? p.onAccent : p.text;
    return Pressable(
      semanticLabel: card.title,
      onTap: () => _open(context),
      child: Container(
        width: 240,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(color: (mine ? Colors.white : p.accent).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              height: 44,
              child: card.photoUrl == null
                  ? Icon(Icons.inventory_2_outlined, color: fg.withValues(alpha: 0.7))
                  : NetPhoto(card.photoUrl!, radius: 10),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    card.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(color: fg),
                  ),
                  Text(
                    card.available ? formatTmt(card.price) : context.l10n.notForSale,
                    style: context.text.titleSmall?.copyWith(color: fg.withValues(alpha: card.available ? 1 : 0.7)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderCardView extends StatelessWidget {
  const _OrderCardView({required this.card, required this.mine, required this.asShop});

  final ChatOrderCard card;
  final bool mine;
  final bool asShop;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final fg = mine ? p.onAccent : p.text;
    final status = switch (card.status) {
      OrderStatus.created => l.statusNew,
      OrderStatus.confirmed => l.statusConfirmed,
      OrderStatus.shipping => l.statusShipping,
      OrderStatus.delivered => l.statusDelivered,
      OrderStatus.cancelled => l.statusCancelled,
    };
    return Pressable(
      semanticLabel: l.orderNumber('${card.number}'),
      onTap: () => openRemoteOrder(context, card.id, forShop: asShop),
      child: Container(
        width: 240,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: (mine ? Colors.white : p.accent).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            Icon(Icons.receipt_long_outlined, color: fg.withValues(alpha: 0.8)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.orderNumber('${card.number}'), style: context.text.titleSmall?.copyWith(color: fg)),
                  Text('$status · ${formatTmt(card.total)}', style: context.text.bodySmall?.copyWith(color: fg.withValues(alpha: 0.8))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A message on its way: shows what was sent at once, with a clock, upload progress, or an error.
class _PendingBubble extends StatelessWidget {
  const _PendingBubble({required this.item, required this.files, required this.outbox});

  final OutboxItem item;
  final DeviceFiles files;
  final ChatOutbox outbox;

  Future<void> _options(BuildContext context) async {
    final l = context.l10n;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.refresh_rounded), title: Text(l.retry), onTap: () => Navigator.pop(sheet, 'retry')),
            ListTile(leading: const Icon(Icons.delete_outline_rounded), title: Text(l.delete), onTap: () => Navigator.pop(sheet, 'delete')),
          ],
        ),
      ),
    );
    if (choice == 'retry') outbox.retry(item.clientId);
    if (choice == 'delete') await outbox.discard(item.clientId);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final failed = item.state == OutboxState.failed;
    final uploading = item.state == OutboxState.sending && item.kind != ChatKind.text && item.mediaId == null;
    final fg = p.onAccent;
    Widget? body;
    switch (item.kind) {
      case ChatKind.photo:
        body = FutureBuilder(
          future: files.read(item.filePath!),
          builder: (context, snap) => ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: 230,
              height: 172,
              child: snap.data == null
                  ? ColoredBox(color: fg.withValues(alpha: 0.1))
                  : Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          ),
        );
      case ChatKind.video:
        body = Container(
          width: 230,
          height: 130,
          decoration: BoxDecoration(color: fg.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
          child: Icon(Icons.videocam_outlined, color: fg, size: 40),
        );
      case ChatKind.voice:
        body = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mic_none_rounded, color: fg),
            const SizedBox(width: 6),
            Text('${l.voiceMessage} ${formatDuration(item.durationMs ?? 0)}', style: context.text.bodyMedium?.copyWith(color: fg)),
          ],
        );
      case ChatKind.text:
        body = null;
    }
    return GestureDetector(
      onTap: failed ? () => _options(context) : null,
      child: Opacity(
        opacity: failed ? 0.75 : 1,
        child: _BubbleFrame(
          mine: true,
          tight: body != null && item.kind != ChatKind.voice && item.text.isEmpty,
          meta: _Meta(time: item.createdAt, mine: true, tick: failed ? Tick.failed : Tick.waiting),
          children: [
            if (item.productTitle != null)
              Text('${l.aboutProduct}: ${item.productTitle}', style: context.text.bodySmall?.copyWith(color: fg)),
            if (item.orderNumber != null) Text(l.orderNumber('${item.orderNumber}'), style: context.text.bodySmall?.copyWith(color: fg)),
            ?body,
            if (uploading)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(l.uploadingPercent((item.progress * 100).round()), style: context.text.labelSmall?.copyWith(color: fg)),
              ),
            if (item.text.isNotEmpty) Text(item.text, style: context.text.bodyLarge?.copyWith(color: fg)),
            if (failed)
              Text(
                '${l.messageFailed}: ${_failure(l, item.error)}',
                style: context.text.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w700),
              ),
          ],
        ),
      ),
    );
  }

  String _failure(AppLocalizations l, String? code) =>
      code == 'file_missing' ? l.errFileMissing : errorText(l, ApiException(code ?? 'unknown'));
}

class _DraftCardBar extends StatelessWidget {
  const _DraftCardBar({required this.card, required this.onRemove});

  final ChatDraftCard card;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: SurfaceCard(
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        radius: AppRadii.md,
        child: Row(
          children: [
            Icon(card.productId != null ? Icons.sell_outlined : Icons.receipt_long_outlined, color: p.accent, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                card.productId != null ? '${l.aboutProduct}: ${card.title}' : '${l.aboutOrder} ${l.orderNumber('${card.orderNumber}')}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodyMedium,
              ),
            ),
            IconButton(tooltip: l.removeCard, onPressed: onRemove, icon: const Icon(Icons.close_rounded, size: 20)),
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: SurfaceCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.block_rounded, color: context.palette.textSecondary),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: context.text.bodyMedium)),
            if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
          ],
        ),
      ),
    ),
  );
}

class _ComposerFrame extends StatelessWidget {
  const _ComposerFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(10, 0, 10, 10 + MediaQuery.paddingOf(context).bottom),
    child: GlassSurface(radius: 26, padding: const EdgeInsets.all(5), child: child),
  );
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.onSend,
    required this.onAttach,
    required this.onVoice,
    required this.onTyping,
    required this.hasCard,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final VoidCallback onVoice;
  final VoidCallback onTyping;
  final bool hasCard;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return _ComposerFrame(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            tooltip: l.attach,
            onPressed: onAttach,
            icon: Icon(Icons.add_circle_outline_rounded, color: p.textSecondary),
          ),
          Expanded(
            child: TextField(
              controller: controller,
              minLines: 1,
              maxLines: 5,
              maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => onTyping(),
              decoration: InputDecoration(
                filled: false,
                counterText: '',
                hintText: l.messageHint,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final empty = controller.text.trim().isEmpty && !hasCard;
              return AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.fast),
                child: empty
                    ? IconButton(
                        key: const ValueKey('mic'),
                        tooltip: l.recordVoice,
                        onPressed: onVoice,
                        icon: Icon(Icons.mic_none_rounded, color: p.textSecondary),
                      )
                    : IconButton.filled(
                        key: const ValueKey('send'),
                        tooltip: l.send,
                        onPressed: onSend,
                        style: IconButton.styleFrom(backgroundColor: p.accentFill, foregroundColor: p.onAccent),
                        icon: const Icon(Icons.arrow_upward_rounded),
                      ),
              );
            },
          ),
        ],
      ),
    );
  }
}
