import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

enum ArrowDirection {
  up,
  down,
  left,
  right;

  Offset get unitVector {
    switch (this) {
      case ArrowDirection.up:
        return const Offset(0, -1);
      case ArrowDirection.down:
        return const Offset(0, 1);
      case ArrowDirection.left:
        return const Offset(-1, 0);
      case ArrowDirection.right:
        return const Offset(1, 0);
    }
  }

  double get angle {
    switch (this) {
      case ArrowDirection.right:
        return 0.0;
      case ArrowDirection.down:
        return math.pi / 2;
      case ArrowDirection.left:
        return math.pi;
      case ArrowDirection.up:
        return -math.pi / 2;
    }
  }
}

/// Which side of the arrow cube an arrow is attached to.
enum CubeFace { front, back, left, right, top, bottom }

/// A point of an arrow polyline, tied to the face it lies on.
class SurfacePoint {
  final CubeFace face;
  final Offset grid;

  const SurfacePoint(this.face, this.grid);
}

/// One straight run of an arrow on a single face.
class SurfaceSegment {
  final CubeFace face;
  final Offset a;
  final Offset b;

  const SurfaceSegment(this.face, this.a, this.b);
}

class CubeVec {
  final double x;
  final double y;
  final double z;

  const CubeVec(this.x, this.y, this.z);

  CubeVec operator +(CubeVec other) => CubeVec(x + other.x, y + other.y, z + other.z);
  CubeVec operator -(CubeVec other) => CubeVec(x - other.x, y - other.y, z - other.z);
  CubeVec operator *(double scale) => CubeVec(x * scale, y * scale, z * scale);

  double get length => math.sqrt(x * x + y * y + z * z);
}

/// Shared cube-face frames and edge seams.
///
/// Grid (0, 0) is each face's local origin. Increasing `u` follows [axisU]
/// and increasing `v` follows [axisV]. Neighboring faces meet when a grid
/// point sits on a shared edge; [mapAcross] returns that same point in the
/// other face's grid.
class CubeGeometry {
  static const double _s = 1;

  static ({CubeVec origin, CubeVec axisU, CubeVec axisV, CubeVec normal}) frame(
    CubeFace face,
  ) {
    switch (face) {
      case CubeFace.front:
        return (
          origin: const CubeVec(-_s, _s, _s),
          axisU: const CubeVec(2 * _s, 0, 0),
          axisV: const CubeVec(0, -2 * _s, 0),
          normal: const CubeVec(0, 0, 1),
        );
      case CubeFace.back:
        return (
          origin: const CubeVec(_s, _s, -_s),
          axisU: const CubeVec(-2 * _s, 0, 0),
          axisV: const CubeVec(0, -2 * _s, 0),
          normal: const CubeVec(0, 0, -1),
        );
      case CubeFace.left:
        return (
          origin: const CubeVec(-_s, _s, -_s),
          axisU: const CubeVec(0, 0, 2 * _s),
          axisV: const CubeVec(0, -2 * _s, 0),
          normal: const CubeVec(-1, 0, 0),
        );
      case CubeFace.right:
        return (
          origin: const CubeVec(_s, _s, _s),
          axisU: const CubeVec(0, 0, -2 * _s),
          axisV: const CubeVec(0, -2 * _s, 0),
          normal: const CubeVec(1, 0, 0),
        );
      case CubeFace.top:
        return (
          origin: const CubeVec(-_s, _s, -_s),
          axisU: const CubeVec(2 * _s, 0, 0),
          axisV: const CubeVec(0, 0, 2 * _s),
          normal: const CubeVec(0, 1, 0),
        );
      case CubeFace.bottom:
        return (
          origin: const CubeVec(-_s, -_s, _s),
          axisU: const CubeVec(2 * _s, 0, 0),
          axisV: const CubeVec(0, 0, -2 * _s),
          normal: const CubeVec(0, -1, 0),
        );
    }
  }

  static CubeVec worldOnFace(CubeFace face, Offset grid, double gridSize) {
    final f = frame(face);
    final u = grid.dx / gridSize;
    final v = grid.dy / gridSize;
    return f.origin + f.axisU * u + f.axisV * v;
  }

