/// Photo -> puzzle recognition (pure Dart):
///
///  1. [ViewReading.read]: the detected outline of one photo is warped to the
///     canonical square and every canonical pixel is classified (puzzle
///     colour or -1), after a per-photo white balance.
///  2. [ViewReading.identify]: the two colours of the diamond in the middle
///     tell which side the photo shows (each side's diamond has a unique
///     colour pair), whatever order the photos were taken in.
///  3. [resolveRotations]: a photo may be turned by any quarter turn. Every
///     corner/edge piece is seen in 2-3 photos, so the rotations are chosen
///     together to make all pieces consistent.
///  4. [assembleStickers]: votes of all photos are merged per sticker class
///     (see [ViewMap]) into the 216 PHYSICAL sticker colours.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../engine/assignment.dart';
import '../engine/colour_scheme.dart';
import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import 'color_classifier.dart';
import 'homography.dart';
import 'puzzle_mask.dart';
import 'scan_geometry.dart';
import 'scan_image.dart';
import 'view_map.dart';

/// Which side a photo shows, from its diamond centre.
class SideGuess {
  /// Best matching side, null when the diamond could not be read.
  final Side? side;

  /// The two PHYSICAL colours seen in the diamond (sorted), may be shorter.
  final List<int> colours;

  /// 0..1: how clearly the diamond showed exactly two colours.
  final double confidence;

  /// Fit objective of the best and the runner-up side (diagnostics).
  final double score, runnerUp;
  const SideGuess(this.side, this.colours, this.confidence,
      [this.score = 0, this.runnerUp = 0]);

  /// Confident enough to act on without asking.
  bool get isSure => side != null && confidence >= 0.6;

  @override
  String toString() => 'SideGuess(${side?.name}, $colours, '
      '${confidence.toStringAsFixed(2)}, ${score.toStringAsFixed(2)}'
      '/${runnerUp.toStringAsFixed(2)})';
}

/// How far the fit may tilt the camera from looking straight at the diamond
/// (radians). Hand-held photos are often turned by 20-30 degrees.
const double kMaxPoseTilt = 0.6;

/// Limits of the fitted camera distance (cube units, cut planes at ±0.5).
/// The near limit keeps the camera in front of the puzzle; the far one is
/// effectively flat perspective.
const double kMinPoseDistance = 4;
const double kMaxPoseDistance = 40;

/// Camera pose of a photo: where the puzzle centre is ([cx], [cy], image
/// pixels), its [scale] (pixels per cube unit), in-plane [roll], the camera
/// tilt ([yaw], [pitch]) relative to looking straight at the diamond and the
/// [cameraDistance] (cube units: smaller = closer = stronger perspective).
class Pose {
  final double cx, cy, scale, roll, yaw, pitch;
  final double cameraDistance;
  const Pose(this.cx, this.cy, this.scale, this.roll, this.yaw, this.pitch,
      [this.cameraDistance = kViewCameraDistance]);

  Pose withParam(int i, double v) => Pose(
        i == 0 ? v : cx,
        i == 1 ? v : cy,
        i == 2 ? v : scale,
        i == 3 ? v : roll,
        i == 4 ? v : yaw,
        i == 5 ? v : pitch,
        i == 6 ? v : cameraDistance,
      );

  double param(int i) =>
      [cx, cy, scale, roll, yaw, pitch, cameraDistance][i];

  /// Image position of view-frame point (x, y, z) of a puzzle turned by
  /// [quarter] quarter turns.
  P2 project(double x, double y, double z, int quarter) {
    for (var q = 0; q < (quarter & 3); q++) {
      final nx = y, ny = -x;
      x = nx;
      y = ny;
    }
    final cyw = math.cos(yaw), syw = math.sin(yaw);
    final cp = math.cos(pitch), sp = math.sin(pitch);
    final vx = cyw * x + syw * z;
    final vy = sp * syw * x + cp * y - sp * cyw * z;
    final vz = -cp * syw * x + sp * y + cp * cyw * z;
    final f = cameraDistance / (cameraDistance - vz);
    final px = vx * f * scale, py = -vy * f * scale;
    final cr = math.cos(roll), sr = math.sin(roll);
    return P2(cx + px * cr - py * sr, cy + px * sr + py * cr);
  }
}

