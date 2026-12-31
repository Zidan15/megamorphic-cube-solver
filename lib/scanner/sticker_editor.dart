import 'package:flutter/material.dart';

import '../engine/colour_scheme.dart';
import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../engine/scramble.dart';
import '../engine/validation.dart';
import '../ui/puzzle_palette.dart';
import 'color_classifier.dart';
import 'scan_geometry.dart';

/// Sticker value meaning "not scanned / unknown yet".
const int kUnknownColor = -1;

/// Display colour for a MODEL sticker value under the current colour scheme
/// (unknown → neutral gray).
Color puzzleColor(int c) => modelColour(c);

/// Physical name of a MODEL colour under the current colour scheme.
String modelColourName(int c) => c < 0 || c > 3
    ? 'Unknown'
    : physicalColourNames[currentScheme.value.toPhysical(c)];

typedef StickerValidator = ValidationResult Function(List<int> stickers);

/// Geometry of the unfolded cross net:
///
/// ```
///     U
///  L  F  R  B
///     D
/// ```
/// Each side is a 3x3 grid of cells, each cell split by its diagonals into
/// 4 triangles (0 top, 1 right, 2 bottom, 3 left).
class NetLayout {
  final Size size;
  NetLayout(this.size);

  static const double aspectRatio = 4 / 3;

  static const Map<Side, (int, int)> slots = {
    Side.U: (1, 0),
    Side.L: (0, 1),
    Side.F: (1, 1),
    Side.R: (2, 1),
    Side.B: (3, 1),
    Side.D: (1, 2),
  };

  double get sideSize {
    final s = size.width / 4;
    return s * 3 > size.height ? size.height / 3 : s;
  }

  Offset get _origin =>
      Offset((size.width - sideSize * 4) / 2, (size.height - sideSize * 3) / 2);

  /// Padding between sides (fraction of side size).
  static const double sidePad = 0.04;

  Rect sideRect(Side side) {
    final (col, row) = slots[side]!;
    final s = sideSize;
    final p = s * sidePad;
    return Rect.fromLTWH(
        _origin.dx + col * s + p, _origin.dy + row * s + p, s - 2 * p, s - 2 * p);
  }

  Rect cellRect(Side side, int cell) => cellRectIn(sideRect(side), cell);

  static Rect cellRectIn(Rect sideRect, int cell) {
    final c = sideRect.width / 3;
    final gap = c * 0.05;
    return Rect.fromLTWH(sideRect.left + (cell % 3) * c + gap,
        sideRect.top + (cell ~/ 3) * c + gap, c - 2 * gap, c - 2 * gap);
  }

  /// Centroid of a triangle (useful for tests / hit targets).
  Offset triangleCentroid(Side side, int cell, int tri) {
    final r = cellRect(side, cell);
    final d = r.width / 3;
    return r.center +
        switch (tri) {
          0 => Offset(0, -d),
          1 => Offset(d, 0),
          2 => Offset(0, d),
          _ => Offset(-d, 0),
        };
  }

  /// Triangle under [p], or null if [p] is outside every side.
  ({Side side, int cell, int tri})? hitTest(Offset p) {
    for (final side in Side.values) {
      final sr = sideRect(side);
      if (!sr.contains(p)) continue;
      final c = sr.width / 3;
      final col = ((p.dx - sr.left) / c).floor().clamp(0, 2);
      final row = ((p.dy - sr.top) / c).floor().clamp(0, 2);
      final cell = row * 3 + col;
      final center = cellRectIn(sr, cell).center;
      final d = p - center;
      final tri = d.dy.abs() >= d.dx.abs() ? (d.dy < 0 ? 0 : 2) : (d.dx > 0 ? 1 : 3);
      return (side: side, cell: cell, tri: tri);
    }
    return null;
  }
}