  /// Face reached by walking [dir] off the boundary of [face].
  static CubeFace? neighbor(CubeFace face, ArrowDirection dir) {
    switch (face) {
      case CubeFace.front:
        switch (dir) {
          case ArrowDirection.up:
            return CubeFace.top;
          case ArrowDirection.down:
            return CubeFace.bottom;
          case ArrowDirection.left:
            return CubeFace.left;
          case ArrowDirection.right:
            return CubeFace.right;
        }
      case CubeFace.back:
        switch (dir) {
          case ArrowDirection.up:
            return CubeFace.top;
          case ArrowDirection.down:
            return CubeFace.bottom;
          case ArrowDirection.left:
            return CubeFace.right;
          case ArrowDirection.right:
            return CubeFace.left;
        }
      case CubeFace.left:
        switch (dir) {
          case ArrowDirection.up:
            return CubeFace.top;
          case ArrowDirection.down:
            return CubeFace.bottom;
          case ArrowDirection.left:
            return CubeFace.back;
          case ArrowDirection.right:
            return CubeFace.front;
        }
      case CubeFace.right:
        switch (dir) {
          case ArrowDirection.up:
            return CubeFace.top;
          case ArrowDirection.down:
            return CubeFace.bottom;
          case ArrowDirection.left:
            return CubeFace.front;
          case ArrowDirection.right:
            return CubeFace.back;
        }
      case CubeFace.top:
        switch (dir) {
          case ArrowDirection.up:
            return CubeFace.back;
          case ArrowDirection.down:
            return CubeFace.front;
          case ArrowDirection.left:
            return CubeFace.left;
          case ArrowDirection.right:
            return CubeFace.right;
        }
      case CubeFace.bottom:
        switch (dir) {
          case ArrowDirection.up:
            return CubeFace.front;
          case ArrowDirection.down:
            return CubeFace.back;
          case ArrowDirection.left:
            return CubeFace.left;
          case ArrowDirection.right:
            return CubeFace.right;
        }
    }
  }

  /// Grid direction that walks from the shared edge into [dest].
  static Offset inwardDirection(CubeFace dest, CubeFace source) {
    switch (dest) {
      case CubeFace.front:
        switch (source) {
          case CubeFace.top:
            return const Offset(0, 1);
          case CubeFace.bottom:
            return const Offset(0, -1);
          case CubeFace.left:
            return const Offset(1, 0);
          case CubeFace.right:
            return const Offset(-1, 0);
          default:
            return Offset.zero;
        }
      case CubeFace.back:
        switch (source) {
          case CubeFace.top:
            return const Offset(0, 1);
          case CubeFace.bottom:
            return const Offset(0, -1);
          case CubeFace.left:
            return const Offset(-1, 0);
          case CubeFace.right:
            return const Offset(1, 0);
          default:
            return Offset.zero;
        }
      case CubeFace.left:
        switch (source) {
          case CubeFace.top:
            return const Offset(0, 1);
          case CubeFace.bottom:
            return const Offset(0, -1);
          case CubeFace.front:
            return const Offset(-1, 0);
          case CubeFace.back:
            return const Offset(1, 0);
          default:
            return Offset.zero;
        }
      case CubeFace.right:
        switch (source) {
          case CubeFace.top:
            return const Offset(0, 1);
          case CubeFace.bottom:
            return const Offset(0, -1);
          case CubeFace.front:
            return const Offset(1, 0);
          case CubeFace.back:
            return const Offset(-1, 0);
          default:
            return Offset.zero;
        }
      case CubeFace.top:
        switch (source) {
          case CubeFace.front:
            return const Offset(0, -1);
          case CubeFace.back:
            return const Offset(0, 1);
          case CubeFace.left:
            return const Offset(1, 0);
          case CubeFace.right:
            return const Offset(-1, 0);
          default:
            return Offset.zero;
        }
      case CubeFace.bottom:
        switch (source) {
          case CubeFace.front:
            return const Offset(0, 1);
          case CubeFace.back:
            return const Offset(0, -1);
          case CubeFace.left:
            return const Offset(1, 0);
          case CubeFace.right:
            return const Offset(-1, 0);
          default:
            return Offset.zero;
        }
    }
  }

