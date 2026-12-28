import 'dart:math' show max;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Remembers where a chat was scrolled to while another one is open.
class ChatScroll extends ScrollController {
  ChatScroll() : super(keepScrollOffset: false);
  double _left = 0;

  /// The lowest row on screen, its place and the row above it, unless the chat
  /// follows new ones. The heights of the rows below it may be unknown, so the
  /// scroll position alone does not lead back to it.
  ({String id, double start, double end, String? above})? _row;

  @override
  double get initialScrollOffset => _left;

  @override
  void detach(ScrollPosition position) {
    if (position.hasPixels) _left = position.pixels;
    super.detach(position);
  }

  void toNewest() {
    _left = 0;
    _row = null;
    if (hasClients) jumpTo(0);
  }
}

/// A chat from the newest row at the bottom up. It builds only the rows near
/// the screen, and what a person reads stays in place when rows below it come,
/// go or grow. Every row needs a [ValueKey] with its ID.
class MessageList extends BoxScrollView {
  MessageList({
    super.key,
    super.padding,
    required this.scroll,
    required this.ids,
    required IndexedWidgetBuilder row,
  }) : delegate = SliverChildBuilderDelegate(
         row,
         childCount: ids.length,
         findChildIndexCallback: (key) {
           final index = ids.indexOf((key as ValueKey<String>).value);
           return index < 0 ? null : index;
         },
       ),
       super(
         controller: scroll,
         reverse: true,
         physics: const AlwaysScrollableScrollPhysics(),
         semanticChildCount: ids.length,
       );
  final ChatScroll scroll;

  /// The IDs of all rows, the newest first.
  final List<String> ids;
  final SliverChildDelegate delegate;

  @override
  Widget buildChildLayout(BuildContext context) =>
      _Rows(scroll, ids, delegate: delegate);
}

class _Rows extends SliverList {
  const _Rows(this.scroll, this.ids, {required super.delegate});
  final ChatScroll scroll;
  final List<String> ids;

  @override
  RenderSliverList createRenderObject(BuildContext context) => _RenderRows(
    scroll,
    ids,
    childManager: context as SliverMultiBoxAdaptorElement,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderRows renderObject) {
    renderObject
      ..scroll = scroll
      ..ids = ids;
  }
}

/// [RenderSliverList] keeps the distance to the start of the list, which is the
/// newest row here. This one keeps the rows on screen where they are.
class _RenderRows extends RenderSliverList {
  _RenderRows(this.scroll, this.ids, {required super.childManager});
  ChatScroll scroll;
  List<String> ids;

  /// This close to the newest row, the list follows new ones.
  static const _follow = 48.0;

  /// The rows from the lowest one on screen up, with their places after the
  /// last layout.
  var _shown = <({RenderBox row, int index, double start, double end})>[];

  SliverMultiBoxAdaptorParentData _data(RenderBox row) =>
      row.parentData! as SliverMultiBoxAdaptorParentData;

  double _end(RenderBox row) => childScrollOffset(row)! + paintExtentOf(row);

  /// Rows without a place are built again, starting from the first with one.
  void _displace(RenderBox? end) {
    var row = firstChild;
    while (row != null && row != end) {
      _data(row).layoutOffset = null;
      row = childAfter(row);
    }
  }

  @override
  void performLayout() {
    final offset = constraints.scrollOffset;
    // The lowest of them that is still there stays in its place.
    final kept = offset <= _follow
        ? null
        : _shown
              .where((v) => v.row.parent == this && !_data(v.row).keptAlive)
              .firstOrNull;
    if (scroll._row case final row?
        when kept == null &&
            offset > _follow &&
            (firstChild == null || _shown.isNotEmpty)) {
      // The chat opens again where it was left, or a reply that filled the
      // screen just became a message. The row above still has its place then.
      final same = ids.indexOf(row.id);
      final index = same < 0 && row.above != null
          ? ids.indexOf(row.above!)
          : same;
      if (index >= 0) {
        _shown = [];
        collectGarbage(childCount, 0);
        addInitialChild(
          index: index,
          layoutOffset: same < 0 ? row.end : row.start,
        );
      }
    }
    if (kept != null && indexOf(kept.row) != kept.index) {
      // Rows came or went below. Their heights are not known yet, so the list
      // is laid out from this row.
      _displace(kept.row);
      _data(kept.row).layoutOffset = kept.start;
    } else if (offset == 0 && firstChild != null && indexOf(firstChild!) > 0) {
      // Back at the newest row from further up.
      _displace(null);
    }
    super.performLayout();
    var moved = geometry!.scrollOffsetCorrection ?? 0.0;
    if (moved != 0) {
      // The whole list moves, and is laid out again.
      _shown = [
        for (final v in _shown)
          (
            row: v.row,
            index: v == kept ? indexOf(v.row) : v.index,
            start: v.start + moved,
            end: v.end + moved,
          ),
      ];
      return;
    }
    if (kept != null && kept.row.parent == this) {
      moved = max(_end(kept.row) - kept.end, -offset);
    }
    _shown = [];
    for (var row = firstChild; row != null; row = childAfter(row)) {
      final end = _end(row);
      if (end > offset + moved) {
        _shown.add((
          row: row,
          index: indexOf(row),
          start: childScrollOffset(row)!,
          end: end,
        ));
      }
    }
    if (moved.abs() > .01) {
      geometry = SliverGeometry(scrollOffsetCorrection: moved);
      return;
    }
    final lowest = _shown.firstOrNull;
    scroll._row = lowest == null || offset <= _follow
        ? null
        : (
            id: ids[lowest.index],
            start: lowest.start,
            end: lowest.end,
            above: ids.elementAtOrNull(lowest.index + 1),
          );
  }
}
