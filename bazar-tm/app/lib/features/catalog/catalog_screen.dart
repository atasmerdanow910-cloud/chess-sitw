import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/theme/glass.dart';
import '../../core/theme/tokens.dart';
import '../../data/catalog.dart';
import '../../data/directory.dart';
import '../../data/models.dart';
import '../../ui/api_errors.dart';
import '../../ui/cards.dart';
import '../../ui/common.dart';
import '../seller/remote_product_edit_screen.dart' show parsePrice, priceText;
import '../shell/root_shell.dart';

/// Catalog: search over products and shops, category chips, price from/to and sorting.
/// Results come page by page (20 at a time) as the list scrolls: little data on a slow network.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _productsScroll = ScrollController();
  final _shopsScroll = ScrollController();
  Timer? _debounce;
  ValueNotifier<CatalogRequest?>? _requests;
  Listenable? _changes;

  bool _shopsTab = false;
  String? _category;
  num? _priceMin;
  num? _priceMax;
  CatalogSort _sort = CatalogSort.popular;

  final _products = _PagedList<Product>();
  final _shops = _PagedList<Shop>();

  CatalogSource get _catalog => context.app.catalog;

  @override
  void initState() {
    super.initState();
    _productsScroll.addListener(() => _nearEnd(_productsScroll, _loadMoreProducts));
    _shopsScroll.addListener(() => _nearEnd(_shopsScroll, _loadMoreShops));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_requests == null) {
      _requests = context.app.catalogRequest..addListener(_onRequest);
      _changes = _catalog.changes?..addListener(_reloadAll);
      _onRequest();
      if (!_products.started) _reloadProducts();
    }
  }

  @override
  void dispose() {
    _requests?.removeListener(_onRequest);
    _changes?.removeListener(_reloadAll);
    _debounce?.cancel();
    _query.dispose();
    _focus.dispose();
    _productsScroll.dispose();
    _shopsScroll.dispose();
    _products.dispose();
    _shops.dispose();
    super.dispose();
  }

  /// Another screen asked to open the catalog in a certain state.
  void _onRequest() {
    final r = _requests?.value;
    if (r == null) return;
    _requests!.value = null;
    setState(() {
      _shopsTab = r.shops;
      if (!r.shops) _category = r.categoryId;
    });
    r.shops ? _reloadShops() : _reloadProducts();
    if (r.focusSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  void _nearEnd(ScrollController c, VoidCallback loadMore) {
    if (c.hasClients && c.position.extentAfter < 600) loadMore();
  }

  /// Waits for a pause in typing, so the server gets one search instead of one per letter.
  /// The progress bar shows at once, so the person sees the search is on its way.
  void _onQueryChanged(String _) {
    _debounce?.cancel();
    (_shopsTab ? _shops : _products).pending();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      _shopsTab ? _reloadShops() : _reloadProducts();
    });
  }

  void _reloadAll() {
    _reloadProducts();
    if (_shops.started) _reloadShops();
  }

  ProductQuery get _productQuery =>
      ProductQuery(search: _query.text, categoryId: _category, priceMin: _priceMin, priceMax: _priceMax, sort: _sort);

  Future<void> _reloadProducts() => _products.reload((offset) => _catalog.products(_productQuery.page(offset)));

  Future<void> _loadMoreProducts() => _products.loadMore((offset) => _catalog.products(_productQuery.page(offset)));

  Future<void> _reloadShops() => _shops.reload((offset) => _catalog.shops(search: _query.text, offset: offset));

  Future<void> _loadMoreShops() => _shops.loadMore((offset) => _catalog.shops(search: _query.text, offset: offset));

  void _resetFilters() {
    _query.clear();
    setState(() {
      _category = null;
      _priceMin = null;
      _priceMax = null;
      _sort = CatalogSort.popular;
    });
    _reloadProducts();
  }

  Future<void> _openFilters() async {
    final result = await showModalBottomSheet<_Filters>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FilterSheet(initial: _Filters(_priceMin, _priceMax, _sort)),
    );
    if (result == null) return;
    setState(() {
      _priceMin = result.min;
      _priceMax = result.max;
      _sort = result.sort;
    });
    _reloadProducts();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return Column(
      children: [
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.sm),
            child: Column(
              children: [
                GlassSurface(
                  radius: AppRadii.md,
                  shadow: false,
                  child: TextField(
                    controller: _query,
                    focusNode: _focus,
                    textInputAction: TextInputAction.search,
                    maxLength: 60,
                    onChanged: _onQueryChanged,
                    onSubmitted: (_) {
                      _debounce?.cancel();
                      _shopsTab ? _reloadShops() : _reloadProducts();
                    },
                    decoration: InputDecoration(
                      filled: false,
                      counterText: '',
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      hintText: l.searchHint,
                      prefixIcon: Icon(Icons.search_rounded, color: p.textSecondary),
                      suffixIcon: ListenableBuilder(
                        listenable: _query,
                        builder: (context, _) => _query.text.isEmpty
                            ? const SizedBox.shrink()
                            : IconButton(
                                tooltip: l.reset,
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () {
                                  _query.clear();
                                  _debounce?.cancel();
                                  _shopsTab ? _reloadShops() : _reloadProducts();
                                },
                              ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.md),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: false, label: Text(l.productsTab), icon: const Icon(Icons.grid_view_rounded, size: 18)),
                      ButtonSegment(value: true, label: Text(l.shopsTab), icon: const Icon(Icons.storefront_rounded, size: 18)),
                    ],
                    selected: {_shopsTab},
                    onSelectionChanged: (s) {
                      setState(() => _shopsTab = s.first);
                      // The same words search the other list too.
                      _shopsTab ? _reloadShops() : _reloadProducts();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([_products, _shops]),
            builder: (context, _) => _shopsTab ? _buildShops(context) : _buildProducts(context),
          ),
        ),
      ],
    );
  }

  Widget _buildProducts(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final list = _products;
    final filtered = _priceMin != null || _priceMax != null || _sort != CatalogSort.popular;
    return RefreshIndicator(
      onRefresh: _reloadProducts,
      child: CustomScrollView(
        controller: _productsScroll,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: 4),
                children: [
                  _chip(l.allCategories, _category == null, () {
                    setState(() => _category = null);
                    _reloadProducts();
                  }),
                  for (final c in Directory.categories)
                    _chip(c.name(context.locale), _category == c.id, () {
                      setState(() => _category = _category == c.id ? null : c.id);
                      _reloadProducts();
                    }),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.sm, AppSpace.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      list.total == null || list.loading ? ' ' : l.foundCount(list.total!),
                      style: context.text.bodyMedium?.copyWith(color: p.textSecondary),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _openFilters,
                    icon: Badge(isLabelVisible: filtered, smallSize: 8, child: const Icon(Icons.tune_rounded, size: 20)),
                    label: Text(l.filters),
                  ),
                ],
              ),
            ),
          ),
          if (list.loading && list.items.isNotEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.sm),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            ),
          if (list.loading && list.items.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
              sliver: productGridSkeleton(),
            )
          else if (list.error != null && list.items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.cloud_off_rounded,
                title: l.loadFailed,
                hint: errorText(l, list.error!),
                actionLabel: l.retry,
                onAction: _reloadProducts,
              ),
            )
          else if (list.items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: l.nothingFound,
                hint: l.nothingFoundHint,
                actionLabel: l.reset,
                onAction: _resetFilters,
              ),
            )
          else ...[
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
              sliver: productGrid(list.items),
            ),
            SliverToBoxAdapter(
              child: LoadMoreFooter(loading: list.loadingMore, failed: list.moreFailed, onRetry: _loadMoreProducts),
            ),
          ],
          SliverToBoxAdapter(child: SizedBox(height: navBarSpace(context))),
        ],
      ),
    );
  }

  Widget _buildShops(BuildContext context) {
    final l = context.l10n;
    final list = _shops;
    if (list.loading && list.items.isEmpty) return const Center(child: CircularProgressIndicator());
    if (list.error != null && list.items.isEmpty) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: l.loadFailed,
        hint: errorText(l, list.error!),
        actionLabel: l.retry,
        onAction: _reloadShops,
      );
    }
    if (list.items.isEmpty) return EmptyState(icon: Icons.search_off_rounded, title: l.nothingFound, hint: l.nothingFoundHint);
    final shopsList = RefreshIndicator(
      onRefresh: _reloadShops,
      child: ListView.separated(
        controller: _shopsScroll,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, navBarSpace(context)),
        itemCount: list.items.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) => i < list.items.length
            ? ShopCard(shop: list.items[i])
            : LoadMoreFooter(loading: list.loadingMore, failed: list.moreFailed, onRetry: _loadMoreShops),
      ),
    );
    if (!list.loading) return shopsList;
    return Column(
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: AppSpace.lg),
          child: LinearProgressIndicator(minHeight: 2),
        ),
        Expanded(child: shopsList),
      ],
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onTap(),
      labelStyle: selected ? context.text.labelMedium?.copyWith(color: context.palette.accent) : null,
      side: BorderSide(color: selected ? context.palette.accent.withValues(alpha: 0.5) : context.palette.line),
    ),
  );
}

