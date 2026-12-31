import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../engine/move.dart';
import '../engine/move_language.dart';
import '../ui/puzzle_palette.dart';
import '../ui/settings.dart';
import '../ui/side_scroll.dart';
import '../visualizer/morphix_painter.dart';
import 'solve_views.dart';
import 'step_bar.dart';

/// Step-by-step guided solve.
///
/// The user holds the real puzzle in ONE fixed way for the whole solve
/// (Front diamond facing them, Up diamond on top, the same hold the scanner
/// uses). Diamonds are the landmarks: every instruction names the turning
/// side by position and diamond colours. With "Follow camera" on, the 3D view
/// swings from the hold view toward the side that turns (right, top, back,
/// ...) before the turn is animated, like a tutor turning the puzzle in front
/// of you; a mini compass shows where that side is relative to you.
class SolveScreen extends StatefulWidget {
  const SolveScreen({super.key, required this.start, required this.moves});

  final MorphixState start;
  final List<Move> moves;

  @override
  State<SolveScreen> createState() => _SolveScreenState();
}

class _SolveScreenState extends State<SolveScreen>
    with TickerProviderStateMixin {
  /// Speeds: name, length of a turn, autoplay's time to read the next step
  /// and do it on the real puzzle before it turns, and how fast the view
  /// swings to another side (radians per second).
  static const _speeds = [
    ('Slow', Duration(milliseconds: 2400), Duration(milliseconds: 5000), 0.4),
    ('Normal', Duration(milliseconds: 1500), Duration(milliseconds: 2800), 0.75),
    ('Fast', Duration(milliseconds: 700), Duration(milliseconds: 700), 2.0),
  ];

  /// Running animation kinds stored in [_animDir].
  static const int _preview = 2;

  /// Chosen speed, an index into [_speeds] (cycled by the speed button).
  int _speed = 1;

  void _cycleSpeed() {
    final before = _speeds[_speed].$4;
    setState(() => _speed = (_speed + 1) % _speeds.length);
    _camera.stretch(before / _speeds[_speed].$4);
    // Use the new speed at once, also in the middle of a turn or a wait.
    _anim.duration = _speeds[_speed].$2;
    if (_anim.isAnimating) _anim.forward();
    if (_playTimer?.isActive ?? false) _waitThenTurn(_gen);
  }

  late List<MorphixState> _states;
  final MorphixCamera _camera =
      MorphixCamera(defaultYaw: holdView.$1, defaultPitch: holdView.$2);
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: _speeds[1].$2,
  );
  late final AnimationController _celebrate = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  final ScrollController _chipScroll = ScrollController();

  /// Number of moves applied to the displayed (resting) state.
  int _index = 0;

  /// Running animation: +1 forward, -1 backward, [_preview] = "Show me"
  /// replay of the current step (does not advance), 0 idle.
  int _animDir = 0;
  bool _playing = false;
  Timer? _playTimer;

  /// The step the user was on before jumping to another one, so a tap on
  /// the wrong step can be taken back.
  int? _returnTo;

  /// A turn is paused half way.
  bool get _frozen => _animDir != 0 && !_anim.isAnimating && !_aiming;

  /// The view is still swinging to the side of the turn that comes next.
  bool _aiming = false;

  /// Counts the view swings; [_swinging] while the latest one is on its way.
  int _swingId = 0;
  bool _swinging = false;

  /// Bumped for every turn, so only the latest one starts.
  int _turnId = 0;

  /// Something moves by itself, so the main button must say Pause.
  bool get _moving => _playing || (_animDir != 0 && !_frozen);

  /// Showing the "Hold it like this" start card.
  bool _intro = true;

  /// The strip of view buttons is open and needs the bottom of the picture.
  bool _viewsOpen = false;

  /// Camera follows the turning side.
  bool get _follow => followTurns.value;

  /// Bumped by every user action so stale async camera tours stop.
  int _gen = 0;

  int get _total => widget.moves.length;
  bool get _done => _index >= _total;

  @override
  void initState() {
    super.initState();
    _buildStates();
    _anim.addStatusListener(_onAnimStatus);
    _intro = _total > 0;
    if (_total == 0) _celebrate.value = 1;
  }

  @override
  void didUpdateWidget(SolveScreen old) {
    super.didUpdateWidget(old);
    if (old.start != widget.start || old.moves != widget.moves) {
      _stopAll();
      _buildStates();
      _index = 0;
      _returnTo = null;
      _swinging = false;
      _intro = _total > 0;
      _celebrate.value = _total == 0 ? 1 : 0;
    }
  }

  void _buildStates() {
    _states = [widget.start];
    for (final m in widget.moves) {
      _states.add(_states.last.apply(m));
    }
  }

  @override
  void dispose() {
    _gen++;
    _playTimer?.cancel();
    _anim.dispose();
    _celebrate.dispose();
    _camera.dispose();
    _chipScroll.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- camera

  /// Swings the view at a steady speed, so a long way takes longer.
  /// Always at the normal size again, also after pinching.
  Future<bool> _camTo((double, double) view) {
    if (_isAt(view)) return Future.value(true);
    final way = _camera.distanceTo(view.$1, view.$2);
    final perSecond = _speeds[_speed].$4;
    return _camera.animateTo(
      yaw: view.$1,
      pitch: view.$2,
      zoom: 1,
      // A short way still gets 0.8 rad worth of time: no sudden jerks.
      duration: Duration(
          milliseconds: (math.max(way, 0.8) / perSecond * 1000).round()),
    );
  }

  bool _isAt((double, double) view, [double slack = 0.02]) =>
      _camera.distanceTo(view.$1, view.$2) < slack &&
      (_camera.zoom - 1).abs() < slack;

  /// The view that fits the words on the screen.
  (double, double) get _homeView {
    final move = _focusMove;
    return _follow && !_intro && move != null ? viewFor(move.side) : holdView;
  }

  /// Back to it after dragging or pinching.
  void _centre() {
    _gen++;
    _camTo(_homeView);
  }

  /// Tour: from the hold view toward [side] (or back to the hold view when
  /// [side] is null). Stops early if [gen] becomes stale.
  Future<void> _aimAt(Side? side, int gen) async {
    if (!_follow) return;
    final id = ++_swingId;
    setState(() => _swinging = true);
    await _swingTo(side, gen);
    if (mounted && id == _swingId) setState(() => _swinging = false);
  }

  Future<void> _swingTo(Side? side, int gen) async {
    if (side == null) {
      await _camTo(holdView);
      return;
    }
    final target = viewFor(side);
    if (_camera.distanceTo(target.$1, target.$2) < 0.02) {
      await _camTo(target);
      return;
    }
    // Interrupted by the user's finger: leave the view to them.
    if (!await _camTo(holdView)) return;
    if (!mounted || gen != _gen) return;
    await _camTo(target);
  }

  Side? get _currentSide => _done ? null : widget.moves[_index].side;

  // ------------------------------------------------------------------ logic

  void _onAnimStatus(AnimationStatus s) {
    if (s != AnimationStatus.completed || _animDir == 0) return;
    if (_animDir == _preview) {
      setState(() {
        _animDir = 0;
        _anim.value = 0;
      });
      return;
    }
    setState(() {
      _index += _animDir;
      _animDir = 0;
      _anim.value = 0;
      if (_index == _returnTo) _returnTo = null;
    });
    _afterStep();
  }

  Future<void> _afterStep() async {
    _scrollChipIntoView();
    final gen = ++_gen;
    if (_done) {
      _playing = false;
      _returnTo = null;
      _celebrate.forward(from: 0);
      setState(() {});
      unawaited(_aimAt(null, gen));
      return;
    }
    await _aimAt(_currentSide, gen);
    if (!mounted || gen != _gen || !_playing) return;
    _waitThenTurn(gen);
  }

  void _waitThenTurn(int gen) {
    _playTimer?.cancel();
    _playTimer = Timer(_speeds[_speed].$3, () {
      if (mounted && _playing && gen == _gen) _stepForward();
    });
  }

  /// Instantly finishes a running animation. One that is paused half way
  /// goes back to the start of its step instead.
  void _finishAnimation() {
    if (_animDir == 0) return;
    if (_frozen) {
      setState(() {
        _animDir = 0;
        _anim.value = 0;
      });
      return;
    }
    _anim.stop();
    setState(() {
      _aiming = false;
      if (_animDir != _preview) _index += _animDir;
      _animDir = 0;
      _anim.value = 0;
    });
    // The last turn was skipped: celebrate all the same.
    if (_done) unawaited(_afterStep());
  }

  void _startTurn(int dir) {
    setState(() {
      _intro = false;
      _animDir = dir;
      _anim.value = 0;
    });
    unawaited(_runTurn());
  }

  /// First shows the side that turns, then turns it (or carries on with a
  /// turn that was paused half way).
  Future<void> _runTurn() async {
    _gen++;
    final id = ++_turnId;
    final i = _animDir < 0 ? _index - 1 : _index;
    final view = viewFor(widget.moves[i].side);
    if (_follow && !_isAt(view)) {
      setState(() => _aiming = true);
      await _camTo(view);
      if (!mounted || !_aiming || id != _turnId) return;
    }
    _anim.duration = _speeds[_speed].$2;
    setState(() {
      _aiming = false;
      _anim.forward();
    });
  }

  void _stepForward() {
    _finishAnimation();
    if (_done) return;
    _startTurn(1);
  }

  void _stepBack() {
    _finishAnimation();
    if (_index == 0) return;
    if (_index == _total) _celebrate.value = 0;
    _startTurn(-1);
  }

  void _stopAll() {
    _gen++;
    _playing = false;
    _playTimer?.cancel();
    _playTimer = null;
    _aiming = false;
    _anim.stop();
    _animDir = 0;
    _anim.value = 0;
  }

  void _next() {
    _stopPlaying();
    if (_frozen && _animDir == 1) {
      unawaited(_runTurn());
    } else {
      _stepForward();
    }
  }

  void _previous() {
    _stopPlaying();
    if (_frozen && _animDir == 1) {
      // Half way through this step: back to its start.
      _finishAnimation();
    } else if (_frozen && _animDir == -1) {
      unawaited(_runTurn());
    } else {
      _stepBack();
    }
  }

  /// No more turns by itself; a running turn is left alone.
  void _stopPlaying() {
    _playTimer?.cancel();
    if (_playing) setState(() => _playing = false);
  }

  /// Everything stands still at once, also in the middle of a turn.
  void _pause() {
    _gen++;
    _playTimer?.cancel();
    _camera.stop();
    setState(() {
      _playing = false;
      _aiming = false;
      _anim.stop();
      // A paused replay is simply over.
      if (_animDir == _preview) {
        _animDir = 0;
        _anim.value = 0;
      }
    });
  }

  void _togglePlay() {
    if (_moving) {
      _pause();
      return;
    }
    if (_done && _animDir == 0) return;
    setState(() => _playing = true);
    // A step that was being taken back is played forward again.
    if (_frozen && _animDir == -1) _finishAnimation();
    if (_frozen) {
      unawaited(_runTurn());
    } else {
      _stepForward();
    }
  }

  void _jumpTo(int i) {
    final from = _index;
    setState(() {
      _stopAll();
      _intro = false;
      _index = i.clamp(0, _total);
      _celebrate.value = _done ? 1 : 0;
      if (_index == _returnTo) {
        _returnTo = null;
      } else if (_index != from && from > 0 && from < _total) {
        _returnTo ??= from;
      }
    });
    _scrollChipIntoView();
    unawaited(_aimAt(_currentSide, _gen));
  }

  void _reset() => _jumpTo(0);

  void _start() {
    setState(() => _intro = false);
    unawaited(_aimAt(_currentSide, ++_gen));
  }

  void _showHold() {
    _stopPlaying();
    _finishAnimation();
    if (_done) return;
    _gen++;
    setState(() => _intro = true);
    _camTo(holdView);
  }

  /// "Show me": swing from the hold view to the turning side, then replay
  /// the current turn without advancing.
  Future<void> _showMe() async {
    if (_done) return;
    _stopPlaying();
    _finishAnimation();
    if (_done) return;
    final gen = ++_gen;
    setState(() => _intro = false);
    final side = widget.moves[_index].side;
    if (_follow) {
      if (await _camTo(holdView)) {
        if (!mounted || gen != _gen) return;
        await _camTo(viewFor(side));
      }
    }
    if (!mounted || gen != _gen || _animDir != 0 || _done) return;
    setState(() => _animDir = _preview);
    _anim.duration = _speeds[_speed].$2;
    _anim.forward(from: 0);
  }

  static const double _chipExtent = 60;

  /// Keeps the strip still while the current step is on it. Only when the
  /// step would leave the strip does it move on, by a page.
  void _scrollChipIntoView() {
    if (!_chipScroll.hasClients) return;
    final pos = _chipScroll.position;
    final left = _index * _chipExtent;
    if (left >= pos.pixels &&
        left + _chipExtent <= pos.pixels + pos.viewportDimension) {
      return;
    }
    // One step of context stays visible before the current one (or, going
    // back, after it).
    final target = (left > pos.pixels
            ? left - _chipExtent
            : left + 2 * _chipExtent - pos.viewportDimension)
        .clamp(0.0, pos.maxScrollExtent);
    _chipScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  // ------------------------------------------------------------------- view

  /// State, move and progress to draw right now.
  (MorphixState, Move?, double) get _frame {
    if (_animDir > 0) {
      return (_states[_index], widget.moves[_index], _anim.value);
    }
    if (_animDir < 0) {
      return (_states[_index], widget.moves[_index - 1].inverse, _anim.value);
    }
    if (_intro) return (_states[_index], null, 0.0);
    return (_states[_index], _done ? null : widget.moves[_index], 0.0);
  }

  /// Index of the step the instruction panel describes.
  int get _focusStep {
    if (_animDir < 0) return _index - 1;
    return _index;
  }

  Move? get _focusMove {
    final focus = _focusStep;
    return (!_done || _animDir < 0) && focus >= 0 && focus < _total
        ? widget.moves[focus]
        : null;
  }

  Set<Vec3>? get _highlights {
    if (_intro) return {Side.F.normal, Side.U.normal};
    final m = _focusMove;
    return m == null ? null : {m.side.normal};
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Solve'),
        actions: [
          TextButton.icon(
            key: const ValueKey('solve-hold'),
            icon: const Icon(Icons.back_hand_outlined, size: 18),
            label: const Text('How to hold'),
            onPressed: _done ? null : _showHold,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final viewer = LayoutBuilder(
            builder: (context, c) => _buildViewer(
              scheme,
              small: c.maxHeight < 360 || c.maxWidth < 340,
            ),
          );
          if (box.maxWidth > box.maxHeight) {
            // Sideways: the puzzle keeps the full height beside the steps.
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: viewer),
                SizedBox(
                  width: (box.maxWidth * 0.5).clamp(280.0, 440.0),
                  child: Material(
                    color: scheme.surfaceContainer,
                    child: Center(
                      child: SingleChildScrollView(
                        child: _buildPanel(context, sideways: true),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
          return Column(
            children: [Expanded(child: viewer), _buildPanel(context)],
          );
        }),
      ),
    );
  }

  /// In a [small] picture the labels would cover the puzzle; the panel says the
  /// same in words.
  Widget _buildViewer(ColorScheme scheme, {bool small = false}) {
    final move = _focusMove;
    final showStep = !_intro && move != null;
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              // Soft spotlight backdrop: the glossy stickerless plastic
              // reads best against a dark, slightly lit surface.
              gradient: RadialGradient(
                radius: 0.95,
                colors: [
                  Color.lerp(scheme.surfaceContainerHighest,
                      const Color(0xFF2A2C33), 0.5)!,
                  Color.lerp(scheme.surface, const Color(0xFF0E0F12), 0.6)!,
                ],
              ),
            ),
            child: AnimatedBuilder(
              animation: _anim,
              builder: (context, _) {
                final (state, m, progress) = _frame;
                return MorphixView(
                  state: state,
                  activeMove: m,
                  progress: progress,
                  camera: _camera,
                  highlightSlots: _highlights,
                  showViewButtons: true,
                  showViewReset: false,
                  onViewButtonsOpen: (open) =>
                      setState(() => _viewsOpen = open),
                );
              },
            ),
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 10,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _StepPill(
                          text: _done
                              ? 'All $_total steps done'
                              : 'Step ${_focusStep + 1} of $_total',
                        ),
                        if (_returnTo != null && !_intro)
                          _BackToStep(
                            step: _returnTo! + 1,
                            onBack: () => _jumpTo(_returnTo!),
                            onDismiss: () => setState(() => _returnTo = null),
                          ),
                      ],
                    ),
                  ),
                  // Only there once the picture was dragged or pinched.
                  ListenableBuilder(
                    listenable: _camera,
                    builder: (context, _) => _camera.isAnimating ||
                            _aiming ||
                            _swinging ||
                            _isAt(_homeView, 0.06)
                        ? const SizedBox.shrink()
                        : FilledButton.icon(
                            key: const ValueKey('solve-centre'),
                            style: FilledButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              minimumSize: const Size(48, 40),
                            ),
                            onPressed: _centre,
                            icon: const Icon(Icons.filter_center_focus,
                                size: 18),
                            label: const Text('Centre puzzle'),
                          ),
                  ),
                ],
              ),
              if (_intro && !small) ...[
                const SizedBox(height: 8),
                Center(
                  child: _Landmark(
                    side: Side.U,
                    icon: Icons.arrow_upward_rounded,
                    text:
                        '${diamondLabel(Side.U, currentScheme.value)} diamond on top',
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_intro && !small && !_viewsOpen)
          Positioned(
            left: 52,
            right: 52,
            bottom: 10,
            child: Center(
              child: _Landmark(
                side: Side.F,
                icon: Icons.visibility_outlined,
                text:
                    '${diamondLabel(Side.F, currentScheme.value)} diamond facing you',
              ),
            ),
          ),
        // Wait for the camera, so the note never names a side that is not in
        // the picture yet. With a still camera only the hidden back needs one.
        if (showStep &&
            !_aiming &&
            !_swinging &&
            !_viewsOpen &&
            (_follow ? !small || move.side == Side.B : move.side == Side.B) &&
            (_animDir != _preview || !_follow))
          Positioned(
            left: move.side == Side.B ? 12 : 52,
            right: 52,
            bottom: 10,
            child: Center(
              child: _ViewNote(side: move.side, hidden: !_follow),
            ),
          ),
        if (!_intro && !showStep && !(_done && _animDir == 0))
          Positioned(
            left: 12,
            right: 56,
            bottom: 12,
            child: IgnorePointer(
              child: Text(
                'Drag to turn it, pinch to zoom',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 12,
                ),
              ),
            ),
          ),
        if (_done && _animDir == 0)
          Positioned(
            left: 52,
            right: 52,
            bottom: 10,
            child: Center(child: _SolvedBanner(animation: _celebrate)),
          ),
      ],
    );
  }

  Widget _buildPanel(BuildContext context, {bool sideways = false}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mediaSize = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final tight = mediaSize.height < 700 || textScale > 1.15;
    final focus = _focusStep;
    final move = _focusMove;
    final colours = currentScheme.value;

    Widget content;
    if (_intro) {
      content = Column(
        key: const ValueKey('instr-hold'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.back_hand_outlined, size: 20),
              const SizedBox(width: 8),
              Text('Hold it like this',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            holdInstruction(colours),
            style: (tight ? theme.textTheme.bodyMedium : theme.textTheme.bodyLarge)
                ?.copyWith(height: 1.3),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const ValueKey('solve-start'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: _start,
            icon: const Icon(Icons.check),
            label: const Text("I'm holding it"),
          ),
        ],
      );
    } else if (move != null) {
      // Words follow the picture: when the tour looks at the turning side,
      // describe directions as seen from that view.
      final p = describeMove(
        move,
        colours,
        _follow ? screenBasisFor(move.side) : ScreenBasis.hold,
        !_follow,
      );
      final action = p.action[0].toUpperCase() + p.action.substring(1);
      final detail = p.detail.isEmpty
          ? ''
          : p.detail[0].toUpperCase() + p.detail.substring(1);
      content = Column(
        key: ValueKey('instr-$focus-$_done'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              DiamondSwatch(side: move.side, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _NotationChip(notation: move.notation, compact: tight),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            action,
            key: const ValueKey('solve-action'),
            style: (tight
                    ? theme.textTheme.titleMedium
                    : theme.textTheme.titleLarge)
                ?.copyWith(
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: detail.isEmpty
                    ? const SizedBox.shrink()
                    : Text(
                        detail,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                key: const ValueKey('solve-show-me'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: _done || (_animDir != 0 && !_frozen) ? null : _showMe,
                icon: const Icon(Icons.replay_circle_filled_outlined,
                    size: 18),
                label: const Text('Show me'),
              ),
            ],
          ),
        ],
      );
    } else {
      content = Column(
        key: ValueKey('instr-$focus-$_done'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _total == 0
                ? 'It\'s already solved.'
                : 'Every face is one colour now.',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Drag to turn it, pinch to zoom',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }

    return Material(
      color: scheme.surfaceContainer,
      elevation: 2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, tight ? 10 : 14, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                // Sideways the whole panel scrolls instead.
                maxHeight:
                    sideways ? double.infinity : mediaSize.height * 0.30,
              ),
              child: SingleChildScrollView(
                // Switch instantly so the card stays in the same frame as the
                // top badge, mini map, and turn arrow at every speed.
                child: content,
              ),
            ),
            AnimatedBuilder(
              animation: _anim,
              builder: (context, _) {
                // Counts finished steps; it does not slide during a turn.
                final stepLabel = _total == 0
                    ? 'Solved'
                    : _done
                        ? 'Step $_total of $_total'
                        : 'Step ${_focusStep + 1} of $_total';
                return StepBar(
                  key: const ValueKey('solve-progress'),
                  step: _index,
                  total: _total,
                  label: stepLabel,
                  above: tight ? 8 : 12,
                  onStep: _jumpTo,
                );
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                SizedBox(
                  width: 60,
                  child: TextButton(
                    key: const ValueKey('solve-reset'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(52, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    onPressed: _index == 0 && _animDir == 0 ? null : _reset,
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.first_page, size: 22),
                          Text('To step 1', style: TextStyle(fontSize: 11)),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton.filledTonal(
                  key: const ValueKey('solve-prev'),
                  tooltip: 'Previous',
                  iconSize: 28,
                  icon: const Icon(Icons.skip_previous),
                  onPressed: _index == 0 && _animDir == 0 ? null : _previous,
                ),
                IconButton.filled(
                  key: const ValueKey('solve-play'),
                  tooltip: _moving ? 'Pause' : 'Play',
                  iconSize: 36,
                  icon: Icon(_moving ? Icons.pause : Icons.play_arrow),
                  onPressed:
                      _total == 0 || (_done && _animDir == 0 && !_playing)
                          ? null
                          : _togglePlay,
                ),
                IconButton.filledTonal(
                  key: const ValueKey('solve-next'),
                  tooltip: 'Next',
                  iconSize: 28,
                  icon: const Icon(Icons.skip_next),
                  onPressed: _done && _animDir == 0 ? null : _next,
                ),
                SizedBox(
                  width: 72,
                  child: TextButton(
                    key: const ValueKey('solve-speed'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(52, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    onPressed: _cycleSpeed,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const ExcludeSemantics(
                            child: Text('Speed', style: TextStyle(fontSize: 11)),
                          ),
                          Text(
                            _speeds[_speed].$1,
                            semanticsLabel: 'Speed: ${_speeds[_speed].$1}',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_total > 0)
              SizedBox(
                height: 54,
                child: SideScroll(
                  controller: _chipScroll,
                  child: ListView.builder(
                    controller: _chipScroll,
                    scrollDirection: Axis.horizontal,
                    itemCount: _total,
                    itemExtent: _chipExtent,
                    itemBuilder: (context, i) => _StepChip(
                      key: ValueKey('solve-chip-$i'),
                      step: i + 1,
                      notation: widget.moves[i].notation,
                      current: !_intro && move != null && i == focus,
                      completed: i < focus,
                      returnHere: i == _returnTo,
                      onTap: () => _jumpTo(i),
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

/// One step in the strip. Always the same size, so nothing shifts when a
/// step is ticked off.
class _StepChip extends StatelessWidget {
  const _StepChip({
    super.key,
    required this.step,
    required this.notation,
    required this.current,
    required this.completed,
    required this.returnHere,
    required this.onTap,
  });
  final int step;
  final String notation;
  final bool current;
  final bool completed;

  /// The step the user was on before looking at another one.
  final bool returnHere;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = current
        ? scheme.onPrimary
        : completed
            ? scheme.onSurfaceVariant.withValues(alpha: 0.78)
            : scheme.onSurface;
    return Semantics(
      button: true,
      selected: current,
      label: 'Step $step, $notation${completed ? ', done' : ''}'
          '${returnHere ? ', you were here' : ''}',
      excludeSemantics: true,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        child: Material(
          color: current ? scheme.primary : scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: returnHere
                ? const BorderSide(color: morphixHighlightColor, width: 2.5)
                : BorderSide(
                    color: current ? scheme.primary : scheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    completed ? '$step ✓' : '$step',
                    style: TextStyle(color: fg, fontSize: 11, height: 1.2),
                  ),
                  Text(
                    notation,
                    style: TextStyle(
                      color: fg,
                      fontSize: 17,
                      height: 1.2,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Back to step 7" after jumping to another step.
class _BackToStep extends StatelessWidget {
  const _BackToStep({
    required this.step,
    required this.onBack,
    required this.onDismiss,
  });
  final int step;
  final VoidCallback onBack;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return InputChip(
      key: const ValueKey('solve-back-to-step'),
      backgroundColor: morphixHighlightColor,
      side: BorderSide.none,
      avatar: const Icon(Icons.undo, size: 18, color: Colors.black),
      label: Text('Back to step $step'),
      labelStyle: const TextStyle(
        color: Colors.black,
        fontWeight: FontWeight.w700,
      ),
      onPressed: onBack,
      onDeleted: onDismiss,
      deleteIconColor: Colors.black,
      deleteButtonTooltipMessage: 'Stay here',
    );
  }
}

/// Labelled landmark chip for the hold card ("Red/Green diamond on top").
class _Landmark extends StatelessWidget {
  const _Landmark({
    required this.side,
    required this.icon,
    required this.text,
  });
  final Side side;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xCC101114),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: morphixHighlightColor, width: 1.4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DiamondSwatch(side: side, size: 16),
          const SizedBox(width: 6),
          Icon(icon, size: 14, color: morphixHighlightColor),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Caption saying which side the camera is showing, with an explicit
/// warning for the back.
class _ViewNote extends StatelessWidget {
  const _ViewNote({required this.side, this.hidden = false});
  final Side side;

  /// The camera stays at the front, so the back cannot be seen.
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final isBack = side == Side.B;
    final text = switch (side) {
      Side.B when hidden => 'The back turns now. You can\'t see it from here',
      Side.B => 'This is the back, the side away from you',
      Side.D => 'This is the bottom, seen from below',
      Side.U => 'This is the top, seen from above',
      Side.F => 'This is the front, the side facing you',
      Side.R => 'This is the right side',
      Side.L => 'This is the left side',
    };
    return Container(
      key: const ValueKey('solve-view-note'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isBack
            ? const Color(0xE6B34700)
            : const Color(0xCC101114),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isBack) ...[
            Icon(hidden ? Icons.visibility_off : Icons.threesixty,
                size: 16, color: Colors.white),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepPill extends StatelessWidget {
  const _StepPill({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          text,
          style: TextStyle(
            color: scheme.onSecondaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _NotationChip extends StatelessWidget {
  const _NotationChip({required this.notation, this.compact = false});
  final String notation;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '$notation: what does this mean?',
      excludeSemantics: true,
      onTap: () => _explain(context),
      child: InkWell(
        key: const ValueKey('solve-notation'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => _explain(context),
        child: _chip(scheme),
      ),
    );
  }

  void _explain(BuildContext context) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('What the letters mean'),
          content: const Text(
            'Short names for the turns. You can ignore them: the '
            'sentence says the same thing.\n\n'
            'U top, D bottom, L left, R right, F front, B back.\n\n'
            'A letter alone is a quarter turn clockwise, looking straight at '
            "that side. With ' it goes counter-clockwise. With 2 it is a half "
            'turn.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Got it'),
            ),
          ],
        ),
      );

  Widget _chip(ColorScheme scheme) {
    return Container(
      constraints: BoxConstraints(minWidth: compact ? 44 : 52),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 4 : 6,
      ),
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            notation,
            style: TextStyle(
              color: scheme.onPrimary,
              fontSize: compact ? 20 : 22,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.help_outline, size: 14, color: scheme.onPrimary),
        ],
      ),
    );
  }
}

class _SolvedBanner extends StatelessWidget {
  const _SolvedBanner({required this.animation});
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ScaleTransition(
      scale: CurvedAnimation(parent: animation, curve: Curves.elasticOut),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
        decoration: BoxDecoration(
          color: scheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(28),
          boxShadow: const [
            BoxShadow(blurRadius: 16, color: Color(0x55000000)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.celebration, color: scheme.onTertiaryContainer),
            const SizedBox(width: 10),
            Text(
              'Solved!',
              style: TextStyle(
                color: scheme.onTertiaryContainer,
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
