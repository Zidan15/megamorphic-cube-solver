import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../editor/layout_picker.dart';
import '../editor/piece_icon.dart';
import '../engine/assignment.dart';
import '../engine/colour_scheme.dart';
import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../guide/guide_screen.dart';
import '../ui/diamond_painter.dart';
import '../ui/puzzle_palette.dart';
import '../ui/settings.dart';
import '../ui/side_scroll.dart';
import '../visualizer/morphix_painter.dart' show MorphixCamera;
import 'color_classifier.dart';
import 'homography.dart';
import 'photo_fit.dart';
import 'puzzle_detector.dart';
import 'recognition.dart';
import 'scan_geometry.dart';
import 'scan_image.dart';
import 'scan_onboarding.dart';
import 'scan_overlays.dart';
import 'scan_review.dart';

enum _CamStatus {
  checking,
  denied,
  permanentlyDenied,
  unavailable,
  starting,
  ready,
}

enum _Phase { live, review }

/// One captured (or imported) photo.
class _Shot {
  _Shot(this.image, this.uiImage, this.quad, this.reading);
  final ScanImage image;
  final ui.Image uiImage;
  Quad quad;
  ViewReading reading;

  /// Which diamond the user / recognition says it shows.
  Side side = Side.F;

  /// The live view had matched the guide, so the diamond stands on its point.
  bool asGuided = false;

  /// The user picked [side] explicitly (kept by the final check).
  bool confirmed = false;

  /// The user asked to choose another diamond.
  bool picking = false;

  /// The user wants to use this photo although it did not line up.
  bool useAnyway = false;

  /// Pieces the user corrected in this photo's review, by slot as reviewed
  /// (quarter turn 0). Kept per photo because the photo's real quarter turn
  /// is only known once the others are there.
  final Map<Vec3, SlotOption> fixes = {};

  /// What the review shows (recomputed when anything changes).
  _ReviewModel? model;
}

/// The best guess of the puzzle while reviewing one photo.
class _ReviewModel {
  _ReviewModel(
    this.state,
    this.quarter,
    this.pose,
    this.unsure, {
    this.fitted = false,
    this.match = 1,
    this.verdict = ReadVerdict.unsure,
  });
  final MorphixState state;
  final int quarter;
  final Pose pose;
  final Set<Vec3> unsure;

  /// Pose and piece shapes have been lined up with the photo.
  final bool fitted;

  /// Share of the photo that matches the lined-up model (0..1).
  final double match;

  /// Three-way confidence verdict for this photo.
  final ReadVerdict verdict;

  /// The model could not be lined up: not a straight diamond view.
  bool get looksOff => verdict == ReadVerdict.doesNotLineUp;

  /// Confident enough to accept the identified diamond without asking.
  bool get isSure => verdict == ReadVerdict.sure;
}

/// Share of the photo's width the puzzle must fill for a good read.
const double kMinPuzzleWidth = 0.45;

double _widthFraction(Quad q, num imageWidth) {
  var lo = double.infinity, hi = -double.infinity;
  for (final c in q.corners) {
    if (c.x < lo) lo = c.x;
    if (c.x > hi) hi = c.x;
  }
  return (hi - lo) / imageWidth;
}

/// Reads one photo off the UI thread.
ViewReading _readView((ScanImage, Quad, ColourScheme, bool) a) =>
    ViewReading.read(a.$1, a.$2, scheme: a.$3, asGuided: a.$4);

/// Lines the guessed puzzle up with one photo and evaluates quality off the
/// UI thread.
(FitResult, PhotoQuality) _fitAndAssess(
  (
    ScanImage,
    Quad,
    ViewReading,
    List<(Side, int, MorphixState)>,
    Set<Vec3>,
    bool,
    ColourScheme,
  ) a,
) {
  final (img, quad, reading, cands, locked, idSure, scheme) = a;
  final fit = fitBestSide(reading, cands, locked: locked, scheme: scheme);
  final (_, q, _) = cands[fit.index];
  final quality = assessPhotoQuality(
    img,
    quad,
    reading,
    fit.state,
    fit.side,
    q,
    fit.pose,
    fit.score,
    identifySure: idSure,
    scheme: scheme,
  );
  return (fit, quality);
}

/// Guided capture of the Mastermorphix, one photo per diamond.
///
/// The puzzle has 4 coloured faces but turns around 6 diamonds (the
/// two-colour pieces in the middle of each edge). Each photo shows one
/// diamond pointing straight at the camera; a small 3D pose guide shows how
/// to turn the whole puzzle between photos. Photos can be taken in any
/// order or imported from the gallery: the diamond in the middle tells which
/// one it is, and the quarter turn of each photo is worked out from all
/// photos together (see recognition.dart).
///
/// When done, [onStickersReady] receives the 216 MODEL colour indices (see
/// StickerIndex), -1 for unknown.
class ScanScreen extends StatefulWidget {
  const ScanScreen({
    super.key,
    required this.onStickersReady,
    this.onWedgeLeans,
  });

  final void Function(List<int> modelStickers) onStickersReady;

  /// Called just before [onStickersReady] with which way the wedges lean in
  /// the photos (the colours cannot show it), see
  /// [PuzzleAssignment.withWedgeLeans].
  final void Function(Map<Vec3, (int, double)>)? onWedgeLeans;

  static const Key shutterKey = Key('scan-shutter');
  static const Key skipToManualKey = Key('scan-skip-manual');
  static const Key menuKey = Key('scan-menu');
  static const Key layoutMenuKey = Key('scan-layout-menu');
  static const Key checkingKey = Key('scan-checking');
  static const Key importKey = Key('scan-import');

  /// Shown instead of the comparison when the photo can't be lined up.
  static const Key differentKey = Key('scan-different');
  static const Key useAnywayKey = Key('scan-use-anyway');
  static const Key notDiamondKey = Key('scan-not-diamond');

  /// How well the last lined-up model matched its photo (tests).
  @visibleForTesting
  static double? debugLastMatch;

  /// The review photo once the seams are lined up with it.
  static const Key seamsKey = Key('scan-seams');
  static const Key skipKey = Key('scan-skip');
  static const Key finishKey = Key('scan-finish');
  static const Key finishAnywayKey = Key('scan-finish-anyway');
  static const Key useKey = Key('scan-use');
  static const Key helpKey = Key('scan-help');
  static const Key adjustKey = Key('scan-adjust');

  /// Test hook: replaces the gallery picker (returns encoded image bytes).
  @visibleForTesting
  static Future<Uint8List?> Function()? debugPickImage;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  final ColorClassifier _classifier = ColorClassifier();

  CameraController? _controller;
  _CamStatus _status = _CamStatus.checking;
  String? _cameraError;
  bool _torch = false;
  bool _autoCapture = true;
  bool _showIntro = !ScanOnboarding.seen;
  bool _guideOpen = false;

  /// The help or the guide is in front of the camera.
  bool get _covered => _showIntro || _guideOpen;

  _Phase _phase = _Phase.live;
  Side _current = kScanOrder.first;

  /// The diamond saved just before, null after a skip or a jump.
  Side? _lastSaved;
  final ScrollController _chipScroll = ScrollController();