/// A list loaded page by page. A newer request always wins: an answer to an older search that
/// arrives late (slow network) is thrown away instead of replacing fresher results.
class _PagedList<T> extends ChangeNotifier {
  final List<T> items = [];
  bool started = false;
  bool loading = false;
  bool loadingMore = false;
  bool moreFailed = false;
  bool hasMore = false;
  int? total;
  Object? error;
  int _generation = 0;
  bool _disposed = false;

  /// A search is about to start (the person is typing): show progress right away.
  void pending() {
    if (loading) return;
    loading = true;
    _notify();
  }

  Future<void> reload(Future<Paged<T>> Function(int offset) fetch) async {
    final generation = ++_generation;
    started = true;
    loading = true;
    loadingMore = false;
    moreFailed = false;
    error = null;
    _notify();
    try {
      final page = await fetch(0);
      if (generation != _generation) return;
      items
        ..clear()
        ..addAll(page.items);
      hasMore = page.hasMore;
      total = page.total;
    } catch (e) {
      if (generation != _generation) return;
      items.clear();
      error = e;
      total = null;
    } finally {
      if (generation == _generation) {
        loading = false;
        _notify();
      }
    }
  }

  Future<void> loadMore(Future<Paged<T>> Function(int offset) fetch) async {
    if (!hasMore || loading || loadingMore) return;
    final generation = _generation;
    loadingMore = true;
    moreFailed = false;
    _notify();
    try {
      final page = await fetch(items.length);
      if (generation != _generation) return;
      items.addAll(page.items);
      hasMore = page.hasMore;
    } catch (_) {
      if (generation == _generation) moreFailed = true;
    } finally {
      if (generation == _generation) {
        loadingMore = false;
        _notify();
      }
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _Filters {
  const _Filters(this.min, this.max, this.sort);

  final num? min;
  final num? max;
  final CatalogSort sort;
}

/// Price from/to in manat and sorting. Returns the new values on "Apply".
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial});

