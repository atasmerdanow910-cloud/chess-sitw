import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Opens a WebSocket; tests give a fake one.
typedef SocketConnector = WebSocketChannel Function(Uri uri);

enum SocketState { offline, connecting, online }

/// The real-time channel to the server (server/src/realtime): new messages, ticks, "typing",
/// new orders. It only brings events — everything that changes data goes over HTTP.
///
/// - Signs in with the first frame (the token never goes into the address).
/// - Reconnects by itself after a dropped connection: 1, 2, 5, 10, 20, 30 seconds apart.
/// - When the server says the token is old (4401), gets a fresh one first; signed out → stops.
/// - Runs only while the app is on screen: the app stops it in the background (push takes over).
class ChatSocket extends ChangeNotifier {
  ChatSocket({required this.uri, required this.token, required this.refresh, SocketConnector? connect})
    : _connect = connect ?? debugConnector ?? WebSocketChannel.connect;

  /// Tests put a fake server's socket here before the app starts.
  @visibleForTesting
  static SocketConnector? debugConnector;

  final Uri uri;

  /// The current access token (null when it has to be fetched first).
  final String? Function() token;

  /// A fresh access token, or null when the user is signed out.
  final Future<String?> Function() refresh;
  final SocketConnector _connect;

  static const _delays = [1, 2, 5, 10, 20, 30];
  static const pingEvery = Duration(seconds: 25);

  final _events = StreamController<Map<String, dynamic>>.broadcast();
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _retry;
  Timer? _ping;
  SocketState _state = SocketState.offline;
  bool _wanted = false;
  int _attempt = 0;
  int _generation = 0;

  /// Every event from the server except "ready" and "pong".
  Stream<Map<String, dynamic>> get events => _events.stream;
  SocketState get state => _state;
  bool get online => _state == SocketState.online;

  void start() {
    if (_wanted) return;
    _wanted = true;
    _attempt = 0;
    unawaited(_open());
  }

  void stop() {
    _wanted = false;
    _retry?.cancel();
    _close();
    _set(SocketState.offline);
  }

  /// Sends a frame if the channel is open (typing, delivered); otherwise it is simply dropped.
  void send(Map<String, Object?> frame) {
    if (_state == SocketState.online) _channel?.sink.add(jsonEncode(frame));
  }

  Future<void> _open() async {
    if (!_wanted || _state != SocketState.offline) return;
    final generation = ++_generation;
    _set(SocketState.connecting);
    String? access = token();
    try {
      access ??= await refresh();
    } catch (_) {
      access = null;
      if (generation == _generation) return _onDone(null);
    }
    if (generation != _generation) return;
    if (access == null) return stop();
    try {
      final channel = _connect(uri);
      _channel = channel;
      await channel.ready.timeout(const Duration(seconds: 15));
      if (generation != _generation) return;
      channel.sink.add(jsonEncode({'t': 'auth', 'token': access}));
      _sub = channel.stream.listen(
        _onData,
        onDone: () => generation == _generation ? _onDone(channel.closeCode) : null,
        onError: (Object _) => generation == _generation ? _onDone(null) : null,
        cancelOnError: true,
      );
    } catch (_) {
      if (generation == _generation) _onDone(null);
    }
  }

  void _onData(dynamic data) {
    if (data is! String) return;
    final Map<String, dynamic> event;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) return;
      event = decoded;
    } on FormatException {
      return;
    }
    switch (event['t']) {
      case 'ready':
        _attempt = 0;
        _ping?.cancel();
        _ping = Timer.periodic(pingEvery, (_) => send({'t': 'ping'}));
        _set(SocketState.online);
      case 'pong':
        break;
      default:
        _events.add(event);
    }
  }

  void _onDone(int? code) {
    _close();
    _set(SocketState.offline);
    if (!_wanted) return;
    if (code == 4401) {
      // The token expired or the session ended: a fresh token, or stop when signed out.
      refresh().then((fresh) => fresh == null ? stop() : _schedule(), onError: (Object _) => _schedule());
      return;
    }
    _schedule();
  }

  void _schedule() {
    if (!_wanted) return;
    _retry?.cancel();
    final seconds = _delays[min(_attempt, _delays.length - 1)];
    _attempt += 1;
    _retry = Timer(Duration(seconds: seconds), () => unawaited(_open()));
  }

  void _close() {
    _generation += 1;
    _ping?.cancel();
    _ping = null;
    unawaited(_sub?.cancel());
    _sub = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) unawaited(channel.sink.close().catchError((Object _) {}));
  }

  void _set(SocketState next) {
    if (_state == next) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    unawaited(_events.close());
    super.dispose();
  }
}
