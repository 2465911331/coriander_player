import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/library/smart_playlist_rule.dart';
import 'package:coriander_player/mcp/player_tools.dart';
import 'package:coriander_player/mcp/mcp_server.dart';
import 'package:coriander_player/play_service/listening_history.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/play_service/queue_edit.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/storage/safe_json.dart';

class _Platform extends Fake implements RustLibApi {
  @override
  SystemTheme crateApiSystemThemeSystemThemeGetSystemTheme() =>
      const SystemTheme(fore: (255, 0, 0, 0), accent: (255, 80, 120, 100));
}

class _Playback extends Fake implements PlaybackService {
  _Playback(this.history);
  @override
  final ListeningHistory history;
  @override
  final playlist = ValueNotifier<List<Audio>>([]);
  @override
  final shuffle = ValueNotifier(false);
  @override
  final playMode = ValueNotifier(PlayMode.loop);
  @override
  Audio? nowPlaying;
  @override
  int playlistIndex = 0;
  @override
  double position = 0, volumeDsp = .5;
  @override
  double get length => nowPlaying?.duration.toDouble() ?? 0;
  @override
  PlayerState playerState = PlayerState.paused;
  int plays = 0;
  bool failPlay = false;
  @override
  bool play(int index, List<Audio> songs) {
    plays++;
    if (failPlay) return false;
    playlist.value = List.of(songs);
    playlistIndex = index;
    nowPlaying = songs[index];
    position = 0;
    playerState = PlayerState.playing;
    return true;
  }

  @override
  void pause() {
    playerState = PlayerState.paused;
  }

  @override
  void start() {
    playerState = PlayerState.playing;
  }

  @override
  void playAgain() {
    position = 0;
    start();
  }

  @override
  void seek(double value) {
    position = value;
  }

  @override
  void setVolumeDsp(double value) {
    volumeDsp = value;
  }

  @override
  void nextAudio() {
    play((playlistIndex + 1) % playlist.value.length, playlist.value);
  }

  @override
  void lastAudio() {
    play((playlistIndex + playlist.value.length - 1) % playlist.value.length,
        playlist.value);
  }

  @override
  void addToNext(Audio song) {
    if (playlist.value.isEmpty) {
      play(0, [song]);
      return;
    }
    final edit =
        insertQueueNext(playlist.value, playlistIndex, song, (a) => a.path);
    playlist.value = edit.items;
    playlistIndex = edit.current;
  }

  @override
  void reorderQueue(int from, int to) {
    final edit = moveQueueItem(playlist.value, playlistIndex, from, to);
    playlist.value = edit.items;
    playlistIndex = edit.current;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => RustLib.initMock(api: _Platform()));
  tearDownAll(RustLib.dispose);
  late Directory folder;
  late _Playback playback;
  late List<Audio> songs;
  late List<McpTool> tools;
  Future<Map<String, Object?>> call(String name,
      [Map<String, dynamic> args = const {}]) async {
    final tool = tools.firstWhere((t) => t.name == name);
    tool.validate(args);
    return await tool.call(args);
  }

  setUp(() async {
    expect(Platform.environment['CORIANDER_DATA_DIR'], isNotNull);
    folder = await Directory.systemTemp.createTemp('coriander-mcp-tools-');
    songs = [
      for (var i = 0; i < 3; i++)
        Audio('歌曲$i', '艺术家$i', '专辑$i', i, 120, 320, 48000,
            '${folder.path}/song$i.wav', 0, 0, 'test')
    ];
    for (final audio in songs) {
      await File(audio.path).writeAsBytes([0]);
    }
    final history = ListeningHistory(() async => folder.path);
    await history.ready;
    playback = _Playback(history);
    tools = PlayerMcpTools(playback: playback, library: () => songs).tools;
    PLAYLISTS = [];
    playlistsLoaded = true;
  });
  tearDown(() async {
    playback.history.dispose();
    playback.playlist.dispose();
    playback.shuffle.dispose();
    playback.playMode.dispose();
    await folder.delete(recursive: true);
  });

