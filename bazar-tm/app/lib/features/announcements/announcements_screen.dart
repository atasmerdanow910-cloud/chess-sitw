import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';

/// "Сообщения площадки": the owner's messages to the user's group, newest first.
class AnnouncementsScreen extends StatefulWidget {
  const AnnouncementsScreen({super.key});

  @override
  State<AnnouncementsScreen> createState() => _AnnouncementsScreenState();
}

class _AnnouncementsScreenState extends State<AnnouncementsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final store = context.app.announcements;
      await store.load();
      await store.markSeen();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final store = context.app.announcements;
    return PageScaffold(
      title: l.announcements,
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          if (store.items.isEmpty && store.loading) return const Center(child: CircularProgressIndicator());
          if (store.items.isEmpty && store.error != null) {
            return EmptyState(
              icon: Icons.cloud_off_rounded,
              title: l.loadFailed,
              hint: errorText(l, store.error!),
              actionLabel: l.retry,
              onAction: store.load,
            );
          }
          if (store.items.isEmpty) return EmptyState(icon: Icons.campaign_outlined, title: l.announcementsEmpty);
          return RefreshIndicator(
            onRefresh: store.load,
            child: ListView(
              padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xxl + MediaQuery.paddingOf(context).bottom),
              children: [
                for (final a in store.items) ...[
                  SurfaceCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.campaign_outlined, size: 20, color: p.accent),
                            const SizedBox(width: AppSpace.sm),
                            Expanded(
                              child: Text(
                                '${formatDate(a.createdAt)}, ${formatTime(a.createdAt)}',
                                style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                              ),
                            ),
                            if (a.isNew)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(99)),
                                child: Text(
                                  l.announcementNew,
                                  style: context.text.labelSmall?.copyWith(color: p.accent, fontWeight: FontWeight.w700),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: AppSpace.sm),
                        Text(a.title, style: context.text.titleMedium),
                        const SizedBox(height: 4),
                        SelectableText(a.body, style: context.text.bodyMedium),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.sm),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