/// Best pose of one (side, quarter) hypothesis and the votes it produced.
class ViewFit {
  final Pose pose;

  /// 0..1: how uniform the colours inside every sticker region are.
  final double purity;

  /// Per class 4 colour counts (PHYSICAL ids).
  final List<Int32List> votes;
  /// Fit objective (purity + diamond match - drift); compares hypotheses.
  final double objective;
  const ViewFit(this.pose, this.purity, this.votes, this.objective);
}

/// One photo, read for every side / quarter-turn hypothesis.
///
/// The puzzle's outline is not a reliable frame once scrambled (pieces stick
/// out), and a slight camera tilt shifts near and far pieces differently.
/// So the learned 3D sample points of [ViewMap] are projected with a full
/// camera pose, and the pose is refined (starting from the detected
/// outline) until every sticker region looks as uniform as possible.
class ViewReading {
  ViewReading._(this.quad, this.gains, this._fits, this._colours);

  /// The detected outline the fit started from.
  final Quad quad;
  final List<double> gains;
  final Map<(Side, int), ViewFit> _fits;

  ViewFit fit(Side side, int quarter) => _fits[(side, quarter & 3)]!;

  final _ColourImage _colours;

  /// Physical colour read at photo pixel (x, y); -1 when not puzzle.
  int colourAt(double x, double y) => _colours.at(x, y);

  /// Best fit objective over all hypotheses.
  late final double bestObjective =
      _fits.values.fold(-1e9, (m, f) => math.max(m, f.objective));

  /// Reads [img] given its detected outline [quad] (TL, TR, BR, BL).
  /// Only [sides] are considered (all by default). [scheme] is required: with
  /// the wrong layout a photo is filed under the wrong diamond.
  /// [asGuided]: taken with the live guide, so the diamond stands on its
  /// point. That is a far better start than the outline's angle, which is
  /// often 15-40 degrees off on a scrambled puzzle.
  static ViewReading read(ScanImage img, Quad quad,
      {required ColourScheme scheme,
      ColorClassifier? classifier,
      bool asGuided = false,
      Iterable<Side> sides = Side.values}) {
    final cls = classifier ?? ColorClassifier();
    final colours = _ColourImage.classify(img, quad, cls);
    final fits = <(Side, int), ViewFit>{};
    var init = _initialPose(quad);
    if (asGuided) {
      const quarter = math.pi / 2;
      init = init.withParam(
          3, ((init.roll / quarter - 0.5).round() + 0.5) * quarter);
    }
    for (final side in sides) {
      final pair = centerPhysical(side, scheme);
      for (var q = 0; q < 4; q++) {
        fits[(side, q)] = _fit(colours, side, q, init, pair);
      }
    }
    return ViewReading._(quad, colours.gains, fits, colours);
  }

  static Pose _initialPose(Quad quad) {
    final c = quad.centroid;
    var side = 0.0;
    for (var i = 0; i < 4; i++) {
      side += quad[i].distanceTo(quad[(i + 1) % 4]);
    }
    side /= 4;
    final t = quad[1] - quad[0];
    final roll = math.atan2(t.y, t.x);
    return Pose(c.x, c.y, side / (2 * 2.13), roll, 0, 0);
  }

