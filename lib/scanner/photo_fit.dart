/// Lines the 3D model up with the photo, so the review can draw the real
/// (curved, pillowed) piece seams exactly on top of the puzzle.
///
/// Colours alone do not pin down a piece's SHAPE (e.g. the three identical
/// wedges of one colour, or a wedge flipped over, show the same colours but
/// stick out differently once scrambled). Here the guessed puzzle is
/// rendered into a coarse colour image with the fitted camera and compared
/// with the photo's colours; the camera pose and the shape of every piece
/// facing the camera are then nudged to match the photo best.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../engine/colour_scheme.dart';
import '../engine/cubie.dart' show allRotations;
import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../visualizer/morphix_mesh.dart';
import 'homography.dart';
import 'puzzle_detector.dart' show maskBorderTouch;
import 'puzzle_mask.dart';
import 'recognition.dart';
import 'scan_geometry.dart' show centerPhysical;
import 'scan_image.dart';
import 'view_map.dart';

/// Whole-puzzle rotation that shows [side]'s diamond to the viewer with its
/// top diamond up, then turned by [quarter] quarter turns like the photo.
Mat3 displayRotation(Side side, int quarter) {
  final r = side.netRight, u = side.netUp, n = side.normal;
  var m = Mat3([r.x, r.y, r.z, u.x, u.y, u.z, n.x, n.y, n.z]);
  const q = Mat3([0, 1, 0, -1, 0, 0, 0, 0, 1]);
  for (var i = 0; i < (quarter & 3); i++) {
    m = q * m;
  }
  return m;
}

/// Projects puzzle-frame points into the photo for a fitted [Pose].
class PoseProjector {
  PoseProjector(this.side, this.quarter, this.pose)
    : g = displayRotation(side, quarter),
      _cyw = math.cos(pose.yaw),
      _syw = math.sin(pose.yaw),
      _cp = math.cos(pose.pitch),
      _sp = math.sin(pose.pitch),
      _cr = math.cos(pose.roll),
      _sr = math.sin(pose.roll);

  final Side side;
  final int quarter;
  final Pose pose;
  final Mat3 g;
  final double _cyw, _syw, _cp, _sp, _cr, _sr;

  /// Camera-frame coordinates of a display-frame point (z toward camera).
  List<double> camera(double x, double y, double z) {
    final vx = _cyw * x + _syw * z;
    final vy = _sp * _syw * x + _cp * y - _sp * _cyw * z;
    final vz = -_cp * _syw * x + _sp * y + _cp * _cyw * z;
    return [vx, vy, vz];
  }

  /// Photo pixel of a camera-frame point.
  P2 image(List<double> c) {
    final d = pose.cameraDistance;
    final f = d / (d - c[2]);
    final px = c[0] * f * pose.scale, py = -c[1] * f * pose.scale;
    return P2(pose.cx + px * _cr - py * _sr, pose.cy + px * _sr + py * _cr);
  }

  /// Depth (toward the camera) of a piece's centre.
  double depthOf(Piece p) {
    final w = (g * p.rot).applyD(
      p.home.x.toDouble(),
      p.home.y.toDouble(),
      p.home.z.toDouble(),
    );
    return camera(w[0], w[1], w[2])[2];
  }

