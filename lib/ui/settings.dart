/// The few choices the app remembers between starts, and the screen for them.
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../editor/layout_picker.dart';
import '../engine/colour_scheme.dart';
import '../scanner/scan_onboarding.dart';
import 'puzzle_palette.dart';

/// Writes the first letter of each colour on the 3D puzzle.
final ValueNotifier<bool> colourLetters = ValueNotifier(false);

/// The picture swings round to the side that turns next.
final ValueNotifier<bool> followTurns = ValueNotifier(true);

/// The user has said which of the two layouts their puzzle has.
bool layoutChosen = false;

/// A place in the guide: the part, the picture in it, the turn, and how far
/// down the text was.
typedef GuidePlace = ({String part, int picture, int turn, double scroll});

/// Where the guide was left.
GuidePlace guidePlace = (part: '', picture: 0, turn: 0, scroll: 0);

SharedPreferences? _saved;

/// Reads the saved choices. When the phone can't give them, the app starts with
/// the defaults and asks again.
Future<void> loadSettings() async {
  try {
    final saved = _saved = await SharedPreferences.getInstance();
    colourLetters.value = saved.getBool('colourLetters') ?? false;
    followTurns.value = saved.getBool('followTurns') ?? true;
    ScanOnboarding.seen = saved.getBool('scanIntroSeen') ?? false;
    final layout = saved.getString('layout');
    layoutChosen = ColourScheme.all.any((s) => s.id == layout);
    if (layoutChosen) currentScheme.value = ColourScheme.byId(layout!);
    if (saved.getStringList('guidePlace')
        case [final part, final picture, final turn, final scroll]) {
      guidePlace = (
        part: part,
        picture: int.tryParse(picture) ?? 0,
        turn: int.tryParse(turn) ?? 0,
        scroll: double.tryParse(scroll) ?? 0,
      );
    }
  } catch (e) {
    debugPrint('Settings not loaded: $e');
  }
}

void setLayout(ColourScheme layout) {
  currentScheme.value = layout;
  layoutChosen = true;
  _saved?.setString('layout', layout.id);
}

/// The short explainer before the first scan has been read or skipped.
void setScanIntroSeen() {
  ScanOnboarding.seen = true;
  _saved?.setBool('scanIntroSeen', true);
}

void setGuidePlace(GuidePlace at) {
  guidePlace = at;
  _saved?.setStringList(
      'guidePlace', [at.part, '${at.picture}', '${at.turn}', '${at.scroll}']);
}

void setColourLetters(bool on) {
  colourLetters.value = on;
  _saved?.setBool('colourLetters', on);
}

void setFollowTurns(bool on) {
  followTurns.value = on;
  _saved?.setBool('followTurns', on);
}

/// The first letter of [colour] centred on [at], when letters are switched on.
void drawColourLetter(Canvas canvas, Offset at, double size, Color colour) {
  final physical = physicalColours.indexOf(colour);
  if (!colourLetters.value || physical < 0) return;
  final (edge, fill) = _letters[(physical, (size * 2).round())] ??=
      _layOutLetter(physicalColourNames[physical][0], size);
  final corner = at - Offset(fill.width / 2, fill.height / 2);
  edge.paint(canvas, corner);
  fill.paint(canvas, corner);
}

/// Laid out once per colour and half pixel of size, not on every frame.
final Map<(int, int), (TextPainter, TextPainter)> _letters = {};

(TextPainter, TextPainter) _layOutLetter(String letter, double size) {
  TextPainter text(Paint ink) => TextPainter(
        text: TextSpan(
          text: letter,
          style: TextStyle(
              fontSize: size, fontWeight: FontWeight.w900, foreground: ink),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
  // White with a dark edge reads on all four colours, also in the shade.
  return (
    text(Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size * 0.22
      ..strokeJoin = StrokeJoin.round
      ..color = const Color(0xE6101116)),
    text(Paint()..color = const Color(0xFFFFFFFF)),
  );
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.version});
  final String version;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          children: [
            ValueListenableBuilder(
              valueListenable: colourLetters,
              builder: (_, on, _) => SwitchListTile(
                key: const ValueKey('setting-letters'),
                secondary: const Icon(Icons.abc),
                title: const Text('Letters on the colours'),
                subtitle: const Text(
                    'Shows Y, R, B and G on the puzzle, for when two colours look alike.'),
                value: on,
                onChanged: setColourLetters,
              ),
            ),
            ValueListenableBuilder(
              valueListenable: followTurns,
              builder: (_, on, _) => SwitchListTile(
                key: const ValueKey('setting-follow'),
                secondary: const Icon(Icons.threesixty),
                title: const Text('Show the side that turns'),
                subtitle: const Text(
                    'The picture swings round for you at each step. Switch it off to always look at the front.'),
                value: on,
                onChanged: setFollowTurns,
              ),
            ),
            StatefulBuilder(
              builder: (context, redraw) => ListTile(
                key: const ValueKey('setting-layout'),
                leading: const Icon(Icons.change_history),
                title: const Text('Colour layout'),
                subtitle: Text(layoutChosen
                    ? 'Layout ${currentScheme.value.id}. Tap to change it.'
                    : 'Not chosen yet. The app asks when it needs it.'),
                onTap: () async {
                  await showLayoutPicker(context, showCurrent: layoutChosen);
                  if (context.mounted) redraw(() {});
                },
              ),
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Version'),
              subtitle: Text(version),
            ),
          ],
        ),
      );
}
