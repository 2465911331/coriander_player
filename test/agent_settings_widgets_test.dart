import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coriander_player/mcp/agent_access.dart';
import 'package:coriander_player/page/settings_page/agent_settings.dart';

void main() {
  setUpAll(() async {
    final file = File('C:/Windows/Fonts/msyh.ttc');
    if (file.existsSync()) {
      await (FontLoader('TestUI')
            ..addFont(
                Future.value(ByteData.sublistView(file.readAsBytesSync()))))
          .load();
    }
  });
  for (final (width, scale) in [(480.0, 1.0), (1100.0, 1.0), (480.0, 1.5)]) {
    testWidgets('Agent settings $width scale $scale: configs and dialogs',
        (tester) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Directory folder;
      late AgentAccess service;
      await tester.runAsync(() async {
        folder = await Directory.systemTemp.createTemp('agent-settings-ui-');
        service =
            AgentAccess(directory: () async => folder.path, tools: () => []);
        await service.initialize();
        // Generate credentials without starting a listener or touching the player.
        await service.configure();
      });
      addTearDown(() async {
        await service.close();
        service.dispose();
        await folder.delete(recursive: true);
      });
      String? clipboard;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      final capture = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true, fontFamily: 'TestUI'),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: RepaintBoundary(
          key: capture,
          child: Scaffold(
              body: SingleChildScrollView(
                  child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: AgentSettings(access: service)))),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final screenshots = Platform.environment['CORIANDER_TEST_SCREENSHOTS'];
      if (screenshots != null) {
        await tester.runAsync(() async {
          final image = await (capture.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(screenshots).create(recursive: true);
          await File('$screenshots/agent-${width.toInt()}-$scale.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      Future<void> click(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await click('复制 HTTP 配置');
      final http = jsonDecode(clipboard!) as Map;
      expect(http['mcpServers']['coriander-player']['headers']['Authorization'],
          'Bearer ${service.token}');
      await click('复制 Codex 配置');
      expect(
          clipboard, contains('bearer_token_env_var = "CORIANDER_MCP_TOKEN"'));
      expect(clipboard, isNot(contains(service.token)));
      await click('复制 stdio 配置');
      final stdio = jsonDecode(clipboard!)['mcpServers']['coriander-player'];
      expect(stdio['command'], 'node');
      expect(stdio['args'].single, endsWith('coriander-mcp-stdio.mjs'));
      expect(stdio['env']['CORIANDER_MCP_TOKEN'], service.token);
      await click('修改端口');
      await tester.enterText(find.byType(TextFormField), '1');
      await click('保存');
      expect(find.text('请输入1024至65535之间的整数'), findsOneWidget);
      await click('取消');
      final oldToken = service.token;
      await click('更换连接密钥');
      await click('取消');
      expect(service.token, oldToken);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
