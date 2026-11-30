import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';
import 'package:video_compressor_plus/video_compressor_plus.dart';

import '../../app_scope.dart';
import '../../core/platform/device_files.dart';
import '../../core/theme/tokens.dart';
import '../../data/chat_hub.dart';
import '../../data/chat_remote.dart';
import 'chat_media.dart';

/// The server takes videos up to 30 MB (spec: limit the size, compress on the phone).
const maxVideoBytes = 30 * 1024 * 1024;
const maxVoice = Duration(minutes: 5);

enum _Pick { photoCamera, photoGallery, videoCamera, videoGallery }

/// "+" in the composer: a photo or a video from the camera or the gallery.
Future<void> showAttachSheet(BuildContext context, ConversationFeed feed, DeviceFiles files) async {
  final l = context.l10n;
  final pick = await showModalBottomSheet<_Pick>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.attach, style: context.text.titleLarge),
            const SizedBox(height: AppSpace.sm),
            if (!kIsWeb)
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: Text(l.takePhoto),
                onTap: () => Navigator.pop(sheet, _Pick.photoCamera),
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(l.pickPhoto),
              onTap: () => Navigator.pop(sheet, _Pick.photoGallery),
            ),
            if (!kIsWeb)
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: Text(l.recordVideo),
                onTap: () => Navigator.pop(sheet, _Pick.videoCamera),
              ),
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: Text(l.pickVideo),
              onTap: () => Navigator.pop(sheet, _Pick.videoGallery),
            ),
          ],
        ),
      ),
    ),
  );
  if (pick == null || !context.mounted) return;
  final picker = ImagePicker();
  try {
    switch (pick) {
      case _Pick.photoCamera || _Pick.photoGallery:
        // The picker shrinks the photo to 1280 px: ten times less mobile data, the server re-checks it.
        final photo = await picker.pickImage(
          source: pick == _Pick.photoCamera ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 1280,
          maxHeight: 1280,
          imageQuality: 82,
        );
        if (photo == null) return;
        final path = await files.keep(await photo.readAsBytes(), 'jpg');
        await feed.sendFile(kind: ChatKind.photo, filePath: path, fileName: 'photo.jpg', contentType: 'image/jpeg');
      case _Pick.videoCamera || _Pick.videoGallery:
        final video = await picker.pickVideo(
          source: pick == _Pick.videoCamera ? ImageSource.camera : ImageSource.gallery,
          maxDuration: const Duration(minutes: 3),
        );
        if (video == null || !context.mounted) return;
        await _sendVideo(context, feed, files, video);
    }
  } catch (_) {
    if (context.mounted) context.showMessage(l.errUnknown);
  }
}

/// Compresses the video on the phone (about 640 px, ~10× smaller), takes a preview picture,
/// and queues it. A browser can't compress: it sends the file as it is, if small enough.
Future<void> _sendVideo(BuildContext context, ConversationFeed feed, DeviceFiles files, XFile video) async {
  final l = context.l10n;
  if (kIsWeb) {
    final bytes = await video.readAsBytes();
    if (bytes.length > maxVideoBytes) {
      if (context.mounted) context.showMessage(l.videoTooBig);
      return;
    }
    final path = await files.keep(bytes, 'mp4');
    await feed.sendFile(kind: ChatKind.video, filePath: path, fileName: 'video.mp4', contentType: 'video/mp4');
    return;
  }

  final navigator = Navigator.of(context);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: AppSpace.lg),
              Expanded(child: Text(l.compressingVideo)),
            ],
          ),
        ),
      ),
    ),
  );
  MediaInfo? info;
  List<int>? thumb;
  try {
    info = await VideoCompress.compressVideo(video.path, quality: VideoQuality.MediumQuality, includeAudio: true);
    final compressed = info?.path ?? video.path;
    thumb = await VideoCompress.getByteThumbnail(compressed, quality: 60);
  } catch (_) {
    info = null;
  } finally {
    navigator.pop();
  }
  final source = info?.path ?? video.path;
  final size = info?.filesize ?? await video.length();
  if (size > maxVideoBytes) {
    if (context.mounted) context.showMessage(l.videoTooBig);
    return;
  }
  final path = await files.adopt(source, 'mp4');
  final thumbPath = thumb == null ? null : await files.keep(thumb, 'jpg');
  await feed.sendFile(
    kind: ChatKind.video,
    filePath: path,
    fileName: 'video.mp4',
    contentType: 'video/mp4',
    durationMs: info?.duration?.round(),
    thumbPath: thumbPath,
  );
  unawaited(VideoCompress.deleteAllCache().then((_) {}, onError: (Object _) {}));
}

/// Records a voice message: AAC in M4A, mono, 48 kbit/s (about 360 KB a minute), at most 5 minutes.
class VoiceRecorder extends ChangeNotifier {
  VoiceRecorder(this._files);

  final DeviceFiles _files;
  AudioRecorder? _recorder;
  String? _path;
  DateTime? _started;
  Timer? _tick;

  bool get recording => _started != null;
  Duration get elapsed => _started == null ? Duration.zero : DateTime.now().difference(_started!);

  /// False when the microphone is not allowed (the caller explains where to allow it).
  Future<bool> start() async {
    final recorder = _recorder ??= AudioRecorder();
    if (!await recorder.hasPermission()) return false;
    final path = await _files.scratch('m4a');
    await recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 48000, sampleRate: 44100, numChannels: 1), path: path);
    _path = path;
    _started = DateTime.now();
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      notifyListeners();
      if (elapsed >= maxVoice) unawaited(_autoStop());
    });
    notifyListeners();
    return true;
  }

  void Function()? onLimit;

  Future<void> _autoStop() async {
    _tick?.cancel();
    onLimit?.call();
  }

  /// Stops and returns the kept file and its length, or null when nothing was recorded.
  Future<({String path, int durationMs})?> finish() async {
    final started = _started;
    _tick?.cancel();
    _started = null;
    notifyListeners();
    if (started == null) return null;
    final out = await _recorder?.stop() ?? _path;
    final ms = DateTime.now().difference(started).inMilliseconds;
    if (out == null || ms < 700) return null;
    final kept = await _files.adopt(out, 'm4a');
    await _files.remove(out);
    return (path: kept, durationMs: ms > maxVoice.inMilliseconds ? maxVoice.inMilliseconds : ms);
  }

  Future<void> cancel() async {
    _tick?.cancel();
    _started = null;
    notifyListeners();
    await _recorder?.cancel();
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_recorder?.dispose());
    super.dispose();
  }
}

/// The bar that replaces the text field while recording: time, cancel, send.
class RecordingBar extends StatelessWidget {
  const RecordingBar({super.key, required this.recorder, required this.onCancel, required this.onSend});

  final VoiceRecorder recorder;
  final VoidCallback onCancel;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return ListenableBuilder(
      listenable: recorder,
      builder: (context, _) => Row(
        children: [
          IconButton(
            tooltip: l.cancel,
            onPressed: onCancel,
            icon: Icon(Icons.delete_outline_rounded, color: p.danger),
          ),
          Icon(Icons.fiber_manual_record_rounded, color: p.danger, size: 14),
          const SizedBox(width: 6),
          Expanded(child: Text('${l.recordingVoice} ${formatDuration(recorder.elapsed.inMilliseconds)}', style: context.text.bodyLarge)),
          IconButton.filled(
            tooltip: l.send,
            onPressed: onSend,
            style: IconButton.styleFrom(backgroundColor: p.accentFill, foregroundColor: p.onAccent),
            icon: const Icon(Icons.arrow_upward_rounded),
          ),
        ],
      ),
    );
  }
}
