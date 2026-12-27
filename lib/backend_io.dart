import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// 电脑模式的局域网 HTTP 服务 + 本地文件读写（非 Web 平台）。
///
/// 协议（全部需要配对码，请求头 x-token 或 query 参数 token）：
/// - GET  /ping            -> {ok, app, host}
/// - GET  /messages        -> {messages: [...]}
/// - POST /message {text}  -> 手机发文字给电脑
/// - POST /upload          -> 手机上传文件，文件名在 x-filename 头（URL 编码），body 为文件流
/// - GET  /files           -> 电脑共享文件列表
/// - GET  /download?id=    -> 手机下载电脑共享的文件
class TransferBackend {
  HttpServer? _server;
  String _token = '';
  List<SharedEntry> Function() _sharedProvider = () => const [];
  void Function() _onChanged = () {};
  final List<ChatMessage> _messages = [];

  bool get supported => true;
  bool get serverRunning => _server != null;

  int _lastPhoneSeenMs = 0;
  String _lastPhoneIp = '';

  /// 手机最近一次联系的时间（毫秒），0 表示还没连过。
  int get lastPhoneSeenMs => _lastPhoneSeenMs;
  String get lastPhoneIp => _lastPhoneIp;

  /// 手机是否在线：12 秒内有请求（手机每 4 秒轮询一次）。
  bool get phoneOnline =>
      _lastPhoneSeenMs > 0 &&
      DateTime.now().millisecondsSinceEpoch - _lastPhoneSeenMs < 9000;
  List<ChatMessage> get serverMessages => List.unmodifiable(_messages);

  /// 本机局域网 IPv4 地址。按网卡类型排序：真实 WiFi/以太网优先，
  /// 虚拟机/Docker/WSL 等虚拟网卡排最后（它们常冒充 192.168.* 误导配对）。
  Future<List<String>> localIps() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    int score(String name, String ip) {
      final n = name.toLowerCase();
      var v = 0;
      const virtualKeys = [
        'vmware', 'virtualbox', 'hyper-v', 'vethernet', 'docker', 'wsl',
        'tap', 'tun', 'loopback', 'bluetooth', 'virtual', 'host-only',
        'nat', 'zerotier', 'vpn',
      ];
      if (virtualKeys.any(n.contains)) v += 100;
      if (n.contains('wlan') || n.contains('wi-fi') || n.contains('wifi') ||
          n.contains('wireless') || n.contains('无线')) {
        v -= 20;
      }
      if (n.contains('ethernet') || n.contains('以太网') || n.contains('en0') ||
          n.contains('eth0')) {
        v -= 15;
      }
      if (n.contains('tailscale') || ip.startsWith('100.')) {
        // Tailscale 地址：异地互传用，排在局域网之后、虚拟网卡之前
        v += 3;
      } else if (ip.startsWith('192.168.')) {
        v += 0;
      } else if (ip.startsWith('10.')) {
        v += 5;
      } else if (ip.startsWith('172.')) {
        v += 10;
      } else {
        v += 20;
      }
      // .1 结尾多半是虚拟网卡的网关地址，降权
      if (ip.endsWith('.1')) v += 30;
      return v;
    }

