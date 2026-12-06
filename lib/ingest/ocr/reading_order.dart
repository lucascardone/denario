/// A recognized line of text with its bounding box in image coordinates
/// (origin top-left, y grows downwards). Plugin-agnostic so the reading-order
/// logic can be unit tested without ML Kit.
class OcrLine {
  const OcrLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get height => (bottom - top).abs();
  double get centerY => (top + bottom) / 2;

  @override
  String toString() => 'OcrLine("$text", $left,$top,$right,$bottom)';
}

/// Rebuilds the text of a scanned receipt in reading order.
///
/// Lines whose vertical centers are close (same visual row, e.g. the label
/// "Monto" on the left and "$ 1.500" on the right) are joined left-to-right
/// with [columnSeparator]; rows are joined top-to-bottom with `\n`.
///
/// Two lines share a row when the distance between their vertical centers is
/// at most half the height of the shorter one (compared against the running
/// average of the row, which tolerates a slight skew).
String joinLinesInReadingOrder(
  List<OcrLine> lines, {
  String columnSeparator = ' ',
}) {
  final candidates = [
    for (final l in lines)
      if (l.text.trim().isNotEmpty) l,
  ];
  if (candidates.isEmpty) return '';

  candidates.sort((a, b) {
    final byCenter = a.centerY.compareTo(b.centerY);
    return byCenter != 0 ? byCenter : a.left.compareTo(b.left);
  });

  final rows = <_Row>[];
  for (final line in candidates) {
    final row = rows.isEmpty ? null : rows.last;
    if (row != null && row.accepts(line)) {
      row.add(line);
    } else {
      rows.add(_Row(line));
    }
  }

  return rows
      .map((r) {
        r.lines.sort((a, b) => a.left.compareTo(b.left));
        return r.lines.map((l) => l.text.trim()).join(columnSeparator);
      })
      .join('\n');
}

class _Row {
  _Row(OcrLine first) {
    add(first);
  }

  final List<OcrLine> lines = [];
  double _sumCenter = 0;
  double _sumHeight = 0;

  double get _center => _sumCenter / lines.length;
  double get _height => _sumHeight / lines.length;

  void add(OcrLine l) {
    lines.add(l);
    _sumCenter += l.centerY;
    _sumHeight += l.height;
  }

  bool accepts(OcrLine l) {
    final minHeight = l.height < _height ? l.height : _height;
    return (l.centerY - _center).abs() <= minHeight / 2;
  }
}
