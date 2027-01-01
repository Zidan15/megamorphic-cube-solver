/// Piece-based 3D editor: confirm / fix a scanned Mastermorphix on a 3D
/// model in its REAL shape, one piece at a time.
library;


import 'package:flutter/material.dart';

import '../engine/assignment.dart';
import '../engine/colour_scheme.dart';
import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../engine/scramble.dart';
import '../guide/guide_screen.dart';
import '../scanner/scan_geometry.dart' show centerPhysical, diamondName;
import '../ui/puzzle_palette.dart';
import '../ui/settings.dart';
import '../visualizer/morphix_painter.dart';
import 'layout_picker.dart';
import 'piece_icon.dart';

/// Physical colour name of a MODEL colour under the current layout.
String physicalNameOfModel(int model) => model < 0 || model > 3
    ? 'Unknown'
    : physicalColourNames[currentScheme.value.toPhysical(model)];

class PieceEditorScreen extends StatefulWidget {
  const PieceEditorScreen({
    super.key,
    required this.initialModelStickers,
    required this.onSolve,
    this.fromScan = false,
    this.wedgeLeans = const {},
  });

  /// 216 MODEL sticker colours (-1 = unknown), see `StickerIndex`.
  final List<int> initialModelStickers;

  /// True when the stickers came from the scanner, so leaving the screen
  /// throws a scan away and Back asks first.
  final bool fromScan;

  /// Which way the scanned wedges lean, see
  /// [PuzzleAssignment.withWedgeLeans].
  final Map<Vec3, (int, double)> wedgeLeans;

  /// Called with a guaranteed-solvable state when the user taps Solve.
  final void Function(MorphixState solvable) onSolve;

  @override
  State<PieceEditorScreen> createState() => PieceEditorScreenState();
}

class PieceEditorScreenState extends State<PieceEditorScreen> {
  late PuzzleAssignment _assignment;
  late PuzzleAssignment _initialAssignment;
  final List<PuzzleAssignment> _undo = [];
  late AssignmentReport _report;
  Vec3? _selected;
  bool _showIssues = false;

  final MorphixCamera _camera = MorphixCamera();

  PuzzleAssignment get assignment => _assignment;
  AssignmentReport get report => _report;
  Vec3? get selectedSlot => _selected;

  /// Pieces the scanner never saw; solving waits until each is checked.
  Set<Vec3> get unscannedSlots => _assignment.unscannedSlots;

  /// Pieces the scanner saw but was unsure about (do not block solving).
  Set<Vec3> get unsureSlots => _assignment.unsureSlots;

  bool get canSolve => unscannedSlots.isEmpty;

  @override
  void initState() {
    super.initState();
    _assignment = widget.initialModelStickers.length == StickerIndex.total
        ? PuzzleAssignment.guessFromStickers(
            widget.initialModelStickers,
          ).withWedgeLeans(widget.wedgeLeans)
        : PuzzleAssignment.solved();
    _initialAssignment = _assignment;
    _report = _assignment.validate(physicalNameOfModel);
    currentScheme.addListener(_onScheme);
  }

  @override
  void dispose() {
    currentScheme.removeListener(_onScheme);
    _camera.dispose();
    super.dispose();
  }

  void _onScheme() => setState(() {
    _report = _assignment.validate(physicalNameOfModel);
  });

  void _set(PuzzleAssignment a, {bool undoable = true}) {
    final marks = a.uncertainSlots.length != _assignment.uncertainSlots.length;
    if (a == _assignment && !marks) return;
    setState(() {
      if (undoable) _undo.add(_assignment);
      _assignment = a;
      _report = a.validate(physicalNameOfModel);
    });
  }

  /// Slots needing attention: validation problems and low-confidence guesses.
  List<Vec3> get attentionSlots {
    final set = {..._report.slots, ..._assignment.uncertainSlots};
    return [
      for (final p in MorphixState.homes)
        if (set.contains(p)) p,
    ];
  }

  // ------------------------------------------------------------ actions

