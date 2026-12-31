import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../ui/puzzle_palette.dart';
import '../visualizer/morphix_painter.dart';
import '../ui/settings.dart';
import 'scan_geometry.dart';
import 'scan_overlays.dart';

/// First-time explainer for the scanner: 3 short, skippable panels with a
/// live 3D model.
class ScanOnboarding extends StatefulWidget {
  const ScanOnboarding({super.key, required this.onDone});

  final VoidCallback onDone;

  static const Key skipKey = Key('scan-onboarding-skip');
  static const Key nextKey = Key('scan-onboarding-next');

  /// Shown before the first scan only. The help button opens it again.
  static bool seen = false;

  @override
  State<ScanOnboarding> createState() => _ScanOnboardingState();
}

class _ScanOnboardingState extends State<ScanOnboarding> {
  final PageController _pages = PageController();
  final MorphixCamera _camera = MorphixCamera();
  final MorphixState _solved = MorphixState.solved();
  int _page = 0;
  PieceType _type = PieceType.tip;
  int _diamond = 0;
  Timer? _timer;
  bool _userPicked = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 2200), (_) => _step());
  }

  void _step() {
    if (!mounted) return;
    setState(() {
      if (_page == 0 && !_userPicked) {
        _type = PieceType.values[(_type.index + 1) % PieceType.values.length];
      } else if (_page == 1) {
        _diamond = (_diamond + 1) % kScanOrder.length;
        final s = kScanOrder[_diamond];
        _camera.lookAt(s.normal, up: holdUp(s, currentScheme.value));
      }
    });
  }

  void _onPage(int p) {
    setState(() {
      _page = p;
      if (p == 1) _diamond = 0;
    });
    if (p == 0) _camera.reset();
    if (p == 1) {
      final s = kScanOrder[_diamond];
      _camera.lookAt(s.normal, up: holdUp(s, currentScheme.value));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    _camera.dispose();
    super.dispose();
  }

  void _done() {
    setScanIntroSeen();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final highlight = switch (_page) {
      0 => _type.slots,
      1 => {kScanOrder[_diamond].normal},
      _ => {Side.F.normal},
    };
    final panels = [
      (
        'Meet the pieces',
        _type.blurb,
      ),
      (
        'It turns around the diamonds',
        'Every turn spins around one of the 6 two-colour diamonds. '
            'They always stay in the middle, so look for them first.',
      ),
      (
        'One photo per diamond',
        'Match the diamond to the one on screen, same colours left and '
            'right. ${kIsWeb ? 'Then tap Take photo.' : 'The photo takes itself.'}',
      ),
    ];
    return Material(
      color: scheme.surface,
      child: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: ScanOnboarding.skipKey,
                onPressed: _done,
                child: const Text('Skip'),
              ),
            ),
            Expanded(
              flex: 4,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_page == 2)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: HoldPicture(
                        left: physicalColour(
                            centerPhysical(Side.F, currentScheme.value)[0]),
                        right: physicalColour(
                            centerPhysical(Side.F, currentScheme.value)[1]),
                      ),
                    )
                  else
                    ExcludeSemantics(
                      excluding: _page != 0,
                      child: IgnorePointer(
                        ignoring: _page != 0,
                        child: MorphixView(
                          state: _solved,
                          camera: _camera,
                          showArrow: false,
                          highlightSlots: highlight,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_page == 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  spacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final t in PieceType.values)
                      ChoiceChip(
                        label: Text(t.label),
                        selected: t == _type,
                        onSelected: (_) => setState(() {
                          _type = t;
                          _userPicked = true;
                        }),
                      ),
                  ],
                ),
              ),
            if (_page == 1)
              Text(
                '${diamondName(kScanOrder[_diamond], currentScheme.value)} '
                'diamond',
                style: theme.textTheme.titleSmall,
              ),
            if (_page == 2)
              Text(
                holdInstruction(Side.F, currentScheme.value),
                style: theme.textTheme.titleSmall,
              ),
            Expanded(
              flex: 3,
              child: PageView(
                controller: _pages,
                onPageChanged: _onPage,
                children: [
                  for (final (title, body) in panels)
                    SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                      child: Column(
                        children: [
                          Text(title,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 10),
                          Text(body,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyLarge
                                  ?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Row(
                children: [
                  for (var i = 0; i < panels.length; i++)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      width: i == _page ? 18 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == _page ? scheme.primary : scheme.outlineVariant,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  const Spacer(),
                  FilledButton(
                    key: ScanOnboarding.nextKey,
                    onPressed: _page == panels.length - 1
                        ? _done
                        : () => _pages.nextPage(
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeOut),
                    child: Text(
                        _page == panels.length - 1 ? 'Start scanning' : 'Next'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
