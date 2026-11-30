import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/theme/tokens.dart';
import '../../data/seller_remote.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import '../../ui/photos.dart';
import 'seller_panel_screen.dart' show moderationReasonText;

const _maxPhotos = 10;

/// "1 250", "99,50", "99.5" → 1250.0, 99.5, 99.5. Null when it is not a price (more than 2 decimals too).
double? parsePrice(String text) {
  final t = text.replaceAll(RegExp(r'[\s  ]'), '').replaceAll(',', '.');
  if (!RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(t)) return null;
  final value = double.parse(t);
  return value > 0 && value <= 10000000 ? value : null;
}

/// Shows 1250.0 as "1250" and 99.5 as "99,50" in the form.
String priceText(double price) => price == price.roundToDouble() ? price.toStringAsFixed(0) : price.toStringAsFixed(2).replaceAll('.', ',');

/// Create or edit a product of the seller's own shop on the server, with photos.
/// Photos picked for a new product are uploaded right after it is saved.
class RemoteProductEditScreen extends StatefulWidget {
  const RemoteProductEditScreen({super.key, this.product});

  final RemoteProduct? product;

  @override
  State<RemoteProductEditScreen> createState() => _RemoteProductEditScreenState();
}

class _RemoteProductEditScreenState extends State<RemoteProductEditScreen> {
  final _form = GlobalKey<FormState>();
  late RemoteProduct? _product = widget.product;
  late final _title = TextEditingController(text: _product?.title);
  late final _price = TextEditingController(text: _product == null ? '' : priceText(_product!.price));
  late final _stock = TextEditingController(text: _product?.stock.toString());
  late final _description = TextEditingController(text: _product?.description);
  late final _colors = TextEditingController(text: _product?.colors.join(', '));
  late final _sizes = TextEditingController(text: _product?.sizes.join(', '));
  late String? _category = _product?.categoryId;
  final List<PickedPhoto> _pending = [];
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_title, _price, _stock, _description, _colors, _sizes]) {
      c.dispose();
    }
    super.dispose();
  }

  static List<String> _split(String s) => s.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().take(20).toList();

  int get _photoCount => (_product?.photos.length ?? 0) + _pending.length;

  Future<void> _addPhotos() async {
    final picked = await pickPhotos(context, max: _maxPhotos - _photoCount);
    if (picked.isNotEmpty) setState(() => _pending.addAll(picked));
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) context.showMessage(errorText(context.l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final l = context.l10n;
    final store = context.app.sellerRemote;
    final input = ProductInput(
      title: _title.text.trim(),
      description: _description.text.trim(),
      categoryId: _category!,
      price: parsePrice(_price.text)!,
      stock: int.parse(_stock.text),
      colors: _split(_colors.text),
      sizes: _split(_sizes.text),
    );
    await _run(() async {
      // Save the product first, then the photos one by one: if the network drops, what is done stays done.
      final saved = await store.saveProduct(id: _product?.id, input: input);
      setState(() => _product = saved);
      while (_pending.isNotEmpty) {
        final updated = await store.uploadPhoto(saved.id, _pending.first);
        setState(() {
          _product = updated;
          _pending.removeAt(0);
        });
      }
      if (!mounted) return;
      context.showMessage(l.saved);
      Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final store = context.app.sellerRemote;
    String? required(String? v) => (v == null || v.trim().isEmpty) ? l.requiredField : null;
    const gap = SizedBox(height: AppSpace.md);
    final product = _product;
    return PopScope(
      canPop: !_busy,
      child: PageScaffold(
        title: widget.product == null ? l.addProduct : l.editProduct,
        bottomBar: BottomActionBar(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: _busy ? null : _save,
                child: _busy
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: p.onAccent)),
                          if (_pending.isNotEmpty) ...[
                            const SizedBox(width: 10),
                            Flexible(child: Text(l.uploadingPhotos, overflow: TextOverflow.ellipsis)),
                          ],
                        ],
                      )
                    : Text(l.save),
              ),
            ),
          ],
        ),
        body: Form(
          key: _form,
          child: ListView(
            padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, 120 + MediaQuery.paddingOf(context).bottom),
            children: [
              // Hidden by the platform owner: the seller may fix the product, but can't show it again.
              if (_product?.moderated ?? false) ...[
                InfoNote(
                  '${l.moderatedLabel}. ${l.moderatedReason(moderationReasonText(l, _product!.moderationReason!))}',
                  icon: Icons.gpp_maybe_outlined,
                ),
                const SizedBox(height: AppSpace.md),
              ],
              FieldLabel(l.productPhotos),
              SizedBox(
                height: 96,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    if (_photoCount < _maxPhotos)
                      Pressable(
                        semanticLabel: l.addPhoto,
                        onTap: _busy ? null : _addPhotos,
                        child: Container(
                          width: 96,
                          decoration: BoxDecoration(
                            color: p.accentSoft,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            border: Border.all(color: p.accent.withValues(alpha: 0.4)),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.add_a_photo_outlined, color: p.accent),
                              const SizedBox(height: 4),
                              Text(
                                '${l.addPhoto} $_photoCount/$_maxPhotos',
                                style: context.text.labelSmall?.copyWith(color: p.accent, letterSpacing: 0),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (product != null)
                      for (final (i, photo) in product.photos.indexed)
                        _PhotoTile(
                          main: i == 0,
                          image: NetPhoto(photo.thumbUrl),
                          onRemove: _busy
                              ? null
                              : () => _run(() async {
                                  final updated = await store.deletePhoto(product.id, photo.id);
                                  setState(() => _product = updated);
                                }),
                          onMakeMain: i == 0 || _busy
                              ? null
                              : () => _run(() async {
                                  final updated = await store.makeMainPhoto(product, photo.id);
                                  setState(() => _product = updated);
                                }),
                        ),
                    for (final (i, photo) in _pending.indexed)
                      _PhotoTile(
                        main: (product?.photos.isEmpty ?? true) && i == 0,
                        image: ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          child: Image.memory(Uint8List.fromList(photo.bytes), fit: BoxFit.cover),
                        ),
                        onRemove: _busy ? null : () => setState(() => _pending.removeAt(i)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Text(l.photoCompressNote, style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
              const SizedBox(height: AppSpace.xl),
              TextFormField(
                controller: _title,
                decoration: InputDecoration(labelText: l.productTitle, counterText: ''),
                validator: required,
                maxLength: 120,
              ),
              gap,
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _price,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\s]')), LengthLimitingTextInputFormatter(13)],
                      decoration: InputDecoration(labelText: l.price),
                      validator: (v) => parsePrice(v ?? '') == null ? l.invalidPrice : null,
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: TextFormField(
                      controller: _stock,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)],
                      decoration: InputDecoration(labelText: l.stock),
                      validator: (v) => int.tryParse(v ?? '') == null ? l.invalidNumber : null,
                    ),
                  ),
                ],
              ),
              gap,
              DropdownButtonFormField<String>(
                initialValue: store.categories.any((c) => c.id == _category) ? _category : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: l.category),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                items: [for (final c in store.categories) DropdownMenuItem(value: c.id, child: Text(c.name(context.locale)))],
                onChanged: (v) => setState(() => _category = v),
                validator: (v) => v == null ? l.requiredField : null,
              ),
              gap,
              TextFormField(
                controller: _description,
                decoration: InputDecoration(labelText: l.description),
                minLines: 3,
                maxLines: 8,
                maxLength: 2000,
              ),
              const SizedBox(height: AppSpace.lg),
              FieldLabel(l.variants),
              TextFormField(
                controller: _colors,
                decoration: InputDecoration(labelText: l.color, hintText: l.variantsHint),
              ),
              gap,
              TextFormField(
                controller: _sizes,
                decoration: InputDecoration(labelText: l.size, hintText: 'S, M, L, XL'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({required this.image, required this.main, this.onRemove, this.onMakeMain});

  final Widget image;
  final bool main;
  final VoidCallback? onRemove;
  final VoidCallback? onMakeMain;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: SizedBox(
        width: 96,
        child: Stack(
          children: [
            Positioned.fill(child: image),
            if (main)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: p.accentFill, borderRadius: BorderRadius.circular(99)),
                  child: Text(l.photoMain, style: context.text.labelSmall?.copyWith(color: p.onAccent, letterSpacing: 0)),
                ),
              )
            else if (onMakeMain != null)
              Positioned(
                left: 2,
                bottom: 2,
                child: IconButton(
                  tooltip: l.makeMain,
                  style: IconButton.styleFrom(backgroundColor: p.glass, minimumSize: const Size(30, 30)),
                  onPressed: onMakeMain,
                  icon: const Icon(Icons.star_outline_rounded, size: 18),
                ),
              ),
            if (onRemove != null)
              Positioned(
                right: 2,
                top: 2,
                child: IconButton(
                  tooltip: l.removePhoto,
                  style: IconButton.styleFrom(backgroundColor: p.glass, minimumSize: const Size(30, 30)),
                  onPressed: onRemove,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