  void selectSlot(Vec3? slot) => setState(() => _selected = slot);

  void applyOption(SlotOption option) =>
      _set(_assignment.withSlot(option.position, option));

  /// Flips the wedge tilt of the selected edge.
  void flipSelected() {
    final s = _selected;
    if (s == null) return;
    final cur = _assignment.optionAt(s);
    if (cur.edgeFlip < 0) return;
    applyOption(
      PuzzleAssignment.candidatesFor(s).firstWhere(
        (o) =>
            o.pieceColours.single == cur.pieceColours.single &&
            o.edgeFlip != cur.edgeFlip,
      ),
    );
  }

  void confirmSelected() {
    final s = _selected;
    if (s == null) return;
    _set(_assignment.confirmed(s));
  }

  void undo() {
    if (_undo.isEmpty) return;
    setState(() {
      _assignment = _undo.removeLast();
      _report = _assignment.validate(physicalNameOfModel);
    });
  }

  void _reset(PuzzleAssignment a) {
    _set(a);
    setState(() {
      _selected = null;
      _showIssues = false;
    });
  }

  void nextIssue() {
    final list = attentionSlots;
    if (list.isEmpty) return;
    final cur = _selected == null ? -1 : list.indexOf(_selected!);
    final next = list[(cur + 1) % list.length];
    selectSlot(next);
    _aimAt(next);
  }

  /// Turns the model so the slot faces the viewer.
  void _aimAt(Vec3 slot) => _camera.lookAt(slot);

