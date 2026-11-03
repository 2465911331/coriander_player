import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:coriander_player/play_service/listening_history.dart';
import 'package:coriander_player/storage/safe_json.dart';

Map<String, dynamic> song(String title, {int duration = 120}) => {
      'path': 'C:/music/$title.wav',
      'title': title,
      'artist': 'artist',
      'album': 'album',
      'track': 0,
      'duration': duration,
      'bitrate': 320,
      'sample_rate': 48000,
      'modified': 0,
      'created': 0,
      'by': null,
    };

void main() {
  late Directory directory;
  late ListeningHistory history;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('coriander-history-');
    history = ListeningHistory(() async => directory.path,
        now: () => DateTime(2026, 11, 3, 12));
    await history.ready;
  });
  tearDown(() async {
    history.dispose();
    await directory.delete(recursive: true);
  });

  test(
      'restored/selected songs do not count; only accumulated listening qualifies once',
      () async {
    history.selectTrack(song('a'));
    expect(history.totalPlays, 0);
    history.addListening(const Duration(seconds: 29));
    expect(history.visits, isEmpty);
    history.addListening(const Duration(seconds: 1));
    expect(history.totalPlays, 1);
    history.addListening(const Duration(seconds: 50));
    expect(history.totalPlays, 1);
    expect(history.totalMilliseconds, 80000);
    expect(history.visits.single.milliseconds, 80000);
    await history.flush();
    final restored = ListeningHistory(() async => directory.path);
    await restored.ready;
    expect(restored.totalPlays, 1);
    expect(restored.totalMilliseconds, 80000);
    expect(restored.visits.single.audio['title'], 'a');
    restored.dispose();
  });

  test('short tracks, skipped tracks and repeated visits have distinct counts',
      () {
    history.selectTrack(song('skip'));
    history.addListening(const Duration(seconds: 4));
    history.selectTrack(song('short', duration: 10));
    history.addListening(const Duration(seconds: 4));
    expect(history.totalPlays, 0);
    history.addListening(const Duration(seconds: 1));
    history.selectTrack(song('short', duration: 10));
    history.addListening(const Duration(seconds: 5));
    expect(history.totalPlays, 2);
    expect(history.totalMilliseconds, 14000);
    expect(history.visits.length, 2);
    expect(history.visits.first.id, isNot(history.visits.last.id));
  });

  test(
      'early startup events are replayed after loading; clear persists and resets current visit',
      () async {
    final early = ListeningHistory(() async => directory.path);
    early.selectTrack(song('early'));
    early.addListening(const Duration(seconds: 30));
    await early.ready;
    expect(early.totalPlays, 1);
    await early.clear();
    expect(early.totalMilliseconds, 0);
    final backup =
        await readJsonSafely('${directory.path}/listening_history.json.bak', {})
            as Map;
    expect(backup['stats'], isEmpty);
    expect(backup['visits'], isEmpty);
    early.addListening(const Duration(seconds: 30));
    expect(early.totalPlays, 1);
    await early.flush();
    early.dispose();
  });

  test('recent log is bounded but lifetime statistics remain', () async {
    for (var i = 0; i < 510; i++) {
      history.selectTrack(song('a'));
      history.addListening(const Duration(seconds: 30));
    }
    expect(history.visits.length, 500);
    expect(history.totalPlays, 510);
    expect(history.visits.first.id, 509);
    await history.flush();
  });

  test('corrupt files recover from backup, unsupported formats are preserved',
      () async {
    history.selectTrack(song('a'));
    history.addListening(const Duration(seconds: 30));
    await history.flush();
    await history.flush();
    final file = File('${directory.path}/listening_history.json');
    await file.writeAsString('{broken');
    final recovered = ListeningHistory(() async => directory.path);
    await recovered.ready;
    expect(recovered.totalPlays, 1);
    recovered.dispose();
    await writeJsonSafely(file.path, {'version': 2});
    final newer = ListeningHistory(() async => directory.path);
    await newer.ready;
    expect(newer.error, isNotNull);
    newer.selectTrack(song('b'));
    newer.addListening(const Duration(seconds: 40));
    await newer.flush();
    expect(await readJsonSafely(file.path, {}), {'version': 2});
    newer.dispose();
  });
}
