/// Colour classification of camera pixels into the 4 Mastermorphix colours.
///
/// Pure Dart (no Flutter imports) so it is fully unit-testable.
///
/// All colour indices produced here are PHYSICAL colour ids (0 Yellow,
/// 1 Red/pink, 2 Blue/cyan, 3 Lime green; see colour_scheme.dart). Convert
/// with `ColourScheme.listToModel` before handing them to the engine.
///
/// The defaults are calibrated on photos of a stickerless, pillowed
/// puzzle (no black plastic), see [ColorClassifier.defaultReferences] and
/// [isPuzzleRgb] for the segmentation thresholds.
///
/// Pipeline for one scanned side ([ColorClassifier.classifyAll]):
///  1. Each triangle is sampled as a small patch ([averagePatch]) using a
///     trimmed mean: the brightest pixels (specular glare) and the darkest
///     ones (black plastic gaps) are discarded before averaging.
///  2. An initial label is assigned from the HSV hue (hue is fairly stable
///     under warm/cool indoor light).
///  3. White balance: a per-channel diagonal (von Kries) gain is fitted by
///     least squares so that the samples match the references of their
///     labels. When too few samples are usable this falls back to a
///     gray-world estimate (sample mean vs. palette mean).
///  4. Final labels: nearest reference in CIELAB space (lightness
///     down-weighted, since exposure varies a lot), iterated with step 3.
///     When the Lab decision is ambiguous the hue classifier breaks the tie.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// Colour indices (physical ids, which equal model ids under layout A).
const int kYellow = 0, kRed = 1, kBlue = 2, kGreen = 3;

/// Physical colour names (same as `physicalColourNames`).
const List<String> kPuzzleColorNames = ['Yellow', 'Red', 'Blue', 'Green'];

/// ARGB display colours of the physical colours (same as `physicalColours`).
const List<int> kPuzzleColorArgb = [
  0xFFFFE21F, // Yellow
  0xFFFF4F6E, // Red (pinkish)
  0xFF2CC6F2, // Blue (cyan)
  0xFF5FE35A, // Green (lime)
];

// ---------------------------------------------------------------------------
// Segmentation: is this pixel puzzle plastic?
// ---------------------------------------------------------------------------

/// Minimum HSV value (brightness, 0..255) of a puzzle pixel.
const int kMinPuzzleValue = 56; // 0.22
/// Minimum chroma (max - min channel, 0..255).
const int kMinPuzzleChroma = 46; // 0.18
/// Minimum HSV saturation (percent).
const int kMinPuzzleSatPct = 50;
/// Orange hues [8°, 45°) are skin / wood / cardboard: they need a much
/// higher saturation to count (skin measured at S 0.17-0.43, wood 0.47).
const double kSkinHueLo = 8, kSkinHueHi = 45;
const int kSkinMinSatPct = 75;

/// True when (r, g, b) looks like the saturated plastic of the stickerless
/// puzzle, false for background (black cloth, wall), skin, glare and deep
/// shadow.
///
/// Measured on the reference photos (HSV): yellow h 56-77 s .54-.95,
/// red/pink h 352-355 s .75-.81, cyan h 189-196 s .79-1, lime h 104-144
/// s .68-.86; skin h 10-21 s .17-.43; black cloth s 0 v .06-.09; wall
/// s .02-.14; glare s ~0 v 1.
bool isPuzzleRgb(int r, int g, int b) {
  final mx = r > g ? (r > b ? r : b) : (g > b ? g : b);
  if (mx < kMinPuzzleValue) return false;
  final mn = r < g ? (r < b ? r : b) : (g < b ? g : b);
  final d = mx - mn;
  if (d < kMinPuzzleChroma) return false;
  if (d * 100 < mx * kMinPuzzleSatPct) return false;
  if (r == mx && g >= b) {
    final hue = 60.0 * (g - b) / d;
    if (hue >= kSkinHueLo && hue < kSkinHueHi && d * 100 < mx * kSkinMinSatPct) {
      return false;
    }
  }
  return true;
}

/// An RGB colour with 0..255 double channels.
class Rgb {
  final double r, g, b;
  const Rgb(this.r, this.g, this.b);

  Rgb scaled(double kr, double kg, double kb) => Rgb(
      (r * kr).clamp(0, 255).toDouble(),
      (g * kg).clamp(0, 255).toDouble(),
      (b * kb).clamp(0, 255).toDouble());