  /// Marks every never-scanned piece as checked in one go (confirms when more
  /// than 6 pieces were never scanned).
  Future<void> checkAllUnscanned() async {
    final count = unscannedSlots.length;
    if (count == 0) return;
    if (count > 6) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('check-all-dialog'),
          title: Text('Skip checking $count pieces?'),
          content: Text(
            'The scanner never saw these $count pieces, so their colours are '
            'guesses. If they don\'t match your puzzle, the solution won\'t '
            'work.',
          ),
          actions: [
            TextButton(
              key: const ValueKey('check-all-confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Skip anyway'),
            ),
            FilledButton(
              key: const ValueKey('check-all-cancel'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Keep checking'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _set(_assignment.confirmedUnscanned());
    setState(() => _showIssues = false);
  }

  void _showProblems() {
    final r = _assignment.validate(physicalNameOfModel);
    setState(() {
      _report = r;
      _showIssues = true;
    });
    if (r.slots.isNotEmpty) {
      final first = MorphixState.homes.firstWhere(r.slots.contains);
      selectSlot(first);
      _aimAt(first);
    }
  }

  /// Steps through the pieces named in the list of problems.
  void _nextProblem() {
    final bad = [
      for (final p in MorphixState.homes)
        if (_report.slots.contains(p)) p,
    ];
    if (bad.isEmpty) return;
    final at = _selected == null ? -1 : bad.indexOf(_selected!);
    final next = bad[(at + 1) % bad.length];
    selectSlot(next);
    _aimAt(next);
  }

  void solve() {
    if (!canSolve) return;
    final r = _assignment.validate(physicalNameOfModel);
    setState(() => _report = r);
    if (r.isValid) {
      widget.onSolve(r.state!);
      return;
    }
    _showProblems();
  }

  /// Would leaving the screen throw something away?
  bool get _hasWorkToLose =>
      widget.fromScan || _assignment != _initialAssignment;

  /// The other layout swaps Blue and Green on every piece, so ask first when
  /// the user has already set colours.
  Future<void> _changeLayout() async {
    final prev = currentScheme.value;
    final picked = await showLayoutPicker(context, apply: false);
    if (picked == null || picked == prev || !mounted) return;
    if (_hasWorkToLose) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('editor-layout-dialog'),
          title: Text('Switch to Layout ${picked.id}?'),
          content: const Text(
              'Blue and Green swap places on every piece you see here. '
              'Compare all of them with your puzzle again afterwards.'),
          actions: [
            TextButton(
              key: const ValueKey('editor-layout-switch'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Switch'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Keep Layout ${prev.id}'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    setLayout(picked);
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('discard-dialog'),
        title: Text(
            widget.fromScan ? 'Discard this scan?' : 'Discard your changes?'),
        content: Text(widget.fromScan
            ? 'The scanned pieces and any changes you made will be lost.'
            : 'The pieces you set will be lost.'),
        actions: [
          TextButton(
            key: const ValueKey('discard-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
          FilledButton(
            key: const ValueKey('discard-keep'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(widget.fromScan ? 'Keep checking' : 'Keep editing'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final attention = attentionSlots;
    final unscanned = unscannedSlots;
    final unsure = unsureSlots;
    return PopScope(
      canPop: !_hasWorkToLose,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(widget.fromScan ? 'Check pieces' : 'Set up pieces'),
        ),
        actions: [
          Tooltip(
            message: 'Change colour layout',
            child: TextButton.icon(
              key: const ValueKey('layout-chip'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(48, 48),
              ),
              icon: const Icon(Icons.flip, size: 18),
              label: Text('Layout ${currentScheme.value.id}'),
              onPressed: _changeLayout,
            ),
          ),
          IconButton(
            key: const ValueKey('undo'),
            tooltip: 'Undo',
            icon: const Icon(Icons.undo),
            onPressed: _undo.isEmpty ? null : undo,
          ),
          PopupMenuButton<String>(
            key: const ValueKey('editor-menu'),
            onSelected: (v) {
              switch (v) {
                case 'solved':
                  _reset(PuzzleAssignment.solved());
                case 'sample':
                  _reset(PuzzleAssignment.fromState(sampleScrambleState()));
                case 'view':
                  _camera.reset();
                case 'guide':
                  openGuide(context);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'solved', child: Text('Reset to solved')),
              PopupMenuItem(
                value: 'sample',
                child: Text('Fill in an example'),
              ),
              PopupMenuItem(value: 'view', child: Text('Centre puzzle')),
              PopupMenuItem(value: 'guide', child: Text('How to solve it')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final status = _StatusBar(
              invalidCount: _report.slots.length,
              unscannedCount: unscanned.length,
              unsureCount: unsure.length,
              fromScan: widget.fromScan,
              hasWedgeIssue: _report.slots.any((s) => s.nonZero == 2),
              onNext: attention.isEmpty ? null : nextIssue,
              onCheckAll: unscanned.isEmpty ? null : checkAllUnscanned,
            );
          final view = Stack(
                children: [
                  Positioned.fill(
                    child: MorphixView(
                      key: const ValueKey('editor-view'),
                      state: _assignment.toMorphixState(),
                      camera: _camera,
                      showArrow: false,
                      onTapSlot: (s) => selectSlot(s == _selected ? null : s),
                      highlightSlots: attention.toSet(),
                      selectedSlot: _selected,
                      showViewButtons: true,
                    ),
                  ),
                  if (_selected == null)
                    Positioned(
                      left: 12,
                      right: 56,
                      bottom: 10,
                      child: IgnorePointer(
                        child: Text(
                          'Drag to turn the model. Tap a piece to change it.',
                          textAlign: TextAlign.left,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                ],
              );
          final panel = SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_showIssues && !_report.isValid)
                      _IssueList(report: _report),
                    if (_selected != null)
                      _SelectedPanel(
                        key: ValueKey('panel-$_selected'),
                        slot: _selected!,
                        assignment: _assignment,
                        report: _report,
                        camera: _camera,
                        onPick: applyOption,
                        onConfirm: confirmSelected,
                        onFlip: flipSelected,
                        onClose: () => selectSlot(null),
                        issuesListed: _showIssues && !_report.isValid,
                      ),
                    if (_selected == null && (!_showIssues || _report.isValid))
                      const _SideLegend(),
                  ],
                ),
              );
          final button = Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: !_report.isValid
                    ? FilledButton.icon(
                        key: const ValueKey('solve'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          backgroundColor: theme.colorScheme.errorContainer,
                          foregroundColor: theme.colorScheme.onErrorContainer,
                        ),
                        onPressed: _showIssues ? _nextProblem : _showProblems,
                        icon: const Icon(Icons.error_outline),
                        label: Text(_showIssues ? 'Next problem' : 'Show problems'),
                      )
                    : FilledButton.icon(
                        key: const ValueKey('solve'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                        ),
                        onPressed: canSolve ? solve : null,
                        icon: const Icon(Icons.play_arrow),
                        label: Text(canSolve
                            ? 'Solve'
                            : 'Check ${unscanned.length} '
                                'piece${unscanned.length == 1 ? '' : 's'} first'),
                      ),
              ),
            );
          if (box.maxWidth > box.maxHeight) {
            // Sideways: the model keeps the full height beside the controls.
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: view),
                SizedBox(
                  width: (box.maxWidth * 0.5).clamp(280.0, 460.0),
                  child: Column(
                    children: [status, Expanded(child: panel), button],
                  ),
                ),
              ],
            );
          }
          return Column(
            children: [
              status,
              Expanded(child: view),
              // Keep the 3D model big: everything below it scrolls within at
              // most ~45% of the screen.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                ),
                child: panel,
              ),
              button,
            ],
          );
        }),
      ),
      ),
    );
  }
}

/// Scrolls the option strip so the ticked option can be seen.
class _KeepInView extends StatefulWidget {
  const _KeepInView({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_KeepInView> createState() => _KeepInViewState();
}

class _KeepInViewState extends State<_KeepInView> {
  void _show() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = mounted ? context.findRenderObject() : null;
        if (box != null) {
          Scrollable.of(context).position.ensureVisible(box, alignment: 0.5);
        }
      });

  @override
  void initState() {
    super.initState();
    if (widget.active) _show();
  }

  @override
  void didUpdateWidget(_KeepInView old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _show();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.invalidCount,
    required this.unscannedCount,
    required this.unsureCount,
    required this.fromScan,
    required this.hasWedgeIssue,
    required this.onNext,
    required this.onCheckAll,
  });

  /// Slots with problems that make the puzzle impossible.
  final int invalidCount;

  /// Slots the scanner never saw at all.
  final int unscannedCount;

  /// Slots seen but with low confidence.
  final int unsureCount;

  /// True when an invalid problem involves at least one wedge piece.
  final bool hasWedgeIssue;

  /// The colours come from photos (not set by hand from a solved puzzle).
  final bool fromScan;

  final VoidCallback? onNext;
  final VoidCallback? onCheckAll;

  /// Calm amber for "please check" (never seen / not sure).
  static const Color _amberBg = Color(0xFF5A4300);
  static const Color _amberFg = Color(0xFFFFE0A3);

  String get _title {
    final n = invalidCount > 0
        ? invalidCount
        : (unscannedCount > 0 ? unscannedCount : unsureCount);
    final pieces = '$n piece${n == 1 ? '' : 's'}';
    if (invalidCount > 0) {
      return 'Not a real puzzle yet: look at $pieces';
    }
    if (unscannedCount > 0) return '$pieces ${n == 1 ? 'was' : 'were'} not scanned';
    if (unsureCount > 0) return '$pieces need${n == 1 ? 's' : ''} checking';
    return fromScan
        ? 'Compare the model with your puzzle. Tap any different piece.'
        : 'Tap each piece that looks different on your puzzle.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Red only when the puzzle cannot exist; amber for a please-check.
    final invalid = invalidCount > 0;
    final ok = !invalid && unscannedCount == 0 && unsureCount == 0;
    final bg = invalid
        ? theme.colorScheme.errorContainer
        : ok
            ? theme.colorScheme.secondaryContainer.withValues(alpha: 0.75)
            : _amberBg;
    final fg = invalid
        ? theme.colorScheme.onErrorContainer
        : ok
            ? theme.colorScheme.onSecondaryContainer
            : _amberFg;
    return Container(
      key: const ValueKey('status-bar'),
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                ok
                    ? Icons.check_circle_outline
                    : (invalid ? Icons.error_outline : Icons.help_outline),
                size: 20,
                color: fg,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      key: const ValueKey('status-text'),
                      style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                    ),
                    // Show the wedge-lean hint only when relevant, never on
                    // unscanned pieces.
                    if (unscannedCount > 0 && !invalid)
                      Text(
                        'Tap Next to check each one, or tap them on the model.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: fg.withValues(alpha: 0.9),
                        ),
                      )
                    else if (ok || (invalid && hasWedgeIssue))
                      Text(
                        'Wedges can lean two ways. If one leans differently '
                        'on yours, tap it, then Flip.',
                        key: const ValueKey('edge-hint'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: fg.withValues(alpha: 0.9),
                        ),
                      )
                    else if (!invalid && unsureCount > 0)
                      Text(
                        'Tap Next to compare each glowing piece with your puzzle.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: fg.withValues(alpha: 0.9),
                        ),
                      ),
                  ],
                ),
              ),
              if (!ok)
                TextButton.icon(
                  key: const ValueKey('next-issue'),
                  style: TextButton.styleFrom(
                    foregroundColor: fg,
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: onNext,
                  icon: const Icon(Icons.navigate_next),
                  label: const Text('Next'),
                ),
            ],
          ),
          if (unscannedCount > 0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('check-all'),
                style: TextButton.styleFrom(
                  foregroundColor: fg,
                  minimumSize: const Size(48, 44),
                ),
                onPressed: onCheckAll,
                icon: const Icon(Icons.done_all, size: 18),
                label: const Text('I checked them all'),
              ),
            ),
        ],
      ),
    );
  }
}

