import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api/api_client.dart';
import '../core/platform/device_files.dart';
import 'chat_remote.dart';

enum OutboxState { waiting, sending, failed }

/// A message that is not on the server yet: typed or recorded without network, or being uploaded.
class OutboxItem {
  OutboxItem({
    required this.clientId,
    required this.conversationId,
    required this.kind,
    this.text = '',
    this.productId,
    this.productTitle,
    this.orderId,
    this.orderNumber,
    this.filePath,
    this.fileName,
    this.contentType,
    this.durationMs,
    this.thumbPath,
    this.mediaId,
    required this.createdAt,
    this.state = OutboxState.waiting,
    this.error,
  });

  factory OutboxItem.fromJson(Map<String, dynamic> j) => OutboxItem(
    clientId: j['clientId'] as String,
    conversationId: j['conversationId'] as String,
    kind: chatKindFromApi(j['kind'] as String),
    text: j['text'] as String? ?? '',
    productId: j['productId'] as String?,
    productTitle: j['productTitle'] as String?,
    orderId: j['orderId'] as String?,
    orderNumber: (j['orderNumber'] as num?)?.toInt(),
    filePath: j['filePath'] as String?,
    fileName: j['fileName'] as String?,
    contentType: j['contentType'] as String?,
    durationMs: (j['durationMs'] as num?)?.toInt(),
    thumbPath: j['thumbPath'] as String?,
    mediaId: j['mediaId'] as String?,
    createdAt: DateTime.parse(j['createdAt'] as String),
    state: j['failed'] == true ? OutboxState.failed : OutboxState.waiting,
    error: j['error'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'clientId': clientId,
    'conversationId': conversationId,
    'kind': chatKindToApi(kind),
    'text': text,
    'productId': ?productId,
    'productTitle': ?productTitle,
    'orderId': ?orderId,
    'orderNumber': ?orderNumber,
    'filePath': ?filePath,
    'fileName': ?fileName,
    'contentType': ?contentType,
    'durationMs': ?durationMs,
    'thumbPath': ?thumbPath,
    'mediaId': ?mediaId,
    'createdAt': createdAt.toIso8601String(),
    if (state == OutboxState.failed) 'failed': true,
    'error': ?error,
  };

  final String clientId;
  final String conversationId;
  final ChatKind kind;
  final String text;
  final String? productId;
  final String? productTitle;
  final String? orderId;
  final int? orderNumber;

  /// The file on the phone (photo, video, voice) until it is uploaded.
  final String? filePath;
  final String? fileName;
  final String? contentType;
  final int? durationMs;
  final String? thumbPath;

  /// Set once the file is on the server: a retry then sends only the message.
  String? mediaId;
  final DateTime createdAt;
  OutboxState state;

  /// The server's error code when the message can't be sent as it is (blocked, too big …).
  String? error;

  /// Upload progress 0…1 (not kept between app starts).
  double progress = 0;
}

/// Messages waiting to be sent, kept on the phone, sent in order when there is a network.
///
/// A dropped connection is not a failure: the message waits and goes later. The app's own id of
/// each message (clientId) makes a repeat harmless — the server answers with the same message.
/// Only real refusals (blocked conversation, a file of a wrong type …) mark it failed; the person
/// can then try again or delete it.
class ChatOutbox extends ChangeNotifier {
  ChatOutbox({required this._api, required this._files, this._prefs}) {
    _restore();
  }

  final ChatApi _api;
  final DeviceFiles _files;
  final SharedPreferences? _prefs;

  static const _key = 'chat_outbox_v1';
  static const _ownerKey = 'chat_outbox_owner';
  static const keepFor = Duration(days: 7);
  static const retryAfter = Duration(seconds: 15);

  final List<OutboxItem> _items = [];
  bool _flushing = false;
  Timer? _retry;
  DateTime _lastProgress = DateTime(2000);

  /// Called with the server's copy of each sent message (the conversation replaces the waiting one).
  void Function(ChatMessageRemote message)? onSent;

  /// True while the server can't be reached: the next try waits a little.
  bool get waitingForNetwork => _retry?.isActive ?? false;
  bool get isEmpty => _items.isEmpty;
  List<OutboxItem> get items => List.unmodifiable(_items);
  List<OutboxItem> of(String conversationId) => [
    for (final i in _items)
      if (i.conversationId == conversationId) i,
  ];

  Future<void> add(OutboxItem item) async {
    _items.add(item);
    _save();
    notifyListeners();
    await flush();
  }

  /// Sends what is waiting, one by one. Stops at the first network problem and tries again later.
  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    _retry?.cancel();
    try {
      while (true) {
        final next = _items.where((i) => i.state == OutboxState.waiting).firstOrNull;
        if (next == null) break;
        if (!await _sendOne(next)) break;
      }
    } finally {
      _flushing = false;
    }
  }

