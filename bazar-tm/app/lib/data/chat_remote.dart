import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';
import 'models.dart';
import 'orders_remote.dart';

/// Which side of a conversation the viewer is on.
enum ChatSide { buyer, shop }

enum ChatKind { text, photo, video, voice }

ChatKind chatKindFromApi(String s) => switch (s) {
  'photo' => ChatKind.photo,
  'video' => ChatKind.video,
  'voice' => ChatKind.voice,
  _ => ChatKind.text,
};

String chatKindToApi(ChatKind k) => k.name;

/// A chat file as the server describes it. [url] and [thumbUrl] are temporary signed links
/// (relative to the API host); null once the file was deleted after the keeping period.
@immutable
class ChatMedia {
  const ChatMedia({
    required this.id,
    required this.kind,
    this.url,
    this.thumbUrl,
    required this.mime,
    required this.bytes,
    this.width,
    this.height,
    this.durationMs,
    this.deleted = false,
  });

  factory ChatMedia.fromJson(Map<String, dynamic> j) => ChatMedia(
    id: j['id'] as String,
    kind: chatKindFromApi(j['kind'] as String),
    url: j['url'] as String?,
    thumbUrl: j['thumbUrl'] as String?,
    mime: j['mime'] as String,
    bytes: (j['bytes'] as num).toInt(),
    width: (j['width'] as num?)?.toInt(),
    height: (j['height'] as num?)?.toInt(),
    durationMs: (j['durationMs'] as num?)?.toInt(),
    deleted: j['deleted'] as bool? ?? false,
  );

  final String id;
  final ChatKind kind;
  final String? url;
  final String? thumbUrl;
  final String mime;
  final int bytes;
  final int? width;
  final int? height;
  final int? durationMs;
  final bool deleted;

  double? get aspectRatio => width != null && height != null && height! > 0 ? width! / height! : null;
}

@immutable
class ChatProductCard {
  const ChatProductCard({required this.id, required this.title, required this.price, this.photoUrl, required this.available});

  factory ChatProductCard.fromJson(Map<String, dynamic> j) => ChatProductCard(
    id: j['id'] as String,
    title: j['title'] as String,
    price: j['price'] as num,
    photoUrl: j['photoUrl'] as String?,
    available: j['available'] as bool? ?? false,
  );

  final String id;
  final String title;
  final num price;
  final String? photoUrl;
  final bool available;
}

@immutable
class ChatOrderCard {
  const ChatOrderCard({required this.id, required this.number, required this.status, required this.total});

  factory ChatOrderCard.fromJson(Map<String, dynamic> j) => ChatOrderCard(
    id: j['id'] as String,
    number: (j['number'] as num).toInt(),
    status: orderStatusFromApi(j['status'] as String),
    total: j['total'] as num,
  );

  final String id;
  final int number;
  final OrderStatus status;
  final num total;
}

/// One message as the server keeps it.
@immutable
class ChatMessageRemote {
  const ChatMessageRemote({
    required this.id,
    required this.conversationId,
    required this.seq,
    required this.fromMe,
    required this.kind,
    required this.text,
    this.media,
    this.product,
    this.order,
    this.clientId,
    required this.createdAt,
  });

  factory ChatMessageRemote.fromJson(Map<String, dynamic> j) => ChatMessageRemote(
    id: j['id'] as String,
    conversationId: j['conversationId'] as String,
    seq: (j['seq'] as num).toInt(),
    fromMe: j['fromMe'] as bool,
    kind: chatKindFromApi(j['kind'] as String),
    text: j['text'] as String? ?? '',
    media: j['media'] == null ? null : ChatMedia.fromJson(j['media'] as Map<String, dynamic>),
    product: j['product'] == null ? null : ChatProductCard.fromJson(j['product'] as Map<String, dynamic>),
    order: j['order'] == null ? null : ChatOrderCard.fromJson(j['order'] as Map<String, dynamic>),
    clientId: j['clientId'] as String?,
    createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
  );

  final String id;
  final String conversationId;
  final int seq;
  final bool fromMe;
  final ChatKind kind;
  final String text;
  final ChatMedia? media;
  final ChatProductCard? product;
  final ChatOrderCard? order;
  final String? clientId;
  final DateTime createdAt;
}

/// The short line under a conversation in the list.
@immutable
class ChatPreview {
  const ChatPreview({required this.seq, required this.kind, required this.text, this.card, required this.fromMe, required this.at});

