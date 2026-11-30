import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/theme/tokens.dart';
import '../../data/catalog.dart';
import '../../data/owner_remote.dart';
import '../../data/seller_remote.dart' show PickedPhoto;
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import '../../ui/photos.dart';
import 'owner_common.dart';

/// Categories for the whole catalog: names in both languages and an icon. A used category is
/// hidden, never deleted: its products keep their place.
class OwnerCategoriesScreen extends StatelessWidget {
  const OwnerCategoriesScreen({super.key});

  Future<void> _edit(BuildContext context, List<String> icons, Future<void> Function() reload, [AdminCategory? category]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CategorySheet(icons: icons, category: category),
    );
    if (saved == true) await reload();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return PageScaffold(
      title: l.categories,
      body: OwnerLoader<({List<AdminCategory> items, List<String> icons})>(
        load: () => context.ownerApi.categories(),
        builder: (context, data, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(
            padding: ownerListPadding(context),
            children: [
              FilledButton.icon(
                onPressed: () => _edit(context, data.icons, reload),
                icon: const Icon(Icons.add_rounded),
                label: Text(l.addCategory),
              ),
              const SizedBox(height: AppSpace.md),
              InfoNote(l.categoryHideHint),
              const SizedBox(height: AppSpace.md),
              for (final c in data.items) ...[
                Opacity(
                  opacity: c.isActive ? 1 : 0.6,
                  child: Pressable(
                    semanticLabel: c.name(context.locale),
                    onTap: () => _edit(context, data.icons, reload, c),
                    child: SurfaceCard(
                      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.xs, AppSpace.sm),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(12)),
                            child: Icon(categoryIcons[c.icon] ?? Icons.category_rounded, color: p.accent),
                          ),
                          const SizedBox(width: AppSpace.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(c.nameRu, style: context.text.titleSmall),
                                Text(c.nameTk, style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
                                Text(
                                  [l.productsCount(c.productCount), if (!c.isActive) l.categoryHiddenLabel].join(' · '),
                                  style: context.text.bodySmall?.copyWith(color: p.textTertiary),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: c.isActive,
                            onChanged: (v) async {
                              if (await ownerAct(context, () => context.ownerApi.updateCategory(c.id, {'isActive': v}))) await reload();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CategorySheet extends StatefulWidget {
  const _CategorySheet({required this.icons, this.category});

  final List<String> icons;
  final AdminCategory? category;

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  final _form = GlobalKey<FormState>();
  late final _ru = TextEditingController(text: widget.category?.nameRu);
  late final _tk = TextEditingController(text: widget.category?.nameTk);
  late String _icon = widget.category?.icon ?? 'category';
  bool _busy = false;

  @override
  void dispose() {
    _ru.dispose();
    _tk.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final owner = context.ownerApi;
    final c = widget.category;
    final ok = await ownerAct(context, () async {
      if (c == null) {
        await owner.createCategory(nameRu: _ru.text.trim(), nameTk: _tk.text.trim(), icon: _icon);
      } else {
        await owner.updateCategory(c.id, {'nameRu': _ru.text.trim(), 'nameTk': _tk.text.trim(), 'icon': _icon});
      }
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final l = context.l10n;
    final c = widget.category!;
    if (!await ownerConfirm(context, title: l.deleteCategoryQuestion, text: c.name(context.locale), action: l.delete)) return;
    if (!mounted) return;
    final navigator = Navigator.of(context);
    if (await ownerAct(context, () => context.ownerApi.deleteCategory(c.id))) navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    String? required(String? v) => (v == null || v.trim().isEmpty) ? l.requiredField : null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.category == null ? l.addCategory : widget.category!.name(context.locale), style: context.text.titleLarge),
              const SizedBox(height: AppSpace.lg),
              TextFormField(
                controller: _ru,
                maxLength: 60,
                decoration: InputDecoration(labelText: l.nameRu),
                validator: required,
              ),
              TextFormField(
                controller: _tk,
                maxLength: 60,
                decoration: InputDecoration(labelText: l.nameTk),
                validator: required,
              ),
              const SizedBox(height: AppSpace.sm),
              FieldLabel(l.categoryIcon),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final name in widget.icons)
                    Semantics(
                      selected: name == _icon,
                      button: true,
                      label: name,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(() => _icon = name),
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: name == _icon ? p.accentSoft : p.surfaceRaised,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: name == _icon ? p.accent : p.line, width: name == _icon ? 2 : 1),
                          ),
                          child: Icon(categoryIcons[name] ?? Icons.category_rounded, color: name == _icon ? p.accent : p.textSecondary),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpace.xl),
              FilledButton(onPressed: _busy ? null : _save, child: Text(l.save)),
              if (widget.category != null && widget.category!.productCount == 0) ...[
                const SizedBox(height: AppSpace.sm),
                TextButton(
                  onPressed: _busy ? null : _delete,
                  child: Text(l.delete, style: TextStyle(color: p.danger)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The owner's banners on the buyers' home screen (decision 4a of day 7): a picture leading to a
/// shop, a category or nowhere, in the owner's order.
class OwnerBannersScreen extends StatefulWidget {
  const OwnerBannersScreen({super.key});

  @override
  State<OwnerBannersScreen> createState() => _OwnerBannersScreenState();
}

class _OwnerBannersScreenState extends State<OwnerBannersScreen> {
  int _version = 0;

  void _reload() => setState(() => _version++);

  Future<void> _add() async {
    final picked = await pickPhotos(context, max: 1);
    if (picked.isEmpty || !mounted) return;
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _BannerSheet(photo: picked.first),
    );
    if (created == true) _reload();
  }

  Future<void> _edit(AdminBanner banner) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _BannerSheet(banner: banner),
    );
    if (saved == true) _reload();
  }

  /// Swaps the places of two neighbours (sort values 10, 20, 30… are rewritten in order).
  Future<void> _move(List<AdminBanner> list, int index, int to) async {
    final order = [...list]..insert(to, list[index]);
    order.removeAt(to < index ? index + 1 : index);
    await ownerAct(context, () async {
      for (var i = 0; i < order.length; i++) {
        if (order[i].sort != (i + 1) * 10) await context.ownerApi.updateBanner(order[i].id, {'sort': (i + 1) * 10});
      }
    });
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return PageScaffold(
      title: l.ownerBanners,
      body: OwnerLoader<(List<AdminBanner>, List<AdminCategory>)>(
        key: ValueKey(_version),
        load: () async {
          final owner = context.ownerApi;
          final results = await Future.wait([owner.banners(), owner.categories()]);
          return (results[0] as List<AdminBanner>, (results[1] as ({List<AdminCategory> items, List<String> icons})).items);
        },
        builder: (context, data, reload) {
          final (banners, categories) = data;
          String where(AdminBanner b) => switch (b.linkType) {
            BannerLink.none => l.bannerLinkNone,
            BannerLink.shop => '${l.bannerLinkShop}: ${b.shopName ?? ''}',
            BannerLink.category =>
              '${l.bannerLinkCategory}: ${categories.where((c) => c.id == b.linkId).firstOrNull?.name(context.locale) ?? ''}',
          };
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              padding: ownerListPadding(context),
              children: [
                FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add_photo_alternate_outlined), label: Text(l.addBanner)),
                const SizedBox(height: AppSpace.md),
                InfoNote(l.bannerHint),
                const SizedBox(height: AppSpace.md),
                if (banners.isEmpty) EmptyState(icon: Icons.view_carousel_outlined, title: l.bannersEmpty),
                for (var i = 0; i < banners.length; i++) ...[
                  SurfaceCard(
                    padding: const EdgeInsets.all(AppSpace.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Opacity(
                          opacity: banners[i].isActive ? 1 : 0.5,
                          child: AspectRatio(aspectRatio: 2, child: NetPhoto(banners[i].thumbUrl, radius: AppRadii.md)),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, 0, 0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (banners[i].title.isNotEmpty) Text(banners[i].title, style: context.text.titleSmall),
                                    Text(where(banners[i]), style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
                                    if (!banners[i].isActive)
                                      Text(l.bannerOff, style: context.text.labelSmall?.copyWith(color: p.textTertiary)),
                                    if (banners[i].isActive && !banners[i].linkWorks)
                                      Row(
                                        children: [
                                          Icon(Icons.warning_amber_rounded, size: 14, color: p.warn),
                                          const SizedBox(width: 4),
                                          Expanded(
                                            child: Text(l.bannerLinkBroken, style: context.text.labelSmall?.copyWith(color: p.text)),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: banners[i].isActive,
                                onChanged: (v) async {
                                  final api = context.ownerApi;
                                  if (await ownerAct(context, () => api.updateBanner(banners[i].id, {'isActive': v}))) _reload();
                                },
                              ),
                            ],
                          ),
                        ),
                        Row(
                          children: [
                            IconButton(
                              tooltip: l.moveUp,
                              onPressed: i == 0 ? null : () => _move(banners, i, i - 1),
                              icon: const Icon(Icons.arrow_upward_rounded),
                            ),
                            IconButton(
                              tooltip: l.moveDown,
                              onPressed: i == banners.length - 1 ? null : () => _move(banners, i, i + 2),
                              icon: const Icon(Icons.arrow_downward_rounded),
                            ),
                            const Spacer(),
                            TextButton(onPressed: () => _edit(banners[i]), child: Text(l.editAction)),
                            IconButton(
                              tooltip: l.delete,
                              onPressed: () async {
                                final api = context.ownerApi;
                                final sure = await ownerConfirm(
                                  context,
                                  title: l.deleteBannerQuestion,
                                  text: where(banners[i]),
                                  action: l.delete,
                                );
                                if (!sure || !context.mounted) return;
                                if (await ownerAct(context, () => api.deleteBanner(banners[i].id))) _reload();
                              },
                              icon: Icon(Icons.delete_outline_rounded, color: p.danger),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A new banner (a picked picture) or an existing one: where it leads and its caption.
class _BannerSheet extends StatefulWidget {
  const _BannerSheet({this.photo, this.banner});

  final PickedPhoto? photo;
  final AdminBanner? banner;

  @override
  State<_BannerSheet> createState() => _BannerSheetState();
}

class _BannerSheetState extends State<_BannerSheet> {
  late BannerLink _link = widget.banner?.linkType ?? BannerLink.none;
  late String? _shopId = widget.banner?.linkType == BannerLink.shop ? widget.banner?.linkId : null;
  late String? _shopName = widget.banner?.shopName;
  late String? _categoryId = widget.banner?.linkType == BannerLink.category ? widget.banner?.linkId : null;
  late final _title = TextEditingController(text: widget.banner?.title);
  List<AdminCategory> _categories = const [];
  double? _progress;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    context.ownerApi.categories().then((c) {
      if (mounted) setState(() => _categories = c.items.where((x) => x.isActive).toList());
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _ready => switch (_link) {
    BannerLink.none => true,
    BannerLink.shop => _shopId != null,
    BannerLink.category => _categoryId != null,
  };

  String? get _linkId => switch (_link) {
    BannerLink.none => null,
    BannerLink.shop => _shopId,
    BannerLink.category => _categoryId,
  };

  Future<void> _chooseShop() async {
    final shop = await showModalBottomSheet<AdminShop>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _ShopPicker(),
    );
    if (shop != null) {
      setState(() {
        _shopId = shop.id;
        _shopName = shop.name;
      });
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final owner = context.ownerApi;
    final photo = widget.photo;
    final ok = await ownerAct(context, () async {
      if (photo != null) {
        await owner.createBanner(
          bytes: photo.bytes,
          filename: photo.name,
          contentType: photo.contentType,
          linkType: _link,
          linkId: _linkId,
          title: _title.text,
          onProgress: (v) {
            if (mounted) setState(() => _progress = v);
          },
        );
      } else {
        await owner.updateBanner(widget.banner!.id, {'linkType': _link.name, 'linkId': _linkId, 'title': _title.text.trim()});
      }
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      _progress = null;
    });
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final photo = widget.photo;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(photo != null ? l.addBanner : l.ownerBanners, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.md),
            // The picture cut to 2:1 around the middle, as the server will cut it.
            AspectRatio(
              aspectRatio: 2,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.md),
                child: photo != null
                    ? Image.memory(Uint8List.fromList(photo.bytes), fit: BoxFit.cover)
                    : NetPhoto(widget.banner!.imageUrl, radius: AppRadii.md),
              ),
            ),
            const SizedBox(height: AppSpace.lg),
            FieldLabel(l.bannerLink),
            SegmentedButton<BannerLink>(
              segments: [
                ButtonSegment(value: BannerLink.none, label: Text(l.bannerLinkNone)),
                ButtonSegment(value: BannerLink.shop, label: Text(l.bannerLinkShop)),
                ButtonSegment(value: BannerLink.category, label: Text(l.bannerLinkCategory)),
              ],
              selected: {_link},
              onSelectionChanged: (s) => setState(() => _link = s.first),
            ),
            const SizedBox(height: AppSpace.md),
            if (_link == BannerLink.shop)
              OutlinedButton.icon(
                onPressed: _chooseShop,
                icon: const Icon(Icons.storefront_outlined),
                label: Text(_shopName ?? l.chooseShop, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            if (_link == BannerLink.category)
              DropdownButtonFormField<String>(
                initialValue: _categories.any((c) => c.id == _categoryId) ? _categoryId : null,
                isExpanded: true,
                hint: Text(l.chooseCategory),
                items: [
                  for (final c in _categories)
                    DropdownMenuItem(
                      value: c.id,
                      child: Text(c.name(context.locale), overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => _categoryId = v),
              ),
            const SizedBox(height: AppSpace.md),
            TextField(
              controller: _title,
              maxLength: 80,
              decoration: InputDecoration(labelText: l.bannerTitleField),
            ),
            const SizedBox(height: AppSpace.md),
            if (_progress != null) ...[
              LinearProgressIndicator(value: _progress, color: p.accent),
              const SizedBox(height: AppSpace.xs),
              Text(l.uploadingPercent((_progress! * 100).round()), style: context.text.bodySmall),
              const SizedBox(height: AppSpace.md),
            ],
            FilledButton(onPressed: _busy || !_ready ? null : _save, child: Text(l.save)),
          ],
        ),
      ),
    );
  }
}

/// Finds a shop by name for a banner link.
class _ShopPicker extends StatefulWidget {
  const _ShopPicker();

  @override
  State<_ShopPicker> createState() => _ShopPickerState();
}

class _ShopPickerState extends State<_ShopPicker> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<AdminShop> _items = const [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final page = await context.ownerApi.shops(search: _search.text);
      if (mounted) setState(() => _items = page.items.where((s) => s.status == 'active').toList());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpace.lg),
              child: TextField(
                controller: _search,
                autofocus: true,
                decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: l.searchShops, isDense: true),
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 400), _load);
                },
              ),
            ),
            if (_error != null) Text(errorText(l, _error!)),
            Expanded(
              child: ListView(
                children: [
                  for (final s in _items)
                    ListTile(
                      title: Text(s.name),
                      subtitle: Align(alignment: Alignment.centerLeft, child: SubscriptionBadge(s.subscription)),
                      onTap: () => Navigator.pop(context, s),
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
