import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';
import '../core/util/uuid.dart';
import 'chat_outbox.dart';
import 'chat_remote.dart';
import 'chat_socket.dart';

/// Ticks of one's own messages.
enum Tick { waiting, failed, sent, delivered, read }

/// All chats of the signed-in user, kept fresh over the WebSocket: the list, unread counters,
/// "typing", ticks, and the conversations open on screen. Messages typed without network wait in
/// the [outbox] and go out when it is back.
class ChatHub extends ChangeNotifier {
  ChatHub({required this.api, required this.socket, required this.outbox}) {
    _events = socket.events.listen(_onEvent);
    socket.addListener(_onSocket);
    outbox.onSent = _apply;
  }

  final ChatApi api;
  final ChatSocket socket;
  final ChatOutbox outbox;

  /// Order events from the server ("orders": new count, "order": status) for the orders screens.
  void Function(Map<String, dynamic> event)? onOrderEvent;

  /// The platform owner sent a message to all sellers or all buyers (its audience).
  void Function(String audience)? onAnnouncement;

  late final StreamSubscription<Map<String, dynamic>> _events;
  final Map<String, ConversationFeed> _feeds = {};

  /// Conversations where the other side is typing; each entry goes away by itself after a few seconds.
  final Map<String, Timer> _typing = {};
  List<ChatThread> _threads = [];
  bool _loaded = false;
  bool _loading = false;
  bool _hasMore = false;
  ApiException? _error;
  bool _active = false;
  bool _disposed = false;

  static const typingShownFor = Duration(seconds: 5);

  List<ChatThread> get threads => List.unmodifiable(_threads);
  bool get loaded => _loaded;
  bool get loading => _loading;
  bool get hasMore => _hasMore;
  ApiException? get error => _error;
  bool get active => _active;

  /// Conversations with unread messages: the badge on the Chats tab.
  int get unreadConversations => _threads.where((t) => t.unread > 0).length;

  bool isTyping(String conversationId) => _typing.containsKey(conversationId);

  ChatThread? thread(String id) => _threads.where((t) => t.id == id).firstOrNull;

  /// Signed in (or the app started with a saved session): connect, load the list, send what waits.
  Future<void> start(String userId) async {
    await outbox.adopt(userId);
    _active = true;
    socket.start();
    unawaited(refresh());
    unawaited(outbox.flush());
  }

  /// The app went to the background: push notifications take over.
  void pause() => socket.stop();

  /// Back on screen: reconnect and catch up.
  void resume() {
    if (!_active) return;
    socket.start();
    unawaited(refresh());
    unawaited(outbox.flush());
  }

