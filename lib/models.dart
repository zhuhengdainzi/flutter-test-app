import 'dart:convert';
import 'dart:typed_data';

/// 一条文字消息。[from] 为 'phone'（手机发）或 'computer'（电脑发）。
class ChatMessage {
  ChatMessage({
    required this.from,
    required this.text,
    required this.timeMs,
    this.kind = 'text',
    this.fileName,
    this.fileSize,
    this.imageBytes,
    this.localPath,
    this.fileId,
  });

  final String from;
  final String text;
  final int timeMs;

  /// text / image / file
  final String kind;
  final String? fileName;
  final int? fileSize;
  final Uint8List? imageBytes;
  final String? localPath;

  /// 电脑共享文件的编号，手机点气泡时按它下载。
  final String? fileId;

  Map<String, Object?> toJson({bool includeLocalPath = true}) => {
        'from': from,
        'text': text,
        'time': timeMs,
        'kind': kind,
        'fileName': fileName,
        'fileSize': fileSize,
        'localPath': includeLocalPath ? localPath : null,
        'fileId': fileId,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        from: json['from'] as String? ?? 'phone',
        text: json['text'] as String? ?? '',
        timeMs: (json['time'] as num?)?.toInt() ?? 0,
        kind: json['kind'] as String? ?? 'text',
        fileName: json['fileName'] as String?,
        fileSize: (json['fileSize'] as num?)?.toInt(),
        localPath: json['localPath'] as String?,
        fileId: json['fileId'] as String?,
      );
}

/// 电脑端共享给手机下载的文件。
class SharedEntry {
  SharedEntry({required this.id, required this.name, required this.size, required this.path});

  final String id;
  final String name;
  final int size;
  final String path;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'size': size};
}

/// 手机端看到的电脑共享文件。
class RemoteFile {
  RemoteFile({required this.id, required this.name, required this.size});

  final String id;
  final String name;
  final int size;

  factory RemoteFile.fromJson(Map<String, dynamic> json) => RemoteFile(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
      );
}

/// 本机 received 文件夹里的文件。
class ReceivedEntry {
  ReceivedEntry({required this.name, required this.size, required this.path, required this.modifiedMs});

  final String name;
  final int size;
  final String path;
  final int modifiedMs;
}

/// 配对信息：电脑的地址（可多个：局域网 + Tailscale）、端口和配对码。
class Pairing {
  Pairing({
    required this.host,
    required this.port,
    required this.token,
    List<String>? hosts,
    this.relayRoom,
    this.relayKey,
  }) : hosts = hosts ?? [host];

  final String host;
  final List<String> hosts;
  final String? relayRoom;
  final String? relayKey;
  final int port;
  final String token;

  Pairing withHost(String h) => Pairing(
        host: h,
        port: port,
        token: token,
        hosts: hosts,
        relayRoom: relayRoom,
        relayKey: relayKey,
      );

  Uri uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: 'http', host: host, port: port, path: path, queryParameters: query);

  String toQrData() => jsonEncode({
        'app': 'file-transfer',
        'host': host,
        'hosts': hosts,
        'relayRoom': relayRoom,
        'relayKey': relayKey,
        'port': port,
        'token': token,
      });

  static Pairing? tryParseQr(String raw) {
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (json['app'] != 'file-transfer') return null;
      return Pairing(
        host: json['host'] as String,
        hosts: [
          for (final h in (json['hosts'] as List? ?? [json['host']])) '$h',
        ],
        relayRoom: json['relayRoom'] as String?,
        relayKey: json['relayKey'] as String?,
        port: (json['port'] as num).toInt(),
        token: json['token'] as String,
      );
    } catch (_) {
      return null;
    }
  }
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String formatTime(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}


String kindForFileName(String name) {
  final lower = name.toLowerCase();
  if (RegExp(r'\.(jpg|jpeg|png|gif|webp|heic|bmp)$').hasMatch(lower)) {
    return 'image';
  }
  if (RegExp(r'\.(mp4|mov|m4v|avi|mkv|webm)$').hasMatch(lower)) {
    return 'video';
  }
  return 'file';
}
