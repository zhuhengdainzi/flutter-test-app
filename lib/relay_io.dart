import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

const String kRelayHost = 'file-transfer-relay.zhuhengdianzi.workers.dev';

/// 异地中转会话：电脑与手机都通过 WebSocket 连到中转服务，
/// 消息与文件分片实时转发。同一 WiFi 仍优先局域网直连。
class RelaySession {
  RelaySession._(this._ws, this.role);

  final WebSocket _ws;
  final String role;
  bool peerOnline = false;
  bool _closed = false;

  void Function(String text, int timeMs)? onText;
  void Function(bool online)? onPresence;
  void Function()? onDisconnected;

  /// 收到文件时调用，返回保存路径。
  Future<String> Function(String name, Stream<List<int>> data, int size)?
      onIncomingFile;

  /// 电脑端：提供共享文件列表（JSON）。
  List<Map<String, Object?>> Function()? sharedFilesProvider;

  /// 电脑端：提供全部消息（JSON）。
  List<Map<String, Object?>> Function()? messagesProvider;

  /// 电脑端：手机请求下载某文件时调用，用 sendFile 回传。
  Future<void> Function(String fileId)? onDownloadRequest;

  final Map<String, Completer<Map<String, dynamic>>> _waiters = {};
  StreamController<List<int>>? _incomingSink;
  String? _incomingId;
  String _incomingName = '';
  int _incomingSize = 0;
  int _incomingReceived = 0;
  void Function(double)? _incomingProgress;
  Completer<String>? _downloadCompleter;
  int _seq = 0;

  static Future<RelaySession> connect({
    required String room,
    required String key,
    required String role,
  }) async {
    final uri = Uri(
      scheme: 'wss',
      host: kRelayHost,
      path: '/room/$room',
      queryParameters: {'role': role, 'key': key},
    );
    final client = HttpClient()
      ..findProxy = HttpClient.findProxyFromEnvironment;
    final ws = await WebSocket.connect(uri.toString(), customClient: client)
        .timeout(const Duration(seconds: 10));
    final session = RelaySession._(ws, role);
    ws.listen(
      session._onData,
      onDone: session._onDone,
      onError: (_) => session._onDone(),
    );
    // 心跳保活
    Timer.periodic(const Duration(seconds: 25), (t) {
      if (session._closed) {
        t.cancel();
        return;
      }
      session._sendJson({'type': 'ping'});
    });
    return session;
  }

  void _onDone() {
    if (_closed) return;
    _closed = true;
    onDisconnected?.call();
  }

  Future<void> close() async {
    _closed = true;
    await _ws.close();
  }

  void _sendJson(Map<String, Object?> obj) {
    if (!_closed) _ws.add(jsonEncode(obj));
  }