  /// Signed out: forget everything of this account.
  Future<void> stop() async {
    _active = false;
    socket.stop();
    _threads = [];
    _loaded = false;
    _hasMore = false;
    _error = null;
    for (final t in _typing.values) {
      t.cancel();
    }
    _typing.clear();
    for (final feed in _feeds.values) {
      feed
        .._closed = true
        .._readTimer?.cancel();
    }
    _feeds.clear();
    await outbox.clear();
    notifyListeners();
  }

  Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    notifyListeners();
    try {
      final page = await api.list();
      _threads = page.items;
      _hasMore = page.hasMore;
      _loaded = true;
      _error = null;
      for (final t in _threads) {
        _feeds[t.id]?._adopt(t);
      }
    } on ApiException catch (e) {
      _error = e;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> loadMore() async {
    if (_loading || !_hasMore) return;
    _loading = true;
    notifyListeners();
    try {
      final page = await api.list(offset: _threads.length);
      final known = {for (final t in _threads) t.id};
      _threads = [..._threads, ...page.items.where((t) => !known.contains(t.id))];
      _hasMore = page.hasMore;
    } on ApiException catch (e) {
      _error = e;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// The conversation's live state for a screen. Call [release] when the screen closes.
  ConversationFeed open(ChatThread thread) {
    final feed = _feeds.putIfAbsent(thread.id, () => ConversationFeed._(this, thread));
    feed._users += 1;
    _remember(thread);
    return feed;
  }

  void release(ConversationFeed feed) {
    feed._users -= 1;
    if (feed._users <= 0) {
      feed._closed = true;
      if (identical(_feeds[feed.thread.id], feed)) _feeds.remove(feed.thread.id);
      // The screen's listeners are gone by now (children unmount first).
      feed.dispose();
    }
  }

  /// A screen opens while widgets are being built: the list hears about it right after.
  void _remember(ChatThread t) {
    final i = _threads.indexWhere((x) => x.id == t.id);
    if (i >= 0) {
      _threads[i] = t;
    } else if (t.last != null) {
      _threads.insert(0, t);
    } else {
      return;
    }
    scheduleMicrotask(() {
      if (!_disposed) notifyListeners();
    });
  }

  void _onSocket() {
    if (socket.online) {
      // Back online: catch up with what came while the connection was down.
      unawaited(refresh());
      for (final feed in _feeds.values) {
        unawaited(feed.catchUp());
      }
      unawaited(outbox.flush());
    }
    notifyListeners();
  }

  void _onEvent(Map<String, dynamic> e) {
    final id = e['conversationId'] as String?;
    switch (e['t']) {
      case 'message':
        _apply(ChatMessageRemote.fromJson(e['message'] as Map<String, dynamic>));
      case 'receipt':
        if (id == null) return;
        final delivered = (e['deliveredSeq'] as num).toInt();
        final read = (e['readSeq'] as num).toInt();
        final t = thread(id);
        if (t != null) _replace(t.copyWith(peerDeliveredSeq: delivered, peerReadSeq: read));
        _feeds[id]?._marks(delivered, read);
      case 'read':
        if (id == null) return;
        final seq = (e['seq'] as num).toInt();
        final t = thread(id);
        if (t != null && seq > t.myReadSeq) _replace(t.copyWith(myReadSeq: seq, unread: seq >= t.lastSeq ? 0 : t.lastSeq - seq));
      case 'typing':
        if (id == null) return;
        _typing.remove(id)?.cancel();
        _typing[id] = Timer(typingShownFor, () => _stopTyping(id));
        _feeds[id]?._notify();
        notifyListeners();
      case 'conversation':
        if (id != null) unawaited(_reload(id));
      case 'orders' || 'order':
        onOrderEvent?.call(e);
      case 'announcement':
        onAnnouncement?.call(e['audience'] as String? ?? '');
    }
  }

  void _stopTyping(String id) {
    if (_typing.remove(id) == null || _disposed) return;
    _feeds[id]?._notify();
    notifyListeners();
  }

  Future<void> _reload(String id) async {
    try {
      final fresh = await api.get(id);
      _replace(fresh, add: true);
      _feeds[id]?._adopt(fresh);
    } on ApiException {
      // The next list refresh brings it.
    }
  }

  /// A message from the server: the WebSocket event, or the answer to one's own send.
  void _apply(ChatMessageRemote m) {
    final feed = _feeds[m.conversationId];
    feed?._add(m);
    final t = thread(m.conversationId);
    if (t == null) {
      // The first message of a conversation this phone does not know yet.
      unawaited(refresh());
      return;
    }
    if (m.seq > t.lastSeq) {
      final seen = m.fromMe || (feed?.visible ?? false);
      if (!m.fromMe) _typing.remove(m.conversationId)?.cancel();
      _threads.remove(t);
      _threads.insert(
        0,
        t.copyWith(
          last: ChatPreview.of(m),
          lastSeq: m.seq,
          unread: seen ? 0 : t.unread + 1,
          myReadSeq: m.fromMe ? m.seq : t.myReadSeq,
          updatedAt: m.createdAt,
        ),
      );
      notifyListeners();
    }
    if (!m.fromMe) {
      if (feed != null && feed.visible) {
        feed.markRead();
      } else {
        // It reached the phone: the sender sees two ticks.
        socket.send({'t': 'delivered', 'conversationId': m.conversationId, 'seq': m.seq});
      }
    }
  }

  void _replace(ChatThread t, {bool add = false}) {
    final i = _threads.indexWhere((x) => x.id == t.id);
    if (i >= 0) {
      _threads[i] = t;
    } else if (add && t.last != null) {
      _threads.insert(0, t);
    } else {
      return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_events.cancel());
    socket.removeListener(_onSocket);
    for (final t in _typing.values) {
      t.cancel();
    }
    super.dispose();
  }
}

/// One conversation on screen: its messages (oldest first), the waiting ones, ticks and "typing".
class ConversationFeed extends ChangeNotifier {
  ConversationFeed._(this._hub, this._thread);

  final ChatHub _hub;
  ChatThread _thread;
  final List<ChatMessageRemote> _messages = [];
  int _users = 0;
  bool _closed = false;
  bool _loading = false;
  bool _loadingOlder = false;
  bool _hasOlder = false;
  bool _loaded = false;
  ApiException? _error;
  DateTime _typingSent = DateTime(2000);
  Timer? _readTimer;

  /// True while the conversation is on screen with the app in front: new messages count as read.
  bool visible = false;

  ChatThread get thread => _thread;
  List<ChatMessageRemote> get messages => List.unmodifiable(_messages);
  List<OutboxItem> get pending => _hub.outbox.of(_thread.id);
  bool get loading => _loading;
  bool get loadingOlder => _loadingOlder;
  bool get hasOlder => _hasOlder;
  bool get loaded => _loaded;
  ApiException? get error => _error;
  bool get peerTyping => _hub.isTyping(_thread.id);
  ChatOutbox get outbox => _hub.outbox;

  Tick tickOf(ChatMessageRemote m) => m.seq <= _thread.peerReadSeq
      ? Tick.read
      : m.seq <= _thread.peerDeliveredSeq
      ? Tick.delivered
      : Tick.sent;

  Future<void> load() async {
    if (_loading) return;
    _loading = true;
    _error = null;
    _notify();
    try {
      final page = await _hub.api.messages(_thread.id);
      _messages
        ..clear()
        ..addAll(page.items);
      _hasOlder = page.hasMore;
      _loaded = true;
      _adopt(_thread.copyWith(lastSeq: page.lastSeq, peerDeliveredSeq: page.peerDeliveredSeq, peerReadSeq: page.peerReadSeq));
      if (visible) markRead();
    } on ApiException catch (e) {
      _error = e;
    } finally {
      _loading = false;
      _notify();
    }
  }

  Future<void> loadOlder() async {
    if (_loadingOlder || !_hasOlder || _messages.isEmpty) return;
    _loadingOlder = true;
    _notify();
    try {
      final page = await _hub.api.messages(_thread.id, before: _messages.first.seq);
      final known = {for (final m in _messages) m.id};
      _messages.insertAll(0, page.items.where((m) => !known.contains(m.id)));
      _hasOlder = page.hasMore;
    } on ApiException catch (e) {
      _error = e;
    } finally {
      _loadingOlder = false;
      _notify();
    }
  }

  /// After a reconnect: everything newer than the last message on screen.
  Future<void> catchUp() async {
    if (!_loaded) return load();
    var after = _messages.lastOrNull?.seq ?? 0;
    try {
      for (var round = 0; round < 10; round++) {
        final page = await _hub.api.messages(_thread.id, after: after, limit: 100);
        for (final m in page.items) {
          _add(m);
        }
        _marks(page.peerDeliveredSeq, page.peerReadSeq);
        if (!page.hasMore || page.items.isEmpty) break;
        after = page.items.last.seq;
      }
      if (visible) markRead();
    } on ApiException {
      // The next reconnect tries again.
    }
  }

  /// Everything on screen counts as read (a short pause joins several messages into one request).
  void markRead() {
    _readTimer?.cancel();
    _readTimer = Timer(const Duration(milliseconds: 300), () async {
      final last = _messages.lastOrNull?.seq ?? 0;
      if (last <= _thread.myReadSeq || _closed) return;
      _adopt(_thread.copyWith(myReadSeq: last, unread: 0));
      try {
        await _hub.api.markRead(_thread.id, last);
      } on ApiException {
        // Read again next time the conversation opens.
      }
    });
  }

  /// The person is typing: the other side sees "typing…" (at most every 3 seconds).
  void typed() {
    final now = DateTime.now();
    if (now.difference(_typingSent) < const Duration(seconds: 3)) return;
    _typingSent = now;
    _hub.socket.send({'t': 'typing', 'conversationId': _thread.id});
  }

  Future<void> sendText(String text, {String? productId, String? productTitle, String? orderId, int? orderNumber}) => _hub.outbox.add(
    OutboxItem(
      clientId: uuidV4(),
      conversationId: _thread.id,
      kind: ChatKind.text,
      text: text.trim(),
      productId: productId,
      productTitle: productTitle,
      orderId: orderId,
      orderNumber: orderNumber,
      createdAt: DateTime.now(),
    ),
  );

  /// A photo, video or voice message already saved on the phone ([filePath]).
  Future<void> sendFile({
    required ChatKind kind,
    required String filePath,
    required String fileName,
    required String contentType,
    int? durationMs,
    String? thumbPath,
    String text = '',
  }) => _hub.outbox.add(
    OutboxItem(
      clientId: uuidV4(),
      conversationId: _thread.id,
      kind: kind,
      text: text,
      filePath: filePath,
      fileName: fileName,
      contentType: contentType,
      durationMs: durationMs,
      thumbPath: thumbPath,
      createdAt: DateTime.now(),
    ),
  );

  Future<void> setBlocked(bool blocked) async {
    final fresh = await _hub.api.setBlocked(_thread.id, blocked);
    _adopt(fresh);
  }

  Future<void> report(ReportWhy why, {String? messageId}) =>
      _hub.api.report(messageId == null ? ReportTarget.conversation : ReportTarget.message, messageId ?? _thread.id, why);

  void _adopt(ChatThread fresh) {
    _thread = fresh;
    _hub._replace(fresh);
    _notify();
  }

  void _marks(int delivered, int read) {
    if (delivered == _thread.peerDeliveredSeq && read == _thread.peerReadSeq) return;
    _thread = _thread.copyWith(peerDeliveredSeq: delivered, peerReadSeq: read);
    _notify();
  }

  /// False when the message was already here.
  bool _add(ChatMessageRemote m) {
    if (_messages.any((x) => x.id == m.id)) return false;
    var i = _messages.length;
    while (i > 0 && _messages[i - 1].seq > m.seq) {
      i -= 1;
    }
    _messages.insert(i, m);
    if (m.seq > _thread.lastSeq) _thread = _thread.copyWith(lastSeq: m.seq);
    _notify();
    return true;
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _readTimer?.cancel();
    super.dispose();
  }
}
