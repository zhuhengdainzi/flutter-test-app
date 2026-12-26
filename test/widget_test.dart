import 'package:flutter_demo/main.dart';
import 'package:flutter_demo/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('启动页显示文件互传和两种模式', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const FileTransferApp());
    await tester.pump();

    expect(find.text('文件互传'), findsOneWidget);
    expect(find.text('电脑模式'), findsOneWidget);
    expect(find.text('手机模式'), findsOneWidget);
    expect(find.text('开启服务'), findsOneWidget);

    await tester.tap(find.text('手机模式'));
    await tester.pump();
    expect(find.text('连接电脑'), findsOneWidget);
    // 推进启动时静默检查更新的定时器，避免测试结束时有挂起 Timer。
    await tester.pump(const Duration(seconds: 3));
  });

  test('配对二维码内容可往返解析', () {
    final pairing = Pairing(host: '192.168.1.10', port: 8765, token: '123456');
    final parsed = Pairing.tryParseQr(pairing.toQrData());
    expect(parsed, isNotNull);
    expect(parsed!.host, '192.168.1.10');
    expect(parsed.port, 8765);
    expect(parsed.token, '123456');
    expect(Pairing.tryParseQr('https://example.com'), isNull);
  });

  test('文件大小格式化', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(2048), '2.0 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
  });
}