  void _onData(dynamic data) async {
    if (data is List<int>) {
      _incomingReceived += data.length;
      if (_incomingSize > 0) {
        _incomingProgress?.call(_incomingReceived / _incomingSize);
      }
      _incomingSink?.add(data);
      return;
    }
    if (data is! String) return;
    Map<String, dynamic> obj;
    try {
      obj = jsonDecode(data) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (obj['type']) {
      case 'pong':
        break;
      case 'presence':
        peerOnline = obj['online'] == true;
        onPresence?.call(peerOnline);
      case 'peer-offline':
        peerOnline = false;
        onPresence?.call(false);
        for (final w in _waiters.values) {
          if (!w.isCompleted) w.completeError(Exception('电脑不在线'));
        }
        _waiters.clear();
      case 'message':
        onText?.call(obj['text'] as String? ?? '',
            (obj['time'] as num?)?.toInt() ?? 0);
      case 'message-ack':
        _complete(obj);
      case 'files-request':
        _sendJson({
          'type': 'files',
          'reqId': obj['reqId'],
          'files': sharedFilesProvider?.call() ?? [],
        });
      case 'messages-request':
        _sendJson({
          'type': 'messages',
          'reqId': obj['reqId'],
          'messages': messagesProvider?.call() ?? [],
        });
      case 'files':
      case 'messages':
        _complete(obj);
      case 'download-request':
        await onDownloadRequest?.call(obj['fileId'] as String? ?? '');
      case 'file-start':
        _incomingId = obj['id'] as String?;
        _incomingName = obj['name'] as String? ?? '未命名文件';
        _incomingSize = (obj['size'] as num?)?.toInt() ?? 0;
        _incomingReceived = 0;
        _incomingSink = StreamController<List<int>>();
        final handler = onIncomingFile;
        if (handler != null) {
          handler(_incomingName, _incomingSink!.stream, _incomingSize)
              .then((path) {
            _sendJson({'type': 'file-ack', 'id': _incomingId, 'ok': true});
            if (_downloadCompleter != null &&
                !_downloadCompleter!.isCompleted) {
              _downloadCompleter!.complete(path);
            }
          }).catchError((Object e) {
            _sendJson(
                {'type': 'file-ack', 'id': _incomingId, 'ok': false});
            if (_downloadCompleter != null &&
                !_downloadCompleter!.isCompleted) {
              _downloadCompleter!.completeError(e);
            }
          });
        }
      case 'file-end':
        await _incomingSink?.close();
        _incomingSink = null;
      case 'file-ack':
        _complete(obj);
    }
  }

  void _complete(Map<String, dynamic> obj) {
    final id = (obj['reqId'] ?? obj['id']) as String?;
    final waiter = id == null ? null : _waiters.remove(id);
    if (waiter != null && !waiter.isCompleted) waiter.complete(obj);
  }

  Future<Map<String, dynamic>> _request(
      Map<String, Object?> obj, String reqId) {
    final completer = Completer<Map<String, dynamic>>();
    _waiters[reqId] = completer;
    _sendJson(obj);
    return completer.future.timeout(const Duration(seconds: 15));
  }

  Future<void> sendText(String text) async {
    final id = 'm${_seq++}';
    // 对方收到后由电脑端回 message-ack；手机发给电脑、电脑发给手机都一样
    _sendJson({
      'type': 'message',
      'reqId': id,
      'text': text,
      'time': DateTime.now().millisecondsSinceEpoch,
    });
    // 不等 ack 也算发送（对方在线时中转已转发）
  }

  Future<List<RemoteFile>> requestFiles() async {
    final id = 'f${_seq++}';
    final resp = await _request({'type': 'files-request', 'reqId': id}, id);
    return [
      for (final f in (resp['files'] as List? ?? []))
        RemoteFile.fromJson(f as Map<String, dynamic>),
    ];
  }

  Future<List<ChatMessage>> requestMessages() async {
    final id = 'h${_seq++}';
    final resp =
        await _request({'type': 'messages-request', 'reqId': id}, id);
    return [
      for (final m in (resp['messages'] as List? ?? []))
        ChatMessage.fromJson(m as Map<String, dynamic>),
    ];
  }

  Future<void> sendFileStream(
    String name,
    Stream<List<int>> data,
    int size,
    void Function(double) onProgress,
  ) async {
    if (!peerOnline) throw Exception('电脑不在线，无法异地发送');
    final id = 'u${_seq++}';
    final ack = Completer<Map<String, dynamic>>();
    _waiters[id] = ack;
    _sendJson({'type': 'file-start', 'id': id, 'name': name, 'size': size});
    var sent = 0;
    await for (final chunk in data) {
      // 分片不超过 256KB，避免单帧过大
      var offset = 0;
      while (offset < chunk.length) {
        final end =
            offset + 262144 > chunk.length ? chunk.length : offset + 262144;
        _ws.add(chunk.sublist(offset, end));
        offset = end;
      }
      sent += chunk.length;
      if (size > 0) onProgress(sent / size);
    }
    _sendJson({'type': 'file-end', 'id': id});
    final resp = await ack.future.timeout(const Duration(minutes: 5));
    if (resp['ok'] != true) throw Exception('对方保存文件失败');
  }

  /// 手机请求下载电脑共享文件，文件流经 onIncomingFile 保存，返回路径。
  Future<String> downloadFile(
    RemoteFile file,
    void Function(double) onProgress,
  ) async {
    if (!peerOnline) throw Exception('电脑不在线');
    _incomingProgress = onProgress;
    _downloadCompleter = Completer<String>();
    _sendJson({'type': 'download-request', 'fileId': file.id});
    return _downloadCompleter!.future.timeout(const Duration(minutes: 5));
  }
}