  static ViewFit _fit(
      _ColourImage img, Side side, int quarter, Pose init, List<int> pair) {
    final map = ViewMap.of(side);
    var pts = map.fitPoints;
    final nc = ViewMap.classes.length;
    final hist = Int32List(nc * 5);
    final diamond = _diamondClasses[side]!;
    double score(Pose p) {
      hist.fillRange(0, hist.length, 0);
      for (final (c, x, y, z) in pts) {
        final q = p.project(x, y, z, quarter);
        hist[c * 5 + img.at(q.x, q.y) + 1]++;
      }
      var good = 0;
      for (var c = 0; c < nc; c++) {
        var m = 0;
        for (var k = 1; k < 5; k++) {
          if (hist[c * 5 + k] > m) m = hist[c * 5 + k];
        }
        good += m;
      }
      // The side's own diamond must sit in the middle, showing its pair.
      var inA = 0, inB = 0, total = 0;
      for (final c in diamond) {
        for (var k = 1; k < 5; k++) {
          total += hist[c * 5 + k];
        }
        inA += hist[c * 5 + pair[0] + 1];
        inB += hist[c * 5 + pair[1] + 1];
      }
      final d = total == 0
          ? 0.0
          : (inA + inB) / total * (math.min(inA, inB) / total / 0.2).clamp(0.0, 1.0);
      // Stay near the detected outline (fake 'diamonds' elsewhere).
      final drift = math.sqrt((p.cx - init.cx) * (p.cx - init.cx) +
              (p.cy - init.cy) * (p.cy - init.cy)) /
          init.scale;
      final grow = (p.scale / init.scale - 1).abs();
      return good / pts.length +
          0.5 * d -
          0.3 * math.max(0, drift - 0.4) -
          0.5 * math.max(0, grow - 0.15) -
          0.03 * (p.yaw * p.yaw + p.pitch * p.pitch) / 0.04;
    }

    var pose = init;
    var best = score(pose);
    // Coarse-to-fine coordinate descent.
    final base = [
      init.scale * 0.35, // cx
      init.scale * 0.35, // cy
      init.scale * 0.08, // scale
      0.08, // roll
      0.08, // yaw
      0.08, // pitch
      init.cameraDistance * 0.3, // camera distance
    ];
    for (final f in const [1.0, 0.5, 0.25]) {
      var improved = true;
      var guard = 0;
      while (improved && guard++ < 6) {
        improved = false;
        for (var i = 0; i < 7; i++) {
          for (final d in [-1.0, 1.0]) {
            var v = pose.param(i) + d * base[i] * f;
            if (i == 4 || i == 5) v = v.clamp(-kMaxPoseTilt, kMaxPoseTilt);
            if (i == 6) v = v.clamp(kMinPoseDistance, kMaxPoseDistance);
            final trial = pose.withParam(i, v);
            final sc = score(trial);
            if (sc > best + 1e-6) {
              best = sc;
              pose = trial;
              improved = true;
            }
          }
        }
      }
    }
    // Votes from the eroded (safe) points only.
    pts = map.points;
    score(pose);
    var good = 0;
    for (var c = 0; c < nc; c++) {
      var m = 0;
      for (var k = 1; k < 5; k++) {
        if (hist[c * 5 + k] > m) m = hist[c * 5 + k];
      }
      good += m;
    }
    final purity = good / pts.length;
    final votes = [
      for (var c = 0; c < nc; c++)
        Int32List.fromList([for (var k = 1; k < 5; k++) hist[c * 5 + k]])
    ];
    return ViewFit(pose, purity, votes, best);
  }

  /// Which side this photo shows: the hypothesis whose sticker regions are
  /// most uniform AND whose diamond shows that side's two colours.
  /// Sides ordered from best to worst fit.
  List<Side> rankedSides() {
    double best(Side s) => [
          for (var q = 0; q < 4; q++)
            if (_fits.containsKey((s, q))) fit(s, q).objective
        ].fold(-1e9, math.max);
    return [
      for (final s in Side.values)
        if (_fits.containsKey((s, 0))) s
    ]..sort((a, b) => best(b).compareTo(best(a)));
  }

  SideGuess identify([ColourScheme scheme = ColourScheme.standard]) {
    var best = -1.0, second = -1.0;
    Side? bestSide;
    var bestColours = const <int>[];
    for (final side in Side.values) {
      if (!_fits.containsKey((side, 0))) continue;
      final pair = centerPhysical(side, scheme);
      var sideBest = -1.0;
      for (var q = 0; q < 4; q++) {
        final f = fit(side, q);
        sideBest = math.max(sideBest, f.objective);
      }
      if (sideBest > best) {
        second = best;
        best = sideBest;
        bestSide = side;
        bestColours = pair;
      } else if (sideBest > second) {
        second = sideBest;
      }
    }
    if (bestSide == null || best <= 0) return const SideGuess(null, [], 0);
    // A clean fit scores ~1.4 (purity ~0.95 + diamond 0.5).
    final conf = ((best - 0.9) / 0.3).clamp(0.0, 1.0) *
        ((best - math.max(0.0, second)) / 0.12).clamp(0.0, 1.0);
    return SideGuess(bestSide, bestColours, conf, best, second);
  }

