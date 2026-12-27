import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import 'backend_stub.dart' if (dart.library.io) 'backend_io.dart';
import 'relay_stub.dart' if (dart.library.io) 'relay_io.dart';
import 'models.dart';

const int kServerPort = 8765;


OverlayEntry? _topTipEntry;
Timer? _topTipTimer;

void showTopTip(BuildContext context, String msg) {
  _topTipTimer?.cancel();
  _topTipEntry?.remove();
  final overlay = Overlay.of(context);
  _topTipEntry = OverlayEntry(
    builder: (_) => Center(
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(msg,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey, fontSize: 16)),
        ),
      ),
    ),
  );
  overlay.insert(_topTipEntry!);
  _topTipTimer = Timer(const Duration(seconds: 3), () {
    _topTipEntry?.remove();
    _topTipEntry = null;
  });
}

void main() {
  runApp(const FileTransferApp());
}

class FileTransferApp extends StatelessWidget {
  const FileTransferApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '文件互传',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2563EB)),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF4F6FB),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.blueGrey.shade100),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      home: const HomePage(),
    );
  }
}

/// 启动页：切换电脑模式 / 手机模式（选择会被记住）。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TransferBackend _backend = TransferBackend();
  int _mode = 0; // 0 电脑模式，1 手机模式

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      final saved = prefs.getInt('mode');
      if (saved != null && mounted) setState(() => _mode = saved);
    });
    // 启动时静默检查更新，有新版才弹窗。
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) _checkUpdate(silent: true);
    });
  }

  Future<void> _checkUpdate({bool silent = false}) async {
    try {
      final info = await PackageInfo.fromPlatform();
      final currentBuild = int.tryParse(info.buildNumber) ?? 0;
      final resp = await http
          .get(Uri.parse(
              'https://api.github.com/repos/zhuhengdainzi/flutter-test-app/releases/latest'))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) throw Exception('检查失败 ${resp.statusCode}');
      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      final tag = json['tag_name'] as String? ?? '';
      final latestBuild =
          int.tryParse(tag.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      final assets = [
        for (final a in (json['assets'] as List? ?? []))
          a as Map<String, dynamic>,
      ];
      String? assetUrl(String suffix) {
        for (final a in assets) {
          final name = a['name'] as String? ?? '';
          if (name.endsWith(suffix)) {
            return a['browser_download_url'] as String?;
          }
        }
        return null;
      }

      final url = switch (defaultTargetPlatform) {
        TargetPlatform.android => assetUrl('.apk'),
        TargetPlatform.iOS => assetUrl('.ipa'),
        TargetPlatform.windows => assetUrl('.zip'),
        _ => json['html_url'] as String?,
      };
      if (!mounted) return;
      if (latestBuild <= currentBuild) {
        if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content:
                    Text('已是最新版（${info.version}+$currentBuild）')),
          );
        }
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('发现新版本'),
          content: Text(
              '当前版本 ${info.version}+$currentBuild\n最新版本 build-$latestBuild\n\n'
              '${defaultTargetPlatform == TargetPlatform.iOS ? '苹果版下载后需用电脑签名安装（SideStore）。' : '点下载后安装新版即可，数据不会丢。'}'),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('以后再说')),
            FilledButton(
              onPressed: url == null
                  ? null
                  : () async {
                      Navigator.of(ctx).pop();
                      await launchUrl(Uri.parse(url),
                          mode: LaunchMode.externalApplication);
                    },
              child: const Text('下载更新'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('检查更新失败：$e')),
        );
      }
    }
  }

  void _setMode(int mode) {
    setState(() => _mode = mode);
    SharedPreferences.getInstance().then((prefs) => prefs.setInt('mode', mode));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('文件互传',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        iconTheme: const IconThemeData(color: Colors.white),
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF2563EB), Color(0xFF0891B2)],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.system_update),
            tooltip: '检查更新',
            onPressed: () => _checkUpdate(),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, icon: Icon(Icons.computer), label: Text('电脑模式')),
                ButtonSegment(value: 1, icon: Icon(Icons.phone_android), label: Text('手机模式')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => _setMode(s.first),
            ),
          ),
          Expanded(
            child: _mode == 0
                ? ComputerPage(backend: _backend)
                : PhonePage(backend: _backend),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 电脑模式
// ---------------------------------------------------------------------------

class ComputerPage extends StatefulWidget {
  const ComputerPage({super.key, required this.backend});

  final TransferBackend backend;

  @override
  State<ComputerPage> createState() => _ComputerPageState();
}

class _ComputerPageState extends State<ComputerPage> {
  final List<SharedEntry> _shared = [];
  final TextEditingController _replyController = TextEditingController();
  List<String> _ips = [];
  String? _selectedIp;
  List<ReceivedEntry> _received = [];
  String _token = _newToken();
  String _receivedDir = '';
  bool _busy = false;
  int _shareSeq = 0;
  Timer? _statusTimer;
  bool _wasPhoneOnline = false;
  int _tick = 0;
  RelaySession? _relay;
  String _relayRoom = '';
  String _relayKey = '';

  static String _newToken() =>
      (100000 + Random.secure().nextInt(900000)).toString();

  bool get _running => widget.backend.serverRunning;

  @override
  void initState() {
    super.initState();
    _refreshLocal();
    _loadRelayIdentity();
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_running) return;
      // 每 10 秒刷新一次本机地址（Tailscale 后打开也能及时出现）
      if (++_tick % 10 == 0) _refreshLocal();
      final online = widget.backend.phoneOnline;
      if (online != _wasPhoneOnline) {
        _wasPhoneOnline = online;
        _snack(online
            ? '手机已连接（${widget.backend.lastPhoneIp}）'
            : '手机已掉线，等待重新连接…');
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _replyController.dispose();
    super.dispose();
  }

  Future<void> _loadRelayIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    var room = prefs.getString('relay_room');
    var key = prefs.getString('relay_key');
    if (room == null || key == null) {
      final rand = Random.secure();
      String hex(int n) => [
            for (var i = 0; i < n; i++)
              rand.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ].join();
      room = hex(16);
      key = hex(32);
      await prefs.setString('relay_room', room);
      await prefs.setString('relay_key', key);
    }
    if (mounted) {
      setState(() {
        _relayRoom = room!;
        _relayKey = key!;
      });
    }
  }

  Future<void> _connectRelay() async {
    if (_relay != null) return;
    if (_relayRoom.isEmpty) await _loadRelayIdentity();
    try {
      final session = await RelaySession.connect(
        room: _relayRoom,
        key: _relayKey,
        role: 'computer',
      );
      session.onText = (text, timeMs) {
        widget.backend.addPhoneMessage(text);
        if (mounted) {
          setState(() {});
          _snack('收到手机消息（异地）');
        }
      };
      session.onPresence = (online) {
        if (mounted) {
          _snack(online ? '手机已通过异地连接' : '手机异地连接已断开');
          setState(() {});
        }
      };
      session.onIncomingFile = (name, data, size) async {
        final path = await widget.backend.saveToReceived(name, data);
        widget.backend.addFileMessage('phone', name, size, path);
        await _refreshLocal();
        if (mounted) _snack('收到文件（异地）：$name');
        return path;
      };
      session.sharedFilesProvider =
          () => [for (final f in _shared) f.toJson()];
      session.messagesProvider =
          () => [
            for (final m in widget.backend.serverMessages)
              m.toJson(includeLocalPath: false)
          ];
      session.onDownloadRequest = (fileId) async {
        for (final f in _shared) {
          if (f.id == fileId) {
            await session.sendFileStream(
              f.name,
              widget.backend.readFileStream(f.path),
              f.size,
              (_) {},
            );
            break;
          }
        }
      };
      session.onDisconnected = () {
        _relay = null;
        // 服务还开着就自动重连中转
        if (_running) {
          Future<void>.delayed(const Duration(seconds: 5), () {
            if (_running && _relay == null) _connectRelay();
          });
        }
      };
      _relay = session;
    } catch (_) {
      // 中转连不上不影响局域网，稍后重试
      Future<void>.delayed(const Duration(seconds: 10), () {
        if (_running && _relay == null) _connectRelay();
      });
    }
  }

  Future<void> _refreshLocal() async {
    if (!widget.backend.supported) return;
    final ips = await widget.backend.localIps();
    final received = await widget.backend.listReceived();
    final dir = await widget.backend.receivedDirPath();
    if (mounted) {
      setState(() {
        _ips = ips;
        _received = received;
        _receivedDir = dir;
      });
    }
  }

  Future<void> _toggleServer() async {
    setState(() => _busy = true);
    try {
      if (_running) {
        await _relay?.close();
        _relay = null;
        await widget.backend.stopServer();
      } else {
        await widget.backend.startServer(
          port: kServerPort,
          token: _token,
          sharedProvider: () => List.of(_shared),
          onChanged: () {
            if (mounted) {
              setState(() {});
              _refreshLocal();
            }
          },
        );
        await _refreshLocal();
        _connectRelay();
      }
    } catch (e) {
      _snack('启动失败：$e（端口 $kServerPort 可能被占用）');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickShared() async {
    final files = await FilePicker.pickFiles();
    for (final f in files) {
      final path = f.path;
      if (path == null) continue;
      final size = f.lengthSync() ?? await f.length() ?? 0;
      final id = 's${_shareSeq++}';
      _shared.add(SharedEntry(id: id, name: f.name, size: size, path: path));
      // 同时在聊天里发一个文件气泡，手机在对话里就能看到、点开下载，
      // 不用去翻消息最下面的共享列表。
      widget.backend
          .addFileMessage('computer', f.name, size, path, fileId: id);
    }
    if (mounted) setState(() {});
  }

  void _sendReply() {
    final text = _replyController.text.trim();
    if (text.isEmpty) return;
    widget.backend.addServerMessage(text);
    if (_relay?.peerOnline == true) _relay!.sendText(text);
    _replyController.clear();
    setState(() {});
  }

  void _snack(String msg) {
    if (mounted) showTopTip(context, msg);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.backend.supported) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            '网页版不能开启电脑模式。\n请在 Windows 电脑上打开「文件互传」App 的电脑模式，\n或在手机上切换到手机模式连接电脑。',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final ip = (_selectedIp != null && _ips.contains(_selectedIp))
        ? _selectedIp
        : (_ips.isEmpty ? null : _ips.first);
    return Column(
      children: [
        Container(
          color: const Color(0xFFF7F7F7),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(
                widget.backend.phoneOnline
                    ? Icons.phone_iphone
                    : Icons.phone_disabled,
                color: widget.backend.phoneOnline ? Colors.green : Colors.orange,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  !_running
                      ? '服务未开启'
                      : widget.backend.phoneOnline
                          ? '手机在线（${widget.backend.lastPhoneIp}）'
                          : '等待手机连接… 配对码 $_token',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              if (_running && ip != null)
                IconButton(
                  icon: const Icon(Icons.qr_code_2),
                  tooltip: '扫码配对',
                  onPressed: () => _showQr(ip),
                ),
              FilledButton(
                onPressed: _busy ? null : _toggleServer,
                child: Text(_running ? '关闭' : '开启服务'),
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            color: const Color(0xFFEDEDED),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (!_running)
                  const Padding(
                    padding: EdgeInsets.only(top: 60),
                    child: Center(
                      child: Text('点右上角「开启服务」，手机扫码就能连',
                          style: TextStyle(color: Colors.grey)),
                    ),
                  ),
                _MessageList(
                    messages: widget.backend.serverMessages,
                    selfFrom: 'computer'),
              ],
            ),
          ),
        ),
        Container(
          color: const Color(0xFFF7F7F7),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.folder_open),
                    tooltip: '选择要发给手机的文件',
                    onPressed: _pickShared,
                  ),
                  IconButton(
                    icon: const Icon(Icons.photo_library_outlined),
                    tooltip: '共享图片给手机',
                    onPressed: _pickShared,
                  ),
                  IconButton(
                    icon: const Icon(Icons.download_done),
                    tooltip: '收到的文件',
                    onPressed: _showReceived,
                  ),
                  if (_shared.isNotEmpty)
                    Text('已共享 ${_shared.length} 个文件',
                        style: const TextStyle(color: Colors.grey, fontSize: 12)),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _replyController,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: '发消息给手机',
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(8)),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      onSubmitted: (_) => _sendReply(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _sendReply,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF07C160),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('发送'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _showQr(String ip) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('手机扫码配对'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(
              data: Pairing(
                host: ip,
                hosts: _ips
                    .where((a) =>
                        a.startsWith('192.168.') ||
                        a.startsWith('100.') ||
                        a.startsWith('10.'))
                    .take(4)
                    .toList(),
                port: kServerPort,
                token: _token,
                relayRoom: _relayRoom,
                relayKey: _relayKey,
              ).toQrData(),
              size: 240,
            ),
            const SizedBox(height: 8),
            Text('地址 $ip:$kServerPort · 配对码 $_token'),
            const Text('异地互传已开启，不在同一 WiFi 也能连',
                style: TextStyle(color: Colors.grey, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              setState(() => _token = _newToken());
              await widget.backend.stopServer();
              await _toggleServer();
            },
            child: const Text('刷新配对码'),
          ),
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  void _showReceived() {
    _refreshLocal();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('收到的文件'),
        content: SizedBox(
          width: 420,
          child: _received.isEmpty
              ? const Text('暂无。手机发来的文件会出现在这里。')
              : ListView(
                  shrinkWrap: true,
                  children: [
                    if (_receivedDir.isNotEmpty)
                      Text('保存位置：$_receivedDir',
                          style: const TextStyle(
                              color: Colors.grey, fontSize: 12)),
                    for (final f in _received)
                      ListTile(
                        leading: const Icon(Icons.download_done),
                        title: Text(f.name),
                        subtitle: Text(
                            '${formatBytes(f.size)} · ${formatTime(f.modifiedMs)}'),
                      ),
                  ],
                ),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 手机模式
// ---------------------------------------------------------------------------

class PhoneClient {
  PhoneClient(this.pairing);

  final Pairing pairing;

  Map<String, String> get _headers => {'x-token': pairing.token};

  Future<String> ping() async {
    final resp = await http
        .get(pairing.uri('/ping'), headers: _headers)
        .timeout(const Duration(seconds: 3));
    if (resp.statusCode != 200) {
      throw Exception('连接失败（${resp.statusCode}），配对码可能不正确');
    }
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    return json['host'] as String? ?? pairing.host;
  }

  Future<List<ChatMessage>> fetchMessages() async {
    final resp = await http.get(pairing.uri('/messages'), headers: _headers);
    if (resp.statusCode != 200) throw Exception('读取消息失败 ${resp.statusCode}');
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    return [
      for (final m in json['messages'] as List)
        ChatMessage.fromJson(m as Map<String, dynamic>),
    ];
  }

  Future<void> sendMessage(String text) async {
    final resp = await http.post(
      pairing.uri('/message'),
      headers: {..._headers, 'content-type': 'application/json'},
      body: jsonEncode({'text': text}),
    );
    if (resp.statusCode != 200) throw Exception('发送失败 ${resp.statusCode}');
  }

  Future<List<RemoteFile>> fetchFiles() async {
    final resp = await http.get(pairing.uri('/files'), headers: _headers);
    if (resp.statusCode != 200) throw Exception('读取文件列表失败 ${resp.statusCode}');
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    return [
      for (final f in json['files'] as List)
        RemoteFile.fromJson(f as Map<String, dynamic>),
    ];
  }

  Future<void> upload(PlatformFile file, void Function(double) onProgress) async {
    final total = file.lengthSync() ?? await file.length() ?? 0;
    await uploadStream(file.name, file.readAsByteStream(), total, onProgress);
  }

  Future<void> uploadStream(
    String name,
    Stream<List<int>> stream,
    int total,
    void Function(double) onProgress,
  ) async {
    final request = http.StreamedRequest('POST', pairing.uri('/upload'));
    request.headers.addAll({
      ..._headers,
      'x-filename': Uri.encodeComponent(name),
      'content-type': 'application/octet-stream',
    });
    if (total > 0) request.contentLength = total;
    var sent = 0;
    final counting = stream.map((chunk) {
      sent += chunk.length;
      if (total > 0) onProgress(sent / total);
      return chunk;
    });
    final responseFuture = request.send();
    await request.sink.addStream(counting);
    await request.sink.close();
    final resp = await responseFuture;
    final body = await resp.stream.bytesToString();
    if (resp.statusCode != 200) throw Exception('上传失败 ${resp.statusCode}：$body');
  }

  Future<String> download(
    RemoteFile file,
    TransferBackend backend,
    void Function(double) onProgress, {
    String? dirPath,
  }) async {
    final request = http.Request('GET', pairing.uri('/download', {'id': file.id}));
    request.headers.addAll(_headers);
    final resp = await http.Client().send(request);
    if (resp.statusCode != 200) {
      throw Exception('下载失败 ${resp.statusCode}');
    }
    var received = 0;
    final counting = resp.stream.map((chunk) {
      received += chunk.length;
      if (file.size > 0) onProgress(received / file.size);
      return chunk;
    });
    return backend.saveToReceived(file.name, counting, dirPath: dirPath);
  }
}

class PhonePage extends StatefulWidget {
  const PhonePage({super.key, required this.backend});

  final TransferBackend backend;

  @override
  State<PhonePage> createState() => _PhonePageState();
}

class _PhonePageState extends State<PhonePage> {
  final TextEditingController _hostController = TextEditingController();
  final TextEditingController _portController =
      TextEditingController(text: '$kServerPort');
  final TextEditingController _tokenController = TextEditingController();
  final TextEditingController _messageController = TextEditingController();

  Pairing? _pairing;
  String _computerName = '';
  List<ChatMessage> _messages = [];
  List<ChatMessage> _localBubbles = [];
  List<ChatMessage> get _allMessages {
    final locals = _localBubbles.where((l) => !_messages.any((m) =>
        m.from == 'phone' &&
        m.kind == l.kind &&
        (m.fileName ?? m.text) == (l.fileName ?? l.text) &&
        (m.timeMs - l.timeMs).abs() < 120000));
    final server = _messages.where((m) => !locals.any((l) =>
        l.timeMs == m.timeMs &&
        (l.fileName ?? l.text) == (m.fileName ?? m.text)));
    final merged = [...server, ...locals]
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return merged;
  }
  List<RemoteFile> _files = [];
  Timer? _pollTimer;
  bool _online = true;
  int _failCount = 0;
  String? _saveDir;
  RelaySession? _relay;
  bool _viaRelay = false;
  List<Map<String, dynamic>> _devices = [];
  bool _showPanel = false;
  bool _inChat = false;
  final Map<int, double> _bubbleProgress = {};
  bool _busy = false;
  double? _progress;
  String _progressLabel = '';

  PhoneClient? get _client => _pairing == null ? null : PhoneClient(_pairing!);

  bool get _canScan =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _restorePairing();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _hostController.dispose();
    _portController.dispose();
    _tokenController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _loadDevices() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('devices');
    if (raw != null && mounted) {
      setState(() => _devices = [
            for (final d in jsonDecode(raw) as List)
              d as Map<String, dynamic>,
          ]);
    }
  }

  Future<void> _saveDevice(Pairing pairing, String name) async {
    final prefs = await SharedPreferences.getInstance();
    final key = pairing.relayRoom ?? pairing.host;
    final existing = _devices.where((d) => d['key'] == key).toList();
    final deviceName =
        existing.isNotEmpty ? existing.first['name'] as String : name;
    _devices = [
      {
        'key': key,
        'name': deviceName,
        'host': pairing.host,
        'hosts': pairing.hosts,
        'port': pairing.port,
        'token': pairing.token,
        'relayRoom': pairing.relayRoom,
        'relayKey': pairing.relayKey,
      },
      ..._devices.where((d) => d['key'] != key),
    ];
    await prefs.setString('devices', jsonEncode(_devices));
    if (mounted) setState(() {});
  }

  Future<void> _renameDevice(Map<String, dynamic> device) async {
    final controller = TextEditingController(text: device['name'] as String);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('设备重命名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '例如：家里电脑'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    device['name'] = name;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('devices', jsonEncode(_devices));
    if (mounted) {
      setState(() {
        if (_pairing != null) _computerName = name;
      });
    }
  }

  Pairing _pairingOf(Map<String, dynamic> d) => Pairing(
        host: d['host'] as String,
        hosts: [for (final h in (d['hosts'] as List? ?? [])) '$h'],
        port: (d['port'] as num).toInt(),
        token: d['token'] as String,
        relayRoom: d['relayRoom'] as String?,
        relayKey: d['relayKey'] as String?,
      );

  Future<void> _restorePairing() async {
    await _loadDevices();
    final prefs = await SharedPreferences.getInstance();
    if (mounted) setState(() => _saveDir = prefs.getString('save_dir'));
    final host = prefs.getString('pair_host');
    final port = prefs.getInt('pair_port');
    final token = prefs.getString('pair_token');
    final hostsJson = prefs.getString('pair_hosts');
    final relayRoom = prefs.getString('pair_relay_room');
    final relayKey = prefs.getString('pair_relay_key');
    if (host != null && port != null && token != null) {
      _hostController.text = host;
      _portController.text = '$port';
      _tokenController.text = token;
      await _connect(
        Pairing(
          host: host,
          port: port,
          token: token,
          hosts: hostsJson == null
              ? null
              : [for (final h in jsonDecode(hostsJson) as List) '$h'],
          relayRoom: relayRoom,
          relayKey: relayKey,
        ),
        quiet: true,
      );
    }
  }

  Future<void> _connect(Pairing pairingIn, {bool quiet = false}) async {
    var pairing = pairingIn;
    // 切换电脑：先断开旧连接、清空旧聊天，避免串话
    _pollTimer?.cancel();
    _relay?.close();
    _relay = null;
    _viaRelay = false;
    setState(() {
      _busy = true;
      _messages = [];
      _localBubbles = [];
      _files = [];
      _bubbleProgress.clear();
    });
    try {
      // 依次试每个地址（局域网优先，Tailscale 异地兜底）
      Pairing? connected;
      String? name;
      Object? lastError;
      for (final h in pairing.hosts) {
        try {
          name = await PhoneClient(pairing.withHost(h)).ping();
          connected = pairing.withHost(h);
          break;
        } catch (e) {
          lastError = e;
        }
      }
      if (connected == null &&
          pairing.relayRoom != null &&
          pairing.relayKey != null) {
        // 局域网连不上，走异地中转
        final session = await RelaySession.connect(
          room: pairing.relayRoom!,
          key: pairing.relayKey!,
          role: 'phone',
        );
        // 等电脑在线确认（最多 4 秒）
        for (var i = 0; i < 20 && !session.peerOnline; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        if (!session.peerOnline) {
          await session.close();
          throw Exception('电脑不在线：请确认电脑端软件已开启服务');
        }
        _setupPhoneRelay(session);
        _relay = session;
        _viaRelay = true;
        connected = pairing;
        name = '电脑（异地）';
      }
      if (connected == null) throw lastError ?? Exception('连接失败');
      pairing = connected;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pair_host', pairing.host);
      await prefs.setString('pair_hosts', jsonEncode(pairing.hosts));
      await prefs.setInt('pair_port', pairing.port);
      await prefs.setString('pair_token', pairing.token);
      if (pairing.relayRoom != null) {
        await prefs.setString('pair_relay_room', pairing.relayRoom!);
        await prefs.setString('pair_relay_key', pairing.relayKey!);
      }
      if (!mounted) return;
      setState(() {
        _pairing = pairing;
        _computerName = name ?? '电脑';
        _inChat = true;
      });
      _startPolling();
      await _refresh();
      await _saveDevice(pairing, name ?? '电脑');
      await _loadLocalBubbles();
      if (!quiet) _snack('已连接电脑 $name');
    } catch (e) {
      if (!quiet) _snack('连接失败：$e\n请确认电脑已开启服务、手机和电脑同一 WiFi');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setupPhoneRelay(RelaySession session) {
    session.onText = (text, timeMs) {
      if (!mounted) return;
      final dup = _messages.isNotEmpty &&
          _messages.last.from == 'computer' &&
          _messages.last.text == text &&
          (timeMs - _messages.last.timeMs).abs() < 3000;
      if (dup) return;
      setState(() => _messages = [
            ..._messages,
            ChatMessage(from: 'computer', text: text, timeMs: timeMs),
          ]);
    };
    session.onPresence = (online) {
      if (mounted) {
        setState(() => _online = online);
        if (!online) _snack('电脑已掉线');
      }
    };
    session.onIncomingFile = (name, data, size) =>
        widget.backend.saveToReceived(name, data, dirPath: _saveDir);
    session.onDisconnected = () {
      if (mounted && _viaRelay) {
        setState(() => _online = false);
        _snack('异地连接已断开，正在自动重连…');
        _reconnectRelay();
      }
    };
  }

  Future<void> _reconnectRelay() async {
    final pairing = _pairing;
    if (pairing?.relayRoom == null) return;
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!mounted || !_viaRelay) return;
      try {
        final session = await RelaySession.connect(
          room: pairing!.relayRoom!,
          key: pairing.relayKey!,
          role: 'phone',
        );
        _setupPhoneRelay(session);
        final old = _relay;
        _relay = session;
        old?.close();
        if (mounted) {
          setState(() => _online = session.peerOnline);
          _snack('异地连接已恢复');
          await _refresh();
        }
        return;
      } catch (_) {}
    }
  }

  Future<void> _deleteDevice(Map<String, dynamic> device) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除电脑「${device['name']}」？'),
        content: const Text('删除后需要重新扫码配对才能再连接。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    if (_pairing != null && device['name'] == _computerName) _disconnect();
    setState(() => _devices.remove(device));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('devices', jsonEncode(_devices));
    _snack('已删除该电脑');
  }

  void _disconnect() {
    _pollTimer?.cancel();
    _relay?.close();
    _relay = null;
    _viaRelay = false;
    setState(() {
      _pairing = null;
      _inChat = false;
      _messages = [];
      _files = [];
    });
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) => _refresh());
  }

  Future<void> _refresh({bool manual = false}) async {
    final client = _client;
    if (client == null) return;
    try {
      final List<ChatMessage> messages;
      final List<RemoteFile> files;
      if (_viaRelay && _relay != null) {
        messages = await _relay!.requestMessages();
        files = await _relay!.requestFiles();
      } else {
        messages = await client.fetchMessages();
        files = await client.fetchFiles();
      }
      if (mounted) {
        final wasOffline = !_online;
        setState(() {
          _messages = messages;
          _files = files;
          _online = true;
          _failCount = 0;
        });
        if (wasOffline) _snack('已重新连接电脑');
      }
    } catch (e) {
      _failCount++;
      if (_failCount >= 2 && _online) {
        if (mounted) setState(() => _online = false);
        _snack('与电脑的连接已断开，正在自动重连…');
      }
      if (manual) _snack('刷新失败，连接可能已断开：$e');
    }
  }

  Future<void> _scan() async {
    final pairing = await Navigator.of(context).push<Pairing>(
      MaterialPageRoute(builder: (_) => const ScanPage()),
    );
    if (pairing != null) {
      _hostController.text = pairing.host;
      _portController.text = '${pairing.port}';
      _tokenController.text = pairing.token;
      await _connect(pairing);
    }
  }

  /// 发送前检查连接：先 ping，失败自动重连两次，
  /// 仍连不上则抛错并更新掉线状态。
  Future<PhoneClient> _ensureConnected() async {
    final client = _client;
    if (client == null) throw Exception('还没连接电脑');
    if (_viaRelay) {
      if (_relay?.peerOnline == true) return client;
      await _reconnectRelay();
      if (_relay?.peerOnline == true) return client;
      throw Exception('电脑不在线：请确认电脑端软件已开启服务');
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await client.ping();
        if (!_online && mounted) {
          setState(() {
            _online = true;
            _failCount = 0;
          });
          _snack('已重新连接电脑');
        }
        return client;
      } catch (_) {
        if (attempt < 2) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    }
    // 当前地址不通时，试其他地址（局域网 <-> Tailscale 自动切换）
    final pairing = _pairing;
    if (pairing != null) {
      for (final h in pairing.hosts) {
        if (h == pairing.host) continue;
        try {
          await PhoneClient(pairing.withHost(h)).ping();
          if (mounted) {
            setState(() {
              _pairing = pairing.withHost(h);
              _online = true;
              _failCount = 0;
            });
            _snack(h.startsWith('100.')
                ? '已通过 Tailscale 异地连接电脑'
                : '已重新连接电脑');
          }
          return PhoneClient(pairing.withHost(h));
        } catch (_) {}
      }
    }
    if (mounted) setState(() => _online = false);
    throw Exception('连不上电脑，已自动重连 2 次仍失败。'
        '请确认电脑端服务开着、手机和电脑同一 WiFi、VPN 已关');
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _client == null) return;
    try {
      final client = await _ensureConnected();
      if (_viaRelay && _relay != null) {
        await _relay!.sendText(text);
        if (mounted) {
          setState(() => _messages = [
                ..._messages,
                ChatMessage(
                  from: 'phone',
                  text: text,
                  timeMs: DateTime.now().millisecondsSinceEpoch,
                ),
              ]);
        }
      } else {
        await client.sendMessage(text);
      }
      _messageController.clear();
      await _refresh();
    } catch (e) {
      _snack('发送失败：$e');
    }
  }

  Future<void> _upload() async {
    if (_client == null) return;
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    final PhoneClient client;
    try {
      client = await _ensureConnected();
    } catch (e) {
      _snack('$e');
      return;
    }
    final file = files.first;
    try {
      final total = file.lengthSync() ?? await file.length() ?? 0;
      await _sendWithBubble(
        ChatMessage(
          from: 'phone',
          text: file.name,
          timeMs: DateTime.now().millisecondsSinceEpoch,
          kind: kindForFileName(file.name),
          fileName: file.name,
          fileSize: total,
        ),
        (onP) => _viaRelay && _relay != null
            ? _relay!.sendFileStream(
                file.name, file.readAsByteStream(), total, onP)
            : client.upload(file, onP),
      );
      _snack('上传完成：${file.name}');
    } catch (e) {
      _snack('上传失败：$e');
    }
  }

  Future<void> _uploadPhotos() async {
    if (_client == null) return;
    final photos = await ImagePicker().pickMultiImage();
    if (photos.isEmpty) return;
    final PhoneClient client;
    try {
      client = await _ensureConnected();
    } catch (e) {
      _snack('$e');
      return;
    }
    var done = 0;
    try {
      for (final photo in photos) {
        final total = await photo.length();
        await _sendWithBubble(
          ChatMessage(
            from: 'phone',
            text: photo.name,
            timeMs: DateTime.now().millisecondsSinceEpoch,
            kind: 'image',
            fileName: photo.name,
            fileSize: total,
            imageBytes: await photo.readAsBytes(),
          ),
          (onP) => _viaRelay && _relay != null
              ? _relay!.sendFileStream(photo.name, photo.openRead(), total, onP)
              : client.uploadStream(photo.name, photo.openRead(), total, onP),
        );
        done++;
      }
      _snack('照片上传完成，共 $done 张（在电脑 received 文件夹）');
    } catch (e) {
      _snack('照片上传失败（已传 $done/${photos.length}）：$e');
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<void> _sendWithBubble(
    ChatMessage bubble,
    Future<void> Function(void Function(double)) send,
  ) async {
    _addLocalBubble(bubble);
    setState(() {
      _bubbleProgress[bubble.timeMs] = 0;
      _progress = 0;
      _progressLabel = '正在发送 ${bubble.fileName ?? bubble.text}';
    });
    try {
      await send((p) {
        if (mounted) {
          setState(() {
            _bubbleProgress[bubble.timeMs] = p;
            _progress = p;
          });
        }
      });
    } finally {
      if (mounted) {
        setState(() {
          _bubbleProgress.remove(bubble.timeMs);
          _progress = null;
        });
      }
    }
  }

  void _addLocalBubble(ChatMessage m) {
    if (mounted) setState(() => _localBubbles = [..._localBubbles, m]);
    _saveLocalBubbles();
  }

  String get _bubbleKey =>
      'bubbles_${_pairing?.relayRoom ?? _pairing?.host ?? 'none'}';

  Future<void> _saveLocalBubbles() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _bubbleKey, jsonEncode([for (final m in _localBubbles) m.toJson()]));
  }

  Future<void> _loadLocalBubbles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_bubbleKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      if (mounted) {
        setState(() => _localBubbles = [
              for (final e in list)
                ChatMessage.fromJson(e as Map<String, dynamic>)
            ]);
      }
    } catch (_) {}
  }

  Future<void> _takePhoto() async {
    if (_client == null) return;
    final photo = await ImagePicker().pickImage(source: ImageSource.camera);
    if (photo == null) return;
    final PhoneClient client;
    try {
      client = await _ensureConnected();
    } catch (e) {
      _snack('$e');
      return;
    }
    try {
      final total = await photo.length();
      await _sendWithBubble(
        ChatMessage(
          from: 'phone',
          text: photo.name,
          timeMs: DateTime.now().millisecondsSinceEpoch,
          kind: 'image',
          fileName: photo.name,
          fileSize: total,
          imageBytes: await photo.readAsBytes(),
        ),
        (onP) => _viaRelay && _relay != null
            ? _relay!.sendFileStream(photo.name, photo.openRead(), total, onP)
            : client.uploadStream(photo.name, photo.openRead(), total, onP),
      );
      _snack('照片已发送到电脑');
    } catch (e) {
      _snack('照片发送失败：$e');
    }
  }

  Future<void> _sendVideo() async {
    if (_client == null) return;
    final video = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (video == null) return;
    await _sendPickedFile(video.name, video.openRead(), await video.length(),
        kind: 'video', localPath: video.path);
  }

  Future<void> _sendMusic() async {
    if (_client == null) return;
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp3', 'm4a', 'wav', 'flac', 'aac', 'ogg'],
    );
    if (files.isEmpty) return;
    final f = files.first;
    await _sendPickedFile(
        f.name, f.readAsByteStream(), f.lengthSync() ?? await f.length() ?? 0,
        kind: 'file');
  }

  Future<void> _sendPickedFile(
    String name,
    Stream<List<int>> stream,
    int total, {
    required String kind,
    String? localPath,
  }) async {
    final PhoneClient client;
    try {
      client = await _ensureConnected();
    } catch (e) {
      _snack('$e');
      return;
    }
    setState(() => _showPanel = false);
    try {
      await _sendWithBubble(
        ChatMessage(
          from: 'phone',
          text: name,
          timeMs: DateTime.now().millisecondsSinceEpoch,
          kind: kind,
          fileName: name,
          fileSize: total,
          localPath: localPath,
        ),
        (onP) => _viaRelay && _relay != null
            ? _relay!.sendFileStream(name, stream, total, onP)
            : client.uploadStream(name, stream, total, onP),
      );
      _snack('发送完成：$name');
    } catch (e) {
      _snack('发送失败：$e');
    }
  }

  Future<void> _chooseSaveDir() async {
    // ignore: deprecated_member_use
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: '选择收到文件的存放文件夹',
    );
    if (dir == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('save_dir', dir);
    if (mounted) {
      setState(() => _saveDir = dir);
      _snack('下载将保存到：$dir');
    }
  }

  Future<void> _resetSaveDir() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('save_dir');
    if (mounted) setState(() => _saveDir = null);
  }

  Future<void> _download(RemoteFile file, {ChatMessage? existing}) async {
    final client = _client;
    if (client == null) return;
    final bubble = existing ??
        ChatMessage(
          from: 'computer',
          text: file.name,
          timeMs: DateTime.now().millisecondsSinceEpoch,
          kind: kindForFileName(file.name),
          fileName: file.name,
          fileSize: file.size,
          fileId: file.id,
        );
    if (existing == null) _addLocalBubble(bubble);
    setState(() {
      _progress = 0;
      _bubbleProgress[bubble.timeMs] = 0;
      _progressLabel = '正在下载 ${file.name}';
    });
    try {
      final liveClient = await _ensureConnected();
      final String path;
      if (_viaRelay && _relay != null) {
        path = await _relay!.downloadFile(file, (p) {
          if (mounted) {
            setState(() {
              _progress = p;
              _bubbleProgress[bubble.timeMs] = p;
            });
          }
        });
      } else {
        path = await liveClient.download(file, widget.backend, (p) {
          if (mounted) {
            setState(() {
              _progress = p;
              _bubbleProgress[bubble.timeMs] = p;
            });
          }
        }, dirPath: _saveDir);
      }
      final bytes = bubble.kind == 'image'
          ? await widget.backend.readFileBytes(path)
          : null;
      if (mounted) {
        setState(() {
          _localBubbles = [
            if (!_localBubbles.any((m) => m.timeMs == bubble.timeMs))
              ChatMessage(
                from: bubble.from,
                text: bubble.text,
                timeMs: bubble.timeMs,
                kind: bubble.kind,
                fileName: bubble.fileName,
                fileSize: bubble.fileSize,
                imageBytes:
                    bytes == null ? null : Uint8List.fromList(bytes),
                localPath: path,
                fileId: bubble.fileId,
              ),
            for (final m in _localBubbles)
              if (m.timeMs == bubble.timeMs)
                ChatMessage(
                  from: m.from,
                  text: m.text,
                  timeMs: m.timeMs,
                  kind: m.kind,
                  fileName: m.fileName,
                  fileSize: m.fileSize,
                  imageBytes: bytes == null ? null : Uint8List.fromList(bytes),
                  localPath: path,
                  fileId: m.fileId,
                )
              else
                m,
          ];
        });
      }
      _saveLocalBubbles();
      _snack('下载完成，保存在 $path');
    } catch (e) {
      _snack('下载失败：$e');
    } finally {
      if (mounted) {
        setState(() {
          _progress = null;
          _bubbleProgress.remove(bubble.timeMs);
        });
      }
    }
  }

  void _snack(String msg) {
    if (mounted) showTopTip(context, msg);
  }

  @override
  Widget build(BuildContext context) {
    if (_pairing == null || !_inChat) return _buildConnect(context);
    return Column(
      children: [
        Container(
          color: const Color(0xFFF7F7F7),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_ios, size: 20),
                tooltip: '返回电脑列表',
                onPressed: () => setState(() => _inChat = false),
              ),
              Icon(_online ? Icons.link : Icons.link_off,
                  color: _online ? Colors.green : Colors.red, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _online
                      ? (_viaRelay
                          ? '已连接电脑（异地）'
                          : '已连接电脑 $_computerName')
                      : '已掉线，正在自动重连…',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.folder_open),
                tooltip: '下载保存位置',
                onSelected: (v) =>
                    v == 'choose' ? _chooseSaveDir() : _resetSaveDir(),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'choose', child: Text('选择保存文件夹')),
                  PopupMenuItem(value: 'reset', child: Text('恢复默认位置')),
                ],
              ),
              TextButton(onPressed: _disconnect, child: const Text('断开')),
            ],
          ),
        ),
        if (_progress != null) ...[
          LinearProgressIndicator(value: _progress, minHeight: 3),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Text(_progressLabel,
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ),
        ],
        Expanded(
          child: Container(
            color: const Color(0xFFEDEDED),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _MessageList(
                  messages: _allMessages,
                  selfFrom: 'phone',
                  progress: _bubbleProgress,
                  onTapRemoteFile: (m) {
                    RemoteFile? file;
                    for (final f in _files) {
                      if ((m.fileId != null && f.id == m.fileId) ||
                          (f.name == m.fileName && f.size == m.fileSize)) {
                        file = f;
                        break;
                      }
                    }
                    if (file == null) {
                      _snack('文件列表还没同步过来，等几秒再点一次');
                    } else if (_progress == null) {
                      _download(file, existing: m);
                    }
                  },
                ),
                if (_files.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Center(
                    child: Text('电脑共享的文件，点下载',
                        style: TextStyle(color: Colors.grey, fontSize: 12)),
                  ),
                  const SizedBox(height: 8),
                  for (final f in _files)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.insert_drive_file,
                            color: Color(0xFF2563EB)),
                        title: Text(f.name),
                        subtitle: Text(formatBytes(f.size)),
                        trailing: IconButton(
                          icon: const Icon(Icons.download),
                          onPressed:
                              _progress == null ? () => _download(f) : null,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        Container(
          color: const Color(0xFFF7F7F7),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                icon: const Icon(Icons.mic_none, size: 28),
                onPressed: () => _snack('语音功能开发中'),
              ),
              Expanded(
                child: TextField(
                  controller: _messageController,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: '发消息给电脑',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(8)),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  onSubmitted: (_) => _sendMessage(),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (_messageController.text.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: FilledButton(
                    onPressed: _sendMessage,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF07C160),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('发送'),
                  ),
                )
              else ...[
                IconButton(
                  icon: const Icon(Icons.emoji_emotions_outlined, size: 28),
                  onPressed: () {
                    _messageController.text += '😀';
                    setState(() {});
                  },
                ),
                IconButton(
                  icon: Icon(
                      _showPanel ? Icons.close : Icons.add_circle_outline,
                      size: 30),
                  onPressed: () =>
                      setState(() => _showPanel = !_showPanel),
                ),
              ],
            ],
          ),
        ),
        if (_showPanel)
          Container(
            color: const Color(0xFFF7F7F7),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            child: GridView.count(
              crossAxisCount: 4,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              children: [
                _panelItem(Icons.photo_library, '照片', _uploadPhotos),
                _panelItem(Icons.photo_camera, '拍摄', _takePhoto),
                _panelItem(Icons.videocam, '视频', _sendVideo),
                _panelItem(Icons.folder_open, '文件', _upload),
                _panelItem(Icons.music_note, '音乐', _sendMusic),
                _panelItem(Icons.location_on, '位置',
                    () => _snack('位置功能开发中')),
                _panelItem(Icons.star_border, '收藏',
                    () => _snack('收藏功能开发中')),
                _panelItem(Icons.person_outline, '名片',
                    () => _snack('名片功能开发中')),
              ],
            ),
          ),
      ],
    );
  }

  Widget _panelItem(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: _progress == null
          ? () {
              setState(() => _showPanel = false);
              onTap();
            }
          : null,
      borderRadius: BorderRadius.circular(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, size: 30, color: Colors.black87),
          ),
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
  }

  Widget _buildConnect(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          '先在电脑上打开「文件互传」→ 电脑模式 → 开启服务，\n然后用手机扫码配对。同一 WiFi 直连，不在同一 WiFi 自动异地连接。',
        ),
        if (_devices.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('我的电脑（点一台进入聊天窗口）',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          for (final d in _devices)
            Card(
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF2563EB),
                  child: Icon(Icons.computer, color: Colors.white),
                ),
                title: Text(d['name'] as String),
                subtitle: Text(_pairing != null &&
                        d['name'] == _computerName &&
                        _online
                    ? '在线，点击进入聊天'
                    : '点击连接（电脑开着软件即可）'),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) =>
                      v == 'rename' ? _renameDevice(d) : _deleteDevice(d),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'rename', child: Text('重命名')),
                    PopupMenuItem(value: 'delete', child: Text('删除这台电脑')),
                  ],
                ),
                onTap: _busy
                    ? null
                    : () {
                        if (_pairing != null &&
                            d['name'] == _computerName &&
                            _online) {
                          setState(() => _inChat = true);
                        } else {
                          _connect(_pairingOf(d));
                        }
                      },
              ),
            ),
        ],
        const SizedBox(height: 16),
        if (_canScan)
          FilledButton.icon(
            onPressed: _busy ? null : _scan,
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('扫码配对新电脑'),
          ),
        const SizedBox(height: 24),
        const Text('或手动输入电脑端显示的信息：',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        TextField(
          controller: _hostController,
          decoration: const InputDecoration(
            labelText: '电脑 IP（如 192.168.1.10）',
            border: OutlineInputBorder(),
          ),
          keyboardType: TextInputType.url,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _portController,
                decoration: const InputDecoration(
                  labelText: '端口',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _tokenController,
                decoration: const InputDecoration(
                  labelText: '配对码（6 位数字）',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy
              ? null
              : () {
                  final host = _hostController.text.trim();
                  final port = int.tryParse(_portController.text.trim()) ?? kServerPort;
                  final token = _tokenController.text.trim();
                  if (host.isEmpty || token.isEmpty) {
                    _snack('请填写电脑 IP 和配对码');
                    return;
                  }
                  _connect(Pairing(host: host, port: port, token: token));
                },
          child: Text(_busy ? '连接中…' : '连接电脑'),
        ),
      ],
    );
  }
}

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('扫描电脑上的二维码')),
      body: MobileScanner(
        onDetect: (capture) {
          if (_handled) return;
          for (final barcode in capture.barcodes) {
            final raw = barcode.rawValue;
            if (raw == null) continue;
            final pairing = Pairing.tryParseQr(raw);
            if (pairing != null) {
              _handled = true;
              Navigator.of(context).pop(pairing);
              return;
            }
          }
        },
      ),
    );
  }
}