  /// Visits the camera-facing surface patches of [state], back to front:
  /// [visit] gets the patch, its outline in photo pixels and the piece.
  void forEachVisiblePatch(
    MorphixState state,
    void Function(SurfacePatch patch, List<P2> outline, Piece piece) visit,
  ) {
    final mesh = MorphixMesh.standard;
    final order = [for (final p in state.pieces) (p, depthOf(p))]
      ..sort((a, b) => a.$2.compareTo(b.$2));
    for (final (p, _) in order) {
      final surf = mesh.pieces[p.id].surface;
      final m = (g * p.rot).m;
      final pos = surf.positions;
      for (final patch in surf.patches) {
        final b = patch.boundary;
        if (b.length < 3) continue;
        final pts = List<List<double>>.generate(b.length, (i) {
          final v = b[i];
          final x = pos[v * 3], y = pos[v * 3 + 1], z = pos[v * 3 + 2];
          return camera(
            m[0] * x + m[1] * y + m[2] * z,
            m[3] * x + m[4] * y + m[5] * z,
            m[6] * x + m[7] * y + m[8] * z,
          );
        });
        // Newell normal against the direction to the camera at (0, 0, d).
        final camDist = pose.cameraDistance;
        var nx = 0.0, ny = 0.0, nz = 0.0, sx = 0.0, sy = 0.0, sz = 0.0;
        for (var i = 0; i < pts.length; i++) {
          final a = pts[i], c = pts[(i + 1) % pts.length];
          nx += (a[1] - c[1]) * (a[2] + c[2]);
          ny += (a[2] - c[2]) * (a[0] + c[0]);
          nz += (a[0] - c[0]) * (a[1] + c[1]);
          sx += a[0];
          sy += a[1];
          sz += a[2];
        }
        final k = pts.length.toDouble();
        final facing =
            nx * (-sx / k) + ny * (-sy / k) + nz * (camDist - sz / k);
        if (facing <= 0) continue;
        visit(patch, [for (final q in pts) image(q)], p);
      }
    }
  }
}

/// The photo's colours (physical ids, -1 = not puzzle) sampled on a grid.
class _Samples {
  _Samples(this.x0, this.y0, this.step, this.nx, this.ny, this.labels);
  final double x0, y0, step;
  final int nx, ny;
  final Int8List labels;
}

/// Fits camera pose and piece shapes of a guessed puzzle to one photo.
class PhotoFitter {
  PhotoFitter(
    this.reading,
    this.side,
    this.quarter, {
    this.scheme = ColourScheme.standard,
  });

  final ViewReading reading;
  final Side side;
  final int quarter;
  final ColourScheme scheme;

  late final Pose _start = reading.fit(side, quarter).pose;
  late final _Samples _photo = _sample(_start);

  _Samples _sample(Pose p) {
    // A box around the puzzle (tips at ~2.2 units) with some margin.
    final half = p.scale * 3.0;
    final step = math.max(1.5, p.scale / 9);
    final n = (2 * half / step).ceil();
    final x0 = p.cx - half, y0 = p.cy - half;
    final out = Int8List(n * n);
    for (var j = 0; j < n; j++) {
      for (var i = 0; i < n; i++) {
        out[j * n + i] = reading.colourAt(
          x0 + (i + 0.5) * step,
          y0 + (j + 0.5) * step,
        );
      }
    }
    return _Samples(x0, y0, step, n, n, out);
  }

  /// Renders [state] seen with [pose] onto the photo sample grid.
  Int8List _render(MorphixState state, Pose pose) {
    final s = _photo;
    final out = Int8List(s.nx * s.ny)..fillRange(0, s.nx * s.ny, -1);
    final xs = <double>[];
    PoseProjector(side, quarter, pose).forEachVisiblePatch(state, (
      patch,
      outline,
      piece,
    ) {
      final col = scheme.toPhysical(patch.color);
      // Grid coordinates of the outline.
      final gx = [for (final q in outline) (q.x - s.x0) / s.step - 0.5];
      final gy = [for (final q in outline) (q.y - s.y0) / s.step - 0.5];
      var lo = double.infinity, hi = -double.infinity;
      for (final y in gy) {
        lo = math.min(lo, y);
        hi = math.max(hi, y);
      }
      final r0 = math.max(0, lo.ceil()), r1 = math.min(s.ny - 1, hi.floor());
      for (var r = r0; r <= r1; r++) {
        xs.clear();
        for (var i = 0; i < gx.length; i++) {
          final j = (i + 1) % gx.length;
          final ya = gy[i], yb = gy[j];
          if ((ya <= r && yb > r) || (yb <= r && ya > r)) {
            xs.add(gx[i] + (r - ya) / (yb - ya) * (gx[j] - gx[i]));
          }
        }
        xs.sort();
        for (var k = 0; k + 1 < xs.length; k += 2) {
          final c0 = math.max(0, xs[k].ceil());
          final c1 = math.min(s.nx - 1, xs[k + 1].floor());
          for (var c = c0; c <= c1; c++) {
            out[r * s.nx + c] = col;
          }
        }
      }
    });
    return out;
  }

