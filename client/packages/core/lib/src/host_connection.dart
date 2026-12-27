import 'localization.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'discord_layout.dart';
import 'layout.dart';
import 'message.dart';
import 'pairing.dart';

const _timeout = Duration(seconds: 4);

final class HostSession {
  HostSession._(this.endpoint, this._socket, this._frames, this._pairing);

  final HostEndpoint endpoint;
  final WebSocket _socket;
  final StreamIterator<Object?> _frames;
  HostPairing _pairing;
  Future<void>? _closing;
  HostPairing get pairing => _pairing;

  static Future<HostSession> open(
    HostPairing pairing,
    HostEndpoint endpoint,
    ClientRole role, {
    String? deviceName,
  }) async {
    // 운영체제 CA나 프록시를 사용하지 않고 QR에서 받은 인증서만 신뢰한다.
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = _timeout
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = (certificate, _, _) =>
          sha256.convert(certificate.der).toString() ==
          pairing.certificateSha256;
    HostSession? session;
    try {
      final uri = Uri(
        scheme: 'wss',
        host: endpoint.address,
        port: endpoint.port,
      );
      final socket = await WebSocket.connect(
        uri.toString(),
        compression: CompressionOptions.compressionOff,
        customClient: client,
      ).timeout(_timeout);
      session = HostSession._(
        endpoint,
        socket,
        StreamIterator<Object?>(socket),
        pairing,
      );
      session.send(ClientHello(role, deviceName: deviceName));
      final hello = await session._read(_timeout);
      if (hello is! HostHello || hello.hostId != pairing.hostId) {
        throw FormatException(
          tr('A response from the paired host is required.'),
        );
      }
      session.send(Auth(pairing.authKey));
      final authenticated = await session._read(_timeout);
      if (authenticated is! AuthOk) {
        throw FormatException(tr('Host authentication was rejected.'));
      }
      if (authenticated.mobileKey case final String key
          when role == ClientRole.mobile) {
        session._pairing = pairing.withAuthKey(key);
      }
      socket.pingInterval = const Duration(seconds: 10);
      return session;
    } catch (_) {
      if (session != null) await session.close();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  void send(Message message) => _socket.add(jsonEncode(message.toJson()));

  Stream<Message> get messages async* {
    while (await _frames.moveNext()) {
      yield _decodeFrame(_frames.current);
    }
  }

  Future<Message> _read(Duration timeout) async {
    if (!await _frames.moveNext().timeout(timeout)) {
      throw SocketException(tr('The host closed the connection.'));
    }
    return _decodeFrame(_frames.current);
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    try {
      final closed = _socket.close().timeout(const Duration(seconds: 1));
      await Future.wait([_frames.cancel(), closed]);
    } on Exception {
      // 응답이 끊긴 호스트에도 다음 연결을 시도할 수 있다.
    }
  }
}

Message _decodeFrame(Object? frame) {
  if (frame is String) {
    final decoded = jsonDecode(frame);
    if (decoded is JsonObject) return Message.fromJson(decoded);
  }
  throw FormatException(tr('Invalid host message format.'));
}

Future<HostSession?> connectToAny(
  HostPairing pairing,
  Iterable<HostEndpoint> endpoints,
  ClientRole role, {
  String? deviceName,
}) => _firstConnection(
  endpoints.toSet().map((endpoint) async {
    try {
      return await HostSession.open(
        pairing,
        endpoint,
        role,
        deviceName: deviceName,
      );
    } catch (_) {
      return null;
    }
  }),
);

Future<HostSession?> _firstConnection(
  Iterable<Future<HostSession?>> attempts,
) async {
  final pending = attempts.toList();
  if (pending.isEmpty) return null;
  final result = Completer<HostSession?>();
  var remaining = pending.length;
  for (final attempt in pending) {
    unawaited(
      attempt.then(
        (session) async {
          remaining--;
          if (result.isCompleted) {
            if (session != null) await session.close();
          } else if (session != null || remaining == 0) {
            result.complete(session);
          }
        },
        onError: (Object _, StackTrace _) {
          remaining--;
          if (!result.isCompleted && remaining == 0) result.complete(null);
        },
      ),
    );
  }
  return result.future;
}

enum HostConnectionStatus {
  disconnected('Offline'),
  reconnecting('Reconnecting'),
  connected('Connected');

  const HostConnectionStatus(this._label);
  final String _label;
  String get label => tr(_label);
}

typedef HostDiscovery = Future<Iterable<HostEndpoint>> Function(HostPairing);

final class HostConnection {
  HostConnection(this.role, {this.discover, this.onConnected, this.deviceName});

  final ClientRole role;
  final HostDiscovery? discover;
  final String? deviceName;
  final Future<void> Function(HostPairing, HostEndpoint)? onConnected;

  final _events = StreamController<HostConnectionStatus>.broadcast();
  final _messages = StreamController<Message>.broadcast();
  HostConnectionStatus _status = HostConnectionStatus.disconnected;
  HostSession? _session;
  StreamSubscription<String>? _rendererMessages;
  void Function(String)? _sendRendererMessage;
  Set<String> _subscriptions = const {};
  int _revision = 0;

  HostConnectionStatus get status => _status;
  HostEndpoint? get endpoint => _session?.endpoint;
  Stream<HostConnectionStatus> get changes => _events.stream;
  Stream<Message> get messages => _messages.stream;

  bool send(Message message) {
    if (_sendRendererMessage case final send?) {
      send(jsonEncode(message.toJson()));
      return true;
    }
    final session = _session;
    if (session == null) return false;
    try {
      session.send(message);
      return true;
    } on StateError {
      return false;
    }
  }

  /// The Windows Nano worker receives already-authenticated dashboard messages
  /// through its private connection to the local host.
  void attachLocalRenderer(
    Stream<String> messages,
    void Function(String) send,
  ) {
    if (_revision != 0 || _rendererMessages != null) {
      throw StateError('This dashboard connection is already in use.');
    }
    _sendRendererMessage = send;
    _rendererMessages = messages.listen((frame) {
      _publish(_decodeFrame(frame));
    });
    _setStatus(HostConnectionStatus.connected);
    if (_subscriptions.isNotEmpty) {
      this.send(StateSubscribe(_subscriptions.toList()));
    }
  }

  void _publish(Message message) {
    _messages.add(switch (message) {
      LayoutSnapshot(:final layout) => LayoutSnapshot(
        layout.splitDiscordWidgets(),
      ),
      _ => message,
    });
  }

  void subscribeTo(Set<String> features) {
    if (_subscriptions.length == features.length &&
        _subscriptions.containsAll(features))
      return;
    _subscriptions = Set.of(features);
    send(StateSubscribe(_subscriptions.toList()));
  }

  void start(
    HostPairing pairing, {
    HostEndpoint? lastEndpoint,
    HostSession? initial,
  }) {
    final revision = ++_revision;
    final previous = _session;
    _session = null;
    if (previous != null) unawaited(previous.close());
    unawaited(_run(pairing, revision, lastEndpoint, initial));
  }

  void _setStatus(HostConnectionStatus status) {
    if (_status == status) return;
    _status = status;
    _events.add(status);
  }

  Future<void> _run(
    HostPairing pairing,
    int revision,
    HostEndpoint? last,
    HostSession? session,
  ) async {
    while (_revision == revision) {
      if (session == null) {
        _setStatus(HostConnectionStatus.reconnecting);
        session = await _connect(pairing, last, revision);
      }
      if (_revision != revision) {
        if (session != null) await session.close();
        return;
      }
      if (session != null) {
        pairing = session.pairing;
        _session = session;
        if (_subscriptions.isNotEmpty)
          send(StateSubscribe(_subscriptions.toList()));
        last = session.endpoint;
        _setStatus(HostConnectionStatus.connected);
        try {
          await onConnected?.call(pairing, session.endpoint);
        } catch (_) {
          // 로컬 저장소 오류가 이미 성립한 연결을 끊지 않게 한다.
        }
        try {
          await for (final message in session.messages) {
            if (_revision != revision) break;
            _publish(message);
          }
        } catch (_) {
          // 연결 오류 후에는 마지막으로 성공한 주소부터 재시도한다.
        }
        await session.close();
        if (_revision != revision) return;
        _session = null;
        session = null;
        _setStatus(HostConnectionStatus.reconnecting);
      } else {
        _setStatus(HostConnectionStatus.disconnected);
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Future<HostSession?> _connect(
    HostPairing pairing,
    HostEndpoint? last,
    int revision,
  ) async {
    if (role == ClientRole.editor) {
      return connectToAny(pairing, [localHostEndpoint], role);
    }
    if (last != null) {
      final session = await connectToAny(
        pairing,
        [last],
        role,
        deviceName: deviceName,
      );
      if (session != null || _revision != revision) return session;
    }
    final known = pairing.mobileEndpoints.where((endpoint) => endpoint != last);
    return _firstConnection([
      connectToAny(pairing, known, role, deviceName: deviceName),
      if (discover case final find?)
        find(pairing).then(
          (endpoints) => _revision == revision
              ? connectToAny(pairing, endpoints, role, deviceName: deviceName)
              : null,
        ),
    ]);
  }

  Future<void> dispose() async {
    _revision++;
    _sendRendererMessage = null;
    await _rendererMessages?.cancel();
    final previous = _session;
    _session = null;
    if (previous != null) await previous.close();
    await Future.wait([_events.close(), _messages.close()]);
  }
}
