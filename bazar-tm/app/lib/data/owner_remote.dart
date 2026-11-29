import 'package:material_ui/material_ui.dart';

import '../core/api/api_client.dart';

enum InviteStatus { active, used, expired, revoked }

class InviteInfo {
  const InviteInfo({
    required this.id,
    required this.sellerName,
    required this.shopName,
    required this.status,
    required this.expiresAt,
    this.sellerPhone,
  });

  factory InviteInfo.fromJson(Map<String, dynamic> j) => InviteInfo(
    id: j['id'] as String,
    sellerName: j['sellerName'] as String,
    sellerPhone: j['sellerPhone'] as String?,
    shopName: j['shopName'] as String,
    status: InviteStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => InviteStatus.expired),
    expiresAt: DateTime.parse(j['expiresAt'] as String).toLocal(),
  );

  final String id;
  final String sellerName;
  final String? sellerPhone;
  final String shopName;
  final InviteStatus status;
  final DateTime expiresAt;
}

/// The owner's seller invites. The code itself comes back only once, right after creating it.
class OwnerInvitesStore extends ChangeNotifier {
  OwnerInvitesStore(this.api);

  final ApiClient api;

  List<InviteInfo> invites = const [];
  bool loading = false;
  Object? error;

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      invites = ((await api.get('/admin/invites'))['items'] as List).map((i) => InviteInfo.fromJson(i as Map<String, dynamic>)).toList();
    } catch (e) {
      error = e;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Returns the code to give to the trader in person.
  Future<String> create({required String sellerName, String? sellerPhone, required String shopName}) async {
    final res = await api.post('/admin/invites', {
      'sellerName': sellerName,
      if (sellerPhone != null && sellerPhone.isNotEmpty) 'sellerPhone': sellerPhone,
      'shopName': shopName,
    });
    invites = [InviteInfo.fromJson(res['invite'] as Map<String, dynamic>), ...invites];
    notifyListeners();
    return res['code'] as String;
  }

  Future<void> revoke(InviteInfo invite) async {
    await api.post('/admin/invites/${invite.id}/revoke');
    await load();
  }
}
