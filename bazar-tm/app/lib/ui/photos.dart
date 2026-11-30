import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../core/cache/photo_provider.dart';
import '../core/theme/tokens.dart';
import '../data/seller_remote.dart';

/// A photo from the server. Shows a calm placeholder while loading and when the network fails.
class NetPhoto extends StatelessWidget {
  const NetPhoto(this.path, {super.key, this.radius = AppRadii.md, this.fit = BoxFit.cover});

  /// Server path (/bazar-media/…) or a full address.
  final String path;
  final double radius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final placeholder = ColoredBox(
      color: p.surfaceRaised,
      child: Center(child: Icon(Icons.image_outlined, color: p.textTertiary)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image(
        image: photoProvider(context.app.auth.api.mediaUrl(path)),
        fit: fit,
        gaplessPlayback: true,
        loadingBuilder: (context, child, progress) => progress == null ? child : placeholder,
        errorBuilder: (context, _, _) => placeholder,
      ),
    );
  }
}

/// Lets the seller choose photos from the gallery or take one with the camera.
/// The picker already shrinks them to 1280 px (JPEG 85%): about 10× less mobile data.
Future<List<PickedPhoto>> pickPhotos(BuildContext context, {required int max}) async {
  if (max <= 0) return const [];
  final l = context.l10n;
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(l.photoFromGallery),
              onTap: () => Navigator.pop(sheet, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(l.photoFromCamera),
              onTap: () => Navigator.pop(sheet, ImageSource.camera),
            ),
          ],
        ),
      ),
    ),
  );
  if (source == null) return const [];
  final picker = ImagePicker();
  const maxSide = 1280.0;
  final List<XFile> files;
  try {
    if (source == ImageSource.gallery && max > 1) {
      files = await picker.pickMultiImage(maxWidth: maxSide, maxHeight: maxSide, imageQuality: 85, limit: max);
    } else {
      final one = await picker.pickImage(source: source, maxWidth: maxSide, maxHeight: maxSide, imageQuality: 85);
      files = one == null ? const [] : [one];
    }
  } catch (_) {
    return const [];
  }
  final photos = <PickedPhoto>[];
  for (final f in files.take(max)) {
    photos.add(PickedPhoto(bytes: await f.readAsBytes(), name: f.name));
  }
  return photos;
}
