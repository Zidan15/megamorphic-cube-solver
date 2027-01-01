/// Free (trackball) orbit camera of the 3D puzzle view.
///
/// The orientation is a unit quaternion (object frame -> view frame), so any
/// view is reachable (underneath, around the tips) without gimbal lock.
/// Drags rotate about the screen axis perpendicular to the drag; a two-finger
/// twist rolls. A yaw/pitch API (used by the scanner and the solve tour) is
/// kept: yaw/pitch views are the roll-free orientations `Rx(pitch)·Ry(yaw)`.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../engine/geometry.dart';
import 'morphix_mesh.dart';

/// Unit quaternion (w, x, y, z).
@immutable
class _Q {
  final double w, x, y, z;
  const _Q(this.w, this.x, this.y, this.z);

  static const identity = _Q(1, 0, 0, 0);

  factory _Q.axisAngle(double ax, double ay, double az, double angle) {
    final s = math.sin(angle / 2);
    return _Q(math.cos(angle / 2), ax * s, ay * s, az * s);
  }

  /// Hamilton product: applying [o] first, then this.
  _Q operator *(_Q o) => _Q(
    w * o.w - x * o.x - y * o.y - z * o.z,
    w * o.x + x * o.w + y * o.z - z * o.y,
    w * o.y - x * o.z + y * o.w + z * o.x,
    w * o.z + x * o.y - y * o.x + z * o.w,
  );

  double dot(_Q o) => w * o.w + x * o.x + y * o.y + z * o.z;

  _Q get normalized {
    final l = math.sqrt(w * w + x * x + y * y + z * z);
    return _Q(w / l, x / l, y / l, z / l);
  }

  _Q get negated => _Q(-w, -x, -y, -z);

  /// Row-major rotation matrix.
  List<double> get matrix => [
    1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y), //
    2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x), //
    2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y), //
  ];

  factory _Q.fromMatrix(List<double> m) {
    final tr = m[0] + m[4] + m[8];
    if (tr > 0) {
      final s = math.sqrt(tr + 1) * 2;
      return _Q(
        s / 4,
        (m[7] - m[5]) / s,
        (m[2] - m[6]) / s,
        (m[3] - m[1]) / s,
      ).normalized;
    }
    if (m[0] > m[4] && m[0] > m[8]) {
      final s = math.sqrt(1 + m[0] - m[4] - m[8]) * 2;
      return _Q(
        (m[7] - m[5]) / s,
        s / 4,
        (m[1] + m[3]) / s,
        (m[2] + m[6]) / s,
      ).normalized;
    }
    if (m[4] > m[8]) {
      final s = math.sqrt(1 + m[4] - m[0] - m[8]) * 2;
      return _Q(
        (m[2] - m[6]) / s,
        (m[1] + m[3]) / s,
        s / 4,
        (m[5] + m[7]) / s,
      ).normalized;
    }
    final s = math.sqrt(1 + m[8] - m[0] - m[4]) * 2;
    return _Q(
      (m[3] - m[1]) / s,
      (m[2] + m[6]) / s,
      (m[5] + m[7]) / s,
      s / 4,
    ).normalized;
  }

  /// Roll-free view `Rx(pitch)·Ry(yaw)`.
  factory _Q.yawPitch(double yaw, double pitch) =>
      _Q.axisAngle(1, 0, 0, pitch) * _Q.axisAngle(0, 1, 0, yaw);

  static _Q slerp(_Q a, _Q b, double t) {
    var d = a.dot(b);
    if (d < 0) {
      b = b.negated;
      d = -d;
    }
    if (d > 0.9995) {
      return _Q(
        a.w + (b.w - a.w) * t,
        a.x + (b.x - a.x) * t,
        a.y + (b.y - a.y) * t,
        a.z + (b.z - a.z) * t,
      ).normalized;
    }
    final th = math.acos(d.clamp(-1.0, 1.0));
    final s = math.sin(th);
    final ka = math.sin((1 - t) * th) / s, kb = math.sin(t * th) / s;
    return _Q(
      a.w * ka + b.w * kb,
      a.x * ka + b.x * kb,
      a.y * ka + b.y * kb,
      a.z * ka + b.z * kb,
    );
  }
}

/// Orbit camera shared between a [MorphixView] and its host (e.g. for a
/// "Reset view" button).
class MorphixCamera extends ChangeNotifier {
  MorphixCamera({
    this.defaultYaw = -0.7,
    this.defaultPitch = 0.55,
    this.defaultRoll = 0,
    this.distance = 14.0,
  }) : _q = _home(defaultYaw, defaultPitch, defaultRoll);