class _IssueList extends StatefulWidget {
  const _IssueList({required this.report});
  final AssignmentReport report;

  @override
  State<_IssueList> createState() => _IssueListState();
}

class _IssueListState extends State<_IssueList> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('issue-list'),
      constraints: const BoxConstraints(maxHeight: 150),
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      // A long list must look like it goes on.
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.only(right: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'No real puzzle looks like this yet:',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
            for (final i in widget.report.issues)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '• ${i.message}',
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            if (widget.report.issues.any((i) => i.parity))
              TextButton(
                key: const ValueKey('issue-guide'),
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.onErrorContainer,
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline),
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => openGuide(context, part: 'broken'),
                child: const Text('My puzzle really looks like this'),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

class _SelectedPanel extends StatelessWidget {
  const _SelectedPanel({
    super.key,
    required this.slot,
    required this.assignment,
    required this.report,
    required this.camera,
    required this.onPick,
    required this.onConfirm,
    required this.onFlip,
    required this.onClose,
    this.issuesListed = false,
  });

  /// The issue list above already shows this piece's problems.
  final bool issuesListed;

  final Vec3 slot;
  final PuzzleAssignment assignment;
  final AssignmentReport report;
  final MorphixCamera camera;
  final ValueChanged<SlotOption> onPick;
  final VoidCallback onConfirm;
  final VoidCallback onFlip;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = assignment.optionAt(slot);
    final options = PuzzleAssignment.candidatesFor(slot);
    final conf = assignment.confidenceAt(slot);
    final issues = [
      for (final i in report.issues)
        if (i.slots.contains(slot)) i.message,
    ];
    final hint = switch (current.position.nonZero) {
      3 =>
        'This spot holds a tip (3 colours) or a face centre (a small triangle in one colour).',
      2 => 'A wedge has one colour and can lean two ways. Flip changes the lean.',
      _ => 'A diamond has two colours. It stays here but can be turned 4 ways.',
    };
    final showFlip = current.edgeFlip >= 0;
    final showConfirm =
        conf < PuzzleAssignment.checkThreshold && issues.isEmpty;
    final descList = [for (final o in options) o.describe(physicalNameOfModel)];
    final totalByDesc = <String, int>{};
    for (final d in descList) {
      totalByDesc[d] = (totalByDesc[d] ?? 0) + 1;
    }
    final seenByDesc = <String, int>{};
    final labels = [
      for (final d in descList)
        totalByDesc[d]! > 1
            ? '$d (${seenByDesc[d] = (seenByDesc[d] ?? 0) + 1} of ${totalByDesc[d]})'
            : d,
    ];
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${slotName(slot)}: ${current.describe(physicalNameOfModel)}',
                    key: const ValueKey('selected-title'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close),
                  onPressed: onClose,
                ),
              ],
            ),
            if (showFlip || showConfirm)
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 2),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (showFlip)
                      FilledButton.tonalIcon(
                        key: const ValueKey('flip-edge'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 44),
                          tapTargetSize: MaterialTapTargetSize.padded,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: onFlip,
                        icon: const Icon(Icons.swap_vert, size: 18),
                        label: const Text('Flip'),
                      ),
                    if (showConfirm)
                      FilledButton.tonalIcon(
                        key: const ValueKey('confirm'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 44),
                          tapTargetSize: MaterialTapTargetSize.padded,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: onConfirm,
                        icon: const Icon(Icons.check, size: 18),
                        label: const Text('Looks right'),
                      ),
                  ],
                ),
              ),
            for (final m in issuesListed ? const <String>[] : issues)
              Text(
                m,
                style: TextStyle(color: theme.colorScheme.error, fontSize: 12),
              ),
            if (issues.isEmpty && conf < PuzzleAssignment.checkThreshold)
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 2),
                child: Text(
                  conf == 0
                      ? 'The scanner didn\'t see this piece, so this is a guess.'
                      : 'The scanner wasn\'t sure about this piece.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(hint, style: theme.textTheme.bodySmall),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 76,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  children: [
                    for (var i = 0; i < options.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _KeepInView(
                          active: options[i] == current,
                          child: Semantics(
                          button: true,
                          selected: options[i] == current,
                          label: labels[i],
                          excludeSemantics: true,
                          onTap: () => onPick(options[i]),
                          child: Tooltip(
                            message: labels[i],
                            excludeFromSemantics: true,
                            child: InkWell(
                              key: ValueKey('option-${options[i].index}'),
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => onPick(options[i]),
                              child: Stack(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      color: theme
                                          .colorScheme.surfaceContainerLowest,
                                      border: Border.all(
                                        color: options[i] == current
                                            ? theme.colorScheme.primary
                                            : theme.dividerColor,
                                        width: options[i] == current ? 3 : 1,
                                      ),
                                    ),
                                    child: PieceIcon(
                                      pieceId: options[i].pieceId,
                                      rot: options[i].rot,
                                      camera: camera,
                                      size: 62,
                                    ),
                                  ),
                                  if (options[i] == current)
                                    Positioned(
                                      top: 4,
                                      right: 4,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: theme
                                              .colorScheme.surfaceContainerLowest,
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          Icons.check_circle,
                                          size: 16,
                                          color: theme.colorScheme.primary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            LayoutBuilder(
              // Each option is 78 wide; say so only when some are out of sight.
              builder: (context, box) => options.length * 78 <= box.maxWidth
                  ? const SizedBox.shrink()
                  : Padding(
                padding: const EdgeInsets.only(top: 4, right: 8),
                child: Text(
                  '${options.length} options, swipe to see them all',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Collapsible legend of the 6 fixed centres (they never move), so the user
/// can hold the puzzle the same way as the model.
class _SideLegend extends StatelessWidget {
  const _SideLegend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpansionTile(
      key: const ValueKey('side-legend'),
      dense: true,
      title: const Text('How to hold it (diamonds)'),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      children: [
        Text(
          'The two-colour diamonds never move. Hold your puzzle so these '
          'diamonds are where shown:',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: [
            for (final side in Side.values)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final c in centerPhysical(side, currentScheme.value))
                    Container(
                      width: 12,
                      height: 12,
                      margin: const EdgeInsets.only(right: 2),
                      decoration: BoxDecoration(
                        color: physicalColour(c),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  const SizedBox(width: 4),
                  Text(
                    '${side.longName}: ${diamondName(side, currentScheme.value)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