  static final Map<Side, List<int>> _diamondClasses = {
    for (final s in Side.values)
      s: [
        for (var c = 0; c < ViewMap.classes.length; c++)
          if (ViewMap.slotOfClass(c) == s.normal) c
      ]
  };

  /// Adds this photo's votes, as side [side] turned by [quarter] quarter
  /// turns, into [votes] (class id -> 4 counts).
  void addVotes(Side side, int quarter, List<Int32List> votes) {
    final f = _fits[(side, quarter & 3)];
    if (f == null) return;
    for (var c = 0; c < votes.length; c++) {
      for (var k = 0; k < 4; k++) {
        votes[c][k] += f.votes[c][k];
      }
    }
  }

  /// The 36 PHYSICAL colours of [side] read from this photo alone (preview).
  List<int> sidePreview(Side side, int quarter) {
    final votes = _emptyVotes();
    addVotes(side, quarter, votes);
    final cls = classColours(votes);
    return [
      for (var k = 0; k < 36; k++)
        cls[ViewMap.classOfSticker[side.index * 36 + k]]
    ];
  }

  /// Outline (projected solved tips) of the fitted pose, for display.
  Quad fittedOutline(Side side, int quarter) {
    final p = fit(side, quarter).pose;
    const kk = 2.13;
    // Tips in view frame: TL (-,+), TR (+,+), BR (+,-), BL (-,-); depth
    // sign from the side (far tips have negative z).
    final out = <P2>[];
    for (final (x, y) in const [(-1, 1), (1, 1), (1, -1), (-1, -1)]) {
      final w = _tipDepth(side, x, y);
      // Corners keep their screen order whatever the quarter.
      out.add(p.project(x * kk, y * kk, w * kk, 0));
    }
    return Quad(out);
  }

  static int _tipDepth(Side side, int x, int y) {
    final r = side.netRight, u = side.netUp, n = side.normal;
    for (final t in tipCorners) {
      if (t.dot(r) == x && t.dot(u) == y) return t.dot(n);
    }
    return 0;
  }
}

/// Half the diagonal of the live view's target diamond, as a share of the
/// frame's shorter edge.
const double kTargetHalf = 0.175;

/// What the target diamond in the middle of the live view shows.
enum TargetMatch {
  /// Not the diamond that was asked for.
  wrong,

  /// The right diamond, but not the right way round.
  turned,

  /// The right diamond, colours on the guided sides.
  good,
}

/// How far the diamond may be from the middle of the live view, as a share of
/// the frame's shorter edge. Nobody holds it dead centre: with no slack, a 4%
/// drift or a 10 degree tilt already stopped the photo from being taken.
const double kTargetFloat = 0.06;

