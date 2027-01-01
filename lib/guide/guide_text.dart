/// The guide "How to solve a Mastermorphix". Its words and its turns are read
/// from the website's own page, so the app and the website always say the same.
/// What only makes sense on the website has `data-web` there and is left out.
library;

import 'package:flutter/services.dart' show rootBundle;

import '../engine/colour_scheme.dart';

/// The page, packed into the app.
const String guideFile = 'web/how-to-solve-a-mastermorphix/index.html';

List<GuidePart>? _guide;

/// The guide, read once. Needs no internet.
Future<List<GuidePart>> loadGuide() async =>
    _guide ??= parseGuide(await rootBundle.loadString(guideFile));

/// The guide when it was read already.
List<GuidePart>? get loadedGuide => _guide;

/// A heading and what stands under it.
class GuidePart {
  GuidePart(this.id, this.title, this.section, this.picture);

  /// The same as on the website, for links.
  final String id;
  final String title;

  /// The bigger heading this part stands under. Empty when it is one itself.
  final String section;

  /// What the puzzle shows first, if the part has a picture of its own.
  final GuidePicture? picture;
  final List<GuideBlock> blocks = [];
}

/// Words in a sentence. [to] is the part of the guide a link goes to.
class GuideSpan {
  const GuideSpan(this.text, [this.to]);
  final String text;
  final String? to;
}

/// What the 3D puzzle shows, and the turns it plays.
class GuidePicture {
  const GuidePicture({
    this.say = const [],
    this.from = '',
    this.turns = '',
    this.rounds = 1,
    this.mark,
    this.faded,
    this.kind,
    this.look = (-0.7, 0.55),
    this.cube = false,
  });

  /// The words next to the puzzle, one or two lines.
  final List<String> say;

  /// Turns that lead from the solved puzzle to the first position.
  final String from;

  /// A row of turns as it is written, like "(R' D' R D) ×2 U".
  final String turns;

  /// How often the row has to be done.
  final int rounds;

  /// Places that stand out, like "UF UFR", and places that are not finished.
  /// Null: worked out from what the turns do.
  final String? mark, faded;

  /// All pieces of one kind stand out: diamond, wedge, tip or centre.
  final String? kind;

  /// How the camera looks at it: yaw and pitch.
  final (double, double) look;

  /// Shows the same pieces as a plain 3x3 cube.
  final bool cube;
}

sealed class GuideBlock {
  const GuideBlock(this.picture);
  final GuidePicture? picture;
}

class GuideText extends GuideBlock {
  const GuideText(this.spans, super.picture, {this.bullet = false});
  final List<GuideSpan> spans;
  final bool bullet;
}

/// One of the four kinds of pieces.
class GuidePiece extends GuideBlock {
  const GuidePiece(super.picture, this.name, this.count, this.looks, this.onCube);
  final String name, count, looks, onCube;
}

/// A row of turns to play and to copy.
class GuideRow extends GuideBlock {
  const GuideRow(super.picture);
}

/// Single letters to try out.
class GuideKeys extends GuideBlock {
  const GuideKeys(this.keys) : super(null);
  final List<(String, String, GuidePicture)> keys;
}

/// [text] for somebody whose puzzle has [scheme]: on the mirrored version blue
/// and green have changed places, and nothing else is different.
String inColours(String text, ColourScheme scheme) =>
    text.replaceAllMapped(_colourWord, (m) {
      final word = m[0]!;
      final model = physicalColourNames
          .indexWhere((c) => c.toLowerCase() == word.toLowerCase());
      final own = physicalColourNames[scheme.toPhysical(model)];
      return word[0] == word[0].toUpperCase() ? own : own.toLowerCase();
    });

final RegExp _colourWord =
    RegExp('\\b(?:${physicalColourNames.join('|')})\\b', caseSensitive: false);

/// Reads the page. Throws on anything the app has no way to show, so nothing
/// can get lost without a test noticing.
List<GuidePart> parseGuide(String html) {
  final parts = <GuidePart>[];
  var section = '';

  void read(_Tag tag, GuidePicture? picture) {
    if (tag.data.containsKey('web') || tag.name == 'nav') return;
    switch (tag.name) {
      case 'main' || 'section':
        for (final t in tag.tags) {
          read(t, null);
        }
      case 'div':
        for (final t in tag.tags) {
          read(t, tag.picture);
        }
      case 'h1' || 'h2' || 'h3':
        final title = tag.text;
        if (tag.name != 'h3') section = '';
        parts.add(GuidePart(tag.id ?? 'start', title, section, picture));
        if (tag.name == 'h2') section = title;
      case 'p' when tag.isA('turns'):
        parts.last.blocks.add(GuideRow(tag.picture));
      case 'p':
        parts.last.blocks.add(GuideText(tag.spans, tag.picture));
      case 'ul' when tag.isA('keys'):
        parts.last.blocks.add(GuideKeys([
          for (final li in tag.tags) _key(li.tags.single.text, li.text),
        ]));
      case 'ul':
        for (final li in tag.tags) {
          parts.last.blocks.add(GuideText(li.spans, li.picture, bullet: true));
        }
      case 'table':
        for (final row in tag.tags.last.tags) {
          final [name, looks, onCube] = row.tags;
          final count = name.tags.last.text;
          parts.last.blocks.add(GuidePiece(
              row.picture,
              name.text.substring(0, name.text.length - count.length).trim(),
              count,
              looks.text,
              onCube.text));
        }
      default:
        throw FormatException('The guide can\'t show a <${tag.name}>');
    }
  }

  read(_Tag.parse(html), null);
  return parts;
}