  /// Fraction of grid samples whose colour matches the photo.
  double score(MorphixState state, Pose pose) {
    final r = _render(state, pose);
    final l = _photo.labels;
    var hit = 0, total = 0;
    for (var i = 0; i < r.length; i++) {
      total++;
      if (r[i] == l[i]) hit++;
    }
    return total == 0 ? 0 : hit / total;
  }

  /// [from] or the best of a spread of camera distances (each refined): the
  /// distance is a nearly flat direction with many local optima, so a close
  /// photo can otherwise stay stuck at the default.
  Pose _seedPose(MorphixState state, Pose from) {
    var best = _refinePose(state, from, rounds: 3, around: from);
    var bestScore = score(state, best);
    for (final d in const [6.0, 9.0, 12.0, 18.0, 26.0]) {
      if (d == from.param(6) || d < kMinPoseDistance || d > kMaxPoseDistance) {
        continue;
      }
      final p =
          _refinePose(state, from.withParam(6, d), rounds: 3, around: from);
      final sc = score(state, p);
      if (sc > bestScore) {
        bestScore = sc;
        best = p;
      }
    }
    return best;
  }

  Pose _refinePose(
    MorphixState state,
    Pose pose, {
    int rounds = 3,
    Pose? around,
  }) {
    final centre = around ?? _start;
    var best = pose;
    var bestScore = score(state, best);
    final steps = [
      best.scale * 0.12,
      best.scale * 0.12,
      best.scale * 0.05,
      0.08,
      0.12,
      0.12,
      best.cameraDistance * 0.15,
    ];
    for (var r = 0; r < rounds; r++) {
      for (var i = 0; i < 7; i++) {
        var improved = true;
        while (improved) {
          improved = false;
          for (final sgn in const [1, -1]) {
            final p = best.withParam(i, best.param(i) + sgn * steps[i]);
            if ((i == 4 || i == 5) &&
                (p.param(i) - centre.param(i)).abs() > kMaxPoseTilt) {
              continue;
            }
            if (i == 6 &&
                (p.param(i) < kMinPoseDistance ||
                    p.param(i) > kMaxPoseDistance)) {
              continue;
            }
            final sc = score(state, p);
            if (sc > bestScore + 1e-6) {
              best = p;
              bestScore = sc;
              improved = true;
              break;
            }
          }
        }
      }
      for (var i = 0; i < 7; i++) {
        steps[i] /= 2;
      }
    }
    return best;
  }

  /// Other (piece, rotation) choices for the piece of [p] that show the
  /// same colours in the same directions, i.e. look alike by colour.
  static List<Piece> _lookAlikes(Piece p, {bool any = false}) {
    final pos = p.position;
    final cols = _outwardColours(p);
    final out = <Piece>[];
    for (var id = 0; id < MorphixState.homes.length; id++) {
      final h = MorphixState.homes[id];
      if (h.nonZero != p.home.nonZero) continue;
      for (final r in allRotations) {
        if (r.apply(h) != pos) continue;
        final q = Piece(id, h, r);
        if (id == p.id && r == p.rot) continue;
        if (any || _outwardColours(q) == cols) out.add(q);
      }
    }
    return out;
  }

  /// "colour@direction" list of a piece's coloured tetrahedron faces.
  static String _outwardColours(Piece p) {
    final parts = <String>[];
    for (final c in _pieceColours[p.id]) {
      final n = p.rot.apply(faceNormals[c]);
      parts.add('$c@${n.x},${n.y},${n.z}');
    }
    parts.sort();
    return parts.join(' ');
  }