  test(
      'search covers titles/artists/albums, returns pagination and no file paths',
      () async {
    for (final query in ['歌曲1', '艺术家1', '专辑1']) {
      final page = await call('search_music', {'query': query});
      final item = (page['items'] as List).single as Map;
      expect(item['track_id'], mcpTrackId(songs[1].path));
      expect(item.containsKey('path'), false);
    }
    expect((await call('search_music', {'limit': 1}))['next_offset'], 1);
    expect((await call('search_music', {'offset': 99}))['items'], isEmpty);
    expect((await call('search_music', {'query': 'no match'}))['total'], 0);
  });
  test(
      'playback controls and insertion use library IDs, invalid input never changes state',
      () async {
    await expectLater(call('resume_playback'), throwsStateError);
    await call('play_tracks', {
      'track_ids': songs.map((a) => mcpTrackId(a.path)).toList(),
      'start_index': 1
    });
    expect(playback.nowPlaying, songs[1]);
    await call('pause_playback');
    expect(playback.playerState, PlayerState.paused);
    await call('resume_playback');
    expect(playback.playerState, PlayerState.playing);
    await call('seek_playback', {'seconds': 42});
    expect(playback.position, 42);
    await call('set_volume', {'percent': 35});
    expect(playback.volumeDsp, .35);
    await call('queue_next', {'track_id': mcpTrackId(songs[0].path)});
    expect(playback.playlist.value, [songs[1], songs[0], songs[2]]);
    expect(playback.position, 42);
    await call('skip_track', {'direction': 'next'});
    expect(playback.nowPlaying, songs[0]);
    await call('skip_track', {'direction': 'previous'});
    expect(playback.nowPlaying, songs[1]);
    await expectLater(
        call('seek_playback', {'seconds': 120}), throwsStateError);
    await expectLater(
        call('set_volume', {'percent': 101}), throwsFormatException);
    await expectLater(
        call('play_tracks', {
          'track_ids': ['x' * 64]
        }),
        throwsStateError);
  });
  test(
      'stale queue requests fail; successful reorder preserves current track and progress',
      () async {
    await call('play_tracks',
        {'track_ids': songs.map((a) => mcpTrackId(a.path)).toList()});
    playback.position = 45;
    await expectLater(
        call('reorder_queue', {
          'from_index': 1,
          'to_index': 0,
          'expected_track_id': mcpTrackId(songs[2].path)
        }),
        throwsStateError);
    await call('reorder_queue', {
      'from_index': 1,
      'to_index': 0,
      'expected_track_id': mcpTrackId(songs[1].path)
    });
    expect(playback.playlist.value, [songs[1], songs[0], songs[2]]);
    expect(playback.playlistIndex, 1);
    expect(playback.nowPlaying, songs[0]);
    expect(playback.position, 45);
    final queue = await call('get_queue', {'limit': 1});
    expect(queue['total'], 3);
  });
  test(
      'missing files and failed decoding are reported, not falsely acknowledged',
      () async {
    await File(songs[0].path).delete();
    await expectLater(
        call('play_tracks', {
          'track_ids': [mcpTrackId(songs[0].path)]
        }),
        throwsStateError);
    expect(playback.plays, 0);
    playback.failPlay = true;
    await expectLater(
        call('play_tracks', {
          'track_ids': [mcpTrackId(songs[1].path)]
        }),
        throwsStateError);
    expect(playback.plays, 1);
  });
  test(
      'playlist creation/addition persist, deduplicate and refuse smart or unready playlists',
      () async {
    final ids = songs.map((a) => mcpTrackId(a.path)).toList();
    await call('create_playlist', {
      'name': 'AI歌单',
      'track_ids': [ids[0], ids[0]]
    });
    expect(PLAYLISTS.single.audios.length, 1);
    await call('add_to_playlist', {'name': 'AI歌单', 'track_ids': ids});
    expect(PLAYLISTS.single.audios.length, 3);
    final persisted = await readJsonSafely(
            '${Platform.environment['CORIANDER_DATA_DIR']}/playlists.json', [])
        as List;
    expect((persisted.single['audios'] as List).length, 3);
    expect((await call('get_playlist', {'name': 'AI歌单'}))['total'], 3);
    expect((await call('list_playlists'))['total'], 1);
    await expectLater(
        call('create_playlist', {'name': 'AI歌单', 'track_ids': ids}),
        throwsStateError);
    PLAYLISTS.single.smartRule = const SmartPlaylistRule();
    await expectLater(
        call('add_to_playlist', {'name': 'AI歌单', 'track_ids': ids}),
        throwsStateError);
    playlistsLoaded = false;
    await expectLater(
        call('create_playlist', {'name': 'new', 'track_ids': ids}),
        throwsStateError);
  });
  test(
      'listening tools report qualified visits, totals and ranking without paths',
      () async {
    playback.history.selectTrack(Map<String, dynamic>.from(songs[0].toMap()));
    playback.history.addListening(const Duration(seconds: 31));
    final result = await call('get_listening_history');
    expect(result['total_plays'], 1);
    expect(result['total_listened_seconds'], 31);
    expect(
        ((result['items'] as List).single as Map).containsKey('path'), false);
    final ranked = await call('get_listening_history', {'view': 'most_played'});
    expect(((ranked['items'] as List).single as Map)['play_count'], 1);
    await playback.history.flush();
  });
}
