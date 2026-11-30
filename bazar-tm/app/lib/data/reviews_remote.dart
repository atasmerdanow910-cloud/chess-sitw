import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';

DateTime _date(Object? v) => DateTime.parse(v as String).toLocal();

/// A buyer's review as everyone sees it: stars, text, a short name, what was bought, the shop's answer.
@immutable
class ReviewInfo {
  const ReviewInfo({
    required this.id,
    required this.rating,
    required this.text,
    this.author,
    this.products = const [],
    this.reply,
    this.repliedAt,
    this.edited = false,
    required this.createdAt,
    this.canEdit = false,
    this.orderId,
    this.orderNumber,
    this.hidden = false,
    this.canReply = false,
  });

  factory ReviewInfo.fromJson(Map<String, dynamic> j) {
    final reply = j['reply'] as Map<String, dynamic>?;
    return ReviewInfo(
      id: j['id'] as String,
      rating: (j['rating'] as num).toInt(),
      text: j['text'] as String? ?? '',
      author: j['author'] as String?,
      products: (j['products'] as List? ?? const []).cast<String>(),
      reply: reply?['text'] as String?,
      repliedAt: reply == null ? null : _date(reply['at']),
      edited: j['edited'] as bool? ?? false,
      createdAt: _date(j['createdAt']),
      canEdit: j['canEdit'] as bool? ?? false,
      orderId: j['orderId'] as String?,
      orderNumber: (j['orderNumber'] as num?)?.toInt(),
      hidden: j['hidden'] as bool? ?? false,
      canReply: j['canReply'] as bool? ?? false,
    );
  }

  final String id;

  /// 1 to 5 stars.
  final int rating;
  final String text;

  /// "Aýna O."; null when the account is gone.
  final String? author;
  final List<String> products;
  final String? reply;
  final DateTime? repliedAt;
  final bool edited;
  final DateTime createdAt;

  /// The buyer's own review: may still change (the shop has not answered).
  final bool canEdit;

  /// The shop's view: which order, hidden by the owner, may answer.
  final String? orderId;
  final int? orderNumber;
  final bool hidden;
  final bool canReply;
}

/// Stars of a shop or product: average (null without reviews), how many, and per star for a shop.
@immutable
class RatingSummary {
  const RatingSummary({this.average, this.count = 0, this.stars = const []});

  factory RatingSummary.fromJson(Map<String, dynamic>? j) => j == null
      ? const RatingSummary()
      : RatingSummary(
          average: (j['average'] as num?)?.toDouble(),
          count: (j['count'] as num?)?.toInt() ?? 0,
          stars: [for (final s in j['stars'] as List? ?? const []) (s as num).toInt()],
        );

  final double? average;
  final int count;

  /// How many reviews gave 1…5 stars (shop pages only).
  final List<int> stars;
}

@immutable
class ReviewsPage {
  const ReviewsPage({required this.items, required this.hasMore, this.summary, this.unanswered = 0});

  final List<ReviewInfo> items;
  final bool hasMore;

  /// Only with the first page.
  final RatingSummary? summary;

  /// The shop's own list: reviews still waiting for an answer.
  final int unanswered;
}

/// Reviews on the server (see server/src/reviews): public lists, the buyer's own review, the shop's answers.
class ReviewsApi {
  const ReviewsApi(this.api);

  final ApiClient api;

  Future<ReviewsPage> _page(String path) async {
    final res = await api.get(path);
    return ReviewsPage(
      items: [for (final r in res['items'] as List) ReviewInfo.fromJson(r as Map<String, dynamic>)],
      hasMore: res['hasMore'] as bool? ?? false,
      summary: res.containsKey('summary') ? RatingSummary.fromJson(res['summary'] as Map<String, dynamic>?) : null,
      unanswered: (res['unanswered'] as num?)?.toInt() ?? 0,
    );
  }

  Future<ReviewsPage> shop(String shopId, {int offset = 0, int limit = 20}) =>
      _page('/catalog/shops/$shopId/reviews?limit=$limit&offset=$offset');

  Future<ReviewsPage> product(String productId, {int offset = 0, int limit = 20}) =>
      _page('/catalog/products/$productId/reviews?limit=$limit&offset=$offset');

  /// Writes or changes the review of the buyer's delivered order.
  Future<ReviewInfo> write(String orderId, {required int rating, String text = ''}) async =>
      ReviewInfo.fromJson(await api.put('/orders/$orderId/review', {'rating': rating, if (text.trim().isNotEmpty) 'text': text.trim()}));

  Future<ReviewsPage> mine({int offset = 0, bool unanswered = false}) =>
      _page('/seller/reviews?limit=20&offset=$offset${unanswered ? '&unanswered=true' : ''}');

  /// The shop's one answer.
  Future<ReviewInfo> reply(String reviewId, String text) async =>
      ReviewInfo.fromJson(await api.post('/seller/reviews/$reviewId/reply', {'text': text.trim()}));
}