  static _Q _home(double yaw, double pitch, double roll) =>
      _Q.axisAngle(0, 0, 1, roll) * _Q.yawPitch(yaw, pitch);

  /// Default view: Front toward the viewer, Up on top, slightly from above
  /// and to the right so U, F and R are visible. [reset] goes back to it.
  double defaultYaw, defaultPitch;

  /// Roll of the default view (positive = counter-clockwise on screen).
  final double defaultRoll;

  /// Camera distance in cube units (smaller = stronger perspective). The
  /// scanner sets it from the fitted photo pose so the preview matches.
  final double distance;

  /// Pitch limit of the yaw/pitch API ([rotateBy]); trackball rotation and
  /// [lookAt] are unrestricted.
  static const double maxPitch = 1.45;

  _Q _q;
  double _zoom = 1.0;

  /// Object -> view rotation, row-major 3x3 (view: x right, y up, z toward
  /// the viewer).
  List<double> get viewMatrix => _q.matrix;

  /// Yaw of the view direction (rotation about the object's vertical axis).
  double get yaw {
    final d = viewDirection;
    if (d.x.abs() + d.z.abs() < 1e-9) {
      // Straight up/down: take the yaw from the screen's right vector.
      final m = viewMatrix;
      return math.atan2(m[2], m[0]);
    }
    return math.atan2(-d.x, d.z);
  }

  /// Elevation of the view direction (-pi/2 .. pi/2).
  double get pitch => math.asin(viewDirection.y.clamp(-1.0, 1.0));
  double get zoom => _zoom;

  Ticker? _ticker;
  _Q _from = _Q.identity, _to = _Q.identity;
  double _fromZoom = 1, _toZoom = 1;
  static const Duration _lookDuration = Duration(milliseconds: 450);
  Duration _lookDur = _lookDuration;

  /// Progress (0..1) of the running animation and when it was last updated.
  double _lookT = 0;
  Duration _lookAt = Duration.zero;
  Completer<bool>? _lookDone;

  /// Whether a [lookAt] / [animateTo] animation is running.
  bool get isAnimating => _ticker?.isActive ?? false;

  /// Changes yaw/pitch (pitch clamped to [maxPitch]); the result is a
  /// roll-free view. Prefer [rotateScreen] for direct manipulation.
  void rotateBy(double dYaw, double dPitch) {
    _stopLook();
    final y = yaw + dYaw;
    final p = (pitch + dPitch).clamp(-maxPitch, maxPitch);
    _q = _Q.yawPitch(y, p);
    notifyListeners();
  }

