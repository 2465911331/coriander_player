import 'package:flutter/material.dart';
import '../app_design.dart';
import '../library/audio_library.dart';
import 'library_card.dart';
import 'song_list_item.dart';

class ReorderableQueue extends StatelessWidget {
  const ReorderableQueue(
      {super.key,
      required this.items,
      required this.current,
      required this.playing,
      required this.onPlay,
      required this.onNext,
      required this.onReorder,
      this.controller});
  final List<Audio> items;
  final int current;
  final bool playing;
  final ValueChanged<int> onPlay, onNext;
  final ReorderCallback onReorder;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final seen = <String, int>{};
    final keys = [
      for (final audio in items)
        ValueKey(
            '${audio.path}#${seen.update(audio.path, (n) => n + 1, ifAbsent: () => 0)}')
    ];
    return ReorderableListView.builder(
      key: const PageStorageKey('playback-queue'),
      scrollController: controller,
      padding: const EdgeInsets.all(8),
      itemExtent: AppDesign.songExtent(context),
      buildDefaultDragHandles: false,
      onReorder: onReorder,
      itemCount: items.length,
      itemBuilder: (context, index) {
        final audio = items[index];
        return MenuAnchor(
            key: keys[index],
            menuChildren: [
              MenuItemButton(
                  onPressed: () => onNext(index),
                  leadingIcon: const Icon(Icons.playlist_play),
                  child: const Text('下一首播放')),
              MenuItemButton(
                  onPressed:
                      index == 0 ? null : () => onReorder(index, index - 1),
                  leadingIcon: const Icon(Icons.arrow_upward),
                  child: const Text('向上移动')),
              MenuItemButton(
                  onPressed: index == items.length - 1
                      ? null
                      : () => onReorder(index, index + 2),
                  leadingIcon: const Icon(Icons.arrow_downward),
                  child: const Text('向下移动')),
            ],
            builder: (context, menu, _) => SongListItem(
                  title: audio.title,
                  subtitle: audio.artist,
                  artwork: LibraryArtwork(
                      identity: audio,
                      seed: audio.album,
                      load: () => audio.cover),
                  current: current == index,
                  playing: playing && current == index,
                  onTap: () => onPlay(index),
                  onSecondaryTapDown: (details) =>
                      menu.open(position: details.localPosition),
                  action: ReorderableDragStartListener(
                      index: index,
                      child: Tooltip(
                          message: '拖动调整顺序',
                          child: SizedBox(
                              width: 40,
                              height: 48,
                              child: Icon(Icons.drag_handle_rounded,
                                  semanticLabel: '拖动排序第${index + 1}首')))),
                ));
      },
    );
  }
}
