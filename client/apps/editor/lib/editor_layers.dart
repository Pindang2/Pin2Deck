import 'package:pin2deck_core/pin2deck_core.dart';

enum LayerMove { forward, backward, front, back }

typedef LayerListEntry = ({String? groupId, List<WidgetLayout> members});

List<LayerListEntry> layerListEntries(List<WidgetLayout> items) {
  final entries = <LayerListEntry>[];
  final groups = <String, List<WidgetLayout>>{};
  for (final item in items.reversed) {
    final id = item.layer.groupId;
    if (id == null) {
      entries.add((groupId: null, members: [item]));
      continue;
    }
    groups
        .putIfAbsent(id, () {
          final members = <WidgetLayout>[];
          entries.add((groupId: id, members: members));
          return members;
        })
        .add(item);
  }
  return entries;
}

Set<String> expandGroupSelection(List<WidgetLayout> items, Set<String> ids) {
  final groups = {
    for (final item in items)
      if (ids.contains(item.id)) ?item.layer.groupId,
  };
  return {
    for (final item in items)
      if (ids.contains(item.id) || groups.contains(item.layer.groupId)) item.id,
  };
}

Set<String> selectLayer(
  List<WidgetLayout> items,
  Set<String> selected,
  String id, {
  required bool toggle,
  required bool individual,
}) {
  final group = expandGroupSelection(items, {id});
  if (individual && group.length > 1) {
    if (selected.containsAll(group)) {
      return {...selected.difference(group), id};
    }
    return selected.contains(id)
        ? selected.difference({id})
        : {...selected, id};
  }
  if (!toggle) return group;
  return selected.containsAll(group)
      ? selected.difference(group)
      : {...selected, ...group};
}

Set<String> fullySelectedGroups(
  List<WidgetLayout> items,
  Set<String> selected,
) {
  final groups = {
    for (final item in items)
      if (selected.contains(item.id)) ?item.layer.groupId,
  };
  for (final item in items) {
    if (!selected.contains(item.id)) groups.remove(item.layer.groupId);
  }
  return groups;
}

List<WidgetLayout> movableLayers(
  List<WidgetLayout> items,
  Set<String> selected,
) {
  final selectedGroups = fullySelectedGroups(items, selected);
  final lockedGroups = {
    for (final item in items)
      if (item.layer.locked && selectedGroups.contains(item.layer.groupId))
        item.layer.groupId,
  };
  return [
    for (final item in items)
      if (selected.contains(item.id) &&
          !item.layer.locked &&
          !lockedGroups.contains(item.layer.groupId))
        item,
  ];
}

List<WidgetLayout> reorderLayerEntries(
  List<WidgetLayout> items,
  List<LayerListEntry> entries,
  int from,
  int to,
) {
  final destination = to > from ? to - 1 : to;
  if (destination == from) return items;
  final moved = entries[from].members;
  final movedIds = {for (final item in moved) item.id};
  final remaining = [
    for (final item in items.reversed)
      if (!movedIds.contains(item.id)) item,
  ];
  final following = to == entries.length ? null : entries[to].members.first.id;
  final index = following == null
      ? remaining.length
      : remaining.indexWhere((item) => item.id == following);
  remaining.insertAll(index, moved);
  return remaining.reversed.toList();
}

List<WidgetLayout> reorderGroupMembers(
  List<WidgetLayout> items,
  String groupId,
  int from,
  int to,
) {
  final destination = to > from ? to - 1 : to;
  if (destination == from) return items;
  final members = [
    for (final item in items.reversed)
      if (item.layer.groupId == groupId) item,
  ];
  members.insert(destination, members.removeAt(from));
  var index = members.length - 1;
  return [
    for (final item in items)
      if (item.layer.groupId == groupId) members[index--] else item,
  ];
}

List<WidgetLayout> moveLayers(
  List<WidgetLayout> items,
  Set<String> selected,
  LayerMove move,
) {
  bool picked(WidgetLayout item) => selected.contains(item.id);
  if (move == LayerMove.front || move == LayerMove.back) {
    final unselected = items.where((item) => !picked(item));
    final moving = items.where(picked);
    return move == LayerMove.front
        ? [...unselected, ...moving]
        : [...moving, ...unselected];
  }

  final result = [...items];
  final towardFront = move == LayerMove.forward;
  final step = towardFront ? -1 : 1;
  for (
    var i = towardFront ? items.length - 2 : 1;
    i >= 0 && i < items.length;
    i += step
  ) {
    final next = i - step;
    if (picked(result[i]) && !picked(result[next])) {
      final item = result[i];
      result[i] = result[next];
      result[next] = item;
    }
  }
  return result;
}
