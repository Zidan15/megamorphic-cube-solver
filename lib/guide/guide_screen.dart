/// "How to solve it": the guide inside the app. The puzzle plays the turns and
/// the words stand under it, one part at a time. Needs no internet.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../editor/piece_icon.dart';
import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../engine/move.dart';
import '../solve/player_controls.dart';
import '../solve/solve_views.dart';
import '../ui/puzzle_palette.dart';
import '../ui/settings.dart';
import '../visualizer/morphix_mesh.dart';
import '../visualizer/morphix_painter.dart';
import 'guide_text.dart';
import 'guide_turns.dart';

/// Opens the guide where it was left, or at [part].
Future<void> openGuide(BuildContext context, {String? part}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => GuideScreen(part: part)));

class GuideScreen extends StatefulWidget {
  const GuideScreen({super.key, this.part});

  /// The id of the part to open, for a quick look from another screen. Null
  /// goes on where the guide was left.
  final String? part;

  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen>
    with SingleTickerProviderStateMixin {
  /// Speeds: name, length of a turn and the time until the next one.
  static const _speeds = [
    ('Slow', Duration(milliseconds: 2000), Duration(milliseconds: 2500)),
    ('Normal', Duration(milliseconds: 1000), Duration(milliseconds: 900)),
    ('Fast', Duration(milliseconds: 450), Duration(milliseconds: 250)),
  ];
  int _speed = 1;

  List<GuidePart>? _guide;
  int _part = 0;

  /// The pictures of this part in the order they stand there, and which one the
  /// puzzle shows.
  List<GuidePicture> _pictures = const [GuidePicture()];
  int _shown = 0;
  late GuideScene _scene;

  /// Turns that are done.
  int _at = 0;

  /// 1 while a turn is on its way, -1 while one is taken back.
  int _way = 0;
  bool _playing = false;
  Timer? _wait;

  /// Where links were tapped, the last one at the end.
  final List<GuidePlace> _trail = [];

  final MorphixCamera _camera = MorphixCamera();
  ScrollController _scroll = ScrollController();
  late final AnimationController _anim = AnimationController(vsync: this);

  /// How the small pictures of the pieces are looked at.
  final Map<GuidePicture, MorphixCamera> _iconViews = {};

  GuidePart get _here => _guide![_part];
  List<GuideStep> get _steps => _scene.steps;
  bool get _done => _at >= _steps.length;

  @override
  void initState() {
    super.initState();
    _anim.addStatusListener(_onTurn);
    final ready = loadedGuide;
    if (ready != null) {
      _begin(ready);
    } else {
      loadGuide().then((guide) {
        if (mounted) setState(() => _begin(guide));
      }, onError: (_) {
        // Can only happen in a browser that lost its connection.
        if (!mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger.showSnackBar(const SnackBar(
            content: Text('The guide didn\'t load. Please check your internet '
                'connection and try again.')));
      });
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _anim.dispose();
    _camera.dispose();
    for (final c in _iconViews.values) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------ where we are

  void _begin(List<GuidePart> guide) {
    _guide = guide;
    final part = widget.part;
    _open(part == null ? guidePlace : _top(part), jump: true);
  }

  GuidePlace _top(String part) => (part: part, picture: 0, turn: 0, scroll: 0);

  GuidePlace get _place => (
        part: _here.id,
        picture: _shown,
        turn: _at,
        scroll: _scroll.hasClients ? _scroll.offset : _scroll.initialScrollOffset,
      );

  void _open(GuidePlace to, {bool jump = false}) {
    // Not there any more, or never opened before: the first part.
    _part = math.max(0, _guide!.indexWhere((p) => p.id == to.part));
    // A new one for every place, so the text is there from the first frame.
    final old = _scroll;
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    _scroll = ScrollController(initialScrollOffset: to.scroll);
    _pictures = [
      ?_here.picture,
      for (final b in _here.blocks)
        if (b is GuideKeys) ...b.keys.map((k) => k.$3) else ?b.picture,
    ];
    if (_pictures.isEmpty) _pictures = const [GuidePicture()];
    _show(math.min(to.picture, _pictures.length - 1),
        turn: to.turn, jump: jump);
  }

  void _show(int picture, {int turn = 0, bool jump = false}) {
    _stop();
    _way = 0;
    _shown = picture;
    final now = _pictures[picture];
    _scene = GuideScene(now);
    _at = math.min(turn, _steps.length);
    _camera
      ..defaultYaw = now.look.$1
      ..defaultPitch = now.look.$2;
    _look(jump ? Duration.zero : const Duration(milliseconds: 500));
    _remember();
  }

  /// Back to the view this picture is meant to be seen from.
  void _look([Duration time = const Duration(milliseconds: 400)]) {
    final now = _scene.picture;
    unawaited(_camera.animateTo(
      yaw: now.look.$1,
      pitch: now.look.$2,
      zoom: _zoom,
      duration: time,
    ));
  }

  /// The plain cube has no long corners, so it gets closer.
  double get _zoom => _scene.picture.cube ? 1.35 : 1.15;

  /// A quick look from another screen doesn't move the bookmark.
  void _remember() {
    if (widget.part == null) setGuidePlace(_place);
  }

  /// To another part, by the list or the buttons at the end.
  void _goTo(int part) => setState(() {
        _trail.clear();
        _open(_top(_guide![part].id));
      });

  /// To the part a link leads to.
  void _follow(String part) {
    if (_trail.isNotEmpty && _trail.last.part == part) return _goBack();
    setState(() {
      _trail.add(_place);
      _open(_top(part));
    });
  }

  /// Back to where the last link was tapped.
  void _goBack() => setState(() => _open(_trail.removeLast()));

  // ------------------------------------------------------------- turning

  void _onTurn(AnimationStatus status) {
    if (status != AnimationStatus.completed || _way == 0) return;
    setState(_settle);
    _remember();
    if (_done) _stop();
    if (_playing) _wait = Timer(_pace(_speeds[_speed].$3), () => _turn(1));
  }

  /// Rounds after the first go faster.
  Duration _pace(Duration normal) =>
      !_done && _steps[_at].round > 1 ? normal * 0.6 : normal;

  /// A turn that is on its way is finished at once.
  void _settle() {
    _anim.stop();
    _at += _way;
    _way = 0;
    _anim.value = 0;
  }

  void _turn(int way) {
    _wait?.cancel();
    setState(() {
      _settle();
      if (way > 0 ? _done : _at == 0) return;
      _way = way;
      _anim
        ..duration = _pace(_speeds[_speed].$2)
        ..forward(from: 0);
    });
  }

  /// No more turns by themselves. One that is on its way goes on.
  void _stop() {
    _wait?.cancel();
    _playing = false;
  }

  void _step(int way) {
    _stop();
    _turn(way);
  }

  void _togglePlay() {
    if (_playing) {
      setState(_stop);
      return;
    }
    final again = _done && _way == 0;
    setState(() {
      _playing = true;
      if (again) _at = 0;
    });
    if (again) {
      _wait = Timer(const Duration(milliseconds: 500), () => _turn(1));
    } else if (_way == 0) {
      _turn(1);
    }
  }

  /// Shows a picture of this part. One with turns starts to play.
  void _pick(GuidePicture picture) {
    final to = _pictures.indexOf(picture);
    if (to == _shown && _steps.isNotEmpty) {
      _togglePlay();
      return;
    }
    setState(() {
      _show(to);
      if (_steps.isEmpty) return;
      _playing = true;
      _wait = Timer(const Duration(milliseconds: 800), () => _turn(1));
    });
  }

  /// Goes to the nearest of the steps that stand for a written turn.
  void _jumpTo(int written) {
    final steps = [
      for (final (i, s) in _steps.indexed)
        if (s.written == written) i,
    ];
    setState(() {
      _stop();
      _settle();
      _at = steps.reduce((a, b) => (a - _at).abs() <= (b - _at).abs() ? a : b);
    });
    _remember();
  }

  void _cycleSpeed() {
    setState(() => _speed = (_speed + 1) % _speeds.length);
    if (_way == 0) return;
    _anim
      ..duration = _pace(_speeds[_speed].$2)
      ..forward();
  }

  // ---------------------------------------------------------------- view

  /// Text in the colours of the user's puzzle.
  String _own(String text) => inColours(text, currentScheme.value);

  @override
  Widget build(BuildContext context) {
    final ready = _guide != null;
    return PopScope(
      canPop: _trail.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          // The text scrolls far below it.
          scrolledUnderElevation: 0,
          title: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('How to solve it'),
          ),
          actions: [
            TextButton.icon(
              key: const ValueKey('guide-contents'),
              icon: const Icon(Icons.list),
              label: const Text('Contents'),
              onPressed: ready ? _openContents : null,
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          child: !ready
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(builder: (context, box) {
                  final sideways = box.maxWidth > box.maxHeight;
                  final big = MediaQuery.textScalerOf(context).scale(1) > 1.3;
                  final plays = _here.blocks.any((b) => b is GuideRow);
                  final player = Column(children: [
                    Expanded(child: _viewer(context)),
                    if (plays) _controls(),
                  ]);
                  final text = Material(
                    color: Theme.of(context).colorScheme.surface,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [Expanded(child: _text(context)), _onward()],
                    ),
                  );
                  // The puzzle gets this much, or less if all the words fit
                  // in sight then.
                  final puzzle = math.min(
                      box.maxHeight * (big ? 0.42 : 0.46), box.maxWidth + 56);
                  return sideways
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: player),
                            SizedBox(
                              width: (box.maxWidth * 0.5).clamp(280.0, 560.0),
                              child: text,
                            ),
                          ],
                        )
                      : Column(children: [
                          Expanded(child: player),
                          _FitOrScroll(
                            usual: box.maxHeight - puzzle,
                            most: box.maxHeight * (plays ? 0.6 : 0.7),
                            child: text,
                          ),
                        ]);
                }),
        ),
      ),
    );
  }

  Widget _viewer(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final picture = _scene.picture;
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: puzzleBackdrop(scheme),
            child: AnimatedBuilder(
              animation: _anim,
              builder: (context, _) {
                final state = _scene.states[_at];
                Set<Vec3> at(Set<int> pieces) =>
                    {for (final id in pieces) state.pieces[id].position};
                return MorphixView(
                  state: state,
                  activeMove: _way < 0
                      ? _steps[_at - 1].turn.inverse
                      : (_done ? null : _steps[_at].turn),
                  progress: _way == 0 ? 0 : _anim.value,
                  camera: _camera,
                  mesh: picture.cube ? MorphixMesh.cube : null,
                  highlightSlots: at(_scene.about),
                  steadyGlow: true,
                  fadedSlots: at(_scene.faded),
                  pullOut: picture.kind == null ? 0 : 0.42,
                );
              },
            ),
          ),
        ),
        Positioned(
          left: 14,
          right: 12,
          top: 8,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: IgnorePointer(child: _caption())),
              // Only there once the picture was dragged or pinched.
              ListenableBuilder(
                listenable: _camera,
                builder: (context, _) => _camera.isAnimating ||
                        (_camera.distanceTo(picture.look.$1, picture.look.$2) <
                                0.06 &&
                            (_camera.zoom - _zoom).abs() < 0.06)
                    ? const SizedBox.shrink()
                    : FilledButton.icon(
                        key: const ValueKey('guide-centre'),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          minimumSize: const Size(48, 40),
                        ),
                        onPressed: _look,
                        icon: const Icon(Icons.filter_center_focus, size: 18),
                        label: const Text('Centre puzzle'),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// What the picture shows, or the turn that comes next.
  Widget _caption() {
    final say = _scene.picture.say.where((s) => s.isNotEmpty).toList();
    String big = '', small = '';
    if (_steps.isEmpty) {
      if (say.isNotEmpty) big = say.first;
      if (say.length > 1) small = say[1];
    } else if (_done && _way == 0) {
      big = 'Done';
      small = 'Press play to see it again';
    } else {
      final step = _steps[_way < 0 ? _at - 1 : _at];
      big = turnWords(step.turn);
      small = [
        step.turn.notation,
        if (step.rounds > 1)
          'round ${step.round} of ${step.rounds}'
        else if (_steps.length > 1)
          'turn ${(_way < 0 ? _at - 1 : _at) + 1} of ${_steps.length}',
      ].join(', ');
    }
    const shadows = [Shadow(blurRadius: 6), Shadow(blurRadius: 2)];
    return Semantics(
      liveRegion: !_playing,
      child: Text.rich(
        key: const ValueKey('guide-caption'),
        TextSpan(children: [
          TextSpan(
            text: _own(big),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          if (small.isNotEmpty)
            TextSpan(text: '\n${_own(small)}', style: const TextStyle(fontSize: 13)),
        ]),
        style: const TextStyle(color: Colors.white, height: 1.3, shadows: shadows),
      ),
    );
  }

  Widget _controls() {
    final atStart = _at == 0 && _way == 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: PlayerControls(
        name: 'guide',
        startLabel: 'To turn 1',
        playing: _playing,
        speed: _speeds[_speed].$1,
        onStart: atStart ? null : () => setState(() => _show(_shown)),
        onPrevious: atStart ? null : () => _step(-1),
        onPlay: _togglePlay,
        onNext: _done && _way == 0 ? null : () => _step(1),
        onSpeed: _cycleSpeed,
      ),
    );
  }

  Widget _text(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final guide = _guide!, here = _here;
    final quiet = theme.textTheme.labelLarge
        ?.copyWith(color: scheme.onSurfaceVariant);
    final text = SingleChildScrollView(
      key: ObjectKey(_scroll),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_trail.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: BackChip(
                  key: const ValueKey('guide-back'),
                  label: 'Back to: ${guide.firstWhere((p) => p.id == _trail.last.part).title}',
                  onBack: _goBack,
                  onDismiss: () => setState(_trail.clear),
                ),
              ),
            ),
          Row(
            children: [
              Expanded(child: Text(here.section, style: quiet)),
              const SizedBox(width: 12),
              Text('${_part + 1} of ${guide.length}', style: quiet),
            ],
          ),
          const SizedBox(height: 2),
          Semantics(
            header: true,
            child: Text(
              here.title,
              style: theme.textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800, height: 1.2),
            ),
          ),
          const SizedBox(height: 10),
          for (final b in here.blocks)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: switch (b) {
                GuideText() => _paragraph(theme, b),
                GuidePiece() => _piece(theme, b),
                GuideRow() => _row(b.picture!),
                GuideKeys() => Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [for (final k in b.keys) _key(scheme, k)],
                  ),
              },
            ),
        ],
      ),
    );
    return NotificationListener<ScrollEndNotification>(
      onNotification: (_) {
        _remember();
        return false;
      },
      child: text,
    );
  }

  /// The way to the next part. Always in sight, the words scroll above it.
  Widget _onward() {
    final guide = _guide!;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Row(
          children: [
            if (_part > 0)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: IconButton.outlined(
                  key: const ValueKey('guide-previous'),
                  tooltip: 'Back: ${guide[_part - 1].title}',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => _goTo(_part - 1),
                ),
              ),
            if (_part + 1 < guide.length)
              Expanded(
                child: FilledButton(
                  key: const ValueKey('guide-onward'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: () => _goTo(_part + 1),
                  child: Text(
                    'Next: ${guide[_part + 1].title}',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _paragraph(ThemeData theme, GuideText text) {
    final words = _Words(
      [for (final s in text.spans) GuideSpan(_own(s.text), s.to)],
      onLink: _follow,
      style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
    );
    final picture = text.picture;
    if (picture != null && _pictures.length > 1) {
      return _card(
        picture,
        leading: Icon(Icons.view_in_ar,
            size: 22,
            color: _isShown(picture)
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant),
        child: words,
      );
    }
    if (!text.bullet) return words;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Text('•  ', style: theme.textTheme.bodyLarge),
        ),
        Expanded(child: words),
      ],
    );
  }

  /// The same pieces as in the small pictures on the website.
  static const _examples = {
    'diamond': 'U',
    'wedge': 'UF',
    'tip': 'UFR',
    'centre': 'UFL',
  };

  Widget _piece(ThemeData theme, GuidePiece piece) {
    final picture = piece.picture!, look = picture.look;
    return _card(
      picture,
      leading: PieceIcon(
        pieceId: _solved.pieceAt(placeOf(_examples[picture.kind]!))!.id,
        rot: Mat3.identity,
        camera: _iconViews[picture] ??=
            MorphixCamera(defaultYaw: look.$1, defaultPitch: look.$2),
        size: 48,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(
            text: piece.name,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
            children: [
              TextSpan(
                text: '  ${piece.count}',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          )),
          Text(piece.looks, style: theme.textTheme.bodyLarge),
          Text(
            'On a cube: ${piece.onCube.toLowerCase()}',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  bool _isShown(GuidePicture picture) => identical(_pictures[_shown], picture);

  static final MorphixState _solved = MorphixState.solved();

  /// Something in the text with a picture of its own. Tap it to see it.
  Widget _card(GuidePicture picture,
      {required Widget leading, required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    final shown = _isShown(picture);
    return Semantics(
      button: true,
      selected: shown,
      hint: 'Shows it on the puzzle',
      child: Material(
        color: shown ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
              color: shown ? scheme.primary : scheme.outlineVariant,
              width: shown ? 1.6 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _pick(picture),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _key(ColorScheme scheme, (String, String, GuidePicture) key) {
    final (letter, words, picture) = key;
    final on = _isShown(picture);
    return OutlinedButton(
      key: ValueKey('guide-key-$letter'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        backgroundColor: on ? scheme.primary : null,
        foregroundColor: on ? scheme.onPrimary : scheme.onSurface,
      ),
      onPressed: () => _pick(picture),
      child: Text.rich(TextSpan(
        text: letter,
        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
        children: [
          TextSpan(
            text: '  $words',
            style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
          ),
        ],
      )),
    );
  }

  /// A row of turns. Tap it to play it, tap a turn to go there.
  Widget _row(GuidePicture picture) {
    final scheme = Theme.of(context).colorScheme;
    final shown = _isShown(picture);
    final groups = shown ? _scene.groups : parseRow(picture.turns);
    final now = shown && !(_done && _way == 0)
        ? _steps[_way < 0 ? _at - 1 : _at].written
        : null;
    Widget chip(Turn turn, int written) => _TurnChip(
          turn: turn,
          now: written == now,
          onTap: shown ? () => _jumpTo(written) : () => _pick(picture),
        );
    Text mark(String text) => Text(text,
        style: TextStyle(
            color: scheme.onSurface, fontSize: 17, fontWeight: FontWeight.w700));

    return Semantics(
      container: true,
      selected: shown,
      label: 'Turns: ${picture.turns}',
      child: Material(
        key: ValueKey('guide-row-${_pictures.indexOf(picture)}'),
        color: shown ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
              color: shown ? scheme.primary : scheme.outlineVariant,
              width: shown ? 1.6 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: shown ? null : () => _pick(picture),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
            child: Row(
              children: [
                IconButton(
                  tooltip: shown && _playing ? 'Pause' : 'Show these turns',
                  iconSize: 30,
                  color: scheme.primary,
                  icon: Icon(shown && _playing
                      ? Icons.pause_circle
                      : Icons.play_circle),
                  onPressed: () => _pick(picture),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final g in groups)
                        // Brackets stay together on one line if they fit.
                        Wrap(
                          spacing: 3,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final (i, turn) in g.turns.indexed)
                              if (g.times == 1)
                                chip(turn, g.first + i)
                              else
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  if (i == 0) mark('('),
                                  chip(turn, g.first + i),
                                  if (i == g.turns.length - 1)
                                    mark(') ×${g.times}'),
                                ]),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openContents() {
    setState(_stop);
    final guide = _guide!, now = GlobalKey();
    // The list opens where the reader is.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final here = now.currentContext;
      if (here != null) Scrollable.ensureVisible(here, alignment: 0.5);
    });
    showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        return ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, p) in guide.indexed)
                  KeyedSubtree(
                    key: i == _part ? now : null,
                    child: ListTile(
                      key: ValueKey('guide-to-${p.id}'),
                      visualDensity: const VisualDensity(vertical: -3),
                      selected: i == _part,
                      contentPadding: EdgeInsets.only(
                          left: p.section.isEmpty ? 24 : 44, right: 24),
                      title: Text(
                        p.title,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: p.section.isEmpty
                              ? FontWeight.w800
                              : FontWeight.w400,
                          color: i == _part ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                      trailing:
                          i == _part ? const Icon(Icons.place, size: 20) : null,
                      onTap: () => Navigator.of(context).pop(i),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ).then((to) {
      if (to != null && mounted) _goTo(to);
    });
  }
}

/// As high as its child wants to be, up to [most]. If that is not enough the
/// child has to scroll anyway, and then it gets the [usual] height.
class _FitOrScroll extends SingleChildRenderObjectWidget {
  const _FitOrScroll(
      {required this.usual, required this.most, required super.child});
  final double usual, most;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFitOrScroll((usual, most));

  @override
  void updateRenderObject(BuildContext context, _RenderFitOrScroll box) =>
      box.heights = (usual, most);
}

class _RenderFitOrScroll extends RenderProxyBox {
  _RenderFitOrScroll(this._heights);

  (double, double) _heights;
  set heights((double, double) now) {
    if (now == _heights) return;
    _heights = now;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final (usual, most) = _heights;
    final width = constraints.maxWidth;
    final wants = child!.getMaxIntrinsicHeight(width);
    child!.layout(
      BoxConstraints.tightFor(
          width: width, height: wants > most ? usual : math.max(wants, usual)),
      parentUsesSize: true,
    );
    size = child!.size;
  }
}

/// Words with links in them.
class _Words extends StatefulWidget {
  const _Words(this.spans, {required this.onLink, this.style});
  final List<GuideSpan> spans;
  final ValueChanged<String> onLink;
  final TextStyle? style;

  @override
  State<_Words> createState() => _WordsState();
}

class _WordsState extends State<_Words> {
  final Map<String, TapGestureRecognizer> _links = {};

  @override
  void dispose() {
    for (final l in _links.values) {
      l.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text.rich(
      TextSpan(children: [
        for (final s in widget.spans)
          TextSpan(
            text: s.text,
            style: s.to == null
                ? null
                : TextStyle(
                    color: scheme.primary,
                    decoration: TextDecoration.underline,
                    decorationColor: scheme.primary,
                  ),
            recognizer: s.to == null
                ? null
                : ((_links[s.to!] ??= TapGestureRecognizer())
                  ..onTap = () => widget.onLink(s.to!)),
          ),
      ]),
      style: widget.style,
    );
  }
}

/// One turn in a row.
class _TurnChip extends StatelessWidget {
  const _TurnChip({required this.turn, required this.now, required this.onTap});
  final Turn turn;

  /// This turn is on its way, or comes next.
  final bool now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: now,
      label: '${turn.notation}. ${turnWords(turn)}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: now ? scheme.primary : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 30, minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  turn.notation,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: now ? scheme.onPrimary : scheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