class _MessageList extends StatelessWidget {
  const _MessageList(
      {required this.messages,
      required this.selfFrom,
      this.progress = const {},
      this.onTapRemoteFile});

  final List<ChatMessage> messages;

  /// 自己是哪一方：'phone' 或 'computer'，自己的消息靠右（微信式）。
  final String selfFrom;
  final Map<int, double> progress;

  /// 点电脑发来的文件气泡（还没下载到本机）时回调。
  final void Function(ChatMessage)? onTapRemoteFile;

  @override
  Widget build(BuildContext context) {
    if (messages.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: Text('暂无消息，发一条试试')),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final m in messages) _bubble(context, m),
      ],
    );
  }

  Widget _bubble(BuildContext context, ChatMessage m) {
    final mine = m.from == selfFrom;
    final avatar = CircleAvatar(
      radius: 18,
      backgroundColor: mine ? const Color(0xFF2563EB) : Colors.blueGrey.shade300,
      child: Icon(
        m.from == 'phone' ? Icons.phone_iphone : Icons.computer,
        size: 18,
        color: Colors.white,
      ),
    );
    final bubble = Flexible(
      child: GestureDetector(
        onTap: () async {
          if (m.kind != 'text' &&
              m.localPath == null &&
              onTapRemoteFile != null) {
            onTapRemoteFile!(m);
            return;
          }
          await Clipboard.setData(ClipboardData(text: m.text));
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('已复制')),
            );
          }
        },
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          constraints: const BoxConstraints(maxWidth: 520),
          decoration: BoxDecoration(
            color: mine ? const Color(0xFF95EC69) : Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(mine ? 12 : 2),
              topRight: Radius.circular(mine ? 2 : 12),
              bottomLeft: const Radius.circular(12),
              bottomRight: const Radius.circular(12),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (m.kind == 'video')
                GestureDetector(
                  onTap: m.localPath == null
                      ? null
                      : () => showDialog<void>(
                            context: context,
                            builder: (ctx) =>
                                _VideoDialog(path: m.localPath!),
                          ),
                  child: Container(
                    width: 220,
                    height: 140,
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.play_circle_outline,
                              color: Colors.white, size: 56),
                          if (m.fileName != null)
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(
                                '${m.fileName} · ${formatBytes(m.fileSize ?? 0)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (m.kind == 'image' && m.imageBytes != null)
                GestureDetector(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (ctx) => Dialog(
                      insetPadding: const EdgeInsets.all(12),
                      child: InteractiveViewer(
                        child: Image.memory(m.imageBytes!),
                      ),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      m.imageBytes!,
                      width: 200,
                      fit: BoxFit.cover,
                    ),
                  ),
                )
              else if (m.kind == 'file' ||
                  m.kind == 'image' ||
                  m.kind == 'video')
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.insert_drive_file,
                          color: Color(0xFF2563EB), size: 28),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(m.fileName ?? m.text,
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          Text(
                            [
                              if (m.fileSize != null)
                                formatBytes(m.fileSize!),
                              if (m.localPath == null &&
                                  onTapRemoteFile != null)
                                '点气泡下载',
                            ].join(' · '),
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              else
                SelectableText(m.text,
                    style: const TextStyle(fontSize: 16, height: 1.35)),
              const SizedBox(height: 2),
              if (progress[m.timeMs] != null) ...[
                    const SizedBox(height: 6),
                    SizedBox(
                      width: 200,
                      child: LinearProgressIndicator(
                        value: progress[m.timeMs],
                        minHeight: 6,
                        backgroundColor: Colors.black12,
                        color: const Color(0xFF07C160),
                      ),
                    ),
                    Text('${((progress[m.timeMs] ?? 0) * 100).toInt()}%',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.grey)),
                  ],
                  Text(formatTime(m.timeMs),
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
            ],
          ),
        ),
      ),
    );
    return Row(
      mainAxisAlignment:
          mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: mine
          ? [bubble, const SizedBox(width: 8), avatar]
          : [avatar, const SizedBox(width: 8), bubble],
    );
  }
}

class _VideoDialog extends StatefulWidget {
  const _VideoDialog({required this.path});
  final String path;
  @override
  State<_VideoDialog> createState() => _VideoDialogState();
}

class _VideoDialogState extends State<_VideoDialog> {
  late final VideoPlayerController _controller;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.file(widget.path))
      ..initialize().then((_) {
        if (mounted) {
          setState(() => _ready = true);
          _controller.play();
        }
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      backgroundColor: Colors.black,
      child: _ready
          ? GestureDetector(
              onTap: () => setState(() {
                _controller.value.isPlaying
                    ? _controller.pause()
                    : _controller.play();
              }),
              child: AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              ),
            )
          : const SizedBox(
              height: 200,
              child: Center(child: CircularProgressIndicator()),
            ),
    );
  }
}
