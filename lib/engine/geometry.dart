/// Shared integer geometry for the Megamorphic Cube (Mastermorphix).
///
/// The Mastermorphix is a 3x3x3 mechanism cut into a tetrahedral shape.
/// Cube coordinates: x = Right(+)/Left(-), y = Up(+)/Down(-), z = Front(+)/Back(-).
/// Every cubie sits at an integer position in {-1,0,1}^3.
///
/// Tetrahedron: its 4 "tips" are the cube corners with x*y*z = +1, and each of
/// its 4 triangular faces is perpendicular to one of the other 4 corner
/// directions (x*y*z = -1). Those 4 directions are the [faceNormals]; each one
/// is one puzzle colour.
library;

class Vec3 {
  final int x, y, z;
  const Vec3(this.x, this.y, this.z);

  Vec3 operator +(Vec3 o) => Vec3(x + o.x, y + o.y, z + o.z);
  Vec3 operator -(Vec3 o) => Vec3(x - o.x, y - o.y, z - o.z);
  Vec3 operator -() => Vec3(-x, -y, -z);
  Vec3 scale(int k) => Vec3(x * k, y * k, z * k);
  int dot(Vec3 o) => x * o.x + y * o.y + z * o.z;

  /// Number of non-zero coordinates (3 = corner, 2 = edge, 1 = center).
  int get nonZero => (x != 0 ? 1 : 0) + (y != 0 ? 1 : 0) + (z != 0 ? 1 : 0);

  @override
  bool operator ==(Object other) =>
      other is Vec3 && other.x == x && other.y == y && other.z == z;
  @override
  int get hashCode => (x + 3) * 49 + (y + 3) * 7 + (z + 3);
  @override
  String toString() => '($x,$y,$z)';
}

/// Integer 3x3 rotation matrix (one of the 24 cube rotations), row-major.
class Mat3 {
  final List<int> m; // length 9
  const Mat3(this.m);

  static const identity = Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1]);

  Vec3 apply(Vec3 v) => Vec3(
        m[0] * v.x + m[1] * v.y + m[2] * v.z,
        m[3] * v.x + m[4] * v.y + m[5] * v.z,
        m[6] * v.x + m[7] * v.y + m[8] * v.z,
      );

  /// Applies to a double-valued point (x,y,z).
  List<double> applyD(double x, double y, double z) => [
        m[0] * x + m[1] * y + m[2] * z,
        m[3] * x + m[4] * y + m[5] * z,
        m[6] * x + m[7] * y + m[8] * z,
      ];

  Mat3 operator *(Mat3 o) {
    final r = List<int>.filled(9, 0);
    for (var i = 0; i < 3; i++) {
      for (var j = 0; j < 3; j++) {
        var s = 0;
        for (var k = 0; k < 3; k++) {
          s += m[i * 3 + k] * o.m[k * 3 + j];
        }
        r[i * 3 + j] = s;
      }
    }
    return Mat3(r);
  }

  Mat3 get transpose =>
      Mat3([m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]);

  /// Rotation by +90 degrees (counter-clockwise, right-hand rule) about the
  /// given axis-aligned unit vector.
  static Mat3 quarterAbout(Vec3 a) {
    // R = cos*I + sin*[a]x + (1-cos)*a a^T with cos=0, sin=1
    return Mat3([
      a.x * a.x, a.x * a.y - a.z, a.x * a.z + a.y, //
      a.y * a.x + a.z, a.y * a.y, a.y * a.z - a.x, //
      a.z * a.x - a.y, a.z * a.y + a.x, a.z * a.z, //
    ]);
  }

  @override
  bool operator ==(Object other) {
    if (other is! Mat3) return false;
    for (var i = 0; i < 9; i++) {
      if (m[i] != other.m[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(m);
}

/// The 6 sides of the cube mechanism, in Kociemba order.
enum Side { U, R, F, D, L, B }

extension SideGeometry on Side {
  /// Outward normal.
  Vec3 get normal => const [
        Vec3(0, 1, 0), // U
        Vec3(1, 0, 0), // R
        Vec3(0, 0, 1), // F
        Vec3(0, -1, 0), // D
        Vec3(-1, 0, 0), // L
        Vec3(0, 0, -1), // B
      ][index];

  /// 3D direction of "up" (decreasing row) when looking at this side in the
  /// standard unfolded net.
  Vec3 get netUp => const [
        Vec3(0, 0, -1), // U: back edge at top
        Vec3(0, 1, 0), // R
        Vec3(0, 1, 0), // F
        Vec3(0, 0, 1), // D: front edge at top
        Vec3(0, 1, 0), // L
        Vec3(0, 1, 0), // B
      ][index];

  /// 3D direction of "right" (increasing column) in the net.
  Vec3 get netRight => const [
        Vec3(1, 0, 0), // U
        Vec3(0, 0, -1), // R
        Vec3(1, 0, 0), // F
        Vec3(1, 0, 0), // D
        Vec3(0, 0, 1), // L
        Vec3(-1, 0, 0), // B
      ][index];

  String get longName => const ['Top', 'Right', 'Front', 'Bottom', 'Left', 'Back'][index];

  /// Cubie position of [cell] (0..8, row-major in the net view).
  Vec3 cellPosition(int cell) {
    final r = cell ~/ 3, c = cell % 3;
    return normal + netUp.scale(1 - r) + netRight.scale(c - 1);
  }
}

/// The 4 tetrahedral face normals (unnormalised). Index = colour index.
const List<Vec3> faceNormals = [
  Vec3(-1, -1, -1), // 0 Yellow
  Vec3(-1, 1, 1), // 1 Red
  Vec3(1, -1, 1), // 2 Blue
  Vec3(1, 1, -1), // 3 Green
];

/// Tetrahedron tip corners (x*y*z = +1). Tip i is opposite face colour i.
const List<Vec3> tipCorners = [
  Vec3(1, 1, 1),
  Vec3(1, -1, -1),
  Vec3(-1, 1, -1),
  Vec3(-1, -1, 1),
];

/// Colour of the tetrahedron surface "above" a point given in a piece's HOME
/// frame (solved position): the face whose plane is closest/outermost.
int colorAtHomePoint(double x, double y, double z) {
  var best = 0;
  var bestV = double.negativeInfinity;
  for (var i = 0; i < 4; i++) {
    final n = faceNormals[i];
    final v = n.x * x + n.y * y + n.z * z;
    if (v > bestV) {
      bestV = v;
      best = i;
    }
  }
  return best;
}
