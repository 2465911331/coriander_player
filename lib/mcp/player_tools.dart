import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import '../library/audio_library.dart';
import '../library/playlist.dart';
import '../play_service/play_service.dart';
import '../play_service/playback_service.dart';
import 'mcp_server.dart';

const _id = {'type': 'string', 'minLength': 64, 'maxLength': 64};
const _ids = {'type': 'array', 'items': _id, 'minItems': 1, 'maxItems': 200};
const _limit = {'type': 'integer', 'minimum': 1, 'maximum': 100};
const _offset = {'type': 'integer', 'minimum': 0, 'maximum': 1000000};
const _name = {'type': 'string', 'minLength': 1, 'maxLength': 100};

String mcpTrackId(String path) => sha256.convert(utf8.encode(path)).toString();

class PlayerMcpTools {
  PlayerMcpTools({PlaybackService? playback, List<Audio> Function()? library})
      : _playback = playback,
        _library = library;
  final PlaybackService? _playback;
  final List<Audio> Function()? _library;
  PlaybackService get playback =>
      _playback ?? PlayService.instance.playbackService;
  List<Audio> get library =>
      _library?.call() ?? AudioLibrary.instance.audioCollection;

  Map<String, Object?> _song(Audio audio) => _metadata(audio.toMap());
  Map<String, Object?> _metadata(Map audio) {
    String label(Object? value) {
      final text = value is String ? value : '';
      return text.length > 256 ? text.substring(0, 256) : text;
    }

    return {
      'track_id': mcpTrackId(audio['path'] as String),
      'title': label(audio['title']),
      'artist': label(audio['artist']),
      'album': label(audio['album']),
      'duration_seconds': audio['duration']
    };
  }

  Future<List<Audio>> _resolve(List ids) async {
    final byId = {for (final a in library) mcpTrackId(a.path): a};
    final result = [
      for (final id in ids.cast<String>())
        byId[id] ??
            (throw StateError(
                'Unknown track ID. Search the current library again.'))
    ];
    for (final audio in result) {
      if (!await File(audio.path).exists())
        throw StateError(
            'A selected song was moved or deleted. Refresh the music library.');
    }
    return result;
  }

  void _requireCurrent() {
    if (playback.nowPlaying == null)
      throw StateError('No song is loaded. Use play_tracks first.');
  }

  Map<String, Object?> _state() => {
        'state': playback.playerState.name,
        'current_track':
            playback.nowPlaying == null ? null : _song(playback.nowPlaying!),
        'position_seconds': playback.position.isFinite ? playback.position : 0,
        'duration_seconds': playback.length.isFinite ? playback.length : 0,
        'volume_percent': (playback.volumeDsp * 100).round(),
        'queue_length': playback.playlist.value.length,
        'current_index': playback.playlistIndex,
        'shuffle': playback.shuffle.value,
        'repeat_mode': playback.playMode.value.name,
      };
  Map<String, Object?> _page(
      List<Map<String, Object?>> items, Map<String, dynamic> args) {
    final offset = args['offset'] as int? ?? 0;
    final limit = args['limit'] as int? ?? 50;
    return {
      'items': items.skip(offset).take(limit).toList(),
      'total': items.length,
      'next_offset': offset + limit < items.length ? offset + limit : null
    };
  }

  Playlist _playlist(String name) {
    final found = PLAYLISTS.where((p) => p.name == name);
    if (found.length != 1)
      throw StateError(
          'Playlist not found or name is ambiguous. List playlists again.');
    return found.single;
  }

