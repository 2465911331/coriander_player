import 'package:flutter_test/flutter_test.dart';
import 'package:coriander_player/play_service/queue_edit.dart';
import 'package:coriander_player/play_service/playback_session.dart';

void main() {
  test(
      'move current or cross it in either direction preserves the playing occurrence',
      () {
    final list = ['a', 'b', 'c', 'd'];
    for (var current = 0; current < list.length; current++) {
      for (var from = 0; from < list.length; from++) {
        for (var to = 0; to <= list.length; to++) {
          final result = moveQueueItem(list, current, from, to);
          expect(result.items[result.current], list[current]);
          expect(result.items.toSet(), list.toSet());
          expect(list, ['a', 'b', 'c', 'd']);
        }
      }
    }
  });
  test(
      'next play inserts new songs and moves existing songs without duplicates',
      () {
    var result = insertQueueNext(['a', 'b', 'c'], 1, 'a', (s) => s);
    expect(result.items, ['b', 'a', 'c']);
    expect(result.current, 0);
    result = insertQueueNext(result.items, result.current, 'x', (s) => s);
    expect(result.items, ['b', 'x', 'a', 'c']);
    result = insertQueueNext(result.items, result.current, 'x', (s) => s);
    expect(result.items, ['b', 'x', 'a', 'c']);
    expect(insertQueueNext(<String>[], 0, 'x', (s) => s).items, ['x']);
  });
  test(
      'queuing current song allows replay once and duplicate occurrence is preserved on reorder',
      () {
    final next = insertQueueNext(['a', 'b'], 0, 'a', (s) => s);
    expect(next.items, ['a', 'a', 'b']);
    expect(
        insertQueueNext(next.items, 0, 'a', (s) => s).items, ['a', 'a', 'b']);
    final edit = moveQueueItem(next.items, 1, 0, 3);
    expect(edit.current, 0);
    final saved = PlaybackSession(
        paths: edit.items,
        originalPaths: edit.items,
        index: edit.current,
        position: 42,
        shuffle: true,
        playMode: 'loop',
        volume: .5);
    final restored = PlaybackSession.fromJson(saved.toJson());
    expect(restored.paths, edit.items);
    expect(restored.index, 0);
    expect(restored.position, 42);
  });
  test('invalid edits fail without mutating queue', () {
    final list = ['a', 'b'];
    expect(() => moveQueueItem(list, 0, -1, 1), throwsRangeError);
    expect(() => moveQueueItem(list, 0, 1, 4), throwsRangeError);
    expect(list, ['a', 'b']);
  });
}