/// Paints one 3x3 side ([colors] has 36 entries: cell * 4 + tri).
void paintSideCells(Canvas canvas, Rect sideRect, List<int> colors,
    {Set<int> flaggedCells = const {}, bool flaggedSide = false}) {
  final fill = Paint()..style = PaintingStyle.fill;
  final seam = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = (sideRect.width / 120).clamp(0.6, 2.0)
    ..color = const Color(0xCC0E1116);
  final bg = RRect.fromRectAndRadius(
      sideRect.inflate(sideRect.width * 0.015), Radius.circular(sideRect.width * 0.05));
  canvas.drawRRect(bg, Paint()..color = const Color(0xFF0E1116));
  for (var cell = 0; cell < 9; cell++) {
    final r = NetLayout.cellRectIn(sideRect, cell);
    final c = r.center;
    final corners = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
    for (var t = 0; t < 4; t++) {
      final path = Path()
        ..moveTo(corners[t].dx, corners[t].dy)
        ..lineTo(corners[(t + 1) % 4].dx, corners[(t + 1) % 4].dy)
        ..lineTo(c.dx, c.dy)
        ..close();
      fill.color = puzzleColor(colors[cell * 4 + t]);
      canvas.drawPath(path, fill);
      canvas.drawPath(path, seam);
    }
    if (colors.sublist(cell * 4, cell * 4 + 4).every((x) => x < 0)) {
      final tp = TextPainter(
        text: TextSpan(
            text: '?',
            style: TextStyle(
                color: Colors.white54,
                fontSize: r.height * 0.45,
                fontWeight: FontWeight.w600)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
    }
    if (flaggedCells.contains(cell)) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(r.inflate(r.width * 0.06), Radius.circular(r.width * 0.12)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = (r.width * 0.09).clamp(1.5, 4.0)
            ..color = const Color(0xFFFF3B30));
    }
  }
  if (flaggedSide) {
    canvas.drawRRect(
        bg.inflate(sideRect.width * 0.02),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = const Color(0xFFFF3B30));
  }
}

/// Small read-only 3x3 preview of one side (36 triangle colours).
class SidePreview extends StatelessWidget {
  final List<int> colors;
  final double size;
  const SidePreview({super.key, required this.colors, this.size = 96})
      : assert(colors.length == 36);

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _SidePainter(colors)),
      );
}

class _SidePainter extends CustomPainter {
  final List<int> colors;
  _SidePainter(this.colors);
  @override
  void paint(Canvas canvas, Size size) =>
      paintSideCells(canvas, Offset.zero & size, colors);
  @override
  bool shouldRepaint(_SidePainter old) => old.colors != colors;
}

class _NetPainter extends CustomPainter {
  final List<int> stickers;
  final List<StickerIssue> issues;
  final TextStyle labelStyle;
  _NetPainter(this.stickers, this.issues, this.labelStyle);

