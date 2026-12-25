import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_demo/backend_io.dart';
import 'package:flutter_demo/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// 集成测试：本机起电脑模式服务，模拟手机端走完
/// ping / 发消息 / 上传 / 文件列表 / 下载 全流程。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late TransferBackend backend;
  late Pairing pairing;
  late File sharedFile;

  setUpAll(() async {
    // flutter test 默认 mock HttpClient（全部返回 400），这里要用真实连接。
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('file_transfer_test');
    // 把 path_provider 的文档目录指向临时目录。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );

    sharedFile = File('${tempDir.path}/共享文件.txt');
    await sharedFile.writeAsString('hello from computer');

    backend = TransferBackend();
    const port = 18765;
    await backend.startServer(
      port: port,
      token: '123456',
      sharedProvider: () => [
        SharedEntry(
          id: 's0',
          name: '共享文件.txt',
          size: sharedFile.lengthSync(),
          path: sharedFile.path,
        ),
      ],
      onChanged: () {},
    );
    pairing = Pairing(host: '127.0.0.1', port: port, token: '123456');
  });

  tearDownAll(() async {
    await backend.stopServer();
    await tempDir.delete(recursive: true);
  });

  Map<String, String> auth([String token = '123456']) => {'x-token': token};

  test('配对码错误被拒绝', () async {
    final resp = await http.get(pairing.uri('/ping'), headers: auth('000000'));
    expect(resp.statusCode, 401);
  });

  test('ping / 消息 / 上传 / 列表 / 下载 全流程', () async {
    // ping
    var resp = await http.get(pairing.uri('/ping'), headers: auth());
    expect(resp.statusCode, 200);
    expect(jsonDecode(resp.body)['app'], '文件互传');

    // 手机发消息，电脑能看到；电脑回复，手机轮询能看到
    resp = await http.post(
      pairing.uri('/message'),
      headers: {...auth(), 'content-type': 'application/json'},
      body: jsonEncode({'text': '你好电脑'}),
    );
    expect(resp.statusCode, 200);
    expect(backend.serverMessages.last.text, '你好电脑');
    backend.addServerMessage('收到');
    resp = await http.get(pairing.uri('/messages'), headers: auth());
    final messages = jsonDecode(resp.body)['messages'] as List;
    expect(messages.length, 2);
    expect(messages.last['from'], 'computer');

    // 手机上传中文名文件，落到 received 文件夹
    final request = http.StreamedRequest('POST', pairing.uri('/upload'));
    request.headers.addAll({
      ...auth(),
      'x-filename': Uri.encodeComponent('手机照片 说明.txt'),
    });
    final bytes = utf8.encode('photo-bytes-123');
    request.contentLength = bytes.length;
    final responseFuture = request.send();
    request.sink.add(bytes);
    await request.sink.close();
    final uploadResp = await responseFuture;
    expect(uploadResp.statusCode, 200);
    final received = await backend.listReceived();
    expect(received.single.name, '手机照片 说明.txt');
    expect(await File(received.single.path).readAsString(), 'photo-bytes-123');

    // 文件列表 + 下载电脑共享文件
    resp = await http.get(pairing.uri('/files'), headers: auth());
    final files = jsonDecode(resp.body)['files'] as List;
    expect(files.single['name'], '共享文件.txt');
    resp = await http.get(
      pairing.uri('/download', {'id': 's0'}),
      headers: auth(),
    );
    expect(resp.statusCode, 200);
    expect(resp.body, 'hello from computer');
  });
}