  double get luma => 0.299 * r + 0.587 * g + 0.114 * b;

  int toArgb() =>
      0xFF000000 |
      (r.round().clamp(0, 255) << 16) |
      (g.round().clamp(0, 255) << 8) |
      b.round().clamp(0, 255);

  static Rgb mean(Iterable<Rgb> cs) {
    var r = 0.0, g = 0.0, b = 0.0, n = 0;
    for (final c in cs) {
      r += c.r;
      g += c.g;
      b += c.b;
      n++;
    }
    if (n == 0) return const Rgb(0, 0, 0);
    return Rgb(r / n, g / n, b / n);
  }

  @override
  String toString() =>
      'Rgb(${r.toStringAsFixed(0)}, ${g.toStringAsFixed(0)}, ${b.toStringAsFixed(0)})';
}

// ---------------------------------------------------------------------------
// Pixel sources (camera frame formats)
// ---------------------------------------------------------------------------

/// Read-only access to an image's pixels in its own (buffer) coordinates.
abstract class PixelSource {
  int get width;
  int get height;

  /// Colour of pixel (x, y); callers keep coordinates in range.
  Rgb pixel(int x, int y);
}

Rgb _yuvToRgb(int y, int u, int v) {
  // BT.601 full-range (what Android YUV_420_888 camera frames use).
  final yy = y.toDouble();
  final uu = u - 128.0, vv = v - 128.0;
  return Rgb(
    (yy + 1.402 * vv).clamp(0, 255).toDouble(),
    (yy - 0.344136 * uu - 0.714136 * vv).clamp(0, 255).toDouble(),
    (yy + 1.772 * uu).clamp(0, 255).toDouble(),
  );
}

/// Planar / semi-planar YUV 4:2:0 (Android `YUV_420_888`, 3 planes).
class Yuv420Source implements PixelSource {
  @override
  final int width, height;
  final Uint8List yPlane, uPlane, vPlane;
  final int yRowStride, uvRowStride, uvPixelStride;
  final int yPixelStride;

  Yuv420Source({
    required this.width,
    required this.height,
    required this.yPlane,
    required this.uPlane,
    required this.vPlane,
    required this.yRowStride,
    required this.uvRowStride,
    required this.uvPixelStride,
    this.yPixelStride = 1,
  });

  @override
  Rgb pixel(int x, int y) {
    final yi = y * yRowStride + x * yPixelStride;
    final uvi = (y >> 1) * uvRowStride + (x >> 1) * uvPixelStride;
    final yv = yi < yPlane.length ? yPlane[yi] : 0;
    final u = uvi < uPlane.length ? uPlane[uvi] : 128;
    final v = uvi < vPlane.length ? vPlane[uvi] : 128;
    return _yuvToRgb(yv, u, v);
  }
}

/// Single-buffer NV21 (Y plane followed by interleaved V/U).
class Nv21Source implements PixelSource {
  @override
  final int width, height;
  final Uint8List bytes;
  final int rowStride;

  Nv21Source({
    required this.width,
    required this.height,
    required this.bytes,
    int? rowStride,
  }) : rowStride = rowStride ?? width;

  @override
  Rgb pixel(int x, int y) {
    final yi = y * rowStride + x;
    final uvBase = rowStride * height;
    final uvi = uvBase + (y >> 1) * rowStride + (x & ~1);
    final yv = yi < bytes.length ? bytes[yi] : 0;
    final v = uvi < bytes.length ? bytes[uvi] : 128;
    final u = uvi + 1 < bytes.length ? bytes[uvi + 1] : 128;
    return _yuvToRgb(yv, u, v);
  }
}

/// Packed 32-bit BGRA (iOS camera frames).
class Bgra8888Source implements PixelSource {
  @override
  final int width, height;
  final Uint8List bytes;
  final int rowStride;

  Bgra8888Source({
    required this.width,
    required this.height,
    required this.bytes,
    int? rowStride,
  }) : rowStride = rowStride ?? width * 4;

  @override
  Rgb pixel(int x, int y) {
    final i = y * rowStride + x * 4;
    if (i + 2 >= bytes.length) return const Rgb(0, 0, 0);
    return Rgb(bytes[i + 2].toDouble(), bytes[i + 1].toDouble(),
        bytes[i].toDouble());
  }
}