  List<McpTool> get tools => [
        McpTool(
            'get_player_state',
            'Get the current song, playback state, position, volume and playback mode.',
            {},
            (_) => _state()),
        McpTool(
            'search_music',
            'Search the local library by song title, artist or album. Empty query browses the library. Use returned track_id values for playback.',
            {
              'query': {'type': 'string', 'maxLength': 256},
              'limit': _limit,
              'offset': _offset
            }, (args) {
          final query = (args['query'] as String? ?? '').trim().toLowerCase();
          final matches = library.where((a) =>
              '${a.title}\n${a.artist}\n${a.album}'
                  .toLowerCase()
                  .contains(query));
          return _page(matches.map(_song).toList(), args);
        }),
        McpTool(
            'get_queue',
            'Get the playback queue with zero-based indices. Re-fetch before making an index-based edit.',
            {'limit': _limit, 'offset': _offset},
            (args) => {
                  ..._page([
                    for (var i = 0; i < playback.playlist.value.length; i++)
                      {'index': i, ..._song(playback.playlist.value[i])}
                  ], args),
                  'current_index': playback.playlistIndex,
                }),
        McpTool(
            'list_playlists',
            'List local playlists, their names, song counts, and whether each is a smart playlist.',
            {'limit': _limit, 'offset': _offset},
            (args) => _page(
                PLAYLISTS
                    .map((p) => <String, Object?>{
                          'name': p.name,
                          'song_count': p.audios.length,
                          'smart': p.isSmart
                        })
                    .toList(),
                args)),
        McpTool(
            'get_playlist',
            'Get songs in a playlist by exact playlist name.',
            {'name': _name, 'limit': _limit, 'offset': _offset},
            (args) => _page(
                _playlist(args['name'] as String)
                    .audios
                    .values
                    .map(_song)
                    .toList(),
                args),
            required: ['name']),
        McpTool(
            'get_listening_history',
            'Get recent qualified listening visits or most-played songs and lifetime totals. Data starts when the feature was installed; never infer unrecorded listening.',
            {
              'view': {
                'type': 'string',
                'enum': ['recent', 'most_played']
              },
              'limit': _limit,
              'offset': _offset
            }, (args) async {
          final history = playback.history;
          await history.ready;
          if (history.error != null) throw StateError(history.error!);
          List<Map<String, Object?>> items;
          if (args['view'] == 'most_played') {
            final stats = history.stats.where((s) => s.plays > 0).toList()
              ..sort((a, b) => b.plays.compareTo(a.plays));
            items = stats
                .map((s) => <String, Object?>{
                      ..._metadata(s.audio),
                      'play_count': s.plays,
                      'listened_seconds': s.milliseconds / 1000,
                      'last_played': s.lastPlayed?.toIso8601String()
                    })
                .toList();
          } else {
            items = history.visits
                .map((v) => <String, Object?>{
                      ..._metadata(v.audio),
                      'at': v.at.toIso8601String(),
                      'listened_seconds': v.milliseconds / 1000
                    })
                .toList();
          }
          return {
            ..._page(items, args),
            'total_plays': history.totalPlays,
            'total_listened_seconds': history.totalMilliseconds / 1000
          };
        }),
        McpTool(
            'play_tracks',
            'Replace the queue with selected library track IDs and start playback. Respects the current shuffle mode. This changes the current queue.',
            {
              'track_ids': _ids,
              'start_index': {'type': 'integer', 'minimum': 0, 'maximum': 199}
            }, (args) async {
          final songs = await _resolve(args['track_ids'] as List);
          final index = args['start_index'] as int? ?? 0;
          if (index >= songs.length)
            throw StateError('start_index exceeds the selected queue length');
          if (!playback.play(index, songs))
            throw StateError('The selected track could not be loaded');
          return _state();
        }, required: ['track_ids'], readOnly: false, idempotent: false),
        McpTool('pause_playback', 'Pause the current song.', {}, (_) {
          _requireCurrent();
          playback.pause();
          return _state();
        }, readOnly: false),
        McpTool('resume_playback',
            'Resume the loaded song without replacing the queue.', {}, (_) {
          _requireCurrent();
          if (playback.position >= playback.length - .01) {
            playback.playAgain();
          } else {
            playback.start();
          }
          return _state();
        }, readOnly: false),
        McpTool('skip_track', 'Play the previous or next song in the queue.', {
          'direction': {
            'type': 'string',
            'enum': ['next', 'previous']
          }
        }, (args) {
          _requireCurrent();
          if (args['direction'] == 'next') {
            playback.nextAudio();
          } else {
            playback.lastAudio();
          }
          return _state();
        }, required: ['direction'], readOnly: false, idempotent: false),
        McpTool(
            'seek_playback',
            'Seek within the current track. Seeking does not count as listening time.',
            {
              'seconds': {'type': 'number', 'minimum': 0, 'maximum': 86400}
            }, (args) {
          _requireCurrent();
          final seconds = (args['seconds'] as num).toDouble();
          if (seconds >= playback.length)
            throw StateError('Seek position must be before the track ends');
          playback.seek(seconds);
          return _state();
        }, required: ['seconds'], readOnly: false),
        McpTool(
            'set_volume',
            'Set player volume from 0 to 100 percent. This does not change Windows system volume.',
            {
              'percent': {'type': 'number', 'minimum': 0, 'maximum': 100}
            }, (args) {
          playback.setVolumeDsp((args['percent'] as num).toDouble() / 100);
          return _state();
        }, required: ['percent'], readOnly: false),
        McpTool(
            'queue_next',
            'Arrange one library song to play next without interrupting the current song. Reuses an existing queued occurrence. If no queue exists, starts the song; single-song repeat changes to queue repeat.',
            {'track_id': _id}, (args) async {
          final songs = await _resolve([args['track_id']]);
          playback.addToNext(songs.single);
          return _state();
        }, required: ['track_id'], readOnly: false, idempotent: false),
        McpTool(
            'reorder_queue',
            'Move a queued song to its desired zero-based final index; preserves the playing song and its position. Use expected_track_id to reject stale queue indices.',
            {
              'from_index': _offset,
              'to_index': _offset,
              'expected_track_id': _id
            }, (args) {
          final from = args['from_index'] as int, to = args['to_index'] as int;
          final queue = playback.playlist.value;
          if (from >= queue.length || to >= queue.length)
            throw StateError('Queue index is out of range');
          if (mcpTrackId(queue[from].path) != args['expected_track_id'])
            throw StateError(
                'Queue has changed. Get the queue again before moving a song.');
          playback.reorderQueue(from, to > from ? to + 1 : to);
          return _state();
        },
            required: ['from_index', 'to_index', 'expected_track_id'],
            readOnly: false,
            idempotent: false),
        McpTool(
            'create_playlist',
            'Create a new local manual playlist from selected library track IDs. Does not overwrite existing playlists or alter music files.',
            {'name': _name, 'track_ids': _ids}, (args) async {
          if (!playlistsLoaded)
            throw StateError(
                'Playlists are not ready; check the player before editing.');
          final name = (args['name'] as String).trim();
          if (name.isEmpty ||
              PLAYLISTS.any((p) => p.name.toLowerCase() == name.toLowerCase()))
            throw StateError('Playlist name is empty or already exists');
          final songs = await _resolve(args['track_ids'] as List);
          if (PLAYLISTS.any((p) => p.name.toLowerCase() == name.toLowerCase()))
            throw StateError('Playlist name already exists');
          final playlist = Playlist(name, {for (final a in songs) a.path: a});
          PLAYLISTS.add(playlist);
          try {
            await savePlaylists();
          } catch (_) {
            PLAYLISTS.remove(playlist);
            throw StateError('Playlist could not be saved');
          }
          AudioLibrary.revision.value++;
          return {'name': name, 'song_count': playlist.audios.length};
        }, required: ['name', 'track_ids'], readOnly: false, idempotent: false),
        McpTool(
            'add_to_playlist',
            'Add selected library tracks to an existing manual playlist without duplicates. Smart playlists cannot be edited.',
            {'name': _name, 'track_ids': _ids}, (args) async {
          if (!playlistsLoaded)
            throw StateError(
                'Playlists are not ready; check the player before editing.');
          final playlist = _playlist(args['name'] as String);
          if (playlist.isSmart)
            throw StateError('Smart playlists cannot be edited manually');
          final songs = await _resolve(args['track_ids'] as List);
          if (!PLAYLISTS.contains(playlist))
            throw StateError('Playlist was removed');
          final added = <String>[];
          for (final a in songs) {
            if (!playlist.audios.containsKey(a.path)) {
              playlist.audios[a.path] = a;
              added.add(a.path);
            }
          }
          try {
            await savePlaylists();
          } catch (_) {
            for (final path in added) {
              playlist.audios.remove(path);
            }
            throw StateError('Playlist changes could not be saved');
          }
          AudioLibrary.revision.value++;
          return {
            'name': playlist.name,
            'added': added.length,
            'song_count': playlist.audios.length
          };
        }, required: ['name', 'track_ids'], readOnly: false),
      ];
}
