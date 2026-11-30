import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';

/// A message from the platform owner to all sellers or all buyers (day 8).
@immutable
class Announcement {
  const Announcement({required this.id, required this.title, required this.body, required this.createdAt, required this.isNew});

  factory Announcement.fromJson(Map<String, dynamic> j) => Announcement(
    id: j['id'] as String,
    title: j['title'] as String,
    body: j['body'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
    isNew: j['isNew'] as bool? ?? false,
  );

  final String id;
  final String title;
  final String body;
  final DateTime createdAt;
  final bool isNew;
}

/// "Сообщения площадки": the owner's messages for the user's group and how many are new.
class AnnouncementsStore extends ChangeNotifier {
  AnnouncementsStore(this.api);

  final ApiClient api;

  List<Announcement> items = const [];
  int unread = 0;
  bool loading = false;
  Object? error;

  /// The badge only: a tiny request at start, on return to the app and when the owner sends one.
  Future<void> refresh() async {
    if (!api.configured || api.accessToken == null) return;
    try {
      final count = ((await api.get('/announcements/unread'))['count'] as num).toInt();
      if (count != unread) {
        unread = count;
        notifyListeners();
      }
    } on ApiException {
      // The badge waits for the next chance.
    }
  }

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      final res = await api.get('/announcements');
      items = [for (final a in res['items'] as List) Announcement.fromJson(a as Map<String, dynamic>)];
      unread = (res['unread'] as num).toInt();
    } catch (e) {
      error = e;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// The list was opened: everything in it is seen now (the "new" marks stay on screen until next time).
  Future<void> markSeen() async {
    if (unread == 0) return;
    try {
      await api.post('/announcements/seen');
      unread = 0;
      notifyListeners();
    } on ApiException {
      // Seen next time.
    }
  }

  /// Signed out: nothing of the old account stays.
  void clear() {
    items = const [];
    unread = 0;
    notifyListeners();
  }
}