  /// Maps a boundary point of [from] onto the shared edge of [to].
  ///
  /// Returns null when [p] is not on that edge.
  static Offset? mapAcross(
    CubeFace from,
    Offset p,
    CubeFace to,
    double gridSize, {
    double epsilon = 0.08,
  }) {
    bool near(double a, double b) => (a - b).abs() <= epsilon;
    final g = gridSize;

    switch (from) {
      case CubeFace.front:
        switch (to) {
          case CubeFace.top:
            if (!near(p.dy, 0)) return null;
            return Offset(p.dx, g);
          case CubeFace.bottom:
            if (!near(p.dy, g)) return null;
            return Offset(p.dx, 0);
          case CubeFace.left:
            if (!near(p.dx, 0)) return null;
            return Offset(g, p.dy);
          case CubeFace.right:
            if (!near(p.dx, g)) return null;
            return Offset(0, p.dy);
          default:
            return null;
        }
      case CubeFace.back:
        switch (to) {
          case CubeFace.top:
            if (!near(p.dy, 0)) return null;
            return Offset(g - p.dx, 0);
          case CubeFace.bottom:
            if (!near(p.dy, g)) return null;
            return Offset(g - p.dx, g);
          case CubeFace.left:
            if (!near(p.dx, g)) return null;
            return Offset(0, p.dy);
          case CubeFace.right:
            if (!near(p.dx, 0)) return null;
            return Offset(g, p.dy);
          default:
            return null;
        }
      case CubeFace.left:
        switch (to) {
          case CubeFace.front:
            if (!near(p.dx, g)) return null;
            return Offset(0, p.dy);
          case CubeFace.back:
            if (!near(p.dx, 0)) return null;
            return Offset(g, p.dy);
          case CubeFace.top:
            if (!near(p.dy, 0)) return null;
            return Offset(0, p.dx);
          case CubeFace.bottom:
            if (!near(p.dy, g)) return null;
            return Offset(0, g - p.dx);
          default:
            return null;
        }
      case CubeFace.right:
        switch (to) {
          case CubeFace.front:
            if (!near(p.dx, 0)) return null;
            return Offset(g, p.dy);
          case CubeFace.back:
            if (!near(p.dx, g)) return null;
            return Offset(0, p.dy);
          case CubeFace.top:
            if (!near(p.dy, 0)) return null;
            return Offset(g, g - p.dx);
          case CubeFace.bottom:
            if (!near(p.dy, g)) return null;
            return Offset(g, p.dx);
          default:
            return null;
        }
      case CubeFace.top:
        switch (to) {
          case CubeFace.front:
            if (!near(p.dy, g)) return null;
            return Offset(p.dx, 0);
          case CubeFace.back:
            if (!near(p.dy, 0)) return null;
            return Offset(g - p.dx, 0);
          case CubeFace.left:
            if (!near(p.dx, 0)) return null;
            return Offset(p.dy, 0);
          case CubeFace.right:
            if (!near(p.dx, g)) return null;
            return Offset(g - p.dy, 0);
          default:
            return null;
        }
      case CubeFace.bottom:
        switch (to) {
          case CubeFace.front:
            if (!near(p.dy, 0)) return null;
            return Offset(p.dx, g);
          case CubeFace.back:
            if (!near(p.dy, g)) return null;
            return Offset(g - p.dx, g);
          case CubeFace.left:
            if (!near(p.dx, 0)) return null;
            return Offset(g - p.dy, g);
          case CubeFace.right:
            if (!near(p.dx, g)) return null;
            return Offset(p.dy, g);
          default:
            return null;
        }
    }
  }
}

/// A path-based arrow defined by continuous waypoints (straight or with turns)
class CanvasArrow {
  final int id;

  /// Ordered waypoints in grid coordinates (e.g. (col, row))
  final List<Offset> points;

  /// Direction of the final segment (where arrowhead points)
  final ArrowDirection exitDirection;

  /// Cube face the arrowhead lies on. Null only on instances kept alive across
  /// a hot reload that added the field; [placedOn] treats that as the front.
  final CubeFace? face;

