import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../storage/safe_json.dart';

class ListeningStat {
  ListeningStat(this.audio,
      {this.milliseconds = 0, this.plays = 0, this.lastPlayed});
  Map<String, dynamic> audio;
  int milliseconds, plays;
  DateTime? lastPlayed;
  Map<String, Object?> toJson() => {
        'audio': audio,
        'milliseconds': milliseconds,
        'plays': plays,
        'lastPlayed': lastPlayed?.toIso8601String()
      };
}

class ListeningVisit {
  ListeningVisit(this.id, this.audio, this.at, this.milliseconds);
  final int id;
  final Map<String, dynamic> audio;
  final DateTime at;
  int milliseconds;
  Map<String, Object?> toJson() => {
        'id': id,
        'audio': audio,
        'at': at.toIso8601String(),
        'milliseconds': milliseconds
      };
}

/// Local listening data. One qualified visit counts once, including across seeks.
class ListeningHistory extends ChangeNotifier {
  ListeningHistory(this.directory, {DateTime Function()? now})
      : _now = now ?? DateTime.now {
    ready = _load();
  }
  final Future<String> Function() directory;
  final DateTime Function() _now;
  late final Future<void> ready;
  final Map<String, ListeningStat> _stats = {};
  final List<ListeningVisit> _visits = [];
  final List<VoidCallback> _pending = [];
  bool _loaded = false, _canSave = true;
  String? error;
  Timer? _saveTimer;
  Map<String, dynamic>? _track;
  int _visitMs = 0, _nextId = 0;
  ListeningVisit? _currentVisit;
  bool _counted = false;
  Iterable<ListeningStat> get stats => _stats.values;
  List<ListeningVisit> get visits => List.unmodifiable(_visits);
  int get totalMilliseconds =>
      _stats.values.fold(0, (sum, item) => sum + item.milliseconds);
  int get totalPlays => _stats.values.fold(0, (sum, item) => sum + item.plays);

  Map<String, dynamic> _audio(Object? value) {
    final map = Map<String, dynamic>.from(value as Map);
    if (map['path'] is! String ||
        (map['path'] as String).isEmpty ||
        map['title'] is! String ||
        map['artist'] is! String ||
        map['album'] is! String ||
        map['duration'] is! int ||
        (map['duration'] as int) < 0) {
      throw const FormatException('Invalid listening metadata');
    }
    return map;
  }

  int _integer(Object? value) {
    if (value is! int || value < 0) {
      throw const FormatException('Invalid listening count');
    }
    return value;
  }

  Future<void> _load() async {
    try {
      final data = await readJsonSafely(
          '${await directory()}/listening_history.json',
          {'version': 1, 'stats': [], 'visits': []}) as Map;
      if (data['version'] != 1) {
        throw const FormatException('Unsupported listening history');
      }
      final parsedStats = <String, ListeningStat>{};
      final parsedVisits = <ListeningVisit>[];
      for (final row in data['stats'] as List) {
        final audio = _audio(row['audio']);
        parsedStats[audio['path'] as String] = ListeningStat(audio,
            milliseconds: _integer(row['milliseconds']),
            plays: _integer(row['plays']),
            lastPlayed: row['lastPlayed'] == null
                ? null
                : DateTime.parse(row['lastPlayed'] as String));
      }
      for (final row in data['visits'] as List) {
        parsedVisits.add(ListeningVisit(
            _integer(row['id']),
            _audio(row['audio']),
            DateTime.parse(row['at'] as String),
            _integer(row['milliseconds'])));
      }
      _stats.addAll(parsedStats);
      parsedVisits.sort((a, b) => b.id.compareTo(a.id));
      _visits.addAll(parsedVisits.take(500));
      _nextId = _visits.isEmpty ? 0 : _visits.first.id + 1;
    } catch (failure) {
      error = '听歌记录读取失败，原文件已保留。';
      _canSave = false;
    } finally {
      _loaded = true;
      for (final action in List<VoidCallback>.of(_pending)) {
        action();
      }
      _pending.clear();
      notifyListeners();
    }
  }

  void selectTrack(Map<String, dynamic> audio) {
    if (!_loaded) {
      _pending.add(() => selectTrack(audio));
      return;
    }
    _track = Map<String, dynamic>.of(audio);
    _visitMs = 0;
    _counted = false;
    _currentVisit = null;
  }

  void addListening(Duration duration) {
    if (!_loaded) {
      _pending.add(() => addListening(duration));
      return;
    }
    if (_track == null || duration.inMilliseconds <= 0) return;
    final track = _track!;
    final stat =
        _stats.putIfAbsent(track['path'] as String, () => ListeningStat(track));
    stat.audio = track;
    stat.milliseconds += duration.inMilliseconds;
    _visitMs += duration.inMilliseconds;
    final length = track['duration'] as int;
    final threshold = length > 0 ? math.min(30000, length * 500) : 30000;
    if (!_counted && _visitMs >= threshold) {
      _counted = true;
      stat.plays++;
      stat.lastPlayed = _now();
      _currentVisit = ListeningVisit(_nextId++, track, _now(), _visitMs);
      _visits.insert(0, _currentVisit!);
      if (_visits.length > 500) _visits.removeLast();
    } else if (_currentVisit != null) {
      _currentVisit!.milliseconds = _visitMs;
    }
    _saveTimer ??= Timer(const Duration(seconds: 10), () {
      unawaited(flush());
    });
    notifyListeners();
  }

  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    await ready;
    if (!_canSave) return;
    try {
      await writeJsonSafely('${await directory()}/listening_history.json', {
        'version': 1,
        'stats': _stats.values.map((s) => s.toJson()).toList(),
        'visits': _visits.map((v) => v.toJson()).toList(),
      });
      error = null;
    } catch (_) {
      error = '听歌记录保存失败，请检查磁盘空间和权限。';
      notifyListeners();
    }
  }

  Future<void> clear() async {
    await ready;
    _stats.clear();
    _visits.clear();
    _visitMs = 0;
    _counted = false;
    _currentVisit = null;
    _canSave = true;
    await flush();
    // Recovery must not resurrect records the user explicitly cleared.
    await flush();
    notifyListeners();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}
