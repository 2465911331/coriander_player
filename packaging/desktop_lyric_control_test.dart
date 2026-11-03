import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:desktop_lyric/component/action_row.dart';
import 'package:desktop_lyric/component/foreground.dart';
import 'package:desktop_lyric/desktop_lyric_controller.dart';
import 'package:desktop_lyric/message.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class PipeInput extends Stream<List<int>> implements Stdin {
  final chunks = StreamController<List<int>>();
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      chunks.stream.listen(onData, onError: onError, onDone: onDone,
          cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class PipeOutput implements Stdout {
  final text = StringBuffer();
  @override
  void write(Object? value) => text.write(value);
  @override
  void writeln([Object? value = '']) => text.writeln(value);
  @override
  bool get hasTerminal => false;
  @override
  bool get supportsAnsiEscapes => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('controls send complete frames before pipe EOF; state frames may split or merge', (tester) async {
    final input = PipeInput();
    final output = PipeOutput();
    await IOOverrides.runZoned(() async {
      final controller = DesktopLyricController.instance;
      await tester.pumpWidget(MultiProvider(providers: [
        ValueListenableProvider.value(value: controller.theme),
        ChangeNotifierProvider(create: (_) => TextDisplayController()),
      ], child: const MaterialApp(home: Scaffold(body: ActionRow()))));
      output.text.clear();
      await tester.tap(find.byIcon(Icons.skip_previous));
      await tester.tap(find.byIcon(Icons.play_arrow));
      final changed = const PlayerStateChangedMessage(true).buildMessageJson();
      for (final byte in utf8.encode('$changed\n')) {
        input.chunks.add([byte]);
      }
      await tester.pump();
      await tester.tap(find.byIcon(Icons.pause));
      await tester.tap(find.byIcon(Icons.skip_next));
      await tester.tap(find.byIcon(Icons.close));
      expect(output.text.toString().endsWith('\n'), isTrue,
          reason: 'the parent must receive close without waiting for EOF');
      final events = const LineSplitter().convert(output.text.toString())
          .map(jsonDecode).map((e) => e['message']['event']).toList();
      expect(events, [2, 1, 0, 3, 5]);
      input.chunks.add(utf8.encode('${const PlayerStateChangedMessage(false).buildMessageJson()}\n${const ThemeChangedMessage(1, 2, 3).buildMessageJson()}\n'));
      await tester.pump();
      expect(controller.isPlaying.value, isFalse);
      expect(controller.theme.value.primary, 1);
      await input.chunks.close();
    }, stdin: () => input, stdout: () => output);
  });
}