  final _Filters initial;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  final _form = GlobalKey<FormState>();
  late final _min = TextEditingController(text: widget.initial.min == null ? '' : priceText(widget.initial.min!.toDouble()));
  late final _max = TextEditingController(text: widget.initial.max == null ? '' : priceText(widget.initial.max!.toDouble()));
  late CatalogSort _sort = widget.initial.sort;

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  String? _validate(String? v) => (v == null || v.trim().isEmpty || parsePrice(v) != null) ? null : context.l10n.invalidPrice;

  void _apply() {
    if (!_form.currentState!.validate()) return;
    num? min = _min.text.trim().isEmpty ? null : parsePrice(_min.text);
    num? max = _max.text.trim().isEmpty ? null : parsePrice(_max.text);
    // "From 500 to 100" surely means 100 to 500.
    if (min != null && max != null && min > max) (min, max) = (max, min);
    Navigator.pop(context, _Filters(min, max, _sort));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final sorts = {
      CatalogSort.popular: l.sortPopular,
      CatalogSort.newest: l.sortNew,
      CatalogSort.cheap: l.sortCheap,
      CatalogSort.expensive: l.sortExpensive,
    };
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(AppSpace.xl, 0, AppSpace.xl, AppSpace.lg + MediaQuery.viewInsetsOf(context).bottom),
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.filters, style: context.text.titleLarge),
              const SizedBox(height: AppSpace.xl),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _min,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: l.priceMinLabel),
                      validator: _validate,
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: TextFormField(
                      controller: _max,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: l.priceMaxLabel),
                      validator: _validate,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.lg),
              FieldLabel(l.sort),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in sorts.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: _sort == e.key,
                      showCheckmark: false,
                      labelStyle: _sort == e.key ? context.text.labelMedium?.copyWith(color: p.accent) : null,
                      onSelected: (_) => setState(() => _sort = e.key),
                    ),
                ],
              ),
              const SizedBox(height: AppSpace.xl),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, const _Filters(null, null, CatalogSort.popular)),
                      child: Text(l.reset),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: FilledButton(onPressed: _apply, child: Text(l.apply)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