(String, String, GuidePicture) _key(String letter, String words) => (
      letter,
      words.substring(letter.length).trim(),
      GuidePicture(
        turns: letter,
        look: switch (letter[0]) {
          'L' => (0.6, 0.4),
          'D' => (-0.6, -0.35),
          'B' => (-2.4, 0.5),
          _ => (-0.6, 0.45),
        },
      ),
    );

/// One element of the page with what is inside: other elements and text.
class _Tag {
  _Tag(this.name, this.attributes);
  final String name;
  final Map<String, String> attributes;
  final List<Object> inside = [];

  static final _token = RegExp(
      r'<!--[\s\S]*?-->|<(/?)([a-z][a-z0-9]*)([^>]*)>|([^<]+)');
  static final _attribute = RegExp(r'([a-z][a-z-]*)(?:="([^"]*)")?');

  /// The main part of a page.
  static _Tag parse(String html) {
    final main = html.substring(html.indexOf('<main'), html.indexOf('</main>'));
    final open = <_Tag>[_Tag('', const {})];
    for (final m in _token.allMatches(main)) {
      final name = m[2];
      if (m[4] != null) {
        open.last.inside.add(_plain(m[4]!));
      } else if (name == null) {
        continue; // a note to the reader of the page
      } else if (m[1] == '/') {
        if (open.removeLast().name != name) {
          throw FormatException('</$name> closes something else');
        }
      } else {
        final tag = _Tag(name, {
          for (final a in _attribute.allMatches(m[3]!)) a[1]!: _plain(a[2] ?? ''),
        });
        open.last.inside.add(tag);
        if (name != 'img') open.add(tag);
      }
    }
    return open.first.tags.single;
  }

  static String _plain(String text) => text.replaceAllMapped(
      RegExp('&[a-z0-9#]+;'),
      (m) => const {
            '&amp;': '&',
            '&lt;': '<',
            '&gt;': '>',
            '&quot;': '"',
            '&#39;': "'",
          }[m[0]] ??
          (throw FormatException('The guide can\'t show ${m[0]}')));

  List<_Tag> get tags => [...inside.whereType<_Tag>()];
  String? get id => attributes['id'];
  bool isA(String kind) => attributes['class'] == kind;

  /// The `data-` attributes, without that word.
  Map<String, String> get data => {
        for (final a in attributes.entries)
          if (a.key.startsWith('data-')) a.key.substring(5): a.value,
      };

  String get _raw =>
      inside.map((i) => i is _Tag ? i._raw : i as String).join();
  String get text => _raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// The text with its links.
  List<GuideSpan> get spans {
    final out = <GuideSpan>[];
    for (final i in inside) {
      if (i is _Tag && i.name != 'a') {
        throw FormatException('The guide can\'t show a <${i.name}> in a text');
      }
      final text = (i is _Tag ? i._raw : i as String)
          .replaceAll(RegExp(r'\s+'), ' ');
      final to = i is _Tag ? i.attributes['href']! : null;
      if (to != null && !to.startsWith('#')) {
        throw FormatException('The guide has no part $to');
      }
      out.add(GuideSpan(text, to?.substring(1)));
    }
    final first = out.first, last = out.last;
    out.first = GuideSpan(first.text.trimLeft(), first.to);
    if (out.length > 1) out.last = GuideSpan(last.text.trimRight(), last.to);
    return out;
  }

  /// The picture that belongs to this element, if it has one.
  GuidePicture? get picture {
    final d = data, turns = isA('turns') ? text : '';
    if (d.isEmpty) return null;
    const known = {
      'scene', 'say', 'from', 'rounds', 'mark', 'dim', 'kind', 'look', 'cube', //
    };
    for (final name in d.keys) {
      if (!known.contains(name)) {
        throw FormatException('The guide can\'t use data-$name');
      }
    }
    final look = [
      for (final v in (d['look'] ?? '-.7 .55').split(' ')) double.parse(v),
    ];
    return GuidePicture(
      say: d['scene'] == 'loop'
          ? const ['This is the finished puzzle']
          : [for (final line in (d['say'] ?? '').split('|')) line.trim()],
      from: d['from'] ?? '',
      turns: turns,
      rounds: int.parse(d['rounds'] ?? '1'),
      mark: d['mark'],
      faded: d['dim'],
      kind: d['kind'],
      look: (look[0], look[1]),
      cube: d.containsKey('cube'),
    );
  }
}