  void retry(String clientId) {
    final item = _items.where((i) => i.clientId == clientId).firstOrNull;
    if (item == null) return;
    item
      ..state = OutboxState.waiting
      ..error = null;
    _save();
    notifyListeners();
    unawaited(flush());
  }

  Future<void> discard(String clientId) async {
    final item = _items.where((i) => i.clientId == clientId).firstOrNull;
    if (item == null) return;
    _items.remove(item);
    await _dropFiles(item);
    _save();
    notifyListeners();
  }

  /// The account the waiting messages belong to. Another account signing in on this phone
  /// starts with an empty queue; the same account after an app restart keeps it.
  Future<void> adopt(String userId) async {
    final prefs = _prefs;
    final owner = prefs?.getString(_ownerKey);
    if (owner != null && owner != userId) await clear();
    if (owner != userId) await prefs?.setString(_ownerKey, userId);
  }

  /// Signed out: another account must not send these.
  Future<void> clear() async {
    _retry?.cancel();
    for (final item in List.of(_items)) {
      await _dropFiles(item);
    }
    _items.clear();
    _save();
    unawaited(_prefs?.remove(_ownerKey));
    notifyListeners();
  }

  /// False when the network failed and the rest has to wait.
  Future<bool> _sendOne(OutboxItem item) async {
    item.state = OutboxState.sending;
    notifyListeners();
    try {
      if (item.kind != ChatKind.text && item.mediaId == null) {
        final bytes = item.filePath == null ? null : await _files.read(item.filePath!);
        if (bytes == null) return _fail(item, 'file_missing');
        final thumb = item.thumbPath == null ? null : await _files.read(item.thumbPath!);
        final media = await _api.upload(
          item.conversationId,
          kind: item.kind,
          bytes: bytes,
          filename: item.fileName ?? 'file',
          contentType: item.contentType ?? 'application/octet-stream',
          durationMs: item.durationMs,
          thumb: thumb,
          onProgress: (sent) {
            item.progress = sent;
            final now = DateTime.now();
            if (now.difference(_lastProgress) > const Duration(milliseconds: 120) || sent >= 1) {
              _lastProgress = now;
              notifyListeners();
            }
          },
        );
        item.mediaId = media.id;
        _save();
      }
      final message = await _api.send(
        item.conversationId,
        clientId: item.clientId,
        text: item.text,
        mediaId: item.mediaId,
        productId: item.productId,
        orderId: item.orderId,
      );
      _items.remove(item);
      await _dropFiles(item);
      _save();
      notifyListeners();
      onSent?.call(message);
      return true;
    } on ApiException catch (e) {
      if (e.isNetwork || e.code == 'server_unavailable' || e.code == 'too_many_requests' || e.code == 'unknown') {
        item.state = OutboxState.waiting;
        notifyListeners();
        _retry = Timer(retryAfter, () => unawaited(flush()));
        return false;
      }
      if (e.code == 'session_expired' || e.code == 'unauthorized' || e.code == 'not_configured') {
        item.state = OutboxState.waiting;
        notifyListeners();
        return false;
      }
      // An upload nobody sent for a day is removed by the server: upload it again once.
      if (e.code == 'invalid_media' && item.mediaId != null) {
        item
          ..mediaId = null
          ..state = OutboxState.waiting;
        _save();
        return true;
      }
      return _fail(item, e.code);
    }
  }

  bool _fail(OutboxItem item, String code) {
    item
      ..state = OutboxState.failed
      ..error = code;
    _save();
    notifyListeners();
    return true;
  }

  Future<void> _dropFiles(OutboxItem item) async {
    for (final path in [item.filePath, item.thumbPath]) {
      if (path != null) await _files.remove(path).catchError((Object _) {});
    }
  }

  void _restore() {
    final raw = _prefs?.getString(_key);
    if (raw == null) return;
    try {
      final cutoff = DateTime.now().subtract(keepFor);
      for (final j in jsonDecode(raw) as List) {
        final item = OutboxItem.fromJson(j as Map<String, dynamic>);
        if (item.createdAt.isAfter(cutoff)) {
          _items.add(item);
        } else {
          unawaited(_dropFiles(item));
        }
      }
    } catch (_) {
      // A saved queue that can't be read is dropped rather than breaking the chat.
      _items.clear();
      unawaited(_prefs?.remove(_key));
    }
  }

  void _save() {
    final prefs = _prefs;
    if (prefs == null) return;
    unawaited(_items.isEmpty ? prefs.remove(_key) : prefs.setString(_key, jsonEncode([for (final i in _items) i.toJson()])));
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }
}