  final Map<Side, _Shot> _shots = {};
  final Set<Side> _skipped = {};
  bool _finished = false;

  // Live detection.
  PuzzleDetection? _live;
  Size _liveSize = Size.zero;

  /// The diamond being asked for sits in the target square.
  TargetMatch _target = TargetMatch.wrong;
  double _progress = 0;
  final HoldMeter _tracker = HoldMeter();
  bool _processing = false;
  bool _capturing = false;
  DateTime _lastFrame = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _cooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
  PixelSource? _lastSource;

  // Review.
  _Shot? _pending;
  SideGuess? _guess;
  bool _reading = false;
  int _readToken = 0;
  bool _adjusting = false;

  /// "No, fix it" was tapped: ask for the wrong piece.
  bool _pointOut = false;

  // Small banner at the top (never covers the controls).
  String? _banner;
  Timer? _bannerTimer;

  ColourScheme get _scheme => currentScheme.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    // Start the camera only after the introduction pages are closed.
    if (!_showIntro) _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeCamera();
    _bannerTimer?.cancel();
    _chipScroll.dispose();
    for (final s in _shots.values) {
      s.uiImage.dispose();
    }
    final p = _pending;
    if (p != null && !_shots.values.contains(p)) p.uiImage.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (!_askingPermission) _disposeCamera();
    } else if (state == AppLifecycleState.resumed) {
      if (_covered || _phase != _Phase.live || _askingPermission) return;
      if (_status == _CamStatus.denied ||
          _status == _CamStatus.permanentlyDenied) {
        _recheckPermissionAfterResume();
        return;
      }
      _initCamera();
    }
  }

  // ---------------------------------------------------------------------------
  // Camera
  // ---------------------------------------------------------------------------

  bool _initializing = false;
  bool _askingPermission = false;
  bool _permissionAsked = false;
  int _camGen = 0;

  Future<void> _recheckPermissionAfterResume() async {
    PermissionStatus perm;
    try {
      perm = await Permission.camera.status;
    } catch (_) {
      return;
    }
    if (!mounted || _finished || _covered || _phase != _Phase.live) return;
    if (perm.isGranted || perm.isLimited) {
      await _initCamera();
    } else if (perm.isPermanentlyDenied || perm.isRestricted) {
      setState(() => _status = _CamStatus.permanentlyDenied);
    }
  }

  Future<void> _initCamera({bool fromUser = false}) async {
    if (_controller != null || _initializing) return;
    if (_covered && !fromUser) return;
    _initializing = true;
    try {
      await _initCameraInner(fromUser: fromUser);
    } finally {
      _initializing = false;
    }
  }

  Future<void> _initCameraInner({bool fromUser = false}) async {
    final gen = _camGen;
    bool stale() => !mounted || _finished || gen != _camGen;
    if (kIsWeb) {
      // No live camera frames in a browser: photos are taken one by one.
      setState(() => _status = _CamStatus.unavailable);
      return;
    }
    setState(() {
      _status = _CamStatus.checking;
      _cameraError = null;
    });
    PermissionStatus perm;
    try {
      final current = await Permission.camera.status;
      if (current.isGranted || current.isLimited) {
        perm = current;
      } else if (!_permissionAsked || fromUser) {
        _permissionAsked = true;
        _askingPermission = true;
        try {
          perm = await Permission.camera.request();
        } finally {
          _askingPermission = false;
        }
      } else {
        perm = current;
      }
    } catch (e) {
      // No permission plugin on this platform (e.g. desktop/tests).
      perm = PermissionStatus.granted;
    }
    if (stale()) return;
    if (perm.isPermanentlyDenied || perm.isRestricted) {
      setState(() => _status = _CamStatus.permanentlyDenied);
      return;
    }
    if (!perm.isGranted && !perm.isLimited) {
      setState(() => _status = _CamStatus.denied);
      return;
    }
    setState(() => _status = _CamStatus.starting);
    try {
      final cams = await availableCameras();
      if (stale()) return;
      if (cams.isEmpty) throw CameraException('none', 'No camera found');
      final cam = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final controller = CameraController(
        cam,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.iOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      if (stale()) {
        await controller.dispose();
        return;
      }
      _controller = controller;
      _torch = false;
      if (_phase == _Phase.live && !_covered) await _startStream();
      if (stale()) {
        if (_controller == controller) {
          _controller = null;
          try {
            if (controller.value.isStreamingImages) {
              await controller.stopImageStream();
            }
          } catch (_) {}
          await controller.dispose();
        }
        return;
      }
      setState(() => _status = _CamStatus.ready);
    } catch (e) {
      if (stale()) return;
      setState(() {
        _status = _CamStatus.unavailable;
        _cameraError = e is CameraException ? e.description : null;
      });
    }
  }

  Future<void> _startStream() async {
    final c = _controller;
    if (c == null || c.value.isStreamingImages) return;
    _tracker.reset();
    try {
      await c.startImageStream(_onFrame);
    } catch (e) {
      debugPrint('startImageStream failed: $e');
    }
  }

  Future<void> _stopStream() async {
    final c = _controller;
    if (c == null || !c.value.isStreamingImages) return;
    try {
      await c.stopImageStream();
    } catch (_) {}
  }

  void _disposeCamera() {
    _camGen++;
    final c = _controller;
    _controller = null;
    _tracker.reset();
    if (c != null) {
      () async {
        try {
          if (c.value.isStreamingImages) await c.stopImageStream();
        } catch (_) {}
        await c.dispose();
      }();
    }
  }

  int get _rotation => _controller?.description.sensorOrientation ?? 0;

  void _onFrame(CameraImage img) {
    final src = _toPixelSource(img);
    if (src != null) _lastSource = src;
    final now = DateTime.now();
    // ~6 fps detection.
    if (_processing ||
        _capturing ||
        _phase != _Phase.live ||
        now.difference(_lastFrame).inMilliseconds < 160) {
      return;
    }
    _processing = true;
    _lastFrame = now;
    try {
      if (src == null || !mounted) return;
      final small = ScanImage.fromSource(
        src,
        rotation: _rotation,
        maxSide: 160,
      );
      final det = detectPuzzle(small);
      final pair = centerPhysical(_current, _scheme);
      var target = matchTarget(small, pair[0], pair[1]);
      // Two colours side by side that are not a whole puzzle in view.
      if (det == null || _tooFar(det) || _tooClose(det)) {
        target = TargetMatch.wrong;
      }
      final progress = _tracker.update(
        target == TargetMatch.good &&
            !_showIntro &&
            (ModalRoute.of(context)?.isCurrent ?? true) &&
            _autoCapture &&
            now.isAfter(_cooldownUntil),
        now,
      );
      setState(() {
        _live = det;
        _target = target;
        _liveSize = Size(small.width.toDouble(), small.height.toDouble());
        _progress = progress;
      });
      if (_autoCapture && progress >= 1 && now.isAfter(_cooldownUntil)) {
        _capture();
      }
    } catch (e) {
      debugPrint('Scanner frame error: $e');
    } finally {
      _processing = false;
    }
  }

  static bool _tooFar(PuzzleDetection d) => d.areaFraction < 0.13;

  static bool _tooClose(PuzzleDetection d) => d.areaFraction > 0.72;

  static PixelSource? _toPixelSource(CameraImage img) {
    final p = img.planes;
    switch (img.format.group) {
      case ImageFormatGroup.yuv420:
        if (p.length < 3) return null;
        return Yuv420Source(
          width: img.width,
          height: img.height,
          yPlane: p[0].bytes,
          uPlane: p[1].bytes,
          vPlane: p[2].bytes,
          yRowStride: p[0].bytesPerRow,
          yPixelStride: p[0].bytesPerPixel ?? 1,
          uvRowStride: p[1].bytesPerRow,
          uvPixelStride: p[1].bytesPerPixel ?? 1,
        );
      case ImageFormatGroup.nv21:
        return Nv21Source(
          width: img.width,
          height: img.height,
          bytes: p[0].bytes,
          rowStride: p[0].bytesPerRow,
        );
      case ImageFormatGroup.bgra8888:
        return Bgra8888Source(
          width: img.width,
          height: img.height,
          bytes: p[0].bytes,
          rowStride: p[0].bytesPerRow,
        );
      default:
        return null;
    }
  }

  /// The camera rests while something covers it.
  Future<void> _restCamera() async {
    // Reading the guide can take a while, so the light goes out as well.
    if (_guideOpen && _torch) await _toggleTorch();
    await _stopStream();
    // Closed again before the camera had stopped.
    if (mounted && !_covered && _phase == _Phase.live) await _startStream();
  }

  Future<void> _openHelp() {
    setState(() => _showIntro = true);
    return _restCamera();
  }

  void _closeHelp() {
    setState(() => _showIntro = false);
    _wakeCamera();
  }

  Future<void> _openGuide() async {
    _guideOpen = true;
    unawaited(_restCamera());
    await openGuide(context);
    _guideOpen = false;
    if (mounted) _wakeCamera();
  }

  void _wakeCamera() {
    if (_phase != _Phase.live) return;
    if (_controller != null) {
      _startStream();
    } else if (_status != _CamStatus.denied &&
        _status != _CamStatus.permanentlyDenied) {
      _initCamera();
    }
  }

  Future<void> _toggleTorch() async {
    final c = _controller;
    if (c == null) return;
    try {
      await c.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      if (mounted) setState(() => _torch = !_torch);
    } on CameraException {
      if (mounted) _say('This camera has no torch.');
    }
  }

  void _focusAt(Offset p, Size size) {
    final c = _controller;
    if (c == null) return;
    final pt = Offset(p.dx / size.width, p.dy / size.height);
    c.setFocusPoint(pt).catchError((_) {});
    c.setExposurePoint(pt).catchError((_) {});
  }

  // ---------------------------------------------------------------------------
  // Capture / import + review
  // ---------------------------------------------------------------------------

  /// Takes a still (JPEG via takePicture, decoded with dart:ui), falling back
  /// to the last streamed frame.
  Future<ScanImage?> _takeStill() async {
    final c = _controller;
    final liveIsPortrait = _liveSize.height >= _liveSize.width;
    if (c != null && c.value.isInitialized) {
      try {
        await _stopStream();
        final file = await c.takePicture();
        final Uint8List bytes;
        try {
          bytes = await file.readAsBytes();
        } finally {
          try {
            await File(file.path).delete();
          } catch (_) {}
        }
        final img = await _decode(bytes);
        // If the JPEG's orientation does not match the upright stream (EXIF
        // not applied), prefer the streamed frame.
        if (img != null &&
            (_liveSize.isEmpty ||
                (img.height >= img.width) == liveIsPortrait)) {
          return img;
        }
      } catch (e) {
        debugPrint('takePicture failed, using stream frame: $e');
      }
    }
    final src = _lastSource;
    if (src == null) return null;
    return ScanImage.fromSource(src, rotation: _rotation, maxSide: 720);
  }

  /// Longest side a photo is opened at: twice the 720 the scan uses. A
  /// 50 megapixel photo at full size would need about 200 MB.
  static const int _maxPhotoSide = 1440;

  static Future<ScanImage?> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      // Only one side is given, so the other keeps the photo's shape.
      getTargetSize: (w, h) => w <= _maxPhotoSide && h <= _maxPhotoSide
          ? const ui.TargetImageSize()
          : w >= h
          ? const ui.TargetImageSize(width: _maxPhotoSide)
          : const ui.TargetImageSize(height: _maxPhotoSide),
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) return null;
        return ScanImage.fromRgba(
          data.buffer.asUint8List(),
          image.width,
          image.height,
          maxSide: 720,
        );
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<void> _capture() async {
    if (_capturing || _phase != _Phase.live) return;
    _capturing = true;
    HapticFeedback.mediumImpact();
    final liveQuad = _live?.quad;
    final liveMatched = _target == TargetMatch.good;
    final liveSize = _liveSize;
    try {
      final still = await _takeStill();
      if (!mounted) return;
      if (still == null) {
        _say('No camera picture yet. Point the camera at the puzzle.');
        await _startStream();
        return;
      }
      Quad? hint;
      if (liveQuad != null && !liveSize.isEmpty) {
        hint = liveQuad.scaled(
          still.width / liveSize.width,
          still.height / liveSize.height,
        );
      }
      await _process(still, hint, liveMatched: liveMatched);
    } finally {
      _capturing = false;
    }
  }

  Future<void> _importPhoto({
    ImageSource source = ImageSource.gallery,
  }) async {
    if (_capturing) return;
    _capturing = true;
    try {
      Uint8List? bytes;
      final hook = ScanScreen.debugPickImage;
      if (hook != null) {
        bytes = await hook();
      } else {
        final file = await ImagePicker().pickImage(
          source: source,
          requestFullMetadata: false,
          // Full-size phone photos are too heavy for a browser page.
          maxWidth: kIsWeb ? 1440 : null,
          maxHeight: kIsWeb ? 1440 : null,
        );
        bytes = await file?.readAsBytes();
      }
      if (bytes == null || !mounted) return;
      await _stopStream();
      final img = await _decode(bytes);
      if (!mounted) return;
      if (img == null) {
        _say("Couldn't open that picture.");
        return;
      }
      await _process(img, null);
    } catch (e) {
      debugPrint('Import failed: $e');
      if (mounted) _say("Couldn't open that picture.");
    } finally {
      _capturing = false;
      if (mounted && _phase == _Phase.live) unawaited(_startStream());
    }
  }

  /// Finds the puzzle, reads it and opens the review. [liveMatched]: the live
  /// view had just matched the diamond that was asked for.
  Future<void> _process(
    ScanImage still,
    Quad? hint, {
    bool liveMatched = false,
  }) async {
    final pair = centerPhysical(_current, _scheme);
    final matched =
        liveMatched ||
        matchTarget(still.downscaled(160), pair[0], pair[1]) ==
            TargetMatch.good;
    final det = detectPuzzle(still, workSize: 240);
    Quad quad;
    if (det != null && det.areaFraction > 0.03) {
      quad = det.quad;
    } else if (hint != null) {
      quad = hint;
    } else {
      final half =
          0.3 * (still.width < still.height ? still.width : still.height);
      quad = Quad.square(still.width / 2, still.height / 2, half);
    }
    final token = ++_readToken;
    setState(() => _reading = true);
    final uiImg = await _toUiImage(still);
    if (!mounted || token != _readToken) {
      uiImg.dispose();
      return;
    }
    final reading = await _read(still, quad, matched);
    if (!mounted || token != _readToken) {
      uiImg.dispose();
      return;
    }
    final shot = _Shot(still, uiImg, quad, reading)..asGuided = matched;
    _place(shot);
    // The guide matching is better evidence than the rest of the picture:
    // no need to ask which diamond it is.
    if (matched) {
      shot.side = _current;
      shot.confirmed = true;
    }
    _adjusting = false;
    _pointOut = false;
    _bannerTimer?.cancel();
    setState(() {
      _banner = null;
      _pending = shot;
      _reading = false;
      _phase = _Phase.review;
    });
  }

  Future<ViewReading> _read(ScanImage img, Quad quad, bool asGuided) async {
    try {
      return await compute(_readView, (img, quad, _scheme, asGuided));
    } catch (e) {
      debugPrint('Reading in the background failed: $e');
      return ViewReading.read(
        img,
        quad,
        scheme: _scheme,
        classifier: _classifier,
        asGuided: asGuided,
      );
    }
  }

  /// Decides which diamond [shot] shows.
  void _place(_Shot shot) {
    final g = shot.reading.identify(_scheme);
    _guess = g;
    final side = g.isSure ? g.side! : _current;
    if (side != shot.side) shot.fixes.clear();
    shot.side = side;
  }

  static Future<ui.Image> _toUiImage(ScanImage s) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      s.toRgba(),
      s.width,
      s.height,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  Future<void> _onQuadEdited(Quad q) async {
    final shot = _pending;
    if (shot == null || !q.isConvex) return;
    final token = ++_readToken;
    shot.quad = q;
    setState(() => _reading = true);
    final r = await _read(shot.image, q, shot.asGuided);
    if (!mounted || _pending != shot || token != _readToken) return;
    shot.reading = r;
    shot.model = null;
    if (shot.confirmed) {
      _guess = r.identify(_scheme);
    } else {
      _place(shot);
    }
    setState(() => _reading = false);
  }

  void _resetQuad() {
    final shot = _pending;
    if (shot == null) return;
    final det = detectPuzzle(shot.image, workSize: 240);
    if (det != null) _onQuadEdited(det.quad);
  }

  /// Forgets what the live view matched (call inside setState).
  void _resetMatch() {
    _tracker.reset();
    _target = TargetMatch.wrong;
    _progress = 0;
  }

  void _retake() {
    _readToken++;
    final p = _pending;
    if (p != null && !_shots.values.contains(p)) p.uiImage.dispose();
    setState(() {
      _pending = null;
      _guess = null;
      _reading = false;
      _phase = _Phase.live;
      _live = null;
      _resetMatch();
    });
    // After a rejected photo, leave time to change something first.
    _cooldownUntil = DateTime.now().add(
      Duration(milliseconds: p == null ? 1200 : 3000),
    );
    if (_controller == null) {
      if (_status != _CamStatus.denied &&
          _status != _CamStatus.permanentlyDenied) {
        _initCamera();
      }
    } else {
      _startStream();
    }
  }

  void _useShot() {
    final shot = _pending;
    if (shot == null) return;
    HapticFeedback.selectionClick();
    final side = shot.side;
    final old = _shots[side];
    if (old != null && old != shot) old.uiImage.dispose();
    _shots[side] = shot;
    _lastSaved = side;
    _skipped.remove(side);
    _pending = null;
    if (side != _current && !_handled(_current)) {
      // Out of order: keep asking for the diamond the guide is on.
      _say(
        old != null && old != shot
            ? 'Replaced your ${diamondName(side, _scheme)} photo.'
            : 'Saved as the ${diamondName(side, _scheme)} diamond.',
      );
      _retake();
      return;
    }
    _advance(side);
  }

  void _skip() {
    _skipped.add(_current);
    _lastSaved = null;
    _advance(_current);
  }

  bool _handled(Side s) => _shots.containsKey(s) || _skipped.contains(s);

  void _advance(Side done) {
    final remaining = kScanOrder.where((s) => !_handled(s));
    if (remaining.isEmpty) {
      if (_shots.length < kScanOrder.length) {
        _confirmFinish(fromSkipLast: done);
      } else {
        _finish();
      }
      return;
    }
    // Next in the guided order after the one just done (so every step is a
    // single simple turn), wrapping around.
    final idx = kScanOrder.indexOf(done);
    final next = [
      ...kScanOrder.skip(idx + 1),
      ...kScanOrder.take(idx + 1),
    ].firstWhere((s) => !_handled(s));
    setState(() {
      _current = next;
      _guess = null;
      _resetMatch();
    });
    if (_phase == _Phase.review) _retake();
  }

  Future<void> _confirmFinish({Side? fromSkipLast}) async {
    final missing = kScanOrder.length - _shots.length;
    if (missing <= 0) {
      _finish();
      return;
    }
    final sideWord = missing == 1 ? 'diamond' : 'diamonds';
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$missing $sideWord not scanned'),
        content: Text(
          'You will have to set ${missing == 1 ? "that diamond's" : 'those'} '
          'pieces by hand.',
        ),
        actions: [
          TextButton(
            key: ScanScreen.finishAnywayKey,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Finish anyway'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep scanning'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (go == true) {
      _finish();
    } else if (fromSkipLast != null) {
      final next = _shots.containsKey(fromSkipLast)
          ? kScanOrder.firstWhere((s) => !_shots.containsKey(s))
          : fromSkipLast;
      setState(() {
        _skipped.remove(next);
        _current = next;
        _resetMatch();
      });
      if (_phase == _Phase.review) _retake();
    }
  }

  Future<void> _confirmDiscard() async {
    final count = _shots.length;
    final photoWord = count == 1 ? 'photo' : 'photos';
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Discard $count saved $photoWord?'),
        content: const Text(
          'If you leave now, your photos are gone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep scanning'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _changeLayout() async {
    final prev = _scheme;
    final picked = await showLayoutPicker(context, apply: false);
    if (picked == null || picked == prev || !mounted) return;
    if (_shots.isEmpty && _pending == null) {
      setLayout(picked);
      setState(() => _tracker.reset());
      return;
    }
    final count = _shots.length;
    final hasPending = _pending != null;
    final what = count > 0
        ? (hasPending
            ? '$count saved ${count == 1 ? 'photo' : 'photos'} and the current photo'
            : '$count saved ${count == 1 ? 'photo' : 'photos'}')
        : 'the current photo';
    final restart = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('layout-restart-dialog'),
        title: Text('Switch to Layout ${picked.id}?'),
        content: Text(
          'Changing the colour layout will clear $what and start over so '
          'photos from different layouts are not mixed.',
        ),
        actions: [
          TextButton(
            key: const ValueKey('layout-restart-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Start over'),
          ),
          FilledButton(
            key: const ValueKey('layout-restart-keep'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Keep Layout ${prev.id}'),
          ),
        ],
      ),
    );
    if (restart != true || !mounted) return;
    _readToken++;
    for (final s in _shots.values) {
      s.uiImage.dispose();
    }
    final p = _pending;
    if (p != null && !_shots.values.contains(p)) p.uiImage.dispose();
    setLayout(picked);
    setState(() {
      _shots.clear();
      _skipped.clear();
      _pending = null;
      _guess = null;
      _reading = false;
      _adjusting = false;
      _pointOut = false;
      _lastSaved = null;
      _phase = _Phase.live;
      _current = kScanOrder.first;
      _live = null;
      _progress = 0;
    });
    _tracker.reset();
    _say('Switched to Layout ${picked.id}. Ready to start over.');
    if (_controller == null) {
      if (_status != _CamStatus.denied &&
          _status != _CamStatus.permanentlyDenied) {
        _initCamera();
      }
    } else {
      _startStream();
    }
  }

  void _selectSide(Side s) {
    if (s == _current && _phase == _Phase.live) return;
    setState(() {
      _current = s;
      _lastSaved = null;
      _resetMatch();
    });
    if (_phase == _Phase.review) _retake();
  }

  void _finish({bool allUnknown = false}) {
    if (_finished) return;
    _finished = true;
    _readToken++;
    final phys = List<int>.filled(StickerIndex.total, -1);
    var leans = const <Vec3, (int, double)>{};
    if (!allUnknown && _shots.isNotEmpty) {
      final shots = _shots.values.toList();
      final views = [for (final s in shots) PlacedView(s.reading, s.side, 0)];
      final locked = {
        for (var i = 0; i < shots.length; i++)
          // A corrected photo stays on its side, or the correction is lost.
          if (shots[i].confirmed || shots[i].fixes.isNotEmpty) i,
      };
      final placed = resolvePlacement(views, scheme: _scheme, locked: locked);
      phys.setAll(0, assembleStickers(placed, scheme: _scheme));
      leans = _wedgeLeans(shots, placed);
      for (var i = 0; i < shots.length; i++) {
        // A photo moved to another side was read wrongly, corrections too.
        if (placed[i].side != shots[i].side) continue;
        shots[i].fixes.forEach((slot, option) {
          final idx =
              AssignmentSlots.stickerIndices[AssignmentSlots.indexOf(slot)];
          for (var k = 0; k < idx.length; k++) {
            phys[turnedSticker(idx[k], placed[i].side, placed[i].quarter)] =
                _scheme.toPhysical(option.pattern[k]);
          }
        });
      }
    }
    _disposeCamera();
    widget.onWedgeLeans?.call(leans);
    widget.onStickersReady(_scheme.listToModel(phys));
  }

  /// Which way each wedge leans according to the photos that show it: the one
  /// that lined up best decides, less surely when another disagrees.
  static Map<Vec3, (int, double)> _wedgeLeans(
    List<_Shot> shots,
    List<PlacedView> placed,
  ) {
    final votes = <Vec3, List<double>>{};
    for (var i = 0; i < shots.length; i++) {
      final shot = shots[i], model = shot.model;
      if (model == null || !model.fitted || model.looksOff) continue;
      if (placed[i].side != shot.side) continue;
      final g = photoTurn(shot.side, placed[i].quarter);
      for (final p in model.state.pieces) {
        if (p.kind != PieceKind.edge) continue;
        if (p.position.dot(shot.side.normal) <= 0) continue;
        final slot = g.apply(p.position);
        final flip = edgeFlipOf(
          AssignmentSlots.indexOf(slot),
          p.id,
          g * p.rot,
        );
        (votes[slot] ??= [0, 0])[flip] += shot.fixes.containsKey(p.position)
            ? 10
            : model.match;
      }
    }
    return votes.map((slot, v) {
      final flip = v[1] > v[0] ? 1 : 0;
      return MapEntry(slot, (flip, (v[0] - v[1]).abs() / (v[0] + v[1])));
    });
  }

  void _say(String msg) {
    _bannerTimer?.cancel();
    setState(() => _banner = msg);
    _bannerTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _banner = null);
    });
  }

  /// Best guess of the pieces [shot] shows when seen as [side]. Uses this
  /// photo alone: how the photos fit together is worked out at the end.
  _ReviewModel _guessFor(_Shot shot, Side side) {
    const q = 0;
    final phys = assembleStickers([
      PlacedView(shot.reading, side, q),
    ], scheme: _scheme);
    var guess = PuzzleAssignment.guessFromStickers(_scheme.listToModel(phys));
    if (side == shot.side) {
      for (final e in shot.fixes.entries) {
        guess = guess.withSlot(e.key, e.value);
      }
    }
    final unsure = <Vec3>{
      for (final p in MorphixState.homes)
        if (p.dot(side.normal) >= 0 &&
            guess.confidenceAt(p) > 0 &&
            guess.confidenceAt(p) < PuzzleAssignment.checkThreshold)
          p,
    };
    return _ReviewModel(
      guess.toMorphixState(),
      q,
      shot.reading.fit(side, q).pose,
      unsure,
    );
  }

  /// What the review shows for [shot]; lined up with the photo in the
  /// background (the review updates when that is done).
  _ReviewModel _modelFor(_Shot shot) {
    final cached = shot.model;
    if (cached != null) return cached;
    final model = shot.model = _guessFor(shot, shot.side);
    _fitToPhoto(shot, model);
    return model;
  }

  /// Lines the model up with the photo so its seams sit on the real seams.
  /// When it is unclear which diamond the photo shows, the few most likely
  /// ones are tried and the one whose picture matches the photo best wins.
  Future<void> _fitToPhoto(_Shot shot, _ReviewModel model) async {
    final locked = shot.fixes.keys.toSet();
    final idSure = !shot.confirmed && (_guess?.isSure ?? false);
    final side0 = shot.side;
    final sides = [
      side0,
      // Only when the colours alone could not tell. A piece the user already
      // corrected belongs to the side on screen, so that side stays.
      if (!shot.confirmed && !idSure && shot.fixes.isEmpty)
        for (final s in shot.reading.rankedSides().take(3))
          if (s != side0) s,
    ];
    final guesses = [model, for (final s in sides.skip(1)) _guessFor(shot, s)];
    final args = (
      shot.image,
      shot.quad,
      shot.reading,
      [
        for (var i = 0; i < sides.length; i++)
          (sides[i], guesses[i].quarter, guesses[i].state),
      ],
      locked,
      idSure,
      _scheme,
    );
    // Changed, or taken again, in the meantime.
    bool gone() =>
        !mounted ||
        shot.model != model ||
        shot.side != side0 ||
        (_pending != shot && !_shots.containsValue(shot));
    (FitResult, PhotoQuality) res;
    try {
      res = await compute(_fitAndAssess, args);
    } catch (e) {
      debugPrint('Lining up in the background failed: $e');
      res = _fitAndAssess(args);
    }
    if (gone()) return;
    final (fit, fitQuality) = res;
    final switchSide =
        fit.side != side0 && !fitQuality.doesNotLineUp && fit.diamondMatches;
    var chosen = fit;
    var quality = fitQuality;
    if (fit.side != side0 && !switchSide) {
      final fallbackArgs = (
        shot.image,
        shot.quad,
        shot.reading,
        [(side0, model.quarter, model.state)],
        locked,
        idSure,
        _scheme,
      );
      try {
        (chosen, quality) = await compute(_fitAndAssess, fallbackArgs);
      } catch (e) {
        debugPrint('Lining up in the background failed: $e');
        (chosen, quality) = _fitAndAssess(fallbackArgs);
      }
      if (gone()) return;
    }
    ScanScreen.debugLastMatch = chosen.score;
    final g = switchSide ? guesses[fit.index] : model;
    setState(() {
      if (switchSide) {
        // Show the best-aligned candidate for preview, without forging
        // certainty: idSure stays false so the user is still asked.
        shot.side = fit.side;
      }
      shot.model = _ReviewModel(
        chosen.state,
        g.quarter,
        chosen.pose,
        g.unsure,
        fitted: true,
        match: chosen.score,
        verdict: quality.verdict,
      );
    });
  }

  /// Lets the user pick what really sits at [slot].
  Future<void> _fixPiece(_Shot shot, Vec3 slot) async {
    final model = _modelFor(shot);
    final g = displayRotation(shot.side, model.quarter);
    final options = PuzzleAssignment.candidatesFor(slot);
    final cam = MorphixCamera(
      defaultYaw: model.pose.yaw,
      defaultPitch: model.pose.pitch,
      distance: model.pose.cameraDistance,
    )..roll(-model.pose.roll);
    final currentIdx = PuzzleAssignment.fromState(
      model.state,
    ).optionAt(slot).index;
    final picked = await showModalBottomSheet<SlotOption>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Which piece is this?',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'Tap the one that looks like your photo.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.5,
                ),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final o in options)
                        InkWell(
                          key: Key('scan-fix-option-${o.index}'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => Navigator.pop(ctx, o),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                width: 2,
                                color: o.index == currentIdx
                                    ? Theme.of(ctx).colorScheme.primary
                                    : Colors.transparent,
                              ),
                            ),
                            child: PieceIcon(
                              pieceId: o.pieceId,
                              rot: g * o.rot,
                              camera: cam,
                              size: 64,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    cam.dispose();
    if (picked == null || !mounted) return;
    setState(() {
      _pointOut = false;
      shot.fixes[slot] = picked;
      shot.model = null;
    });
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_showIntro) {
      return PopScope(
        canPop: !ScanOnboarding.seen,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _closeHelp();
        },
        child: Scaffold(
          body: ScanOnboarding(
            onDone: _closeHelp,
          ),
        ),
      );
    }
    final theme = Theme.of(context);
    final done = _shots.length;
    final step = (done + 1).clamp(1, 6);
    return PopScope(
      canPop: _phase == _Phase.live && _shots.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_phase == _Phase.review && _adjusting) {
          setState(() => _adjusting = false);
        } else if (_phase == _Phase.review) {
          _retake();
        } else if (_shots.isNotEmpty) {
          _confirmDiscard();
        }
      },
      child: Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            _phase == _Phase.review ? 'Check photo' : 'Photo $step/6',
          ),
        ),
        actions: [
          if (_phase == _Phase.live && _status == _CamStatus.ready) ...[
            IconButton(
              tooltip: _torch ? 'Turn torch off' : 'Turn torch on',
              onPressed: _toggleTorch,
              icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
            ),
          ],
          IconButton(
            key: ScanScreen.helpKey,
            tooltip: 'How scanning works',
            onPressed: _openHelp,
            icon: const Icon(Icons.help_outline),
          ),
          PopupMenuButton<String>(
            key: ScanScreen.menuKey,
            onSelected: (v) {
              if (v == 'auto') setState(() => _autoCapture = !_autoCapture);
              if (v == 'layout') _changeLayout();
              if (v == 'manual') _finish(allUnknown: true);
              if (v == 'finish') _confirmFinish();
              if (v == 'guide') _openGuide();
            },
            itemBuilder: (_) => [
              if (_phase == _Phase.live && _status == _CamStatus.ready)
                CheckedPopupMenuItem(
                  value: 'auto',
                  checked: _autoCapture,
                  child: const Text('Take photos by itself'),
                ),
              PopupMenuItem(
                key: ScanScreen.layoutMenuKey,
                value: 'layout',
                child: Text('Colour layout: ${_scheme.id} (change)'),
              ),
              if (done > 0)
                PopupMenuItem(
                  value: 'finish',
                  child: Text('Finish now ($done of 6 photos)'),
                ),
              const PopupMenuItem(
                key: ScanScreen.skipToManualKey,
                value: 'manual',
                child: Text('Set up pieces in 3D instead'),
              ),
              const PopupMenuItem(
                value: 'guide',
                child: Text('How to solve it'),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ValueListenableBuilder(
          valueListenable: currentScheme,
          builder: (context, _, _) => Column(
            children: [
              _bannerBar(theme),
              if (_phase == _Phase.live) _diamondChips(theme),
              if (_phase == _Phase.live) ...[
                _guideCard(theme),
                Expanded(child: _cameraArea(theme)),
                _liveControls(theme, done),
              ] else ...[
                Expanded(child: _reviewArea(theme)),
                _reviewControls(theme),
              ],
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _bannerBar(ThemeData theme) {
    final msg = _banner;
    if (msg == null) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: theme.colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        msg,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSecondaryContainer,
        ),
      ),
    );
  }

  Widget _diamondChips(ThemeData theme) {
    return SizedBox(
      height: 48,
      child: SideScroll(
        controller: _chipScroll,
        child: ListView(
          controller: _chipScroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          children: [
            for (final s in kScanOrder)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  selected: s == _current,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  avatar: _shots.containsKey(s)
                      ? Icon(
                          Icons.check_circle,
                          size: 18,
                          color: theme.colorScheme.primary,
                        )
                      : _skipped.contains(s)
                      ? const Icon(Icons.redo, size: 18)
                      : _DiamondDot(side: s),
                  label: Text(
                    diamondName(s, _scheme),
                    semanticsLabel: diamondName(s, _scheme) +
                        (_shots.containsKey(s)
                            ? ', saved'
                            : _skipped.contains(s)
                            ? ', skipped'
                            : ''),
                  ),
                  onSelected: (_) => _selectSide(s),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _guideCard(ThemeData theme) {
    final scheme = theme.colorScheme;
    final pair = centerPhysical(_current, _scheme);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ColoredBox(
              color: scheme.surfaceContainerHighest,
              child: SizedBox.square(
                dimension: 104,
                child: HoldPicture(
                  left: physicalColour(pair[0]),
                  right: physicalColour(pair[1]),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  findInstruction(_lastSaved, _current, _scheme),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${holdInstruction(_current, _scheme)}. '
                  'Other pieces can be any colour.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cameraArea(ThemeData theme) {
    final c = _controller;
    if (!(_status == _CamStatus.ready && c != null && c.value.isInitialized)) {
      return _cameraPlaceholder(theme);
    }
    final pair = centerPhysical(_current, _scheme);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: CameraPreview(
            c,
            child: LayoutBuilder(
              builder: (context, box) {
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => _focusAt(d.localPosition, box.biggest),
                  child: CustomPaint(
                    size: box.biggest,
                    painter: LiveGuidePainter(
                      good: _target == TargetMatch.good,
                      progress: _autoCapture ? _progress : 0,
                      left: physicalColour(pair[0]),
                      right: physicalColour(pair[1]),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _liveControls(ThemeData theme, int done) {
    final scheme = theme.colorScheme;
    final cameraReady = _status == _CamStatus.ready;
    final showPlaceholderImport = _status == _CamStatus.denied ||
        _status == _CamStatus.permanentlyDenied ||
        _status == _CamStatus.unavailable;
    final status = _reading
        ? 'Reading…'
        : !cameraReady
        ? null
        : _target == TargetMatch.good
        ? (_autoCapture ? 'Got it, keep it there…' : 'Matched: tap the button')
        : _target == TargetMatch.turned
        ? 'Turn it: ${holdInstruction(_current, _scheme)}'
        : _live == null
        ? 'Looking for the puzzle…'
        : _tooFar(_live!)
        ? 'Bring the puzzle closer'
        : _tooClose(_live!)
        ? 'Too close: move the puzzle back a little'
        : 'Put the ${diamondName(_current, _scheme)} diamond '
              'in the outline';
    final canShoot = (cameraReady || kIsWeb) && !_capturing;
    return Material(
      color: scheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status != null) ...[
              Text(
                status,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: _target == TargetMatch.good && !_reading
                      ? const Color(0xFF39FF88)
                      : scheme.onSurface,
                ),
              ),
              const SizedBox(height: 6),
            ],
            Row(
              children: [
                Expanded(
                  child: showPlaceholderImport
                      ? const SizedBox.shrink()
                      : TextButton.icon(
                          key: ScanScreen.importKey,
                          onPressed: _capturing ? null : _importPhoto,
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Import'),
                        ),
                ),
                // The web has no live camera: its button is the one above.
                if (!kIsWeb || !showPlaceholderImport)
                SizedBox.square(
                  dimension: 76,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      ExcludeSemantics(
                        child: SizedBox.square(
                          dimension: 76,
                          child: CircularProgressIndicator(
                            value: _autoCapture ? _progress : 0,
                            strokeWidth: 4,
                            color: const Color(0xFF39FF88),
                            backgroundColor: scheme.outlineVariant,
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        enabled: canShoot,
                        label: 'Take photo',
                        excludeSemantics: true,
                        child: Material(
                          shape: const CircleBorder(),
                          color: canShoot ? Colors.white : scheme.outline,
                          child: InkWell(
                            key: ScanScreen.shutterKey,
                            customBorder: const CircleBorder(),
                            onTap: !canShoot
                                ? null
                                : kIsWeb
                                ? () => _importPhoto(source: ImageSource.camera)
                                : _capture,
                            child: SizedBox.square(
                              dimension: 60,
                              child: _capturing || _reading
                                  ? const Padding(
                                      padding: EdgeInsets.all(18),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 3,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.camera_alt,
                                      color: Colors.black87,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    key: ScanScreen.skipKey,
                    onPressed: _reading || _capturing ? null : _skip,
                    icon: const Icon(Icons.redo),
                    label: const Text('Skip'),
                  ),
                ),
              ],
            ),
            if (done > 0)
              TextButton(
                key: ScanScreen.finishKey,
                onPressed: () => _confirmFinish(),
                child: Text('Finish now ($done of 6 photos)'),
              ),
          ],
        ),
      ),
    );
  }

  /// The photo was read and only has to be compared with the result.
  bool _comparing(_Shot shot, _ReviewModel model) =>
      !_reading &&
      !_adjusting &&
      model.fitted &&
      (!model.looksOff || shot.useAnyway) &&
      (model.isSure || shot.confirmed);

  /// One question, two big pictures: does what the app saw match the photo?
  Widget _compareArea(ThemeData theme, _Shot shot, _ReviewModel model) {
    final scheme = theme.colorScheme;
    final fixed = shot.fixes.isNotEmpty;
    final far = _widthFraction(shot.quad, shot.image.width) < kMinPuzzleWidth;
    final help = _pointOut
        ? 'Tap it in the picture on the right, then pick the right one.'
        : fixed
        ? 'Changed. Is everything the same now?'
        : model.unsure.isNotEmpty
        ? 'Look closely at the glowing pieces. The app is not sure about them.'
        : far
        ? 'The puzzle is small in this photo, so look closely. If pieces are '
              'wrong, retake it from closer.'
        : 'Look at the colour of every piece. One wrong piece and the steps '
              'will not solve your puzzle.';
    return LayoutBuilder(
      key: ScanScreen.seamsKey,
      builder: (context, c) {
        final size = ((c.maxWidth - 44) / 2)
            .clamp(100.0, (c.maxHeight * 0.6).clamp(100.0, 300.0))
            .toDouble();
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (c.maxHeight - 32).clamp(0, double.infinity),
              minWidth: c.maxWidth - 32,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _identityLine(theme, shot, model),
                const SizedBox(height: 8),
                Text(
                  _pointOut ? 'Tap the wrong piece' : 'Do these look the same?',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 16),
                ReadComparison(
                  image: shot.uiImage,
                  pose: model.pose,
                  state: model.state,
                  side: shot.side,
                  quarter: model.quarter,
                  unsure: model.unsure,
                  size: size,
                  pointOut: _pointOut,
                  onTapSlot: (slot) => _fixPiece(shot, slot),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _pointOut
                        ? scheme.primaryContainer
                        : scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    help,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: _pointOut ? FontWeight.w700 : null,
                      color: _pointOut
                          ? scheme.onPrimaryContainer
                          : scheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _compareControls(ThemeData theme, _Shot shot) {
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: ScanScreen.differentKey,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: () => setState(() => _pointOut = true),
                    icon: const Icon(Icons.close),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('No, fix it', maxLines: 1),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    key: ScanScreen.useKey,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _useShot,
                    icon: const Icon(Icons.check),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Yes, same', maxLines: 1),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    key: ScanScreen.adjustKey,
                    onPressed: () => setState(() => _adjusting = true),
                    icon: const Icon(Icons.crop_free, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Adjust corners', maxLines: 1),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _retake,
                    icon: const Icon(Icons.replay, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Retake', maxLines: 1),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _reviewArea(ThemeData theme) {
    final shot = _pending;
    if (shot == null) return const Center(child: CircularProgressIndicator());
    final model = _modelFor(shot);
    if (_comparing(shot, model)) return _compareArea(theme, shot, model);
    return Stack(
      children: [
        Positioned.fill(
          child: _adjusting
              ? QuadEditor(
                  image: shot.uiImage,
                  quad: shot.quad,
                  padding: 28,
                  onChanged: (_) {},
                  onChangeEnd: _onQuadEdited,
                )
              : SeamPhoto(
                  key: model.fitted ? ScanScreen.seamsKey : null,
                  // Never exact on real photos; the comparison below shows the read.
                  showSeams: false,
                  image: shot.uiImage,
                  state: model.state,
                  side: shot.side,
                  quarter: model.quarter,
                  pose: model.pose,
                ),
        ),
        if (_reading || !model.fitted)
          const Positioned.fill(
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0x99000000),
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox.square(
                    dimension: 32,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _identityLine(ThemeData theme, _Shot shot, _ReviewModel model) {
    final name = diamondName(shot.side, _scheme);
    if (model.fitted && model.looksOff && !shot.useAnyway) {
      return Text(
        "This photo is hard to read.",
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: theme.colorScheme.error,
        ),
      );
    }
    if (!shot.picking && ((model.fitted && model.isSure) || shot.confirmed)) {
      final old = _shots[shot.side];
      return Row(
        children: [
          Expanded(
            child: Text(
              old != null && old != shot
                  ? 'You already have a photo of the $name diamond. This one '
                        'will replace it.'
                  : shot.confirmed
                  ? 'You picked the $name diamond.'
                  : shot.side != _current
                  ? 'This is the $name diamond, so it is saved there.'
                  : 'Found the $name diamond.',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          TextButton(
            key: const Key('scan-change-diamond'),
            onPressed: () => setState(() => shot.picking = true),
            child: const Text('Change'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Which diamond points at you?',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final s in kScanOrder)
              ChoiceChip(
                key: Key('scan-which-${s.name}'),
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
                selected: (shot.confirmed || shot.picking) && s == shot.side,
                avatar: _DiamondDot(side: s),
                label: Text(diamondName(s, _scheme)),
                onSelected: (_) => setState(() {
                  if (shot.side != s) shot.fixes.clear();
                  shot.side = s;
                  shot.confirmed = true;
                  shot.picking = false;
                  shot.model = null;
                }),
              ),
          ],
        ),
      ],
    );
  }

  Widget _reviewControls(ThemeData theme) {
    final scheme = theme.colorScheme;
    final shot = _pending;
    if (shot == null) return const SizedBox.shrink();
    final model = _modelFor(shot);
    if (_comparing(shot, model)) return _compareControls(theme, shot);
    final far = _widthFraction(shot.quad, shot.image.width) < kMinPuzzleWidth;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final isChecking = _reading || !model.fitted;
    final isOff = model.fitted && model.looksOff && !shot.useAnyway;
    final canUse =
        !isChecking &&
        !isOff &&
        (model.isSure || shot.confirmed);
    return Material(
      color: scheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isChecking)
              Padding(
                key: ScanScreen.checkingKey,
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'Checking the photo…',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              _identityLine(theme, shot, model),
              if (far && !isOff)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'The puzzle is small in this photo, so some pieces may be wrong. '
                    'Move closer and retake it if they are.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              if (isOff)
                Padding(
                  key: ScanScreen.notDiamondKey,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Point one diamond straight at the camera and keep the '
                    'whole puzzle in the picture. You can also use this photo '
                    'and fix wrong pieces by tapping them.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                )
              else if (!_adjusting) ...[
                ReadComparison(
                  image: shot.uiImage,
                  pose: model.pose,
                  state: model.state,
                  side: shot.side,
                  quarter: model.quarter,
                  unsure: model.unsure,
                  size: 140,
                  onTapSlot: (slot) => _fixPiece(shot, slot),
                ),
                const SizedBox(height: 8),
                Text(
                  (!model.isSure && !shot.confirmed)
                      ? 'Pick the diamond pointing at you above to continue.'
                      : model.unsure.isEmpty
                      ? 'Do the two pictures match? Tap a piece on the right to '
                            'fix it.'
                      : 'Glowing pieces are unsure. Tap a piece on the right to '
                            'fix it.',
                  textAlign: TextAlign.center,
                  style: small,
                ),
              ],
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                if (!_adjusting) ...[
                  IconButton.outlined(
                    key: ScanScreen.adjustKey,
                    tooltip: 'Adjust corners',
                    onPressed: isChecking
                        ? null
                        : () => setState(() => _adjusting = true),
                    icon: const Icon(Icons.crop_free),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: isOff
                      ? FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _retake,
                          icon: const Icon(Icons.replay),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Retake', maxLines: 1),
                          ),
                        )
                      : OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _retake,
                          icon: const Icon(Icons.replay),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Retake', maxLines: 1),
                          ),
                        ),
                ),
                if (isOff) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      key: ScanScreen.useAnywayKey,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: () => setState(() => shot.useAnyway = true),
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Use anyway', maxLines: 1),
                      ),
                    ),
                  ),
                ],
                if (!isOff) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      key: _adjusting ? ScanScreen.adjustKey : ScanScreen.useKey,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: _adjusting
                          ? () => setState(() => _adjusting = false)
                          : canUse
                          ? _useShot
                          : null,
                      icon: const Icon(Icons.check),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(_adjusting ? 'Done' : 'Use photo', maxLines: 1),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (_adjusting)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      'Drag the 4 rings to the outer corners of the puzzle.',
                      style: small,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _resetQuad,
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Find them for me'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _cameraPlaceholder(ThemeData theme) {
    final scheme = theme.colorScheme;
    IconData icon;
    String title, body;
    List<Widget> actions = [];
    switch (_status) {
      case _CamStatus.checking:
      case _CamStatus.starting:
        return const Center(child: CircularProgressIndicator());
      case _CamStatus.denied:
        icon = Icons.no_photography_outlined;
        title = 'The app needs your camera';
        body =
            'Allow the camera to scan your puzzle, or import a photo or set '
            'the pieces up by hand.';
        actions = [
          FilledButton(
            onPressed: () => _initCamera(fromUser: true),
            child: const Text('Try again'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              await openAppSettings();
            },
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open settings'),
          ),
        ];
      case _CamStatus.permanentlyDenied:
        icon = Icons.settings_outlined;
        title = 'Camera access is blocked';
        body =
            'Turn on the camera permission in your phone\'s settings, then come '
            'back. You can also import a photo or set the pieces up by hand.';
        actions = [
          FilledButton.icon(
            onPressed: () async {
              await openAppSettings();
            },
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open settings'),
          ),
          OutlinedButton(
            onPressed: () => _initCamera(fromUser: true),
            child: const Text('Try again'),
          ),
        ];
      case _CamStatus.unavailable when kIsWeb:
        icon = Icons.photo_camera_outlined;
        title = 'Take a photo of this side';
        body =
            'Hold the puzzle so the diamond matches the one above, fill most '
            'of the picture and use good light.';
        actions = [
          FilledButton.icon(
            onPressed: () => _importPhoto(source: ImageSource.camera),
            icon: const Icon(Icons.photo_camera),
            label: const Text('Take photo'),
          ),
        ];
      case _CamStatus.unavailable:
      case _CamStatus.ready:
        icon = Icons.videocam_off_outlined;
        title = 'The camera didn\'t start';
        body =
            '${_cameraError ?? 'No usable camera was found.'}\n'
            'You can still enter the colours by hand.';
        actions = [
          OutlinedButton(
            onPressed: () {
              _disposeCamera();
              _initCamera();
            },
            child: const Text('Retry'),
          ),
        ];
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              body,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                ...actions,
                FilledButton.tonalIcon(
                  key: ScanScreen.importKey,
                  onPressed: _importPhoto,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Import photo'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _finish(allUnknown: true),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Set up pieces in 3D'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Small two-colour icon of a diamond piece.
class _DiamondDot extends StatelessWidget {
  final Side side;
  static const double size = 18;
  const _DiamondDot({required this.side});

  @override
  Widget build(BuildContext context) {
    final cols = centerPhysical(side, currentScheme.value);
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: DiamondPainter(
          physicalColour(cols[0]),
          physicalColour(cols[1]),
        ),
      ),
    );
  }
}
