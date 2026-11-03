class QueueEdit<T> {
  const QueueEdit(this.items, this.current);
  final List<T> items;
  final int current;
}

QueueEdit<T> moveQueueItem<T>(List<T> items, int current, int from, int to) {
  if (current < 0 ||
      current >= items.length ||
      from < 0 ||
      from >= items.length ||
      to < 0 ||
      to > items.length) {
    throw RangeError('Invalid queue index');
  }
  final indices = List.generate(items.length, (i) => i);
  if (to > from) to--;
  indices.insert(to, indices.removeAt(from));
  return QueueEdit(
      indices.map((i) => items[i]).toList(), indices.indexOf(current));
}

QueueEdit<T> insertQueueNext<T>(
    List<T> items, int current, T item, String Function(T) identity) {
  if (items.isEmpty) return QueueEdit([item], 0);
  if (current < 0 || current >= items.length) {
    throw RangeError.index(current, items);
  }
  final indices = List.generate(items.length, (i) => i)
      .where((i) => i == current || identity(items[i]) != identity(item))
      .toList();
  final active = indices.indexOf(current);
  final result = indices.map((i) => items[i]).toList();
  result.insert(active + 1, item);
  return QueueEdit(result, active);
}