  /// Full surface polyline. When null, the arrow lies entirely on [face]
  /// and follows [points]. When set, the path may cross edges: the last
  /// point is the head on [face], and earlier points may lie on other faces.
  /// Consecutive points on different faces are the same 3D seam, once per face.
  final List<SurfacePoint>? surface;

  /// Color accent for the arrow
  final Color? color;

  /// Runtime state
  bool isExited;
  double exitDistance; // Distance traveled along the snake path in grid units
  bool isShaking;

  CanvasArrow({
    required this.id,
    required this.points,
    required this.exitDirection,
    this.face = CubeFace.front,
    this.surface,
    this.color,
    this.isExited = false,
    this.exitDistance = 0.0,
    this.isShaking = false,
  });

  Offset get tip => points.last;
  Offset get start => route.first.grid;

  /// Face the arrowhead is drawn and tested on.
  CubeFace get placedOn => face ?? CubeFace.front;

  /// True when the shaft crosses at least one cube edge.
  bool get crossesEdge {
    final path = route;
    for (var i = 1; i < path.length; i++) {
      if (path[i].face != path[i - 1].face) return true;
    }
    return false;
  }

  /// Surface polyline from tail to head. Single-face arrows use [points].
  List<SurfacePoint> get route {
    final extra = surface;
    if (extra != null && extra.length >= 2) return extra;
    final owner = placedOn;
    return [for (final point in points) SurfacePoint(owner, point)];
  }

  /// Straight runs on one face. Seam hops are not segments.
  List<SurfaceSegment> get surfaceSegments {
    final path = route;
    final out = <SurfaceSegment>[];
    for (var i = 0; i < path.length - 1; i++) {
      final a = path[i];
      final b = path[i + 1];
      if (a.face != b.face) continue;
      if ((a.grid - b.grid).distance < 0.001) continue;
      out.add(SurfaceSegment(a.face, a.grid, b.grid));
    }
    return out;
  }

  /// Total length of the arrow along its path in grid units.
  /// A seam between two faces adds no length; it is the same point in space.
  double get totalLength {
    final path = route;
    var len = 0.0;
    for (var i = 0; i < path.length - 1; i++) {
      final a = path[i];
      final b = path[i + 1];
      if (a.face != b.face) continue;
      len += (b.grid - a.grid).distance;
    }
    return len;
  }

  /// Surface path after the tail has advanced [d] grid units.
  /// The head keeps traveling along [exitDirection] on the head face.
  List<SurfacePoint> getSurfacePath(double d, {double exitProjection = 30.0}) {
    final base = route;
    if (base.length < 2) return List<SurfacePoint>.from(base);
    if (d <= 0.0) return List<SurfacePoint>.from(base);

    final headFace = base.last.face;
    final dir = exitDirection.unitVector;
    final trajectory = <SurfacePoint>[
      ...base,
      SurfacePoint(headFace, base.last.grid + dir * exitProjection),
    ];

    final cumulative = <double>[0.0];
    for (var i = 0; i < trajectory.length - 1; i++) {
      final a = trajectory[i];
      final b = trajectory[i + 1];
      final segLen = a.face == b.face ? (b.grid - a.grid).distance : 0.0;
      cumulative.add(cumulative.last + segLen);
    }

    final length = totalLength;
    final totalTrajectoryLength = cumulative.last;
    final sTail = d;
    final sHead = (length + d).clamp(0.0, totalTrajectoryLength);
    if (sTail >= totalTrajectoryLength - 0.0001) return [];

    SurfacePoint at(double s) {
      for (var i = 0; i < cumulative.length - 1; i++) {
        final c0 = cumulative[i];
        final c1 = cumulative[i + 1];
        if (s + 1e-9 < c0 || s > c1 + 1e-9) continue;
        final segLen = c1 - c0;
        if (segLen < 1e-9) return trajectory[i + 1];
        final f = ((s - c0) / segLen).clamp(0.0, 1.0);
        final a = trajectory[i];
        final b = trajectory[i + 1];
        if (a.face != b.face) return f < 0.5 ? a : b;
        return SurfacePoint(
          a.face,
          Offset(
            a.grid.dx + (b.grid.dx - a.grid.dx) * f,
            a.grid.dy + (b.grid.dy - a.grid.dy) * f,
          ),
        );
      }
      return trajectory.last;
    }

    final result = <SurfacePoint>[at(sTail)];
    for (var i = 1; i < cumulative.length - 1; i++) {
      final c = cumulative[i];
      if (c <= sTail + 0.001 || c >= sHead - 0.001) continue;
      final point = trajectory[i];
      final last = result.last;
      if (last.face == point.face && (last.grid - point.grid).distance < 0.001) {
        continue;
      }
      result.add(point);
    }
    final head = at(sHead);
    final last = result.last;
    if (last.face != head.face || (last.grid - head.grid).distance > 0.001) {
      result.add(head);
    }
    return result;
  }