  static final List<Set<int>> _pieceColours = [
    for (var id = 0; id < MorphixState.homes.length; id++)
      {
        for (final patch in MorphixMesh.standard.pieces[id].surface.patches)
          if (patch.isColored) patch.color,
      },
  ];

  /// Best pose and piece shapes for [state]. Pieces only change between
  /// look-alikes, so the colours shown never change.
  /// With [anyPiece], any piece may be tried in a slot (the photo decides);
  /// pieces at [locked] positions are kept.
  (MorphixState, Pose) fit(
    MorphixState state, {
    bool anyPiece = false,
    Set<Vec3> locked = const {},
    Pose? start,
  }) {
    final from = start ?? _start;
    var pose = _refinePose(state, _seedPose(state, from), around: from);
    var st = state;
    final facing = side.normal;
    for (var pass = 0; pass < 2; pass++) {
      var changed = false;
      // Front pieces first: they hide the ones behind.
      final slots =
          [
            for (var i = 0; i < st.pieces.length; i++)
              if (st.pieces[i].position.dot(facing) >= 0) i,
          ]..sort(
            (a, b) => st.pieces[b].position
                .dot(facing)
                .compareTo(st.pieces[a].position.dot(facing)),
          );
      var cur = score(st, pose);
      for (final i in slots) {
        final p = st.pieces[i];
        if (locked.contains(p.position)) continue;
        final isSideDiamond =
            p.kind == PieceKind.center && p.position != facing;
        for (final alt in _lookAlikes(p, any: anyPiece)) {
          if (isSideDiamond && alt.id != p.id) continue;
          if (_sameShape(alt, st.pieces[i])) continue;
          final trial = _place(st, i, alt, locked);
          if (trial == null) continue;
          final sc = score(trial, pose);
          if (sc > cur + 1e-6) {
            st = trial;
            cur = sc;
            changed = true;
          }
        }
      }
      pose = _refinePose(st, pose, rounds: 2, around: from);
      if (!changed) break;
    }
    return (st, pose);
  }

  /// [state] with [alt] put in list entry [i]. Every piece stays used
  /// exactly once: the piece [alt] came from takes the old piece's place.
  /// Returns null if that would move a piece out of a [locked] position.
  static MorphixState? _place(
    MorphixState state,
    int i,
    Piece alt, [
    Set<Vec3> locked = const {},
  ]) {
    final ps = [...state.pieces];
    final old = ps[i];
    final j = ps.indexWhere((p) => p.id == alt.id);
    if (j != i && j >= 0) {
      final pos = ps[j].position;
      if (locked.contains(pos)) return null;
      final h = old.home;
      final rot = allRotations.firstWhere(
        (r) => r.apply(h) == pos,
        orElse: () => old.rot,
      );
      ps[j] = Piece(old.id, h, rot);
    }
    ps[i] = alt;
    return MorphixState.fromPieces(ps);
  }

  /// The diamond in the middle of the photo has [side]'s colours.
  bool diamondMatches(MorphixState state) {
    final p = state.pieces.firstWhere((p) => p.position == side.normal);
    final want = {for (final c in centerPhysical(side, scheme)) c};
    final got = {for (final c in _pieceColours[p.id]) scheme.toPhysical(c)};
    return got.length == want.length && got.containsAll(want);
  }

  static bool _sameShape(Piece a, Piece b) {
    if (a.id == b.id && a.rot == b.rot) return true;
    final sa = MorphixMesh.standard.pieces[a.id].surface.positions;
    final sb = MorphixMesh.standard.pieces[b.id].surface.positions;
    if (sa.length != sb.length) return false;
    // Compare a few transformed vertices (same mesh layout per kind).
    final ma = a.rot.m, mb = b.rot.m;
    for (var v = 0; v < sa.length ~/ 3; v += 7) {
      for (var r = 0; r < 3; r++) {
        final xa =
            ma[r * 3] * sa[v * 3] +
            ma[r * 3 + 1] * sa[v * 3 + 1] +
            ma[r * 3 + 2] * sa[v * 3 + 2];
        final xb =
            mb[r * 3] * sb[v * 3] +
            mb[r * 3 + 1] * sb[v * 3 + 1] +
            mb[r * 3 + 2] * sb[v * 3 + 2];
        if ((xa - xb).abs() > 1e-6) return false;
      }
    }
    return true;
  }
}