/// Compares the diamond near the middle of a live frame with the PHYSICAL
/// colours wanted on its [left] and [right] half. Shares are of the puzzle
/// coloured pixels, so dark gaps and glare do not count against it.
TargetMatch matchTarget(ScanImage img, int left, int right) {
  final cls = ColorClassifier();
  final limits = PuzzleLimits.of(img);
  // The light's colour, from everything in view that looks like the puzzle.
  final mask = puzzleMask(img);
  final samples = <Rgb>[
    for (var y = 1; y < img.height; y += 3)
      for (var x = 1; x < img.width; x += 3)
        if (mask[y * img.width + x] != 0) img.pixel(x, y),
  ];
  final lut = cls.lut(
      samples.length < 40 ? const [1, 1, 1] : cls.balance(samples));
  final size = math.min(img.width, img.height);
  // Smaller than drawn: only the diamond itself, also when it is tilted.
  final half = size * kTargetHalf * 0.65;
  final float = (size * kTargetFloat).round();
  final cx = img.width / 2, cy = img.height / 2;
  final reach = half.ceil() + float;
  final x0 = cx.floor() - reach, y0 = cy.floor() - reach;
  final n = 2 * reach + 2;
  // Colour of every pixel in reach, -1 when not puzzle.
  final colours = Int8List(n * n)..fillRange(0, n * n, -1);
  for (var j = 0; j < n; j++) {
    for (var i = 0; i < n; i++) {
      final x = x0 + i, y = y0 + j;
      if (x < 0 || y < 0 || x >= img.width || y >= img.height) continue;
      final c = img.pixel(x, y);
      if (!limits.accepts(c.r.round(), c.g.round(), c.b.round())) continue;
      colours[j * n + i] =
          lut.classify(c.r.round(), c.g.round(), c.b.round());
    }
  }
  var best = TargetMatch.wrong;
  for (var dy = -float; dy <= float; dy += 2) {
    for (var dx = -float; dx <= float; dx += 2) {
      final ox = cx + dx - x0, oy = cy + dy - y0;
      var total = 0, puzzle = 0, a = 0, b = 0, asGuided = 0;
      for (var j = (oy - half).ceil(); j <= oy + half; j++) {
        final w = half - (j - oy).abs();
        for (var i = (ox - w).ceil(); i <= ox + w; i++) {
          total++;
          final c = colours[j * n + i];
          if (c < 0) continue;
          puzzle++;
          if (c == left) {
            a++;
            if (i < ox) asGuided++;
          } else if (c == right) {
            b++;
            if (i >= ox) asGuided++;
          }
        }
      }
      if (puzzle < total * 0.45 ||
          a < puzzle * 0.25 ||
          b < puzzle * 0.25 ||
          a + b < puzzle * 0.85) {
        continue;
      }
      if (asGuided >= 0.85 * (a + b)) return TargetMatch.good;
      best = TargetMatch.turned;
    }
  }
  return best;
}

/// Per-pixel colour classes of a photo around the puzzle.
class _ColourImage {
  _ColourImage(this.width, this.height, this.colours, this.gains);
  final int width, height;
  final Int8List colours;
  final List<double> gains;

  int at(double x, double y) {
    final ix = x.floor(), iy = y.floor();
    if (ix < 0 || iy < 0 || ix >= width || iy >= height) return -1;
    return colours[iy * width + ix];
  }

  static _ColourImage classify(ScanImage img, Quad quad, ColorClassifier cls) {
    final px = img.rgb;
    final w = img.width, h = img.height;
    final mask = puzzleMask(img);
    // White balance from 3x3 patches inside the outline.
    final hInv = quad.fromUnitSquare;
    final means = <Rgb>[];
    if (hInv != null) {
      for (var gy = 1; gy < 12; gy++) {
        for (var gx = 1; gx < 12; gx++) {
          final p = hInv.apply(gx / 12, gy / 12);
          final x0 = p.x.round(), y0 = p.y.round();
          if (x0 < 1 || y0 < 1 || x0 >= w - 1 || y0 >= h - 1) continue;
          var r = 0, g = 0, b = 0, k = 0;
          for (var dy = -1; dy <= 1; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
              final i = (y0 + dy) * w + x0 + dx, j = i * 3;
              if (mask[i] == 0) continue;
              r += px[j];
              g += px[j + 1];
              b += px[j + 2];
              k++;
            }
          }
          if (k == 9) means.add(Rgb(r / 9, g / 9, b / 9));
        }
      }
    }
    var gains = const <double>[1, 1, 1];
    if (means.length >= 8) {
      gains = cls.balance(means);
    }
    final lut = cls.lut(gains);
    // Classify a generous box around the outline.
    var x0 = w, y0 = h, x1 = 0, y1 = 0;
    for (final c in quad.corners) {
      x0 = math.min(x0, c.x.floor());
      y0 = math.min(y0, c.y.floor());
      x1 = math.max(x1, c.x.ceil());
      y1 = math.max(y1, c.y.ceil());
    }
    final mx = ((x1 - x0) * 0.3).round(), my = ((y1 - y0) * 0.3).round();
    x0 = math.max(0, x0 - mx);
    y0 = math.max(0, y0 - my);
    x1 = math.min(w - 1, x1 + mx);
    y1 = math.min(h - 1, y1 + my);
    final out = Int8List(w * h)..fillRange(0, w * h, -1);
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        final j = (y * w + x) * 3;
        if (mask[y * w + x] != 0) {
          out[y * w + x] = lut.classify(px[j], px[j + 1], px[j + 2]);
        }
      }
    }
    return _ColourImage(w, h, out, gains);
  }
}