/// In-memory RGB image (tests / synthetic frames).
class RgbImageSource implements PixelSource {
  @override
  final int width, height;
  final List<Rgb> pixels; // row-major
  RgbImageSource(this.width, this.height, this.pixels)
      : assert(pixels.length == width * height);

  @override
  Rgb pixel(int x, int y) => pixels[y * width + x];
}

/// Robust average colour of a square patch of radius [radius] (pixels)
/// centred on ([cx], [cy]). Samples on a grid with spacing [step], then
/// discards the brightest 20 % (glare) and darkest 10 % (gaps/shadows).
Rgb averagePatch(PixelSource src, double cx, double cy,
    {int radius = 6, int step = 2}) {
  final x0 = (cx - radius).round().clamp(0, src.width - 1);
  final x1 = (cx + radius).round().clamp(0, src.width - 1);
  final y0 = (cy - radius).round().clamp(0, src.height - 1);
  final y1 = (cy + radius).round().clamp(0, src.height - 1);
  final px = <Rgb>[];
  for (var y = y0; y <= y1; y += step) {
    for (var x = x0; x <= x1; x += step) {
      px.add(src.pixel(x, y));
    }
  }
  if (px.isEmpty) return const Rgb(0, 0, 0);
  if (px.length < 5) return Rgb.mean(px);
  px.sort((a, b) => a.luma.compareTo(b.luma));
  final lo = (px.length * 0.10).floor();
  final hi = px.length - (px.length * 0.20).floor();
  return Rgb.mean(px.sublist(lo, math.max(hi, lo + 1)));
}

// ---------------------------------------------------------------------------
// Colour spaces
// ---------------------------------------------------------------------------

double _srgbToLinear(double c) {
  final v = c / 255.0;
  return v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
}

double _labF(double t) =>
    t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;

/// CIELAB (D65) of an sRGB colour. Returns [L, a, b].
List<double> rgbToLab(Rgb c) {
  final r = _srgbToLinear(c.r), g = _srgbToLinear(c.g), b = _srgbToLinear(c.b);
  final x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047;
  final y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  final z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
  final fx = _labF(x), fy = _labF(y), fz = _labF(z);
  return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
}

/// HSV of an sRGB colour. Returns [hue 0..360, saturation 0..1, value 0..1].
List<double> rgbToHsv(Rgb c) {
  final r = c.r / 255, g = c.g / 255, b = c.b / 255;
  final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
  final d = mx - mn;
  double h;
  if (d < 1e-9) {
    h = 0;
  } else if (mx == r) {
    h = 60 * (((g - b) / d) % 6);
  } else if (mx == g) {
    h = 60 * ((b - r) / d + 2);
  } else {
    h = 60 * ((r - g) / d + 4);
  }
  if (h < 0) h += 360;
  return [h, mx < 1e-9 ? 0 : d / mx, mx];
}