/// Outcome of [fitBestSide].
class FitResult {
  const FitResult(
    this.index,
    this.side,
    this.state,
    this.pose,
    this.score,
    this.diamondMatches,
  );

  /// Which candidate won.
  final int index;
  final Side side;
  final MorphixState state;
  final Pose pose;

  /// Share of the photo the model explains (see [PhotoFitter.score]).
  final double score;

  /// The diamond pointing at the camera has the colours of [side].
  final bool diamondMatches;

  /// The model could not be lined up with the photo at all (probably not
  /// taken straight at a diamond, or not the puzzle).
  bool get looksOff => score < kMinFitScore;
}

/// Below this [PhotoFitter.score] the review does not trust the fit.
const double kMinFitScore = 0.6;

/// Three-way confidence verdict for a reviewed photo.
enum ReadVerdict {
  /// High confidence: diamond identified, outline fits, both diamond colours
  /// clearly visible in similar amounts.
  sure,

  /// Plausible Mastermorphix photo, but not certain enough to claim a diamond
  /// as fact — ask the user which diamond points at them.
  unsure,

  /// Does not match a straight-on diamond photo (wrong puzzle, cropped off the
  /// edge, single-colour face, or collapsed outline) — ask for a retake.
  doesNotLineUp,
}

// Physical gating thresholds (see assessPhotoQuality).
const double kMinSureFitScore = 0.78;
const double kMinSurePurity = 0.80;
const double kMinSureDiamondShare = 0.15;
const double kMinSurePoseDiamondShare = 0.10;
const double kMaxSureDiamondOther = 0.05;
const double kMinSureDiamondCoverage = 0.55;
const double kMinLineUpSilInPuzzle = 0.72;
const double kMaxLineUpBlobOutside = 0.35;
const double kMaxLineUpBorderShare = 0.016;
const double kMinLineUpDiamondShare = 0.05;

/// Measured physical quality signals for one fitted photo.
class PhotoQuality {
  const PhotoQuality({
    required this.verdict,
    required this.fitScore,
    required this.purity,
    required this.diamondMin,
    required this.poseDiamondMin,
    required this.diamondOther,
    required this.poseDiamondOther,
    required this.diamondCoverage,
    required this.silInPuzzle,
    required this.blobOutside,
    required this.borderShare,
    required this.borderSides,
    required this.distinctColours,
  });

  final ReadVerdict verdict;
  final double fitScore;
  final double purity;
  final double diamondMin;
  final double poseDiamondMin;
  final double diamondOther;
  final double poseDiamondOther;
  final double diamondCoverage;
  final double silInPuzzle;
  final double blobOutside;
  final double borderShare;
  final int borderSides;
  final int distinctColours;

  bool get doesNotLineUp => verdict == ReadVerdict.doesNotLineUp;
  bool get isSure => verdict == ReadVerdict.sure;
}