List<Int32List> _emptyVotes() =>
    [for (var i = 0; i < ViewMap.classes.length; i++) Int32List(4)];

/// Winning colour per class, -1 when weak/ambiguous.
List<int> classColours(List<Int32List> votes,
    {int minVotes = 3, double minShare = 0.6}) {
  return [
    for (final v in votes)
      () {
        final t = v[0] + v[1] + v[2] + v[3];
        if (t < minVotes) return -1;
        var b = 0;
        for (var c = 1; c < 4; c++) {
          if (v[c] > v[b]) b = c;
        }
        return v[b] >= t * minShare ? b : -1;
      }()
  ];
}

/// One captured photo: its reading and where it goes.
class PlacedView {
  final ViewReading reading;
  final Side side;
  final int quarter;
  const PlacedView(this.reading, this.side, this.quarter);
  PlacedView withQuarter(int q) => PlacedView(reading, side, q);
}

/// 216 PHYSICAL sticker colours (-1 unknown) from all [views].
///
/// Weak or mixed regions are filled in piece by piece: if one real piece
/// (in one orientation) clearly explains a slot's votes better than any
/// other, its colours are used for that slot's unread regions.
List<int> assembleStickers(Iterable<PlacedView> views,
    {ColourScheme scheme = ColourScheme.standard}) {
  final votes = _emptyVotes();
  for (final v in views) {
    v.reading.addVotes(v.side, v.quarter, votes);
  }
  final cls = classColours(votes);
  final share = _shares(votes, scheme);
  for (final (classIds, opts) in _slotTables) {
    if (!classIds.any((c) => cls[c] < 0)) continue;
    var best = double.infinity, second = double.infinity;
    List<int>? bestPat;
    for (final pat in opts) {
      var c = 0.0;
      for (var k = 0; k < classIds.length; k++) {
        final sh = share[classIds[k]];
        if (sh != null) c += 1 - sh[pat[k]];
      }
      if (c < best) {
        second = best;
        best = c;
        bestPat = pat;
      } else if (c < second) {
        second = c;
      }
    }
    if (bestPat == null || second - best < 0.5) continue;
    for (var k = 0; k < classIds.length; k++) {
      final c = classIds[k];
      if (cls[c] < 0 && share[c] != null) cls[c] = scheme.toPhysical(bestPat[k]);
    }
  }
  return [for (var i = 0; i < StickerIndex.total; i++) cls[ViewMap.classOfSticker[i]]];
}

/// Normalised MODEL-colour shares per class (null: no votes).
List<List<double>?> _shares(List<Int32List> votes, ColourScheme scheme) => [
      for (final v in votes)
        () {
          final t = v[0] + v[1] + v[2] + v[3];
          if (t == 0) return null;
          final s = List<double>.filled(4, 0);
          for (var c = 0; c < 4; c++) {
            s[scheme.toModel(c)] = v[c] / t;
          }
          return s;
        }()
    ];

/// Per slot: its classes and, per option, the MODEL colour of each class.
final List<(List<int>, List<List<int>>)> _slotTables = [
  for (var s = 0; s < AssignmentSlots.count; s++)
    () {
      final stickers = AssignmentSlots.stickerIndices[s];
      final classIds = <int>[];
      final firstK = <int>[];
      for (var k = 0; k < stickers.length; k++) {
        final c = ViewMap.classOfSticker[stickers[k]];
        if (!classIds.contains(c)) {
          classIds.add(c);
          firstK.add(k);
        }
      }
      final seen = <String>{};
      final pats = <List<int>>[];
      for (final o in AssignmentSlots.options[s]) {
        final pat = [for (final k in firstK) o.pattern[k]];
        if (seen.add(pat.join(','))) pats.add(pat);
      }
      return (classIds, pats);
    }()
];

