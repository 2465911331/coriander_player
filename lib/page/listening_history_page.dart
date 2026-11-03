import 'dart:io';
import 'package:flutter/material.dart';
import '../library/audio_library.dart';
import '../play_service/listening_history.dart';
import '../play_service/play_service.dart';
import '../utils.dart';
import 'page_scaffold.dart';

class ListeningHistoryPage extends StatelessWidget {
  const ListeningHistoryPage({super.key, this.history});
  final ListeningHistory? history;

  @override
  Widget build(BuildContext context) {
    final data = history ?? PlayService.instance.playbackService.history;
    return ListenableBuilder(
        listenable: data,
        builder: (context, _) {
          final ranking = data.stats.where((s) => s.plays > 0).toList()
            ..sort((a, b) {
              final count = b.plays.compareTo(a.plays);
              return count != 0
                  ? count
                  : (b.lastPlayed ?? DateTime(1970))
                      .compareTo(a.lastPlayed ?? DateTime(1970));
            });
          return DefaultTabController(
              length: 2,
              child: PageScaffold(
                title: '听歌记录',
                subtitle: '从本版开始记录 · 仅保存在本机',
                actions: [
                  IconButton(
                      tooltip: '清空听歌记录',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (context) => AlertDialog(
                                    title: const Text('清空听歌记录？'),
                                    content: const Text(
                                        '播放次数、听歌时长和历史记录将被清空，音乐文件和歌单不受影响。'),
                                    actions: [
                                      TextButton(
                                          onPressed: () =>
                                              Navigator.pop(context, false),
                                          child: const Text('取消')),
                                      FilledButton(
                                          onPressed: () =>
                                              Navigator.pop(context, true),
                                          child: const Text('清空'))
                                    ]));
                        if (confirmed == true) await data.clear();
                      })
                ],
                body: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Card(
                          child: Padding(
                              padding: const EdgeInsets.all(16),
                              child:
                                  Wrap(spacing: 28, runSpacing: 12, children: [
                                Text('累计播放 ${data.totalPlays} 次',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                Text(
                                    '听歌时长 ${Duration(milliseconds: data.totalMilliseconds).toStringHMMSS()}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                Text('听过 ${data.stats.length} 首',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                              ]))),
                      const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text(
                              '实际听满30秒计一次；不足60秒的短曲听满一半计一次。暂停、拖动进度不增加时长。最近保留500条记录。')),
                      if (data.error != null)
                        Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(data.error!,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error))),
                      const TabBar(
                          tabs: [Tab(text: '最近播放'), Tab(text: '最常播放')]),
                      Expanded(
                          child: TabBarView(children: [
                        _list(
                            context,
                            data.visits
                                .map((v) => (
                                      v.audio,
                                      '${_date(v.at)} · 已听 ${Duration(milliseconds: v.milliseconds).toStringHMMSS()}'
                                    ))
                                .toList()),
                        _list(
                            context,
                            ranking
                                .map((s) => (
                                      s.audio,
                                      '${s.plays} 次 · 累计 ${Duration(milliseconds: s.milliseconds).toStringHMMSS()}'
                                    ))
                                .toList()),
                      ])),
                    ]),
              ));
        });
  }

  String _date(DateTime time) {
    final t = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Widget _list(
      BuildContext context, List<(Map<String, dynamic>, String)> rows) {
    if (rows.isEmpty) return const Center(child: Text('还没有听歌记录，播放一首喜欢的歌吧'));
    return ListView.builder(
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final (audio, description) = rows[index];
          Future<void> play({bool next = false}) async {
            if (!await File(audio['path'] as String).exists()) {
              showTextOnSnackBar('歌曲文件已移动或删除，请先刷新音乐库');
              return;
            }
            final matches = AudioLibrary.instance.audioCollection
                .where((a) => a.path == audio['path']);
            final song = matches.isNotEmpty
                ? matches.first
                : Audio(
                    audio['title'] as String,
                    audio['artist'] as String,
                    audio['album'] as String,
                    0,
                    audio['duration'] as int,
                    null,
                    null,
                    audio['path'] as String,
                    0,
                    0,
                    'history');
            final playback = PlayService.instance.playbackService;
            if (next) {
              playback.addToNext(song);
            } else {
              playback.play(0, [song]);
            }
          }

          return MenuAnchor(
              menuChildren: [
                MenuItemButton(
                    onPressed: () => play(next: true),
                    child: const Text('下一首播放'))
              ],
              builder: (context, menu, _) => GestureDetector(
                  onSecondaryTapDown: (details) =>
                      menu.open(position: details.localPosition),
                  child: ListTile(
                    leading: const Icon(Icons.music_note_rounded),
                    title: Text(audio['title'] as String,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                        '${audio['artist']} · ${audio['album']}\n$description',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    isThreeLine: true,
                    onTap: () => play(),
                    trailing: IconButton(
                        tooltip: '下一首播放',
                        icon: const Icon(Icons.playlist_play),
                        onPressed: () => play(next: true)),
                  )));
        });
  }
}