/// Evaluates whether [img] lined up with [state] at ([side], [quarter], [pose])
/// is sure, unsure, or does not line up.
///
/// [identifySure] must be the genuine `ViewReading.identify(scheme).isSure`
/// result (never artificially forced to true when switching sides).
PhotoQuality assessPhotoQuality(
  ScanImage img,
  Quad detQuad,
  ViewReading reading,
  MorphixState state,
  Side side,
  int quarter,
  Pose pose,
  double fitScore, {
  required bool identifySure,
  ColourScheme scheme = ColourScheme.standard,
}) {
  final mask = puzzleMask(img);
  final bt = maskBorderTouch(mask, img.width, img.height);
  final pair = centerPhysical(side, scheme);
  final vf = reading.fit(side, quarter);

  // Diamond colour balance from ViewReading's initial votes.
  var dA = 0, dB = 0, dTot = 0, dOth = 0;
  for (var c = 0; c < ViewMap.classes.length; c++) {
    if (ViewMap.slotOfClass(c) != side.normal) continue;
    final v = vf.votes[c];
    for (var k = 0; k < 4; k++) {
      dTot += v[k];
      if (k == pair[0]) {
        dA += v[k];
      } else if (k == pair[1]) {
        dB += v[k];
      } else {
        dOth += v[k];
      }
    }
  }
  var dRaw = 0;
  for (final (c, _, _, _) in ViewMap.of(side).points) {
    if (ViewMap.slotOfClass(c) == side.normal) dRaw++;
  }
  final diamondMin = dTot == 0 ? 0.0 : math.min(dA, dB) / dTot;
  final diamondOther = dTot == 0 ? 0.0 : dOth / dTot;
  final diamondCoverage = dRaw == 0 ? 0.0 : dTot / dRaw;

  // Diamond colour balance sampled through the fitted camera pose.
  var pA = 0, pB = 0, pTot = 0, pOth = 0;
  for (final (c, x, y, z) in ViewMap.of(side).points) {
    if (ViewMap.slotOfClass(c) != side.normal) continue;
    final pt = pose.project(x, y, z, quarter);
    final col = reading.colourAt(pt.x, pt.y);
    if (col < 0) continue;
    pTot++;
    if (col == pair[0]) {
      pA++;
    } else if (col == pair[1]) {
      pB++;
    } else {
      pOth++;
    }
  }
  final poseDiamondMin = pTot == 0 ? 0.0 : math.min(pA, pB) / pTot;
  final poseDiamondOther = pTot == 0 ? 0.0 : pOth / pTot;

  // Silhouette fill (puzzle pixels inside the rendered outline) and blob
  // coverage (puzzle pixels near the detected quad outside the outline).
  final w = img.width, h = img.height;
  final sw = (w + 1) ~/ 2, sh = (h + 1) ~/ 2;
  final sil = Uint8List(sw * sh);
  final xs = <double>[];
  PoseProjector(side, quarter, pose).forEachVisiblePatch(state, (_, outline, _) {
    final gx = [for (final q in outline) q.x / 2];
    final gy = [for (final q in outline) q.y / 2];
    var lo = double.infinity, hi = -double.infinity;
    for (final y in gy) {
      lo = math.min(lo, y);
      hi = math.max(hi, y);
    }
    final r0 = math.max(0, lo.ceil()), r1 = math.min(sh - 1, hi.floor());
    for (var r = r0; r <= r1; r++) {
      xs.clear();
      for (var i = 0; i < gx.length; i++) {
        final j = (i + 1) % gx.length;
        final ya = gy[i], yb = gy[j];
        if ((ya <= r && yb > r) || (yb <= r && ya > r)) {
          xs.add(gx[i] + (r - ya) / (yb - ya) * (gx[j] - gx[i]));
        }
      }
      xs.sort();
      for (var k = 0; k + 1 < xs.length; k += 2) {
        final c0 = math.max(0, xs[k].ceil());
        final c1 = math.min(sw - 1, xs[k + 1].floor());
        for (var c = c0; c <= c1; c++) {
          sil[r * sw + c] = 1;
        }
      }
    }
  });

  var qx0 = double.infinity, qy0 = double.infinity;
  var qx1 = -double.infinity, qy1 = -double.infinity;
  for (final c in detQuad.corners) {
    qx0 = math.min(qx0, c.x);
    qy0 = math.min(qy0, c.y);
    qx1 = math.max(qx1, c.x);
    qy1 = math.max(qy1, c.y);
  }
  final mx = (qx1 - qx0) * 0.15, my = (qy1 - qy0) * 0.15;
  qx0 -= mx;
  qx1 += mx;
  qy0 -= my;
  qy1 += my;

  var inArea = 0, inPuz = 0, blobPuz = 0, blobOut = 0;
  final colCounts = List<int>.filled(4, 0);
  var colSum = 0;
  for (var r = 0; r < sh; r++) {
    final y = r * 2;
    final row = y * w;
    final sRow = r * sw;
    for (var c = 0; c < sw; c++) {
      final x = c * 2;
      final isP = mask[row + x] == 1;
      final inS = sil[sRow + c] == 1;
      if (inS) {
        inArea++;
        if (isP) inPuz++;
      }
      if (isP && x >= qx0 && x <= qx1 && y >= qy0 && y <= qy1) {
        blobPuz++;
        if (!inS) blobOut++;
      }
      final cls = reading.colourAt(x.toDouble(), y.toDouble());
      if (cls >= 0) {
        colCounts[cls]++;
        colSum++;
      }
    }
  }
  final silInPuzzle = inArea == 0 ? 0.0 : inPuz / inArea;
  final blobOutside = blobPuz == 0 ? 0.0 : blobOut / blobPuz;
  final distinctColours = colSum == 0
      ? 0
      : colCounts.where((c) => c / colSum >= 0.05).length;

  final isOff = fitScore < kMinFitScore ||
      silInPuzzle < kMinLineUpSilInPuzzle ||
      blobOutside > kMaxLineUpBlobOutside ||
      bt.sidesTouching >= 2 ||
      bt.borderShare >= kMaxLineUpBorderShare ||
      distinctColours < 2 ||
      diamondMin < kMinLineUpDiamondShare;

  final isSure = !isOff &&
      identifySure &&
      fitScore >= kMinSureFitScore &&
      vf.purity >= kMinSurePurity &&
      diamondMin >= kMinSureDiamondShare &&
      poseDiamondMin >= kMinSurePoseDiamondShare &&
      diamondOther <= kMaxSureDiamondOther &&
      poseDiamondOther <= kMaxSureDiamondOther &&
      diamondCoverage >= kMinSureDiamondCoverage &&
      bt.sidesTouching == 0;

  return PhotoQuality(
    verdict: isOff
        ? ReadVerdict.doesNotLineUp
        : (isSure ? ReadVerdict.sure : ReadVerdict.unsure),
    fitScore: fitScore,
    purity: vf.purity,
    diamondMin: diamondMin,
    poseDiamondMin: poseDiamondMin,
    diamondOther: diamondOther,
    poseDiamondOther: poseDiamondOther,
    diamondCoverage: diamondCoverage,
    silInPuzzle: silInPuzzle,
    blobOutside: blobOutside,
    borderShare: bt.borderShare,
    borderSides: bt.sidesTouching,
    distinctColours: distinctColours,
  );
}

/// Lines up each candidate (side, quarter, guessed puzzle) with the photo
/// and keeps the best: a candidate whose middle diamond shows its own
/// colours beats one that does not, then the higher [PhotoFitter.score].
FitResult fitBestSide(
  ViewReading reading,
  List<(Side, int, MorphixState)> candidates, {
  Set<Vec3> locked = const {},
  ColourScheme scheme = ColourScheme.standard,
}) {
  FitResult? best;
  for (var i = 0; i < candidates.length; i++) {
    final (side, q, st) = candidates[i];
    final f = PhotoFitter(reading, side, q, scheme: scheme);
    final (state, pose) = f.fit(st, anyPiece: true, locked: locked);
    final r = FitResult(
      i,
      side,
      state,
      pose,
      f.score(state, pose),
      f.diamondMatches(state),
    );
    if (best == null ||
        (r.diamondMatches && !best.diamondMatches) ||
        (r.diamondMatches == best.diamondMatches && r.score > best.score)) {
      best = r;
    }
  }
  return best!;
}
