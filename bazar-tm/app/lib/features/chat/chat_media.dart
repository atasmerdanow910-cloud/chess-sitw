import 'dart:async';

import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../app_scope.dart';
import '../../core/cache/photo_provider.dart';
import '../../core/theme/tokens.dart';
import '../../data/chat_remote.dart';

/// "m:ss" for voice and video lengths.
String formatDuration(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// A chat photo: the small preview in the bubble (kept on the phone under the file's id, so a
/// fresh temporary link does not download it again); a tap opens the full photo.
class ChatPhoto extends StatelessWidget {
  const ChatPhoto({super.key, required this.media, this.width = 230});

  final ChatMedia media;
  final double width;

  @override
  Widget build(BuildContext context) {
    final api = context.app.auth.api;
    final ratio = (media.aspectRatio ?? 4 / 3).clamp(0.6, 1.8);
    return Semantics(
      label: context.l10n.photo,
      button: true,
      child: GestureDetector(
        onTap: media.url == null
            ? null
            : () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PhotoViewerScreen(media: media))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: width,
            height: width / ratio,
            child: Image(
              image: photoProvider(api.resolve(media.thumbUrl ?? media.url!), cacheKey: 'chat-${media.id}-thumb'),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (context, _, _) => _MediaPlaceholder(icon: Icons.image_outlined),
              loadingBuilder: (context, child, progress) => progress == null ? child : const _MediaPlaceholder(icon: Icons.image_outlined),
            ),
          ),
        ),
      ),
    );
  }
}

class _MediaPlaceholder extends StatelessWidget {
  const _MediaPlaceholder({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.palette.surfaceRaised,
    child: Center(child: Icon(icon, size: 36, color: context.palette.textTertiary)),
  );
}

/// The whole photo, zoomable.
class PhotoViewerScreen extends StatelessWidget {
  const PhotoViewerScreen({super.key, required this.media});

  final ChatMedia media;

  @override
  Widget build(BuildContext context) {
    final api = context.app.auth.api;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: Center(
        child: InteractiveViewer(
          maxScale: 5,
          child: Image(
            image: photoProvider(api.resolve(media.url!), cacheKey: 'chat-${media.id}-full'),
            fit: BoxFit.contain,
            loadingBuilder: (context, child, progress) =>
                progress == null ? child : const Center(child: CircularProgressIndicator(color: Colors.white)),
            errorBuilder: (context, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
          ),
        ),
      ),
    );
  }
}

/// One voice message plays at a time in the whole app.
class VoicePlayback extends ChangeNotifier {
  AudioPlayer? _player;
  String? _current;
  Duration _position = Duration.zero;
  Duration? _duration;
  bool _playing = false;
  final _subs = <StreamSubscription<Object?>>[];

  String? get current => _current;
  bool isPlaying(String mediaId) => _current == mediaId && _playing;
  double progressOf(String mediaId) {
    if (_current != mediaId || _duration == null || _duration!.inMilliseconds == 0) return 0;
    return (_position.inMilliseconds / _duration!.inMilliseconds).clamp(0, 1);
  }

  Future<void> toggle(String mediaId, String url) async {
    final player = _player ??= _create();
    if (_current == mediaId) {
      _playing ? await player.pause() : await player.play();
      return;
    }
    await player.stop();
    _current = mediaId;
    _position = Duration.zero;
    _duration = null;
    notifyListeners();
    try {
      _duration = await player.setUrl(url);
      unawaited(player.play());
    } catch (_) {
      _current = null;
      notifyListeners();
      rethrow;
    }
  }

  AudioPlayer _create() {
    final player = AudioPlayer();
    _subs
      ..add(
        player.positionStream.listen((p) {
          _position = p;
          notifyListeners();
        }),
      )
      ..add(
        player.playerStateStream.listen((s) {
          _playing = s.playing && s.processingState != ProcessingState.completed;
          if (s.processingState == ProcessingState.completed) {
            unawaited(player.pause());
            unawaited(player.seek(Duration.zero));
          }
          notifyListeners();
        }),
      );
    return player;
  }