  factory ChatPreview.fromJson(Map<String, dynamic> j) => ChatPreview(
    seq: (j['seq'] as num).toInt(),
    kind: chatKindFromApi(j['kind'] as String),
    text: j['text'] as String? ?? '',
    card: j['card'] as String?,
    fromMe: j['fromMe'] as bool,
    at: DateTime.parse(j['at'] as String).toLocal(),
  );

  factory ChatPreview.of(ChatMessageRemote m) => ChatPreview(
    seq: m.seq,
    kind: m.kind,
    text: m.text,
    card: m.product != null ? 'product' : (m.order != null ? 'order' : null),
    fromMe: m.fromMe,
    at: m.createdAt,
  );

  final int seq;
  final ChatKind kind;
  final String text;

  /// "product" or "order" when the message is a card.
  final String? card;
  final bool fromMe;
  final DateTime at;
}

/// A conversation as one side sees it. [peerDeliveredSeq] and [peerReadSeq] give the ticks of
/// the viewer's own messages: up to these numbers they reached the other phone / were read.
@immutable
class ChatThread {
  const ChatThread({
    required this.id,
    required this.side,
    required this.peerName,
    this.peerLogoUrl,
    this.shopId,
    this.last,
    required this.unread,
    required this.lastSeq,
    required this.myReadSeq,
    required this.peerDeliveredSeq,
    required this.peerReadSeq,
    required this.blockedByMe,
    required this.blockedByPeer,
    required this.shopActive,
    this.updatedAt,
  });

  factory ChatThread.fromJson(Map<String, dynamic> j) {
    final peer = j['peer'] as Map<String, dynamic>;
    return ChatThread(
      id: j['id'] as String,
      side: j['side'] == 'shop' ? ChatSide.shop : ChatSide.buyer,
      peerName: peer['name'] as String,
      peerLogoUrl: peer['logoUrl'] as String?,
      shopId: peer['shopId'] as String?,
      last: j['last'] == null ? null : ChatPreview.fromJson(j['last'] as Map<String, dynamic>),
      unread: (j['unread'] as num).toInt(),
      lastSeq: (j['lastSeq'] as num).toInt(),
      myReadSeq: (j['myReadSeq'] as num).toInt(),
      peerDeliveredSeq: (j['peerDeliveredSeq'] as num).toInt(),
      peerReadSeq: (j['peerReadSeq'] as num).toInt(),
      blockedByMe: j['blockedByMe'] as bool? ?? false,
      blockedByPeer: j['blockedByPeer'] as bool? ?? false,
      shopActive: j['shopActive'] as bool? ?? true,
      updatedAt: j['updatedAt'] == null ? null : DateTime.parse(j['updatedAt'] as String).toLocal(),
    );
  }

  final String id;
  final ChatSide side;
  final String peerName;
  final String? peerLogoUrl;

  /// The shop's id for a buyer (to open the shop page); null for the shop side.
  final String? shopId;
  final ChatPreview? last;
  final int unread;
  final int lastSeq;
  final int myReadSeq;
  final int peerDeliveredSeq;
  final int peerReadSeq;
  final bool blockedByMe;
  final bool blockedByPeer;
  final bool shopActive;
  final DateTime? updatedAt;

  /// Nobody can write while either side has blocked, or the platform blocked the shop.
  bool get canWrite => !blockedByMe && !blockedByPeer && shopActive;