/// Inconsistency of the merged votes: per slot, the share of votes that
/// disagree with the best-fitting real piece, summed (lower is better).
double consistencyCost(Iterable<PlacedView> views,
    [ColourScheme scheme = ColourScheme.standard]) {
  final votes = _emptyVotes();
  for (final v in views) {
    v.reading.addVotes(v.side, v.quarter, votes);
  }
  final share = _shares(votes, scheme);
  // Every sticker class must be seen by some photo (two photos claiming
  // the same side leave others unseen).
  var cost = 0.6 * share.where((s) => s == null).length;
  for (final (classIds, opts) in _slotTables) {
    var best = double.infinity;
    for (final pat in opts) {
      var c = 0.0;
      for (var k = 0; k < classIds.length; k++) {
        final s = share[classIds[k]];
        if (s != null) c += 1 - s[pat[k]];
      }
      if (c < best) best = c;
    }
    cost += best;
  }
  // Each photo's own fit quality for this side / quarter.
  for (final v in views) {
    cost += kFitWeight *
        (v.reading.bestObjective - v.reading.fit(v.side, v.quarter).objective);
  }
  return cost;
}

/// Weight of a photo's own fit quality against cross-photo consistency.
const double kFitWeight =
    int.fromEnvironment('FIT_W10', defaultValue: 60) / 10;

/// Picks each view's quarter turn so that all pieces are consistent.
///
/// The user lines a photo up with the middle diamond, and a scrambled
/// puzzle's diamonds are themselves turned, so every quarter turn is equally
/// likely. All 4^6 combinations are compared (a one-photo-at-a-time search
/// gets stuck); the cost is a sum over slots, so each slot is worked out once
/// per combination of the few photos that see it. Views in [locked] keep
/// their rotation.
List<PlacedView> resolveRotations(List<PlacedView> views,
    {ColourScheme scheme = ColourScheme.standard, Set<Side> locked = const {}}) {
  final n = views.length;
  assert(n <= 6, 'one view per side');
  if (n == 0) return const [];
  final choices = [
    for (final v in views)
      locked.contains(v.side) ? [v.quarter] : const [0, 1, 2, 3]
  ];
  final votes = [
    for (final v in views)
      [for (var q = 0; q < 4; q++) v.reading.fit(v.side, q).votes]
  ];
  // Per slot: the views that see it and its cost for each combination of
  // their quarter turns (2 bits per view).
  final tables = <(List<int>, Float64List)>[];
  for (final (classIds, opts) in _slotTables) {
    final seenBy = [
      for (var i = 0; i < n; i++)
        if (votes[i].any((f) => classIds.any((c) => f[c].any((x) => x > 0)))) i
    ];
    final table = Float64List(1 << (2 * seenBy.length));
    for (var key = 0; key < table.length; key++) {
      final shares = <List<double>?>[];
      for (final c in classIds) {
        final s = List<double>.filled(4, 0);
        var t = 0.0;
        for (var j = 0; j < seenBy.length; j++) {
          final v = votes[seenBy[j]][(key >> (2 * j)) & 3][c];
          for (var k = 0; k < 4; k++) {
            s[scheme.toModel(k)] += v[k];
            t += v[k];
          }
        }
        shares.add(t == 0 ? null : [for (final x in s) x / t]);
      }
      var best = double.infinity;
      for (final pat in opts) {
        var c = 0.0;
        for (var k = 0; k < shares.length; k++) {
          final s = shares[k];
          if (s != null) c += 1 - s[pat[k]];
        }
        if (c < best) best = c;
      }
      table[key] = best + 0.6 * shares.where((s) => s == null).length;
    }
    tables.add((seenBy, table));
  }
  final own = [
    for (final v in views)
      [
        for (var q = 0; q < 4; q++)
          kFitWeight *
              (v.reading.bestObjective - v.reading.fit(v.side, q).objective)
      ]
  ];
  final q = List<int>.filled(n, 0);
  var best = double.infinity;
  var bestQ = [for (final v in views) v.quarter];
  void search(int i) {
    if (i < n) {
      for (final c in choices[i]) {
        q[i] = c;
        search(i + 1);
      }
      return;
    }
    var cost = 0.0;
    for (var v = 0; v < n; v++) {
      cost += own[v][q[v]];
    }
    for (final (seenBy, table) in tables) {
      var key = 0;
      for (var j = 0; j < seenBy.length; j++) {
        key |= q[seenBy[j]] << (2 * j);
      }
      cost += table[key];
      if (cost >= best) return;
    }
    best = cost;
    bestQ = List.of(q);
  }

  search(0);
  return [for (var i = 0; i < n; i++) views[i].withQuarter(bestQ[i])];
}

