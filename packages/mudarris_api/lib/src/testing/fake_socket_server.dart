import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// An in-process stand-in for the API's `/sync/ws` gateway
/// (`apps/api/src/sync/ws/sync.gateway.ts`), for tests. Never touches the network:
/// it binds a `dart:io` [HttpServer] to the loopback interface on port 0.
///
/// Protocol, as the real gateway speaks it:
/// - the first client frame must be text JSON `{"type":"auth","token":"..."}`
///   within [authTimeout], otherwise the socket is closed `4401`;
/// - a frame over 4096 bytes is closed `1009`;
/// - a rejected token (see [acceptToken]) is closed `4401`;
/// - an accepted token gets `{"type":"hello","seq":<head>}`; from then on
///   [pushChanges] sends `{"type":"changes","seq":N}`;
/// - frames after the auth frame are ignored (but counted in [framesPerConnection]);
/// - with [heartbeat] set, the server pings and drops a socket that misses a pong.
class FakeSocketServer {
  FakeSocketServer._(
    this._server,
    this._path,
    this.authTimeout,
    this.heartbeat,
  );

  /// Starts a server answering WebSocket upgrades on [path] (the API sits behind
  /// `/api`, ruling X1).
  static Future<FakeSocketServer> start({
    String path = '/api/sync/ws',
    Duration authTimeout = const Duration(seconds: 5),
    Duration? heartbeat,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeSocketServer._(server, path, authTimeout, heartbeat);
    server.listen(fake._onRequest);
    return fake;
  }

  final HttpServer _server;
  final String _path;

  /// Server-side deadline for the auth frame (the real gateway uses 5 s).
  final Duration authTimeout;

  /// Server ping interval; `null` sends no pings.
  final Duration? heartbeat;

  /// The tenant head sent in `hello`.
  int head = 0;

  /// Decides whether an auth token is valid; a rejected token is closed `4401`.
  bool Function(String token) acceptToken = (_) => true;

  /// When set, every auth frame (valid or not) is answered by closing with this code
  /// instead (e.g. `1011` for "Redis hiccup"). `null` judges the token normally.
  int? closeAuthWith;

  /// When `true`, an accepted socket gets no `hello` until [releaseHello]
  /// (models a write committed while the server was still answering the auth).
  bool holdHello = false;

  /// Number of WebSocket connections accepted so far.
  int connections = 0;

  /// Number of auth frames received (every first frame, valid or not).
  int authFrames = 0;

  /// Token of every auth frame, in order.
  final List<String> tokens = [];

  /// Number of client data frames received on each connection, in connection order.
  final List<int> framesPerConnection = [];

  /// Close code of each connection as the server saw it, in connection order
  /// (`null` while still open).
  final List<int?> closeCodes = [];

  final List<_Conn> _open = [];

  /// `ws://127.0.0.1:<port>/api/sync/ws`.
  Uri get url => Uri(
    scheme: 'ws',
    host: _server.address.address,
    port: _server.port,
    path: _path,
  );

  /// Sends `{"type":"changes","seq":seq}` to every authenticated open socket.
  void pushChanges(int seq) {
    for (final c in List.of(_open)) {
      if (c.authed) c.ws.add(jsonEncode({'type': 'changes', 'seq': seq}));
    }
  }

  /// Sends the held `hello` to every authenticated socket still waiting for it.
  void releaseHello() {
    holdHello = false;
    for (final c in List.of(_open)) {
      if (c.authed && !c.helloSent) _hello(c);
    }
  }

  /// Closes every open socket with [code].
  void closeWith(int code) {
    for (final c in List.of(_open)) {
      c.ws.close(code, 'test');
    }
  }

  /// Closes every socket and stops listening.
  Future<void> close() async {
    for (final c in List.of(_open)) {
      await c.ws.close(1001, 'shutdown');
    }
    await _server.close(force: true);
  }

  Future<void> _onRequest(HttpRequest req) async {
    if (req.uri.path != _path || !WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final ws = await WebSocketTransformer.upgrade(req);
    ws.pingInterval = heartbeat;
    final index = connections++;
    framesPerConnection.add(0);
    closeCodes.add(null);
    final conn = _Conn(ws);
    _open.add(conn);
    conn.authTimer = Timer(authTimeout, () {
      if (!conn.helloSent) ws.close(4401, 'unauthorized');
    });
    ws.listen(
      (data) => _onFrame(conn, index, data),
      onDone: () {
        conn.authTimer?.cancel();
        _open.remove(conn);
        closeCodes[index] = ws.closeCode;
      },
      onError: (_) {},
    );
  }

  void _onFrame(_Conn c, int index, Object? data) {
    framesPerConnection[index]++;
    if (c.gotFirstFrame) return; // frames after auth are ignored
    c.gotFirstFrame = true;
    final size = data is String
        ? utf8.encode(data).length
        : (data as List).length;
    if (size > 4096) {
      c.ws.close(1009, 'message too big');
      return;
    }
    if (data is! String) {
      c.ws.close(4401, 'unauthorized');
      return;
    }
    Object? frame;
    try {
      frame = jsonDecode(data);
    } on FormatException {
      frame = null;
    }
    if (frame is! Map || frame['type'] != 'auth' || frame['token'] is! String) {
      c.ws.close(4401, 'unauthorized');
      return;
    }
    authFrames++;
    final token = frame['token'] as String;
    tokens.add(token);
    final forced = closeAuthWith;
    if (forced != null) {
      c.ws.close(forced, 'test');
      return;
    }
    if (!acceptToken(token)) {
      c.ws.close(4401, 'unauthorized');
      return;
    }
    c.authed = true;
    if (!holdHello) _hello(c);
  }

  void _hello(_Conn c) {
    c.helloSent = true;
    c.authTimer?.cancel();
    c.ws.add(jsonEncode({'type': 'hello', 'seq': head}));
  }
}

class _Conn {
  _Conn(this.ws);
  final WebSocket ws;
  Timer? authTimer;
  bool gotFirstFrame = false;
  bool authed = false;
  bool helloSent = false;
}
