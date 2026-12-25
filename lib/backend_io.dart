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
  List<ChatMessage> get serverMessages => List.unmodifiable(_messages);

  /// 本机局域网 IPv4 地址，192.168.* 排前面。
  Future<List<String>> localIps() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final ips = <String>[
      for (final i in interfaces)
        for (final a in i.addresses) a.address,
    ];
    ips.sort((a, b) {
      int rank(String ip) => ip.startsWith('192.168.')
          ? 0
          : ip.startsWith('10.')
              ? 1
              : ip.startsWith('172.')
                  ? 2
                  : 3;
      return rank(a).compareTo(rank(b));
    });
    return ips;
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
  void addServerMessage(String text) {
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
  Future<String> saveToReceived(String name, Stream<List<int>> stream) async {
    final dir = await _receivedDir();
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
            'messages': [for (final m in _messages) m.toJson()],
          });
        case 'POST /message':
          final body = await utf8.decoder.bind(request).join();
          final text = (jsonDecode(body) as Map<String, dynamic>)['text'] as String? ?? '';
          if (text.trim().isNotEmpty) {
            _messages.add(ChatMessage(
              from: 'phone',
              text: text,
              timeMs: DateTime.now().millisecondsSinceEpoch,
            ));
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
    _onChanged();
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
}