    final entries = <(int, String)>[
      for (final i in interfaces)
        for (final a in i.addresses) (score(i.name, a.address), a.address),
    ];
    entries.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final e in entries) e.$2];
  }

  Future<void> startServer({
    required int port,
    required String token,
    required List<SharedEntry> Function() sharedProvider,
    required void Function() onChanged,
  }) async {
    await stopServer();
    _token = token;
    _sharedProvider = sharedProvider;
    _onChanged = onChanged;
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server = server;
    server.listen(_handle, onError: (_) {});
  }

  Future<void> stopServer() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  /// 电脑端发文字给手机（手机轮询 /messages 时能看到）。
  void addPhoneMessage(String text) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_messages.isNotEmpty &&
        _messages.last.from == 'phone' &&
        _messages.last.text == text &&
        now - _messages.last.timeMs < 3000) {
      return;
    }
    _messages.add(ChatMessage(from: 'phone', text: text, timeMs: now));
    _onChanged();
  }

  void addFileMessage(String from, String name, int size, String path,
      {String? fileId}) {
    _messages.add(ChatMessage(
      from: from,
      text: name,
      timeMs: DateTime.now().millisecondsSinceEpoch,
      kind: kindForFileName(name),
      fileName: name,
      fileSize: size,
      localPath: path,
      fileId: fileId,
    ));
    _onChanged();
  }

  void addServerMessage(String text) {
    // 防重复：2 秒内相同内容只记一次
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_messages.isNotEmpty &&
        _messages.last.from == 'computer' &&
        _messages.last.text == text &&
        now - _messages.last.timeMs < 2000) {
      return;
    }
    _messages.add(ChatMessage(
      from: 'computer',
      text: text,
      timeMs: DateTime.now().millisecondsSinceEpoch,
    ));
    _onChanged();
  }

  Future<Directory> _receivedDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}received');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<String> receivedDirPath() async => (await _receivedDir()).path;

  Future<List<ReceivedEntry>> listReceived() async {
    final dir = await _receivedDir();
    final entries = <ReceivedEntry>[];
    await for (final entity in dir.list()) {
      if (entity is File) {
        final stat = await entity.stat();
        entries.add(ReceivedEntry(
          name: entity.uri.pathSegments.last,
          size: stat.size,
          path: entity.path,
          modifiedMs: stat.modified.millisecondsSinceEpoch,
        ));
      }
    }
    entries.sort((a, b) => b.modifiedMs.compareTo(a.modifiedMs));
    return entries;
  }

  /// 把下载流保存到 received 文件夹，返回保存路径（重名自动加序号）。
  Future<List<int>?> readFileBytes(String path) async {
    try {
      final f = File(path);
      if (await f.exists() && await f.length() < 20 * 1024 * 1024) {
        return await f.readAsBytes();
      }
    } catch (_) {}
    return null;
  }

  Future<String> saveToReceived(
    String name,
    Stream<List<int>> stream, {
    String? dirPath,
  }) async {
    final dir = dirPath == null || dirPath.isEmpty
        ? await _receivedDir()
        : Directory(dirPath);
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = await _uniqueFile(dir, _sanitize(name));
    final sink = file.openWrite();
    try {
      await sink.addStream(stream);
    } finally {
      await sink.close();
    }
    return file.path;
  }

  String _sanitize(String name) {
    var base = name.replaceAll('\\', '/').split('/').last.trim();
    base = base.replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), '_');
    if (base.isEmpty || base == '.' || base == '..') base = '未命名文件';
    return base;
  }

  Future<File> _uniqueFile(Directory dir, String name) async {
    var candidate = File('${dir.path}${Platform.pathSeparator}$name');
    if (!await candidate.exists()) return candidate;
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    for (var i = 1;; i++) {
      candidate = File('${dir.path}${Platform.pathSeparator}$stem ($i)$ext');
      if (!await candidate.exists()) return candidate;
    }
  }

  bool _authorized(HttpRequest request) {
    final header = request.headers.value('x-token');
    final query = request.uri.queryParameters['token'];
    return header == _token || query == _token;
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set('Access-Control-Allow-Headers', 'x-token, x-filename, content-type');
    try {
      if (request.method == 'OPTIONS') {
        response.statusCode = HttpStatus.noContent;
        await response.close();
        return;
      }
      if (_authorized(request)) {
        final wasOnline = phoneOnline;
        _lastPhoneSeenMs = DateTime.now().millisecondsSinceEpoch;
        _lastPhoneIp = request.connectionInfo?.remoteAddress.address ?? '';
        if (!wasOnline) _onChanged();
      }
      if (!_authorized(request)) {
        await _json(response, HttpStatus.unauthorized, {'ok': false, 'error': '配对码不正确'});
        return;
      }
      switch ('${request.method} ${request.uri.path}') {
        case 'GET /ping':
          await _json(response, HttpStatus.ok, {
            'ok': true,
            'app': '文件互传',
            'host': Platform.localHostname,
          });
        case 'GET /messages':
          await _json(response, HttpStatus.ok, {
            'ok': true,
            'messages': [
              for (final m in _messages) m.toJson(includeLocalPath: false)
            ],
          });
        case 'POST /message':
          final body = await utf8.decoder.bind(request).join();
          final text = (jsonDecode(body) as Map<String, dynamic>)['text'] as String? ?? '';
          if (text.trim().isNotEmpty) {
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            final dup = _messages.isNotEmpty &&
                _messages.last.from == 'phone' &&
                _messages.last.text == text &&
                nowMs - _messages.last.timeMs < 2000;
            if (!dup) {
              _messages.add(ChatMessage(
                from: 'phone',
                text: text,
                timeMs: nowMs,
              ));
            }
            _onChanged();
          }
          await _json(response, HttpStatus.ok, {'ok': true});
        case 'POST /upload':
          await _handleUpload(request);
        case 'GET /files':
          await _json(response, HttpStatus.ok, {
            'ok': true,
            'files': [for (final f in _sharedProvider()) f.toJson()],
          });
        case 'GET /download':
          await _handleDownload(request);
        default:
          await _json(response, HttpStatus.notFound, {'ok': false, 'error': '未知接口'});
      }
    } catch (e) {
      try {
        await _json(response, HttpStatus.internalServerError, {'ok': false, 'error': '$e'});
      } catch (_) {}
    }
  }

  Future<void> _handleUpload(HttpRequest request) async {
    final encoded = request.headers.value('x-filename') ?? '未命名文件';
    final name = _sanitize(Uri.decodeComponent(encoded));
    final dir = await _receivedDir();
    final file = await _uniqueFile(dir, name);
    final sink = file.openWrite();
    var size = 0;
    try {
      await for (final chunk in request) {
        size += chunk.length;
        sink.add(chunk);
      }
    } finally {
      await sink.close();
    }
    addFileMessage('phone', file.uri.pathSegments.last, size, file.path);
    await _json(request.response, HttpStatus.ok, {
      'ok': true,
      'name': file.uri.pathSegments.last,
      'size': size,
    });
  }

  Future<void> _handleDownload(HttpRequest request) async {
    final id = request.uri.queryParameters['id'];
    SharedEntry? entry;
    for (final f in _sharedProvider()) {
      if (f.id == id) entry = f;
    }
    final response = request.response;
    if (entry == null) {
      await _json(response, HttpStatus.notFound, {'ok': false, 'error': '文件不存在'});
      return;
    }
    final file = File(entry.path);
    if (!await file.exists()) {
      await _json(response, HttpStatus.notFound, {'ok': false, 'error': '文件已被移动或删除'});
      return;
    }
    response.headers.contentType = ContentType.binary;
    response.headers.set(
      'Content-Disposition',
      "attachment; filename*=UTF-8''${Uri.encodeComponent(entry.name)}",
    );
    response.contentLength = await file.length();
    await response.addStream(file.openRead());
    await response.close();
  }

  Future<void> _json(HttpResponse response, int status, Map<String, Object?> data) async {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(data));
    await response.close();
  }

  Stream<List<int>> readFileStream(String path) => File(path).openRead();
}
