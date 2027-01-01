import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'engine/geometry.dart';
import 'engine/morphix_state.dart';
import 'engine/scramble.dart';
import 'guide/guide_screen.dart';
import 'guide/guide_text.dart';
import 'scanner/scan_screen.dart';
import 'editor/layout_picker.dart';
import 'editor/piece_editor_screen.dart';
import 'solve/solve_screen.dart';
import 'solve/solver_service.dart';
import 'ui/settings.dart';
import 'visualizer/morphix_painter.dart';

const String appName = 'Mastermorphix Solver';

/// Shown in Settings; the same as the version in pubspec.yaml.
const String appVersion = '1.8.1';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadSettings();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  // Build the solver tables in the background while the user looks around.
  SolverService.instance.warmUp();
  // In a browser the guide is there even if the connection goes away later.
  loadGuide().ignore();
  runApp(const MegamorphicApp());
}

class MegamorphicApp extends StatelessWidget {
  const MegamorphicApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF3F7CFF),
      brightness: Brightness.dark,
    );
    return MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: scheme, useMaterial3: true),
      home: const HomeScreen(),
    );
  }
}

/// Solves [state] with a progress dialog, then opens the guided solve screen.
Future<void> solveAndShow(BuildContext context, MorphixState state) async {
  // A second tap while it is still working would open everything twice.
  if (_solving) return;
  _solving = true;
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    // Back must not close it: the code below closes it when done.
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          CircularProgressIndicator(),
          SizedBox(width: 20),
          Expanded(child: Text('Working out the turns…')),
        ]),
      ),
    ),
  );
  var waiting = true;
  try {
    final result = await SolverService.instance.solve(state);
    nav.pop();
    waiting = _solving = false;
    if (result.moves.isEmpty) {
      messenger.showSnackBar(
          const SnackBar(content: Text('This puzzle is already solved.')));
      return;
    }
    await nav.push(MaterialPageRoute<void>(
      builder: (_) => SolveScreen(start: state, moves: result.moves),
    ));
  } catch (e) {
    if (waiting) nav.pop();
    messenger.showSnackBar(SnackBar(
        content: Text(e is ArgumentError ? '${e.message}' : 'That didn\'t work. Please try again.')));
  } finally {
    _solving = false;
  }
}

bool _solving = false;

/// Asks for the puzzle's mirror layout the first time (needed for colour
/// names). The answer is kept, and Settings can change it.
Future<bool> ensureLayout(BuildContext context) async =>
    layoutChosen || await showLayoutPicker(context, showCurrent: false) != null;

/// Scan → 3D piece editor → solve.
Future<void> startScan(BuildContext context) async {
  if (!await ensureLayout(context) || !context.mounted) return;
  final nav = Navigator.of(context);
  var leans = const <Vec3, (int, double)>{};
  await nav.push(MaterialPageRoute<void>(
    builder: (ctx) => ScanScreen(
      onWedgeLeans: (l) => leans = l,
      onStickersReady: (stickers) {
        // Nothing was scanned: the same clean editor as from the first screen.
        final scanned = stickers.any((s) => s >= 0);
        Navigator.of(ctx).pushReplacement(MaterialPageRoute<void>(
          builder: (ectx) => PieceEditorScreen(
            initialModelStickers:
                scanned ? stickers : List.of(MorphixState.solvedStickers),
            fromScan: scanned,
            wedgeLeans: leans,
            onSolve: (s) => solveAndShow(ectx, s),
          ),
        ));
      },
    ),
  ));
}

/// Opens the 3D piece editor directly.
Future<void> openEditor(BuildContext context, List<int> modelStickers) async {
  if (!await ensureLayout(context) || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (ctx) => PieceEditorScreen(
      initialModelStickers: modelStickers,
      onSolve: (s) => solveAndShow(ctx, s),
    ),
  ));
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  Widget _preview() => MorphixView(state: sampleScrambleState());

  Widget _tagline(ThemeData theme, {required bool compact}) => Text(
        'Scan your scrambled puzzle and follow the turns '
        'one by one until it\'s solved.',
        textAlign: TextAlign.center,
        style:
            compact ? theme.textTheme.bodyMedium : theme.textTheme.bodyLarge,
      );

  List<Widget> _buttons(BuildContext context, {required bool compact}) => [
        FilledButton.icon(
          icon: const Icon(Icons.camera_alt),
          label: const Text('Scan my puzzle'),
          style: FilledButton.styleFrom(
              minimumSize: Size.fromHeight(compact ? 50 : 56)),
          onPressed: () => startScan(context),
        ),
        SizedBox(height: compact ? 8 : 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.edit),
          label: const Text('Set up pieces in 3D'),
          style:
              OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: () =>
              openEditor(context, List.of(MorphixState.solvedStickers)),
        ),
        SizedBox(height: compact ? 8 : 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.menu_book),
          label: const Text('How to solve it'),
          style:
              OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: () async {
            // The guide shows the puzzle in the user's own colours.
            await ensureLayout(context);
            if (context.mounted) await openGuide(context);
          },
        ),
        SizedBox(height: compact ? 8 : 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.auto_awesome),
          label: const Text('See an example solve'),
          style:
              OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: () => solveAndShow(context,
              MorphixState.solved().applyAll(randomScramble(Random()))),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(appName),
        ),
        actions: [
          IconButton(
            key: const ValueKey('open-settings'),
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const SettingsScreen(version: appVersion))),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final compact = c.maxHeight < 660;
          final pad = compact ? 16.0 : 20.0;
          final buttons = _buttons(context, compact: compact);
          if (c.maxWidth > c.maxHeight) {
            // Landscape: the puzzle preview sits beside the actions, so every
            // button is visible without scrolling.
            return Padding(
              padding: EdgeInsets.all(pad),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 5, child: _preview()),
                  SizedBox(width: pad),
                  Expanded(
                    flex: 6,
                    child: Center(
                      child: SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _tagline(theme, compact: true),
                              const SizedBox(height: 12),
                              ...buttons,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }
          final previewHeight = max(0.0, min(c.maxWidth - pad * 2,
              min(320.0, max(160.0, c.maxHeight * 0.42))));
          return SingleChildScrollView(
            padding: EdgeInsets.all(pad),
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minHeight: max(0, c.maxHeight - pad * 2)),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: previewHeight, child: _preview()),
                  SizedBox(height: compact ? 6 : 10),
                  _tagline(theme, compact: compact),
                  SizedBox(height: compact ? 16 : 24),
                  ...buttons,
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}