  @override
  void paint(Canvas canvas, Size size) {
    final layout = NetLayout(size);
    for (final side in Side.values) {
      final rect = layout.sideRect(side);
      final sideIssues = issues.where((i) => i.side == side);
      paintSideCells(
        canvas,
        rect,
        stickers.sublist(side.index * 36, side.index * 36 + 36),
        flaggedCells: {for (final i in sideIssues) if (i.cell != null) i.cell!},
        flaggedSide: sideIssues.any((i) => i.cell == null),
      );
      final tp = TextPainter(
        text: TextSpan(text: side.name, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      // Side name in a small pill on the side's top-left corner.
      final pill = Rect.fromLTWH(rect.left - 2, rect.top - 2, tp.width + 8,
          tp.height + 2);
      canvas.drawRRect(
          RRect.fromRectAndRadius(pill, const Radius.circular(6)),
          Paint()..color = const Color(0xE60E1116));
      tp.paint(canvas, pill.topLeft + const Offset(4, 1));
    }
  }

  @override
  bool shouldRepaint(_NetPainter old) =>
      old.stickers != stickers || old.issues != issues;
}

/// Manual sticker editor: all 6 sides as an unfolded net, a 4-colour
/// palette, and validation.
///
/// * Tap a triangle to paint it with the selected colour.
/// * Long-press a cell to paint all 4 of its triangles.
/// * "Check and solve" runs [validator] (default [reconstructState]); on
///   success [onStateReady] is called, otherwise the flagged cells are
///   outlined in red and the messages listed.
class StickerEditor extends StatefulWidget {
  const StickerEditor({
    super.key,
    this.initialStickers,
    required this.onStateReady,
    this.onChanged,
    this.onRescanSide,
    this.validator = reconstructState,
  });

  /// 216 colours (see StickerIndex); [kUnknownColor] for unknown. Defaults
  /// to the solved puzzle.
  final List<int>? initialStickers;

  /// Called with the reconstructed, validated state.
  final void Function(MorphixState state) onStateReady;

  /// Called after every edit with a copy of the 216 stickers.
  final ValueChanged<List<int>>? onChanged;

  /// When set, issues offer a "Rescan" action for their side.
  final ValueChanged<Side>? onRescanSide;

  final StickerValidator validator;

  static const Key netKey = Key('sticker-net');
  static Key paletteKey(int color) => Key('palette-$color');

  @override
  State<StickerEditor> createState() => StickerEditorState();
}

class StickerEditorState extends State<StickerEditor> {
  late List<int> _stickers;
  final List<List<int>> _undo = [];
  int _brush = kRed;
  List<StickerIssue> _issues = const [];
  String? _error;
  bool _validating = false;

  List<int> get stickers => List.unmodifiable(_stickers);

  @override
  void initState() {
    super.initState();
    _stickers = List.of(widget.initialStickers ?? MorphixState.solvedStickers);
    assert(_stickers.length == StickerIndex.total);
  }

  void _commit(List<int> next, {bool clearIssues = false}) {
    _undo.add(_stickers);
    if (_undo.length > 100) _undo.removeAt(0);
    setState(() {
      _stickers = next;
      _error = null;
      if (clearIssues) _issues = const [];
    });
    widget.onChanged?.call(List.of(next));
  }

  void _paint(Side side, int cell, Iterable<int> tris) {
    final next = List.of(_stickers);
    var changed = false;
    for (final t in tris) {
      final i = StickerIndex.of(side, cell, t);
      if (next[i] != _brush) {
        next[i] = _brush;
        changed = true;
      }
    }
    if (changed) _commit(next);
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    setState(() => _stickers = _undo.removeLast());
    widget.onChanged?.call(List.of(_stickers));
  }

  Future<void> _validate() async {
    final unknown = _stickers.where((c) => c < 0).length;
    if (unknown > 0) {
      setState(() {
        _error = '$unknown triangles are not set yet (shown gray with "?"). '
            'Scan or paint them first.';
        _issues = [
          for (final s in Side.values)
            for (var c = 0; c < 9; c++)
              if (List.generate(4, (t) => _stickers[StickerIndex.of(s, c, t)])
                  .any((x) => x < 0))
                StickerIssue(s, c, 'Colour not set')
        ];
      });
      return;
    }
    setState(() {
      _validating = true;
      _error = null;
    });
    // Let the progress indicator render before the (synchronous) solve.
    await Future<void>.delayed(Duration.zero);
    ValidationResult result;
    try {
      result = widget.validator(List.of(_stickers));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _validating = false;
        _error = 'The check stopped with an error: $e';
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _validating = false;
      _issues = result.issues;
    });
    final state = result.state;
    if (result.isValid && state != null) {
      widget.onStateReady(state);
    } else if (result.issues.isEmpty) {
      setState(() => _error = 'Turning the puzzle can never give '
          'these colours. Check the sides you scanned.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final counts = List.filled(4, 0);
    for (final c in _stickers) {
      if (c >= 0 && c < 4) counts[c]++;
    }
    return LayoutBuilder(builder: (context, constraints) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Tap a triangle to paint it. Hold a square to fill it. '
                  'Wedges and face centres have one colour. Diamonds and tips '
                  'are split diagonally into two.',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                Text(
                  'The diamond in the middle of each side: ${sideLegend(currentScheme.value)}',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                Card(
                  margin: EdgeInsets.zero,
                  color: scheme.surfaceContainerHigh,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: AspectRatio(
                      aspectRatio: NetLayout.aspectRatio,
                      child: LayoutBuilder(builder: (context, c) {
                        final layout = NetLayout(c.biggest);
                        return GestureDetector(
                          key: StickerEditor.netKey,
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) {
                            final h = layout.hitTest(d.localPosition);
                            if (h != null) _paint(h.side, h.cell, [h.tri]);
                          },
                          onLongPressStart: (d) {
                            final h = layout.hitTest(d.localPosition);
                            if (h != null) _paint(h.side, h.cell, [0, 1, 2, 3]);
                          },
                          child: CustomPaint(
                            size: c.biggest,
                            painter: _NetPainter(
                              _stickers,
                              _issues,
                              theme.textTheme.labelSmall!.copyWith(
                                  color: Colors.white70,
                                  fontWeight: FontWeight.w700),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _Palette(
                  brush: _brush,
                  counts: counts,
                  onSelect: (c) => setState(() => _brush = c),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _commit(
                          sampleScrambleState().stickers,
                          clearIssues: true),
                      icon: const Icon(Icons.shuffle),
                      label: const Text('Load an example'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _commit(
                          List.of(MorphixState.solvedStickers),
                          clearIssues: true),
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('Reset to solved'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _undo.isEmpty ? null : _undoLast,
                      icon: const Icon(Icons.undo),
                      label: const Text('Undo'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52)),
                  onPressed: _validating ? null : _validate,
                  icon: _validating
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.check_circle_outline),
                  label: const Text('Check and solve'),
                ),
                if (_error != null || _issues.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _IssuesCard(
                    error: _error,
                    issues: _issues,
                    onRescanSide: widget.onRescanSide,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _Palette extends StatelessWidget {
  final int brush;
  final List<int> counts;
  final ValueChanged<int> onSelect;
  const _Palette(
      {required this.brush, required this.counts, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var c = 0; c < 4; c++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Material(
                key: StickerEditor.paletteKey(c),
                color: puzzleColor(c),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                      color: brush == c ? scheme.onSurface : Colors.transparent,
                      width: 3),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onSelect(c),
                  child: SizedBox(
                    height: 56,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (brush == c)
                              const Padding(
                                padding: EdgeInsets.only(right: 4),
                                child: Icon(Icons.brush,
                                    size: 16, color: Colors.black87),
                              ),
                            Text(modelColourName(c),
                                style: const TextStyle(
                                    color: Colors.black87,
                                    fontWeight: FontWeight.w700)),
                          ],
                        ),
                        Text(
                          '${counts[c]} of 54',
                          style: TextStyle(
                              fontSize: 12,
                              color: counts[c] == 54
                                  ? Colors.black54
                                  : const Color(0xFF7A0000),
                              fontWeight: counts[c] == 54
                                  ? FontWeight.w500
                                  : FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _IssuesCard extends StatelessWidget {
  final String? error;
  final List<StickerIssue> issues;
  final ValueChanged<Side>? onRescanSide;
  const _IssuesCard({this.error, required this.issues, this.onRescanSide});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shown = issues.take(30).toList();
    return Card(
      margin: EdgeInsets.zero,
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: Icon(Icons.error_outline, color: scheme.onErrorContainer),
              title: Text(
                error ??
                    '${issues.length} problem${issues.length == 1 ? '' : 's'} '
                        'found: fix the squares outlined in red',
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: scheme.onErrorContainer),
              ),
            ),
            for (final i in shown)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                leading: CircleAvatar(
                  radius: 14,
                  backgroundColor: scheme.error,
                  child: Text(i.side.name,
                      style: TextStyle(
                          color: scheme.onError,
                          fontSize: 12,
                          fontWeight: FontWeight.w700)),
                ),
                title: Text(
                  '${i.side.longName}'
                  '${i.cell == null ? '' : ' · square ${i.cell! + 1}'}',
                  style: TextStyle(
                      color: scheme.onErrorContainer,
                      fontWeight: FontWeight.w600),
                ),
                subtitle: Text(i.message,
                    style: TextStyle(color: scheme.onErrorContainer)),
                trailing: onRescanSide == null
                    ? null
                    : TextButton(
                        onPressed: () => onRescanSide!(i.side),
                        child: const Text('Rescan'),
                      ),
              ),
            if (issues.length > shown.length)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text('…and ${issues.length - shown.length} more',
                    style: TextStyle(color: scheme.onErrorContainer)),
              ),
          ],
        ),
      ),
    );
  }
}