  /// Extracts the snake-like path at distance [d].
  /// The head advances along the forward exit vector while the body
  /// and tail follow the exact path waypoints and corners in sequence.
  List<Offset> getSnakePathPoints(double d, {double exitProjection = 30.0}) {
    if (d <= 0.0) {
      return List<Offset>.from(points);
    }

    final length = totalLength;
    final dir = exitDirection.unitVector;

    // Full trajectory: original waypoints + extended exit projection
    final trajectory = <Offset>[
      ...points,
      points.last + dir * exitProjection,
    ];

    // Cumulative distances along trajectory
    final cumulative = <double>[0.0];
    for (int i = 0; i < trajectory.length - 1; i++) {
      final segLen = (trajectory[i + 1] - trajectory[i]).distance;
      cumulative.add(cumulative.last + segLen);
    }

    final totalTrajectoryLength = cumulative.last;
    final sTail = d;
    final sHead = (length + d).clamp(0.0, totalTrajectoryLength);

    if (sTail >= totalTrajectoryLength) {
      return [];
    }

    Offset getPointAtDistance(double s) {
      for (int i = 0; i < cumulative.length - 1; i++) {
        final cStart = cumulative[i];
        final cEnd = cumulative[i + 1];
        if (s >= cStart && s <= cEnd) {
          final segLen = cEnd - cStart;
          if (segLen == 0) return trajectory[i];
          final f = (s - cStart) / segLen;
          return Offset(
            trajectory[i].dx + (trajectory[i + 1].dx - trajectory[i].dx) * f,
            trajectory[i].dy + (trajectory[i + 1].dy - trajectory[i].dy) * f,
          );
        }
      }
      return trajectory.last;
    }

    final result = <Offset>[];
    result.add(getPointAtDistance(sTail));

    // Preserve all corners and intermediate turns between tail and head
    for (int i = 1; i < cumulative.length - 1; i++) {
      final c = cumulative[i];
      if (c > sTail + 0.001 && c < sHead - 0.001) {
        result.add(trajectory[i]);
      }
    }

    result.add(getPointAtDistance(sHead));
    return result;
  }

  CanvasArrow clone() {
    return CanvasArrow(
      id: id,
      points: List<Offset>.from(points),
      exitDirection: exitDirection,
      face: placedOn,
      surface: surface == null ? null : List<SurfacePoint>.from(surface!),
      color: color,
      isExited: isExited,
      exitDistance: exitDistance,
      isShaking: isShaking,
    );
  }
}

/// A wall segment in the maze [from -> to] in grid coordinates
class MazeWall {
  final Offset from;
  final Offset to;

  const MazeWall(this.from, this.to);
}

/// Exit gap in outer maze boundary
class MazeExit {
  final Offset position;
  final ArrowDirection direction;

  const MazeExit(this.position, this.direction);
}

class PuzzleLevel {
  final int id;
  final String name;
  final String subtitle;
  final int gridCols;
  final int gridRows;
  final int maxMistakes;
  final int durationSeconds;
  final List<CanvasArrow> arrows;
  final List<MazeWall> walls;
  final List<MazeExit> exits;

  const PuzzleLevel({
    required this.id,
    required this.name,
    required this.subtitle,
    this.gridCols = 6,
    this.gridRows = 6,
    this.maxMistakes = 3,
    this.durationSeconds = 60,
    required this.arrows,
    this.walls = const [],
    this.exits = const [],
  });
}