  @override
  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_player?.dispose());
    super.dispose();
  }
}

/// A voice message: play/pause, progress and length.
class VoiceBody extends StatelessWidget {
  const VoiceBody({super.key, required this.media, required this.color});

  final ChatMedia media;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final playback = context.app.voice;
    return ListenableBuilder(
      listenable: playback,
      builder: (context, _) {
        final playing = playback.isPlaying(media.id);
        final progress = playback.progressOf(media.id);
        final length = formatDuration(media.durationMs ?? 0);
        return Semantics(
          label: '${l.voiceMessage}, $length',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton.filled(
                tooltip: playing ? l.pauseVoice : l.playVoice,
                onPressed: media.url == null
                    ? null
                    : () => playback.toggle(media.id, context.app.auth.api.resolve(media.url!)).catchError((Object _) {
                        if (context.mounted) context.showMessage(l.errUnknown);
                      }),
                style: IconButton.styleFrom(backgroundColor: color.withValues(alpha: 0.16), foregroundColor: color),
                icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 110,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 3,
                    color: color,
                    backgroundColor: color.withValues(alpha: 0.25),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(length, style: context.text.labelMedium?.copyWith(color: color)),
            ],
          ),
        );
      },
    );
  }
}

/// A video in the bubble: its preview picture with the length; a tap plays it full screen.
class VideoBody extends StatelessWidget {
  const VideoBody({super.key, required this.media, this.width = 230});

  final ChatMedia media;
  final double width;

  @override
  Widget build(BuildContext context) {
    final api = context.app.auth.api;
    final ratio = (media.aspectRatio ?? 16 / 9).clamp(0.6, 1.8);
    return Semantics(
      label: context.l10n.playVideo,
      button: true,
      child: GestureDetector(
        onTap: media.url == null ? null : () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => VideoScreen(media: media))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: width,
            height: width / ratio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (media.thumbUrl != null)
                  Image(
                    image: photoProvider(api.resolve(media.thumbUrl!), cacheKey: 'chat-${media.id}-thumb'),
                    fit: BoxFit.cover,
                    errorBuilder: (context, _, _) => const _MediaPlaceholder(icon: Icons.videocam_outlined),
                  )
                else
                  const _MediaPlaceholder(icon: Icons.videocam_outlined),
                const Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Color(0x88000000), shape: BoxShape.circle),
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34),
                    ),
                  ),
                ),
                if (media.durationMs != null)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(6)),
                      child: Text(formatDuration(media.durationMs!), style: const TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Plays a chat video full screen.
class VideoScreen extends StatefulWidget {
  const VideoScreen({super.key, required this.media});

  final ChatMedia media;

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  VideoPlayerController? _controller;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final controller = VideoPlayerController.networkUrl(Uri.parse(context.app.auth.api.resolve(widget.media.url!)));
    _controller = controller;
    controller
        .initialize()
        .then((_) {
          if (!mounted) return;
          setState(() {});
          unawaited(controller.play());
        })
        .catchError((Object _) {
          if (mounted) setState(() => _failed = true);
        });
    controller.addListener(_tick);
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller?.removeListener(_tick);
    unawaited(_controller?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final ready = c != null && c.value.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: Center(
        child: _failed
            ? Text(context.l10n.loadError, style: const TextStyle(color: Colors.white70))
            : !ready
            ? const CircularProgressIndicator(color: Colors.white)
            : GestureDetector(
                onTap: () => c.value.isPlaying ? c.pause() : c.play(),
                child: AspectRatio(
                  aspectRatio: c.value.aspectRatio,
                  child: Stack(
                    alignment: Alignment.bottomCenter,
                    children: [
                      VideoPlayer(c),
                      if (!c.value.isPlaying) const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white70, size: 64)),
                      VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.all(AppSpace.md)),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
