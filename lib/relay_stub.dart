import 'models.dart';

const String kRelayHost = 'file-transfer-relay.zhuhengdianzi.workers.dev';

/// Web 端占位：异地中转请用手机/电脑 App。
class RelaySession {
  bool peerOnline = false;
  void Function(String text, int timeMs)? onText;
  void Function(bool online)? onPresence;
  void Function()? onDisconnected;
  Future<String> Function(String name, Stream<List<int>> data, int size)?
      onIncomingFile;
  List<Map<String, Object?>> Function()? sharedFilesProvider;
  List<Map<String, Object?>> Function()? messagesProvider;
  Future<void> Function(String fileId)? onDownloadRequest;

  static Future<RelaySession> connect({
    required String room,
    required String key,
    required String role,
  }) async {
    throw UnsupportedError('Web 端不支持异地中转，请用手机 App');
  }

  Future<void> close() async {}
  Future<void> sendText(String text) async {}
  Future<List<RemoteFile>> requestFiles() async => const [];
  Future<List<ChatMessage>> requestMessages() async => const [];
  Future<void> sendFileStream(String name, Stream<List<int>> data, int size,
      void Function(double) onProgress) async {}
  Future<String> downloadFile(
          RemoteFile file, void Function(double) onProgress) async =>
      throw UnsupportedError('Web 端不支持异地中转');
}