  /// Trackball rotation by a screen drag of ([dx], [dy]) logical pixels
  /// (y down) at [radPerPx]: the puzzle turns about the screen axis
  /// perpendicular to the drag, following the finger.
  void rotateScreen(double dx, double dy, {double radPerPx = 0.01}) {
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1e-9) return;
    _stopLook();
    // Dragging right turns the front toward +x (about view +y); dragging
    // down (screen +y) turns it toward -y (about view +x).
    final r = _Q.axisAngle(dy / len, dx / len, 0, len * radPerPx);
    _q = (r * _q).normalized;
    notifyListeners();
  }

  /// Rolls the view by [angle] radians about the line of sight
  /// (positive = counter-clockwise on screen).
  void roll(double angle) {
    if (angle == 0) return;
    _stopLook();
    _q = (_Q.axisAngle(0, 0, 1, angle) * _q).normalized;
    notifyListeners();
  }

  set zoom(double z) {
    _toZoom = _fromZoom = _zoom = z.clamp(0.6, 2.2);
    notifyListeners();
  }

  void reset() {
    _stopLook();
    _q = _home(defaultYaw, defaultPitch, defaultRoll);
    _zoom = 1.0;
    notifyListeners();
  }

  /// Unit vector (object frame) from the puzzle centre toward the viewer.
  Vec3d get viewDirection {
    final m = viewMatrix;
    return Vec3d(m[6], m[7], m[8]);
  }

  /// Unit vector (object frame) pointing up on screen.
  Vec3d get upDirection {
    final m = viewMatrix;
    return Vec3d(m[3], m[4], m[5]);
  }

  /// Orientation that puts [direction] toward the viewer with [up] (or, by
  /// default, the object's +y axis, else the current screen-up) pointing up
  /// on screen.
  static _Q? _aim(Vec3d direction, Vec3d? up, Vec3d currentUp) {
    final d = direction.normalized;
    if (d.length == 0) return null;
    Vec3d? upOrtho(Vec3d u) {
      final o = u - d * u.dot(d);
      return o.length < 1e-6 ? null : o.normalized;
    }

    final u =
        (up == null ? null : upOrtho(up)) ??
        upOrtho(const Vec3d(0, 1, 0)) ??
        upOrtho(currentUp) ??
        upOrtho(const Vec3d(0, 0, -1))!;
    final r = u.cross(d); // screen right = up x back
    return _Q.fromMatrix([r.x, r.y, r.z, u.x, u.y, u.z, d.x, d.y, d.z]);
  }

  /// Orients the camera so that [direction] (object frame, e.g. a slot
  /// position or a face normal) points at the viewer, with [up] (object
  /// frame, optional) pointing up on screen. Animated by default.
  void lookAt(Vec3 direction, {Vec3? up, bool animate = true}) {
    final q = _aim(
      Vec3d.fromInt(direction),
      up == null ? null : Vec3d.fromInt(up),
      upDirection,
    );
    if (q == null) return;
    _goTo(q, animate ? _lookDuration : Duration.zero);
  }

  /// Smoothly orbits to the given roll-free [yaw]/[pitch] view over
  /// [duration] (shortest rotation). Completes with true when the target is
  /// reached, or false if interrupted (user drag, [reset], another
  /// animation). [zoom] changes along the way when given.
  Future<bool> animateTo({
    required double yaw,
    required double pitch,
    double? zoom,
    Duration duration = const Duration(milliseconds: 500),
  }) => _goTo(_Q.yawPitch(yaw, pitch.clamp(-maxPitch, maxPitch)), duration,
      zoom: zoom);

  /// Rotation angle (radians) between the current orientation and the
  /// roll-free [yaw]/[pitch] view.
  double distanceTo(double yaw, double pitch) {
    final d = _q.dot(_Q.yawPitch(yaw, pitch)).abs().clamp(0.0, 1.0);
    return 2 * math.acos(d);
  }

  Future<bool> _goTo(_Q q, Duration duration, {double? zoom}) {
    _stopLook();
    _fromZoom = _zoom;
    _toZoom = zoom ?? _zoom;
    if (duration <= Duration.zero) {
      _q = q;
      _zoom = _toZoom;
      notifyListeners();
      return Future.value(true);
    }
    _from = _q;
    _to = q;
    _lookDur = duration;
    _lookT = 0;
    _lookAt = Duration.zero;
    final done = _lookDone = Completer<bool>();
    (_ticker ??= Ticker(
      _onLookTick,
      debugLabel: 'MorphixCamera.lookAt',
    )).start();
    return done.future;
  }

  /// Stops a running [lookAt] / [animateTo] where it is.
  void stop() => _stopLook();

  void _completeLook(bool reached) {
    final c = _lookDone;
    _lookDone = null;
    if (c != null && !c.isCompleted) c.complete(reached);
  }

  /// Makes the rest of a running [animateTo] [factor] times as long.
  void stretch(double factor) {
    if (isAnimating) _lookDur *= factor;
  }

  /// Steady movement with a soft start and end. (Curves.easeInOut is almost
  /// twice as fast in the middle, which looks rushed.)
  static double _steady(double t) {
    const ramp = 0.2;
    const peak = 1 / (1 - ramp);
    if (t < ramp) return peak * t * t / (2 * ramp);
    if (t > 1 - ramp) return 1 - peak * (1 - t) * (1 - t) / (2 * ramp);
    return peak * (t - ramp / 2);
  }

  void _onLookTick(Duration elapsed) {
    _lookT += (elapsed - _lookAt).inMicroseconds / _lookDur.inMicroseconds;
    _lookAt = elapsed;
    final t = _lookT.clamp(0.0, 1.0);
    _q = _Q.slerp(_from, _to, _steady(t));
    if (_fromZoom != _toZoom) {
      _zoom = _fromZoom + (_toZoom - _fromZoom) * _steady(t);
    }
    if (t >= 1) _ticker!.stop();
    notifyListeners();
    if (t >= 1) _completeLook(true);
  }

  void _stopLook() {
    if (_ticker?.isActive ?? false) _ticker!.stop();
    _completeLook(false);
  }

  @override
  void dispose() {
    _completeLook(false);
    _ticker?.dispose();
    _ticker = null;
    super.dispose();
  }
}