double _hueDist(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

// ---------------------------------------------------------------------------
// Classifier
// ---------------------------------------------------------------------------

/// Result for one sample.
class ColorMatch {
  /// Colour index 0..3 (Yellow, Red, Blue, Green).
  final int color;

  /// 0..1; how much closer the best reference is than the runner-up.
  final double confidence;

  /// The white-balanced sample colour that was classified.
  final Rgb balanced;
  const ColorMatch(this.color, this.confidence, this.balanced);

  @override
  String toString() =>
      '${kPuzzleColorNames[color]}(${confidence.toStringAsFixed(2)})';
}

class ColorClassifier {
  /// Camera readings of a stickerless puzzle (lit faces of the
  /// reference photos f01/f05/f08).
  static const List<Rgb> defaultReferences = [
    Rgb(198, 212, 14), // Yellow (greenish yellow, h ~63)
    Rgb(190, 42, 58), // Red (pinkish red, h ~353)
    Rgb(8, 185, 222), // Blue (cyan, h ~191)
    Rgb(58, 214, 84), // Green (lime, h ~130)
  ];

  final List<Rgb> _refs;
  final List<bool> _calibrated = List.filled(4, false);
  late List<List<double>> _refLab;
  late List<double> _refHue;

  /// Lightness weight in the Lab distance (exposure is unreliable).
  final double lightnessWeight;

  ColorClassifier({List<Rgb>? references, this.lightnessWeight = 0.5})
      : _refs = List.of(references ?? defaultReferences) {
    assert(_refs.length == 4);
    _recompute();
  }

  List<Rgb> get references => List.unmodifiable(_refs);
  List<bool> get calibrated => List.unmodifiable(_calibrated);

  void _recompute() {
    _refLab = [for (final r in _refs) rgbToLab(r)];
    _litLab = [for (final r in _refs) rgbToLab(_lit(r))];
    _refHue = [for (final r in _refs) rgbToHsv(r)[0]];
  }

  /// Calibration: the user shows a sticker of [color]; [samples] are raw
  /// (un-balanced) patch averages of it. The reference becomes their mean.
  void calibrate(int color, List<Rgb> samples) {
    if (samples.isEmpty) return;
    _refs[color] = Rgb.mean(samples);
    _calibrated[color] = true;
    _recompute();
  }

  void resetCalibration() {
    for (var i = 0; i < 4; i++) {
      _refs[i] = defaultReferences[i];
      _calibrated[i] = false;
    }
    _recompute();
  }

  double _labDist(List<double> a, List<double> b) {
    final dl = (a[0] - b[0]) * lightnessWeight;
    final da = a[1] - b[1], db = a[2] - b[2];
    return math.sqrt(dl * dl + da * da + db * db);
  }

  /// Nearest reference by hue (ignores brightness/saturation).
  int classifyHue(Rgb c) {
    final h = rgbToHsv(c)[0];
    var best = 0;
    var bestD = double.infinity;
    for (var i = 0; i < 4; i++) {
      final d = _hueDist(h, _refHue[i]);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    return best;
  }

  /// Classifies one colour with no white balancing.
  ColorMatch classify(Rgb c) => _classifyBalanced(c);

  ColorMatch _classifyBalanced(Rgb c) {
    final lab = rgbToLab(c);
    var best = 0, second = 1;
    var d1 = double.infinity, d2 = double.infinity;
    for (var i = 0; i < 4; i++) {
      final d = _labDist(lab, _refLab[i]);
      if (d < d1) {
        d2 = d1;
        second = best;
        d1 = d;
        best = i;
      } else if (d < d2) {
        d2 = d;
        second = i;
      }
    }
    var conf = ((d2 - d1) / (d2 + 1e-6)).clamp(0.0, 1.0).toDouble();
    // Ambiguous in Lab: let hue decide between the two candidates.
    if (conf < 0.15 && rgbToHsv(c)[1] > 0.25) {
      final h = classifyHue(c);
      if (h == second) {
        best = second;
        conf = 0.15;
      }
    }
    return ColorMatch(best, conf, c);
  }

  /// White-balance gains (r, g, b) fitted to [samples] given [labels].
  List<double> _fitGains(List<Rgb> samples, List<int> labels) {
    var nr = 0.0, ng = 0.0, nb = 0.0, dr = 0.0, dg = 0.0, db = 0.0;
    var used = 0;
    for (var i = 0; i < samples.length; i++) {
      final s = samples[i];
      if (rgbToHsv(s)[1] < 0.2) continue; // glare / gray: unreliable
      final r = _refs[labels[i]];
      nr += s.r * r.r;
      ng += s.g * r.g;
      nb += s.b * r.b;
      dr += s.r * s.r;
      dg += s.g * s.g;
      db += s.b * s.b;
      used++;
    }
    // Too little evidence: trust the camera's auto white balance. (A
    // gray-world estimate is wrong for a side showing only 1-2 colours.)
    if (used < 4 || dr < 1 || dg < 1 || db < 1) return const [1.0, 1.0, 1.0];
    final g = [nr / dr, ng / dg, nb / db];
    // Gains also absorb exposure; clamp to plausible illumination changes.
    return [for (final x in g) x.clamp(0.4, 3.0).toDouble()];
  }

  /// Gains from the last [classifyAll] call (diagnostics/UI).
  List<double> lastGains = const [1, 1, 1];

  /// Classifies all samples of one scanned side jointly, estimating the
  /// light's colour from the samples themselves.
  List<ColorMatch> classifyAll(List<Rgb> samples, {bool whiteBalance = true}) {
    if (samples.isEmpty) return const [];
    if (!whiteBalance) {
      lastGains = const [1, 1, 1];
      return [for (final s in samples) _classifyBalanced(s)];
    }
    var labels = [for (final s in samples) classifyHue(s)];
    var gains = const [1.0, 1.0, 1.0];
    List<ColorMatch> out = const [];
    for (var iter = 0; iter < 3; iter++) {
      gains = _fitGains(samples, labels);
      out = [
        for (final s in samples)
          _classifyBalanced(s.scaled(gains[0], gains[1], gains[2]))
      ];
      final next = [for (final m in out) m.color];
      var same = true;
      for (var i = 0; i < next.length; i++) {
        if (next[i] != labels[i]) same = false;
      }
      labels = next;
      if (same) break;
    }
    lastGains = gains;
    return out;
  }

  /// Light colours tried by [balance]: daylight, warm lamps, cool light.
  static const List<List<double>> lightGuesses = [
    [1, 1, 1],
    [0.9, 1, 1.3],
    [0.78, 1, 1.6],
    [1.2, 1, 0.85],
  ];

  /// White-balance gains for one photo's puzzle [samples]. Under a warm lamp
  /// blue plastic looks green, so labels taken straight from the hues can be
  /// wrong; several light colours are tried and the one whose corrected
  /// samples come closest to real puzzle colours wins.
  List<double> balance(List<Rgb> samples) {
    var best = const <double>[1, 1, 1];
    var bestCost = double.infinity;
    for (final (i, guess) in lightGuesses.indexed) {
      var labels = [
        for (final s in samples)
          classifyHue(s.scaled(guess[0], guess[1], guess[2])),
      ];
      var gains = guess;
      for (var iter = 0; iter < 3; iter++) {
        gains = _modest(_fitGains(samples, labels), labels, i == 0);
        labels = [
          for (final s in samples)
            _nearest(s.scaled(gains[0], gains[1], gains[2])).$1,
        ];
      }
      var cost = i == 0 ? 0.0 : 1.5; // daylight unless clearly better
      for (final s in samples) {
        cost += math.min(
              40.0,
              _nearest(s.scaled(gains[0], gains[1], gains[2])).$2,
            ) /
            samples.length;
      }
      if (cost < bestCost) {
        bestCost = cost;
        best = gains;
      }
    }
    return best;
  }

  /// Keeps the colour cast of [g] plausible: exposure may change a lot, the
  /// light's colour much less. Strong casts are only believed when at least
  /// three puzzle colours agree on them.
  static List<double> _modest(List<double> g, List<int> labels, bool daylight) {
    final counts = List<int>.filled(4, 0);
    for (final l in labels) {
      counts[l]++;
    }
    final seen = counts.where((c) => c >= labels.length * 0.06).length;
    final (lo, hi) = daylight || seen < 3 ? (0.85, 1.18) : (0.65, 1.5);
    final m = (g[0] + g[1] + g[2]) / 3;
    return [for (final x in g) m * (x / m).clamp(lo, hi)];
  }

  /// Nearest reference and its distance, ignoring brightness: a piece in
  /// shadow keeps its colour.
  (int, double) _nearest(Rgb c) {
    final lab = rgbToLab(_lit(c));
    var best = 0;
    var d = double.infinity;
    for (var i = 0; i < 4; i++) {
      final e = _labDist(lab, _litLab[i]);
      if (e < d) {
        d = e;
        best = i;
      }
    }
    return (best, d);
  }

  static Rgb _lit(Rgb c) {
    final m = math.max(c.r, math.max(c.g, c.b));
    final k = m < 1 ? 1.0 : 210 / m;
    return c.scaled(k, k, k);
  }

  late List<List<double>> _litLab;

  /// Fast per-pixel classifier for the given white-balance [gains]: a lazily
  /// filled 15-bit RGB lookup table (5 bits per channel).
  PixelLut lut([List<double> gains = const [1, 1, 1]]) => PixelLut._(this, gains);
}

/// Per-pixel colour lookup (see [ColorClassifier.lut]).
class PixelLut {
  final ColorClassifier _c;
  final List<double> gains;
  final Int8List _table = Int8List(32768)..fillRange(0, 32768, -2);
  PixelLut._(this._c, this.gains);

  /// Colour 0..3 of a pixel (does NOT check [isPuzzleRgb]).
  int classify(int r, int g, int b) {
    final i = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3);
    var v = _table[i];
    if (v == -2) {
      final c = Rgb(((r >> 3) << 3) + 4.0, ((g >> 3) << 3) + 4.0,
          ((b >> 3) << 3) + 4.0);
      v = _c._nearest(c.scaled(gains[0], gains[1], gains[2])).$1;
      _table[i] = v;
    }
    return v;
  }
}
