// Anchor an expanded collection projection across edits and drawer visits.
// The session keeps IDs and a fractional row, never nodes or request data.
part of 'package:getman/features/collections/presentation/widgets/collections_list.dart';

// TreeView recycles a slot by index. Scope the key to this list and
// workspace so a focused or pressed row can move across slots, without
// transferring that action to a second drawer or another branch.
class _TreeRowKey extends GlobalKey<State<StatefulWidget>> {
  const new(this.owner, this.opening, this.id) : super.constructor();
  final _CollectionsListState owner;
  final Object opening;
  final Object id;

  @override
  bool operator ==(Object other) =>
      other is _TreeRowKey &&
      identical(owner, other.owner) &&
      identical(opening, other.opening) &&
      id == other.id;
  @override
  int get hashCode =>
      Object.hash(identityHashCode(owner), identityHashCode(opening), id);
}

// Keep only visible row IDs and the distance from the leading row. An
// entire folder can disappear while the next request is still being read.
class _TreePlace {
  const new(this.offset, this.rows);
  static const top = _TreePlace(0, {});

  final double offset;
  final Map<Object, int> rows;
}

extension on List<TreeViewNode<_TreeItem>> {
  // Visit only expanded rows, in displayed order, stopping as soon as the
  // position is known. Never flatten the tree or walk it on scroll events.
  void _visitRows(bool Function(_TreeItem, int) visit) {
    var index = 0;
    bool walk(List<TreeViewNode<_TreeItem>> rows) {
      for (final row in rows) {
        if (visit(row.content, index++)) return true;
        if (row.isExpanded && walk(row.children)) return true;
      }
      return false;
    }

    walk(this);
  }

  _TreePlace _placeAt(double offset, double viewportRows) {
    if (offset <= 0) return _TreePlace.top;
    if (isEmpty) return _TreePlace(offset, const {});
    final start = offset.floor();
    final end = (offset + viewportRows).ceil();
    final visible = <Object, int>{};
    _visitRows((item, index) {
      if (index >= start) visible[item.rowId] = index - start;
      return index + 1 >= end;
    });
    return _TreePlace(offset, visible);
  }

  double _offsetFor(_TreePlace place, {required bool queryChanged}) {
    if (isEmpty) return 0;
    final fallback = queryChanged ? 0.0 : place.offset;
    if (place.rows.isEmpty) return fallback;
    var distance = place.rows.length;
    int? start;
    _visitRows((item, index) {
      final prior = place.rows[item.rowId];
      if (prior == null || prior >= distance) return false;
      distance = prior;
      start = index - prior;
      return prior == 0;
    });
    final next = start;
    if (next == null) return fallback;
    return next < 0 ? 0 : next + place.offset.remainder(1);
  }

  // A focused InkWell can keep its row alive after it leaves the tree.
  // Release only that row. Never refocus a neighbor or the search field.
  void _releaseRemovedFocus(_CollectionsListState owner) {
    final focus = FocusManager.instance.primaryFocus;
    final active = focus?.context;
    if (active == null || !active.mounted) return;
    active.visitAncestorElements((element) {
      final key = element.widget.key;
      if (key is! _TreeRowKey) return true;
      if (identical(key.owner, owner) && _visibleRowIndexOf(key.id) == null) {
        focus!.unfocus();
      }
      return false;
    });
  }

  int? _visibleRowIndexOf(Object id) {
    int? result;
    _visitRows((item, index) {
      if (item.rowId != id) return false;
      result = index;
      return true;
    });
    return result;
  }
}
