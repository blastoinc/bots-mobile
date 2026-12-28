import 'dart:math' show max;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Remembers where a chat was scrolled to while another one is open.
class ChatScroll extends ScrollController {
  ChatScroll() : super(keepScrollOffset: false);
  double _left = 0;

  @override
  double get initialScrollOffset => _left;

  @override
  void detach(ScrollPosition position) {
    if (position.hasPixels) _left = position.pixels;
    super.detach(position);
  }

  void toNewest() {
    _left = 0;
    if (hasClients) jumpTo(0);
  }
}

/// A chat from the newest row at the bottom up. It builds only the rows near
/// the screen, and what a person reads stays in place when rows below it come,
/// go or grow. Every row needs a [ValueKey] with its ID.
class MessageList extends BoxScrollView {
  MessageList({
    super.key,
    super.controller,
    super.padding,
    required int count,
    required IndexedWidgetBuilder row,
    required int? Function(String id) find,
  }) : delegate = SliverChildBuilderDelegate(
         row,
         childCount: count,
         findChildIndexCallback: (key) => find((key as ValueKey<String>).value),
       ),
       super(
         reverse: true,
         physics: const AlwaysScrollableScrollPhysics(),
         semanticChildCount: count,
       );
  final SliverChildDelegate delegate;

  @override
  Widget buildChildLayout(BuildContext context) => _Rows(delegate: delegate);
}

class _Rows extends SliverList {
  const _Rows({required super.delegate});

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _RenderRows(childManager: context as SliverMultiBoxAdaptorElement);
}

/// [RenderSliverList] keeps the distance to the start of the list, which is the
/// newest row here. This one keeps the rows on screen where they are.
class _RenderRows extends RenderSliverList {
  _RenderRows({required super.childManager});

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
    }
  }
}
