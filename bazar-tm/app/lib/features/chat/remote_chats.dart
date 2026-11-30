import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/chat_remote.dart';
import '../../ui/api_errors.dart';
import '../../ui/cards.dart' show LoadMoreFooter;
import '../../ui/common.dart';
import '../profile/login_screen.dart';
import '../shell/root_shell.dart';
import 'remote_chat_screen.dart';

/// The Chats tab with a server: every conversation of the account, newest first — as a buyer
/// and, for a seller, with the shop's buyers too.
class RemoteChatsList extends StatelessWidget {
  const RemoteChatsList({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final app = context.app;
    final hub = app.chatHub;
    return ListenableBuilder(
      listenable: Listenable.merge([hub, app.auth]),
      builder: (context, _) {
        if (!app.auth.signedIn) {
          return EmptyState(
            icon: Icons.chat_bubble_outline_rounded,
            title: l.chatsEmpty,
            hint: l.signInToChat,
            actionLabel: l.signIn,
            onAction: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const LoginScreen())),
          );
        }
        if (!hub.loaded) {
          if (hub.error != null && !hub.loading) {
            return EmptyState(
              icon: Icons.cloud_off_rounded,
              title: l.loadError,
              hint: errorText(l, hub.error!),
              actionLabel: l.retry,
              onAction: hub.refresh,
            );
          }
          return const Center(child: CircularProgressIndicator());
        }
        final threads = hub.threads;
        if (threads.isEmpty) {
          return EmptyState(
            icon: Icons.chat_bubble_outline_rounded,
            title: l.chatsEmpty,
            hint: l.chatsEmptyHint,
            actionLabel: l.goToCatalog,
            onAction: () => context.openCatalog(),
          );
        }
        final push = app.push;
        final list = RefreshIndicator(
          onRefresh: hub.refresh,
          child: ListView.separated(
            padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, navBarSpace(context)),
            itemCount: threads.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              if (i == threads.length) {
                if (hub.hasMore) {
                  // The end of the list is on screen: bring the next conversations.
                  if (!hub.loading && hub.error == null) WidgetsBinding.instance.addPostFrameCallback((_) => hub.loadMore());
                  return LoadMoreFooter(loading: hub.loading, failed: hub.error != null, onRetry: hub.loadMore);
                }
                return Padding(
                  padding: const EdgeInsets.only(top: AppSpace.md),
                  child: InfoNote(l.chatFileSecurity, icon: Icons.lock_outline_rounded),
                );
              }
              return ThreadTile(thread: threads[i], typing: hub.isTyping(threads[i].id));
            },
          ),
        );
        if (push == null) return list;
        // Notifications are not allowed: say so above the list, with a button to ask again.
        return ValueListenableBuilder<bool>(
          valueListenable: push.blocked,
          builder: (context, blocked, _) => !blocked
              ? list
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, 0),
                      child: SurfaceCard(
                        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                        child: Row(
                          children: [
                            Icon(Icons.notifications_off_outlined, color: context.palette.warn),
                            const SizedBox(width: 10),
                            Expanded(child: Text(l.pushOffHint, style: context.text.bodyMedium)),
                            TextButton(onPressed: push.askAgain, child: Text(l.enableAction)),
                          ],
                        ),
                      ),
                    ),
                    Expanded(child: list),
                  ],
                ),
        );
      },
    );
  }
}

/// One conversation in the list.
class ThreadTile extends StatelessWidget {
  const ThreadTile({super.key, required this.thread, this.typing = false});

  final ChatThread thread;
  final bool typing;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final last = thread.last;
    final unread = thread.unread;
    final mineLast = last != null && last.fromMe;
    final tickIcon = !mineLast
        ? null
        : last.seq <= thread.peerDeliveredSeq
        ? Icons.done_all_rounded
        : Icons.done_rounded;
    final read = mineLast && last.seq <= thread.peerReadSeq;
    final (IconData? kindIcon, String preview) = switch (last) {
      null => (null, ''),
      ChatPreview(kind: ChatKind.photo) => (Icons.image_outlined, last.text.isEmpty ? l.photo : last.text),
      ChatPreview(kind: ChatKind.video) => (Icons.videocam_outlined, last.text.isEmpty ? l.video : last.text),
      ChatPreview(kind: ChatKind.voice) => (Icons.mic_none_rounded, l.voiceMessage),
      ChatPreview(card: 'product') when last.text.isEmpty => (Icons.sell_outlined, l.aboutProduct),
      ChatPreview(card: 'order') when last.text.isEmpty => (Icons.receipt_long_outlined, l.aboutOrder),
      _ => (null, last.text),
    };
    final now = DateTime.now();
    final at = thread.updatedAt;
    final when = at == null
        ? ''
        : (at.year == now.year && at.month == now.month && at.day == now.day ? formatTime(at) : relativeDay(context, at));
    return Pressable(
      semanticLabel: thread.peerName,
      onTap: () => openThread(context, thread),
      child: SurfaceCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            PeerAvatar(name: thread.peerName, logoUrl: thread.peerLogoUrl, size: 50),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          thread.peerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.titleSmall?.copyWith(fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600),
                        ),
                      ),
                      if (thread.side == ChatSide.shop) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(6)),
                          child: Text(l.customer, style: context.text.labelSmall?.copyWith(color: p.accent)),
                        ),
                      ],
                      const Spacer(),
                      Text(when, style: context.text.bodySmall?.copyWith(color: unread > 0 ? p.accent : p.textTertiary)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (typing)
                        Expanded(
                          child: Text(l.typingNow, style: context.text.bodyMedium?.copyWith(color: p.accent)),
                        )
                      else ...[
                        if (tickIcon != null) ...[
                          Icon(tickIcon, size: 15, color: read ? p.accent : p.textTertiary),
                          const SizedBox(width: 4),
                        ],
                        if (kindIcon != null) ...[Icon(kindIcon, size: 16, color: p.textSecondary), const SizedBox(width: 4)],
                        Expanded(
                          child: Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodyMedium?.copyWith(color: unread > 0 ? p.text : p.textSecondary),
                          ),
                        ),
                      ],
                      if (thread.blockedByMe || thread.blockedByPeer) Icon(Icons.block_rounded, size: 16, color: p.textTertiary),
                      if (unread > 0)
                        Container(
                          constraints: const BoxConstraints(minWidth: 22),
                          height: 22,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: p.accentFill, borderRadius: BorderRadius.circular(11)),
                          child: Text('$unread', style: context.text.labelSmall?.copyWith(color: p.onAccent, letterSpacing: 0)),
                        ),
                    ],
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