/// Whole-puzzle turn from the pose a photo of [side] was reviewed in
/// (quarter turn 0) to its real one, [quarter].
Mat3 photoTurn(Side side, int quarter) {
  var g = Mat3.identity;
  for (var k = 0; k < (quarter & 3); k++) {
    g = Mat3.quarterAbout(side.normal) * g;
  }
  return g;
}

/// Sticker that shows up where sticker [i] would if the photo of [side] had
/// not been turned, when it really is turned by [quarter] quarter turns.
int turnedSticker(int i, Side side, int quarter) {
  final g = photoTurn(side, quarter);
  final p = StickerIndex.samplePoint(
      StickerIndex.sideOf(i), StickerIndex.cellOf(i), StickerIndex.triOf(i));
  final want = g.applyD(p[0], p[1], p[2]);
  for (var j = 0; j < StickerIndex.total; j++) {
    final q = StickerIndex.samplePoint(
        StickerIndex.sideOf(j), StickerIndex.cellOf(j), StickerIndex.triOf(j));
    if ((q[0] - want[0]).abs() < 1e-6 &&
        (q[1] - want[1]).abs() < 1e-6 &&
        (q[2] - want[2]).abs() < 1e-6) {
      return j;
    }
  }
  return i;
}

/// Fixes WHICH side each photo is (and its quarter turn) using all photos
/// together: moves a photo to another side (swapping with the photo already
/// there, if any) whenever that makes the pieces clearly more consistent.
/// Photos whose index is in [locked] keep their side (the user confirmed it).
List<PlacedView> resolvePlacement(List<PlacedView> views,
    {ColourScheme scheme = ColourScheme.standard, Set<int> locked = const {}}) {
  // Too little overlap between photos to judge anything.
  if (views.length < 3) return resolveRotations(views, scheme: scheme);
  var cur = resolveRotations(views, scheme: scheme);
  var cost = consistencyCost(cur, scheme);
  for (var pass = 0; pass < 3; pass++) {
    var changed = false;
    for (var i = 0; i < cur.length; i++) {
      if (locked.contains(i)) continue;
      for (final s in Side.values) {
        if (s == cur[i].side) continue;
        final j = cur.indexWhere((v) => v.side == s);
        if (j >= 0 && locked.contains(j)) continue;
        List<PlacedView>? bestTrial;
        var bestCost = cost - 1.0;
        for (var qi = 0; qi < 4; qi++) {
          for (var qj = 0; qj < (j >= 0 ? 4 : 1); qj++) {
            final trial = List.of(cur);
            trial[i] = PlacedView(cur[i].reading, s, qi);
            if (j >= 0) trial[j] = PlacedView(cur[j].reading, cur[i].side, qj);
            final c = consistencyCost(trial, scheme);
            if (c < bestCost) {
              bestCost = c;
              bestTrial = trial;
            }
          }
        }
        if (bestTrial != null) {
          cur = resolveRotations(bestTrial, scheme: scheme);
          cost = consistencyCost(cur, scheme);
          changed = true;
        }
      }
    }
    if (!changed) break;
  }
  return cur;
}
