import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coriander_player/app_design.dart';
import 'package:coriander_player/component/reorderable_queue.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/page/listening_history_page.dart';
import 'package:coriander_player/play_service/listening_history.dart';
import 'package:coriander_player/play_service/queue_edit.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';

class _Platform extends Fake implements RustLibApi {
  @override
  SystemTheme crateApiSystemThemeSystemThemeGetSystemTheme() =>
      const SystemTheme(fore: (255, 0, 0, 0), accent: (255, 80, 120, 100));
  @override
  Future<Uint8List?> crateApiTagReaderGetPictureFromPath(
          {required String path,
          required int width,
          required int height}) async =>
      null;
}

Audio song(String title) => Audio(
    title, '演示艺术家', '演示专辑', 1, 120, 320, 48000, '$title.wav', 0, 0, 'test');

void main() {
  setUpAll(() async {
    RustLib.initMock(api: _Platform());
    final file = File('C:/Windows/Fonts/msyh.ttc');
    if (file.existsSync()) {
      final loader = FontLoader('TestUI')
        ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await loader.load();
    }
    final icons = File(
        'C:/Users/24659/Documents/Codex/tools/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf');
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await loader.load();
    }
  });
  tearDownAll(RustLib.dispose);

  final captureKey = GlobalKey();
  Widget host(Widget child, {double textScale = 1}) => MaterialApp(
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!),
      theme: AppDesign.theme(
          ColorScheme.fromSeed(seedColor: Colors.teal), 'TestUI'),
      home: RepaintBoundary(key: captureKey, child: Scaffold(body: child)));
  Future<void> capture(WidgetTester tester, String name) async {
    final folder = Platform.environment['CORIANDER_TEST_SCREENSHOTS'];
    if (folder == null) return;
    await tester.runAsync(() async {
      final boundary = captureKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(folder).create(recursive: true);
      await File('$folder/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final (width, scale) in [(480.0, 1.0), (1100.0, 1.0), (480.0, 1.5)]) {
    testWidgets(
        'history at $width scale $scale supports tabs, long text and clear confirmation',
        (tester) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Directory folder;
      late ListeningHistory data;
      await tester.runAsync(() async {
        folder = await Directory.systemTemp.createTemp('history-ui-');
        data = ListeningHistory(() async => folder.path);
        await data.ready;
      });
      for (final name in ['听见晚风', '一首非常长的歌曲名称用于测试文字截断和放大显示', '山海回响']) {
        data.selectTrack(Map<String, dynamic>.from(song(name).toMap()));
        data.addListening(const Duration(seconds: 35));
      }
      await tester.pumpWidget(
          host(ListeningHistoryPage(history: data), textScale: scale));
      await tester.pumpAndSettle();
      expect(find.text('累计播放 3 次'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'history-${width.toInt()}-$scale');
      await tester.tap(find.text('最常播放'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 次 · 累计'), findsWidgets);
      await tester.tap(find.byTooltip('清空听歌记录'));
      await tester.pumpAndSettle();
      expect(find.text('清空听歌记录？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(data.totalPlays, 3);
      await tester.pumpWidget(const SizedBox());
      data.dispose();
      await tester.runAsync(() => folder.delete(recursive: true));
    });
  }

  testWidgets('queue supports real drag gestures and right-click next-play',
      (tester) async {
    tester.view.physicalSize = const Size(380, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var items = ['听见晚风', '山海回响', '雨后的城市', '日落之前'].map(song).toList();
    var current = 1;
    int? queued;
    await tester.pumpWidget(host(StatefulBuilder(
        builder: (context, setState) => ReorderableQueue(
              items: items,
              current: current,
              playing: true,
              onPlay: (_) {},
              onNext: (i) => queued = i,
              onReorder: (from, to) => setState(() {
                final edit = moveQueueItem(items, current, from, to);
                items = edit.items;
                current = edit.current;
              }),
            ))));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byIcon(Icons.drag_handle_rounded).first, const Offset(0, 170));
    await tester.pumpAndSettle();
    expect(items.first.title, isNot('听见晚风'));
    expect(items[current].title, '山海回响');
    await tester.tap(find.text('雨后的城市'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一首播放'));
    await tester.pumpAndSettle();
    expect(items[queued!].title, '雨后的城市');
    expect(tester.takeException(), isNull);
    await capture(tester, 'queue-380');
  });
}
