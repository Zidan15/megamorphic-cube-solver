/// Compact upright RGB image used by the scanner pipeline (pure Dart).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'color_classifier.dart';
import 'scan_geometry.dart';

/// Row-major 8-bit RGB image (3 bytes per pixel), always upright (as the
/// user sees it on screen).
class ScanImage implements PixelSource {
  @override
  final int width;
  @override
  final int height;
  final Uint8List rgb;

  ScanImage(this.width, this.height, this.rgb)
      : assert(rgb.length == width * height * 3);

  /// Uniformly filled image.
  factory ScanImage.filled(int width, int height, int r, int g, int b) {
    final px = Uint8List(width * height * 3);
    for (var i = 0; i < px.length; i += 3) {
      px[i] = r;
      px[i + 1] = g;
      px[i + 2] = b;
    }
    return ScanImage(width, height, px);
  }

  /// From packed RGBA bytes (e.g. `ui.Image.toByteData(rawRgba)`), box
  /// downscaled so that the longer side is at most [maxSide].
  factory ScanImage.fromRgba(Uint8List rgba, int width, int height,
      {int? maxSide}) {
    final f = _factor(width, height, maxSide);
    if (f <= 1) {
      final out = Uint8List(width * height * 3);
      for (var i = 0, j = 0; j < out.length; i += 4, j += 3) {
        out[j] = rgba[i];
        out[j + 1] = rgba[i + 1];
        out[j + 2] = rgba[i + 2];
      }
      return ScanImage(width, height, out);
    }
    final w = width ~/ f, h = height ~/ f;
    final out = Uint8List(w * h * 3);
    final n = f * f;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var r = 0, g = 0, b = 0;
        for (var dy = 0; dy < f; dy++) {
          var i = ((y * f + dy) * width + x * f) * 4;
          for (var dx = 0; dx < f; dx++, i += 4) {
            r += rgba[i];
            g += rgba[i + 1];
            b += rgba[i + 2];
          }
        }
        final o = (y * w + x) * 3;
        out[o] = r ~/ n;
        out[o + 1] = g ~/ n;
        out[o + 2] = b ~/ n;
      }
    }
    return ScanImage(w, h, out);
  }

  /// Upright copy of a raw camera buffer. [rotation] is the clockwise
  /// rotation (usually the sensor orientation) that makes the buffer
  /// upright; the result is nearest-neighbour scaled so that its longer side
  /// is at most [maxSide].
  factory ScanImage.fromSource(PixelSource src,
      {int rotation = 0, int? maxSide}) {
    final rot = ((rotation % 360) + 360) % 360;
    final dw = rot % 180 == 0 ? src.width : src.height;
    final dh = rot % 180 == 0 ? src.height : src.width;
    var scale = 1.0;
    if (maxSide != null && math.max(dw, dh) > maxSide) {
      scale = maxSide / math.max(dw, dh);
    }
    final w = math.max(1, (dw * scale).floor());
    final h = math.max(1, (dh * scale).floor());
    final out = Uint8List(w * h * 3);
    for (var y = 0; y < h; y++) {
      final dy = ((y + 0.5) / scale).floorToDouble().clamp(0, dh - 1).toDouble();
      for (var x = 0; x < w; x++) {
        final dx =
            ((x + 0.5) / scale).floorToDouble().clamp(0, dw - 1).toDouble();
        final (bx, by) =
            displayToBuffer(dx, dy, src.width, src.height, rot);
        final p = src.pixel(bx.round().clamp(0, src.width - 1),
            by.round().clamp(0, src.height - 1));
        final o = (y * w + x) * 3;
        out[o] = p.r.round();
        out[o + 1] = p.g.round();
        out[o + 2] = p.b.round();
      }
    }
    return ScanImage(w, h, out);
  }

  static int _factor(int w, int h, int? maxSide) {
    if (maxSide == null) return 1;
    final m = math.max(w, h);
    return m <= maxSide ? 1 : (m / maxSide).ceil();
  }

  /// Nearest-neighbour downscale so the longer side is at most [maxSide].
  ScanImage downscaled(int maxSide) {
    if (math.max(width, height) <= maxSide) return this;
    final s = maxSide / math.max(width, height);
    final w = math.max(1, (width * s).floor());
    final h = math.max(1, (height * s).floor());
    final out = Uint8List(w * h * 3);
    for (var y = 0; y < h; y++) {
      final sy = ((y + 0.5) / s).floor().clamp(0, height - 1);
      for (var x = 0; x < w; x++) {
        final sx = ((x + 0.5) / s).floor().clamp(0, width - 1);
        final i = (sy * width + sx) * 3, o = (y * w + x) * 3;
        out[o] = rgb[i];
        out[o + 1] = rgb[i + 1];
        out[o + 2] = rgb[i + 2];
      }
    }
    return ScanImage(w, h, out);
  }

  void setPixel(int x, int y, int r, int g, int b) {
    final i = (y * width + x) * 3;
    rgb[i] = r;
    rgb[i + 1] = g;
    rgb[i + 2] = b;
  }

  @override
  Rgb pixel(int x, int y) {
    final i = (y * width + x) * 3;
    return Rgb(rgb[i].toDouble(), rgb[i + 1].toDouble(), rgb[i + 2].toDouble());
  }

  /// Packed RGBA (opaque) for `ui.decodeImageFromPixels`.
  Uint8List toRgba() {
    final out = Uint8List(width * height * 4);
    for (var i = 0, j = 0; i < rgb.length; i += 3, j += 4) {
      out[j] = rgb[i];
      out[j + 1] = rgb[i + 1];
      out[j + 2] = rgb[i + 2];
      out[j + 3] = 255;
    }
    return out;
  }
}
