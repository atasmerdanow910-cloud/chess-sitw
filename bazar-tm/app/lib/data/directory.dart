import 'package:material_ui/material_ui.dart';

import 'mock_data.dart';
import 'models.dart';

/// Shops and categories the app knows: the demo ones plus every real one loaded from the server.
/// Screens look a shop up by id (a product tile, a cart line, a chat) without caring where it came
/// from, and an unknown id never crashes a screen.
abstract final class Directory {
  static final Map<String, Shop> _shops = {for (final s in MockData.shops) s.id: s};
  static final Map<String, Category> _categories = {for (final c in MockData.categories) c.id: c};
  static List<Category> _serverCategories = const [];

  static Shop shop(String id) => _shops[id] ?? _unknown(id);

  static void putShop(Shop shop) => _shops[shop.id] = shop;

  /// A product tile only knows the shop's name and logo: it must not replace a fuller record.
  static void putShopIfAbsent(Shop shop) => _shops.putIfAbsent(shop.id, () => shop);

  static Category category(String id) =>
      _categories[id] ?? Category(id: id, nameRu: id, nameTk: id, icon: Icons.category_rounded, color: const Color(0xFF64748B));

  /// The server's list when it has been loaded, the demo list until then.
  static List<Category> get categories => _serverCategories.isNotEmpty ? _serverCategories : MockData.categories;

  static void putCategories(List<Category> list) {
    _serverCategories = List.unmodifiable(list);
    for (final c in list) {
      _categories[c.id] = c;
    }
  }

  static Shop _unknown(String id) => Shop(
    id: id,
    name: '—',
    descriptionRu: '',
    descriptionTk: '',
    market: '',
    hours: '',
    rating: 0,
    reviews: 0,
    verified: false,
    color: colorFor(id),
  );

  /// A steady color per shop id for avatars of shops without a logo.
  static Color colorFor(String id) {
    const palette = [Color(0xFF12845A), Color(0xFF5B4BD6), Color(0xFFB7791F), Color(0xFF0E7490), Color(0xFFBE185D), Color(0xFF4D7C0F)];
    var hash = 0;
    for (final unit in id.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }
}