  ChatThread copyWith({
    ChatPreview? last,
    int? unread,
    int? lastSeq,
    int? myReadSeq,
    int? peerDeliveredSeq,
    int? peerReadSeq,
    DateTime? updatedAt,
  }) => ChatThread(
    id: id,
    side: side,
    peerName: peerName,
    peerLogoUrl: peerLogoUrl,
    shopId: shopId,
    last: last ?? this.last,
    unread: unread ?? this.unread,
    lastSeq: lastSeq ?? this.lastSeq,
    myReadSeq: myReadSeq ?? this.myReadSeq,
    peerDeliveredSeq: peerDeliveredSeq ?? this.peerDeliveredSeq,
    peerReadSeq: peerReadSeq ?? this.peerReadSeq,
    blockedByMe: blockedByMe,
    blockedByPeer: blockedByPeer,
    shopActive: shopActive,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// A page of messages, oldest first.
@immutable
class MessagesPage {
  const MessagesPage({
    required this.items,
    required this.hasMore,
    required this.lastSeq,
    required this.peerDeliveredSeq,
    required this.peerReadSeq,
  });

  factory MessagesPage.fromJson(Map<String, dynamic> j) => MessagesPage(
    items: [for (final m in j['items'] as List) ChatMessageRemote.fromJson(m as Map<String, dynamic>)],
    hasMore: j['hasMore'] as bool,
    lastSeq: (j['lastSeq'] as num).toInt(),
    peerDeliveredSeq: (j['peerDeliveredSeq'] as num).toInt(),
    peerReadSeq: (j['peerReadSeq'] as num).toInt(),
  );

  final List<ChatMessageRemote> items;
  final bool hasMore;
  final int lastSeq;
  final int peerDeliveredSeq;
  final int peerReadSeq;
}

/// What a complaint is about and why (the owner sees them on day 7).
enum ReportTarget { conversation, message, shop, product, review }

enum ReportWhy { fraud, prohibited, wrongInfo, spam, rude, other }

String reportWhyToApi(ReportWhy r) => switch (r) {
  ReportWhy.wrongInfo => 'wrong_info',
  _ => r.name,
};

/// The chat API (see server/src/chat). Uploads take time on slow networks: the timeout grows with the size.
class ChatApi {
  ChatApi(this._api);

  final ApiClient _api;

  ApiClient get client => _api;

  Future<({List<ChatThread> items, bool hasMore})> list({int offset = 0}) async {
    final res = await _api.get('/chats?offset=$offset&limit=30');
    return (items: [for (final c in res['items'] as List) ChatThread.fromJson(c as Map<String, dynamic>)], hasMore: res['hasMore'] as bool);
  }

  Future<int> unreadCount() async => ((await _api.get('/chats/unread'))['conversations'] as num).toInt();

  /// A buyer opens the conversation with a shop (created on first use).
  Future<ChatThread> openWithShop(String shopId) async => ChatThread.fromJson(await _api.post('/chats', {'shopId': shopId}));

  /// A shop opens the conversation with the buyer of one of its orders.
  Future<ChatThread> openForOrder(String orderId) async => ChatThread.fromJson(await _api.post('/seller/chats', {'orderId': orderId}));

  Future<ChatThread> get(String id) async => ChatThread.fromJson(await _api.get('/chats/${Uri.encodeComponent(id)}'));

  Future<MessagesPage> messages(String id, {int? before, int? after, int limit = 40}) async {
    final query = ['limit=$limit', if (before != null) 'before=$before', if (after != null) 'after=$after'].join('&');
    return MessagesPage.fromJson(await _api.get('/chats/${Uri.encodeComponent(id)}/messages?$query'));
  }

  Future<ChatMessageRemote> send(
    String id, {
    required String clientId,
    String text = '',
    String? mediaId,
    String? productId,
    String? orderId,
  }) async => ChatMessageRemote.fromJson(
    await _api.post('/chats/${Uri.encodeComponent(id)}/messages', {
      'clientId': clientId,
      if (text.isNotEmpty) 'text': text,
      'mediaId': ?mediaId,
      'productId': ?productId,
      'orderId': ?orderId,
    }),
  );

  Future<int> markRead(String id, int seq) async =>
      ((await _api.post('/chats/${Uri.encodeComponent(id)}/read', {'seq': seq}))['readSeq'] as num).toInt();

  Future<ChatThread> setBlocked(String id, bool blocked) async => ChatThread.fromJson(
    blocked ? await _api.post('/chats/${Uri.encodeComponent(id)}/block') : await _api.delete('/chats/${Uri.encodeComponent(id)}/block'),
  );

  Future<ChatMedia> upload(
    String id, {
    required ChatKind kind,
    required List<int> bytes,
    required String filename,
    required String contentType,
    int? durationMs,
    List<int>? thumb,
    void Function(double sent)? onProgress,
  }) async => ChatMedia.fromJson(
    await _api.uploadParts(
      '/chats/${Uri.encodeComponent(id)}/media',
      fields: {'kind': chatKindToApi(kind), if (durationMs != null) 'durationMs': '$durationMs'},
      files: [
        (field: 'file', bytes: bytes, filename: filename, contentType: contentType),
        if (thumb != null) (field: 'thumb', bytes: thumb, filename: 'thumb.jpg', contentType: 'image/jpeg'),
      ],
      onProgress: onProgress,
    ),
  );

  Future<void> report(ReportTarget target, String targetId, ReportWhy why, {String note = ''}) => _api.post('/reports', {
    'targetType': target.name,
    'targetId': targetId,
    'reason': reportWhyToApi(why),
    if (note.isNotEmpty) 'note': note,
  });
}
