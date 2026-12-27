import 'models.dart';

/// Web 端占位实现：浏览器里不能开 HTTP 服务，也不能直接写本地文件夹。
/// 电脑模式在 Web 端显示提示；手机模式的发消息/上传仍可用（走 http 包）。
class TransferBackend {
  bool get supported => false;
  bool get serverRunning => false;
  int get lastPhoneSeenMs => 0;
  String get lastPhoneIp => '';
  bool get phoneOnline => false;
  List<ChatMessage> get serverMessages => const [];

  Future<List<String>> localIps() async => const [];

  Future<void> startServer({
    required int port,
    required String token,
    required List<SharedEntry> Function() sharedProvider,
    required void Function() onChanged,
  }) async {
    throw UnsupportedError('Web 端不能开启电脑模式，请用 Windows/安卓/苹果 App');
  }

  Future<void> stopServer() async {}

  void addServerMessage(String text) {}
  void addFileMessage(String from, String name, int size, String path,
      {String? fileId}) {}
  void addPhoneMessage(String text) {}

  Future<String> receivedDirPath() async => '';

  Future<List<ReceivedEntry>> listReceived() async => const [];

  Future<String> saveToReceived(String name, Stream<List<int>> stream, {String? dirPath}) async {
    // 消费掉流，避免连接悬挂；Web 端暂不支持保存下载文件。
    await stream.drain<void>();
    throw UnsupportedError('Web 端暂不支持下载保存，请用手机 App');
  }

  Stream<List<int>> readFileStream(String path) => const Stream.empty();
  Future<List<int>?> readFileBytes(String path) async => null;
}
