import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../models/puzzle_level.dart';

class LevelSummary {
  final int id;
  final String levelName;
  final String subtitle;
  final int totalArrows;

  const LevelSummary({
    required this.id,
    required this.levelName,
    required this.subtitle,
    required this.totalArrows,
  });
}

CubeFace? _parseCubeFace(String? name) {
  if (name == null) return null;
  for (final face in CubeFace.values) {
    if (face.name == name) return face;
  }
  return null;
}

ArrowDirection? _parseArrowDirection(String? name) {
  if (name == null) return null;
  for (final dir in ArrowDirection.values) {
    if (dir.name == name) return dir;
  }
  return null;
}

class _JsonDotNode {
  final CubeFace face;
  final int r;
  final int c;

  const _JsonDotNode({
    required this.face,
    required this.r,
    required this.c,
  });

  static _JsonDotNode? fromDynamic(dynamic raw) {
    if (raw is List && raw.length >= 3) {
      final face = _parseCubeFace(raw[0]?.toString());
      final r = (raw[1] as num?)?.toInt();
      final c = (raw[2] as num?)?.toInt();
      if (face == null || r == null || c == null) return null;
      return _JsonDotNode(face: face, r: r, c: c);
    }
    if (raw is Map<String, dynamic>) {
      final face = _parseCubeFace(raw['face'] as String?);
      final r = (raw['r'] as num?)?.toInt();
      final c = (raw['c'] as num?)?.toInt();
      if (face == null || r == null || c == null) return null;
      return _JsonDotNode(face: face, r: r, c: c);
    }
    return null;
  }
}

class _JsonSideArrow {
  final String rawId;
  final String arrowType;
  final bool isEdgeWrap;
  final ArrowDirection escapeDirection;
  final List<_JsonDotNode> path;

  const _JsonSideArrow({
    required this.rawId,
    required this.arrowType,
    required this.isEdgeWrap,
    required this.escapeDirection,
    required this.path,
  });

  static _JsonSideArrow? fromJson(
    Map<String, dynamic> json, {
    required bool forceEdgeWrap,
  }) {
    final escapeDir = _parseArrowDirection(json['escapeDirection'] as String?);
    final rawPath = json['path'] as List<dynamic>? ?? const [];
    final nodes = <_JsonDotNode>[];
    for (final item in rawPath) {
      final node = _JsonDotNode.fromDynamic(item);
      if (node != null) nodes.add(node);
    }
    if (escapeDir == null || nodes.length < 2) return null;
    final rawType = (json['arrowType'] ?? json['type']) as String? ??
        (forceEdgeWrap ? 'edge_wrap' : 'internal');
    return _JsonSideArrow(
      rawId: json['id']?.toString() ?? '',
      arrowType: rawType,
      isEdgeWrap: forceEdgeWrap || rawType == 'edge_wrap',
      escapeDirection: escapeDir,
      path: nodes,
    );
  }
}

class _JsonSideConfig {
  final int arrowCount;
  final int targetInternalDots;
  final int targetWrappingDots;
  final Map<ArrowDirection, CubeFace> neighbors;
  final List<_JsonSideArrow> internalArrows;
  final List<_JsonSideArrow> edgeWrappingArrows;

  const _JsonSideConfig({
    required this.arrowCount,
    required this.targetInternalDots,
    required this.targetWrappingDots,
    required this.neighbors,
    required this.internalArrows,
    required this.edgeWrappingArrows,
  });

  factory _JsonSideConfig.fromJson(Map<String, dynamic> json) {
    final rawNeighbors = json['neighbors'] as Map<String, dynamic>? ?? const {};
    final neighbors = <ArrowDirection, CubeFace>{};
    for (final dir in ArrowDirection.values) {
      final mapped = _parseCubeFace(rawNeighbors[dir.name] as String?);
      if (mapped != null) neighbors[dir] = mapped;
    }

    final internalArrows = <_JsonSideArrow>[];
    final edgeWrappingArrows = <_JsonSideArrow>[];

    for (final item in (json['internalArrows'] as List<dynamic>? ?? const [])) {
      if (item is Map<String, dynamic>) {
        final parsed = _JsonSideArrow.fromJson(item, forceEdgeWrap: false);
        if (parsed != null) internalArrows.add(parsed);
      }
    }
    for (final item
        in (json['edgeWrappingArrows'] as List<dynamic>? ?? const [])) {
      if (item is Map<String, dynamic>) {
        final parsed = _JsonSideArrow.fromJson(item, forceEdgeWrap: true);
        if (parsed != null) edgeWrappingArrows.add(parsed);
      }
    }
    for (final item in (json['arrows'] as List<dynamic>? ?? const [])) {
      if (item is Map<String, dynamic>) {
        final parsed = _JsonSideArrow.fromJson(item, forceEdgeWrap: false);
        if (parsed != null) {
          if (parsed.isEdgeWrap) {
            edgeWrappingArrows.add(parsed);
          } else {
            internalArrows.add(parsed);
          }
        }
      }
    }

    final quota = json['dotQuota'] as Map<String, dynamic>? ?? const {};
    return _JsonSideConfig(
      arrowCount: (json['arrowCount'] as num?)?.toInt() ?? 0,
      targetInternalDots: (quota['internalDots'] as num?)?.toInt() ?? 118,
      targetWrappingDots:
          (quota['wrappingDotsOnThisFace'] as num?)?.toInt() ?? 34,
      neighbors: neighbors,
      internalArrows: internalArrows,
      edgeWrappingArrows: edgeWrappingArrows,
    );
  }
}

class _JsonLevelConfig {
  final int id;
  final String levelName;
  final String subtitle;
  final int gridSize;
  final int dotMatrixSize;
  final int maxMistakes;
  final Map<CubeFace, int> arrowsPerSide;
  final int totalArrows;
  final Map<CubeFace, Map<ArrowDirection, CubeFace>> cubeTopology;
  final Map<CubeFace, _JsonSideConfig> sides;

  const _JsonLevelConfig({
    required this.id,
    required this.levelName,
    required this.subtitle,
    required this.gridSize,
    required this.dotMatrixSize,
    required this.maxMistakes,
    required this.arrowsPerSide,
    required this.totalArrows,
    required this.cubeTopology,
    required this.sides,
  });

  CubeFace? neighborOf(CubeFace face, ArrowDirection dir) {
    return cubeTopology[face]?[dir] ??
        sides[face]?.neighbors[dir] ??
        CubeGeometry.neighbor(face, dir);
  }

  factory _JsonLevelConfig.fromJson(Map<String, dynamic> json) {
    final rawCounts = json['arrowsPerSide'] as Map<String, dynamic>? ?? const {};
    final counts = <CubeFace, int>{
      for (final face in CubeFace.values)
        face: (rawCounts[face.name] as num?)?.toInt() ?? 0,
    };

    final rawTopology = json['cubeTopology'] as Map<String, dynamic>? ?? const {};
    final topology = <CubeFace, Map<ArrowDirection, CubeFace>>{};
    for (final face in CubeFace.values) {
      final rawDirs = rawTopology[face.name] as Map<String, dynamic>?;
      if (rawDirs == null) continue;
      final dirMap = <ArrowDirection, CubeFace>{};
      for (final dir in ArrowDirection.values) {
        final target = _parseCubeFace(rawDirs[dir.name] as String?);
        if (target != null) dirMap[dir] = target;
      }
      topology[face] = dirMap;
    }

    final rawSides = json['sides'] as Map<String, dynamic>? ?? const {};
    final sides = <CubeFace, _JsonSideConfig>{};
    for (final face in CubeFace.values) {
      final rawSide = rawSides[face.name] as Map<String, dynamic>?;
      if (rawSide != null) {
        sides[face] = _JsonSideConfig.fromJson(rawSide);
      }
    }

    final summaryMap = json['cubeDotSummary'] as Map<String, dynamic>?;
    final estimatedTotal =
        (summaryMap?['estimatedTotalCubeArrows'] as num?)?.toInt();
    final sumSides = counts.values.fold<int>(0, (sum, count) => sum + count);
    return _JsonLevelConfig(
      id: (json['id'] as num).toInt(),
      levelName: json['levelName'] as String? ?? 'Stage ${json['id']}',
      subtitle: json['subtitle'] as String? ?? '',
      gridSize: (json['gridSize'] as num?)?.toInt() ?? 6,
      dotMatrixSize: (json['dotMatrixSize'] as num?)?.toInt() ?? 13,
      maxMistakes: (json['maxMistakes'] as num?)?.toInt() ?? 3,
      arrowsPerSide: counts,
      totalArrows:
          (json['totalArrows'] as num?)?.toInt() ?? estimatedTotal ?? sumSides,
      cubeTopology: topology,
      sides: sides,
    );
  }
}

class LevelsData {
  static Map<int, _JsonLevelConfig> _jsonConfigs = {};
  static final Map<String, PuzzleLevel> _levelCache = {};
  static bool _isLoaded = false;

  static bool get isLoaded => _isLoaded;

  static int get totalLevels =>
      _jsonConfigs.isNotEmpty ? _jsonConfigs.length : levels.length;

  static List<LevelSummary> get levelSummaries {
    if (_jsonConfigs.isNotEmpty) {
      final sorted = _jsonConfigs.values.toList()
        ..sort((a, b) => a.id.compareTo(b.id));
      return sorted
          .map(
            (cfg) => LevelSummary(
              id: cfg.id,
              levelName: cfg.levelName,
              subtitle: cfg.subtitle,
              totalArrows: cfg.totalArrows,
            ),
          )
          .toList();
    }
    return levels
        .map(
          (lvl) => LevelSummary(
            id: lvl.id,
            levelName: lvl.name,
            subtitle: lvl.subtitle,
            totalArrows: _defaultCountsFor(lvl.id)
                .values
                .fold<int>(0, (sum, count) => sum + count),
          ),
        )
        .toList();
  }

  static Map<CubeFace, int> _defaultCountsFor(int id) => <CubeFace, int>{
        CubeFace.front: switch (id) {
          1 => 7,
          2 => 11,
          3 => 15,
          4 => 20,
          5 => 25,
          6 => 30,
          7 => 35,
          8 => 44,
          9 => 50,
          _ => 62,
        },
        CubeFace.back: switch (id) {
          1 => 6,
          2 => 9,
          3 => 13,
          4 => 17,
          5 => 22,
          6 => 27,
          7 => 32,
          8 => 40,
          9 => 46,
          _ => 58,
        },
        CubeFace.left: switch (id) {
          1 => 7,
          2 => 10,
          3 => 14,
          4 => 18,
          5 => 24,
          6 => 28,
          7 => 34,
          8 => 42,
          9 => 48,
          _ => 60,
        },
        CubeFace.right: switch (id) {
          1 => 7,
          2 => 10,
          3 => 14,
          4 => 18,
          5 => 24,
          6 => 28,
          7 => 34,
          8 => 42,
          9 => 48,
          _ => 60,
        },
        CubeFace.top: switch (id) {
          1 => 6,
          2 => 9,
          3 => 12,
          4 => 16,
          5 => 21,
          6 => 26,
          7 => 31,
          8 => 39,
          9 => 45,
          _ => 56,
        },
        CubeFace.bottom: switch (id) {
          1 => 6,
          2 => 9,
          3 => 12,
          4 => 16,
          5 => 21,
          6 => 26,
          7 => 31,
          8 => 39,
          9 => 45,
          _ => 56,
        },
      };

  /// Loads level definitions from `assets/data/levels.json`.
  static Future<void> load() async {
    if (_isLoaded) return;
    try {
      final raw = await rootBundle.loadString('assets/data/levels.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = decoded['levels'] as List<dynamic>? ?? const [];
      final parsed = <int, _JsonLevelConfig>{};
      for (final item in list) {
        if (item is Map<String, dynamic>) {
          final cfg = _JsonLevelConfig.fromJson(item);
          parsed[cfg.id] = cfg;
        }
      }
      _jsonConfigs = parsed;
      _isLoaded = true;
    } catch (e) {
      debugPrint('LevelsData load fallback: $e');
    }
  }

  static final List<PuzzleLevel> levels = [
    // Level one: First Steps (Dense non-overlapping arrows across the cube)
    PuzzleLevel(
      id: 1,
      name: 'First Steps',
      subtitle: 'Escape the Arrows',
      gridCols: 6,
      gridRows: 6,
      maxMistakes: 3,
      walls: const [],
      exits: const [],
      arrows: [
        // 1. Center vertical Up -> Clear immediately
        CanvasArrow(
          id: 1,
          points: const [Offset(2.65, 3.55), Offset(2.65, 0.35)],
          exitDirection: ArrowDirection.up,
        ),
        // 2. Center vertical Up (Behind Arrow 1) -> Blocked by Arrow 1
        CanvasArrow(
          id: 2,
          points: const [Offset(2.65, 5.65), Offset(2.65, 4.15)],
          exitDirection: ArrowDirection.up,
        ),
        // 3. Center-right vertical Down -> Clear immediately
        CanvasArrow(
          id: 3,
          points: const [Offset(3.35, 2.65), Offset(3.35, 5.65)],
          exitDirection: ArrowDirection.down,
        ),
        // 4. Center-right vertical Down (Behind Arrow 3) -> Blocked by Arrow 3
        CanvasArrow(
          id: 4,
          points: const [Offset(3.35, 0.35), Offset(3.35, 2.05)],
          exitDirection: ArrowDirection.down,
        ),
        // 5. Top-left straight Left -> Clear immediately
        CanvasArrow(
          id: 5,
          points: const [Offset(1.95, 0.45), Offset(0.40, 0.45)],
          exitDirection: ArrowDirection.left,
        ),
        // 6. Mid-left L-shape (Down then Left) -> Clear immediately
        CanvasArrow(
          id: 6,
          points: const [Offset(1.95, 1.15), Offset(1.95, 2.75), Offset(0.40, 2.75)],
          exitDirection: ArrowDirection.left,
        ),
        // 7. Upper-left Down (Behind Arrow 6) -> Blocked by Arrow 6
        CanvasArrow(
          id: 7,
          points: const [Offset(1.25, 1.15), Offset(1.25, 2.05)],
          exitDirection: ArrowDirection.down,
        ),
        // 8. Outer-left Down (Behind Arrow 6) -> Blocked by Arrow 6
        CanvasArrow(
          id: 8,
          points: const [Offset(0.55, 1.15), Offset(0.55, 2.15)],
          exitDirection: ArrowDirection.down,
        ),
        // 9. Lower-left L-shape (Right then Down) -> Clear immediately
        CanvasArrow(
          id: 9,
          points: const [Offset(0.55, 4.85), Offset(1.95, 4.85), Offset(1.95, 5.65)],
          exitDirection: ArrowDirection.down,
        ),
        // 10. Mid-left short Down (Behind Arrow 9) -> Blocked by Arrow 9
        CanvasArrow(
          id: 10,
          points: const [Offset(0.55, 3.45), Offset(0.55, 4.25)],
          exitDirection: ArrowDirection.down,
        ),
        // 11. Inner-left short Down (Behind Arrow 9) -> Blocked by Arrow 9
        CanvasArrow(
          id: 11,
          points: const [Offset(1.95, 3.35), Offset(1.95, 4.25)],
          exitDirection: ArrowDirection.down,
        ),
        // 12. Bottom-left straight Left -> Clear immediately
        CanvasArrow(
          id: 12,
          points: const [Offset(1.35, 5.55), Offset(0.40, 5.55)],
          exitDirection: ArrowDirection.left,
        ),
        // 13. Upper-right L-shape (Up then Right) -> Clear immediately
        CanvasArrow(
          id: 13,
          points: const [Offset(4.05, 1.85), Offset(4.05, 0.40), Offset(5.60, 0.40)],
          exitDirection: ArrowDirection.right,
        ),
        // 14. Center-right long Up (Behind Arrow 13) -> Blocked by Arrow 13
        CanvasArrow(
          id: 14,
          points: const [Offset(4.05, 5.60), Offset(4.05, 2.50)],
          exitDirection: ArrowDirection.up,
        ),
        // 15. Upper-right short Right -> Clear immediately
        CanvasArrow(
          id: 15,
          points: const [Offset(4.75, 1.15), Offset(5.60, 1.15)],
          exitDirection: ArrowDirection.right,
        ),
        // 16. Mid-right Down (Behind Arrow 17) -> Blocked by Arrow 17
        CanvasArrow(
          id: 16,
          points: const [Offset(4.75, 1.80), Offset(4.75, 3.60)],
          exitDirection: ArrowDirection.down,
        ),
        // 17. Bottom-right short Down -> Clear immediately
        CanvasArrow(
          id: 17,
          points: const [Offset(4.75, 4.25), Offset(4.75, 5.60)],
          exitDirection: ArrowDirection.down,
        ),
        // 18. Far-right long Down -> Clear immediately
        CanvasArrow(
          id: 18,
          points: const [Offset(5.45, 1.80), Offset(5.45, 5.60)],
          exitDirection: ArrowDirection.down,
        ),
        // 19. Inner-left mid slot Down (Behind Arrow 9) -> Blocked by Arrow 9
        CanvasArrow(
          id: 19,
          points: const [Offset(1.25, 3.45), Offset(1.25, 4.25)],
          exitDirection: ArrowDirection.down,
        ),
      ],
    ),

    // Level 2: Arrow Forest (More L-bends)
    PuzzleLevel(
      id: 2,
      name: 'Arrow Forest',
      subtitle: 'Navigate the winding woods',
      gridCols: 6,
      gridRows: 6,
      maxMistakes: 3,
      arrows: [
        CanvasArrow(
          id: 1,
          points: const [Offset(1, 4), Offset(1, 1), Offset(5, 1)],
          exitDirection: ArrowDirection.right,
        ),
        CanvasArrow(
          id: 2,
          points: const [Offset(3, 5), Offset(3, 2)],
          exitDirection: ArrowDirection.up,
        ),
        CanvasArrow(
          id: 3,
          points: const [Offset(5, 3), Offset(5, 5)],
          exitDirection: ArrowDirection.down,
        ),
      ],
    ),

    // Level 3: Mystery Maze
    PuzzleLevel(
      id: 3,
      name: 'Mystery Maze',
      subtitle: 'Twisted corridors & tight turns',
      gridCols: 6,
      gridRows: 6,
      maxMistakes: 3,
      arrows: [
        CanvasArrow(
          id: 1,
          points: const [Offset(2, 5), Offset(2, 1)],
          exitDirection: ArrowDirection.up,
        ),
        CanvasArrow(
          id: 2,
          points: const [Offset(4, 1.5), Offset(4, 5)],
          exitDirection: ArrowDirection.down,
        ),
      ],
    ),

    // Level 4: Desert Escape
    PuzzleLevel(
      id: 4,
      name: 'Desert Escape',
      subtitle: 'Sun-baked dunes',
      gridCols: 6,
      gridRows: 6,
      maxMistakes: 3,
      arrows: [
        CanvasArrow(
          id: 1,
          points: const [Offset(1, 1), Offset(5, 1)],
          exitDirection: ArrowDirection.right,
        ),
      ],
    ),

    // Level 5: Prism Cube
    PuzzleLevel(
      id: 5,
      name: 'Prism Cube',
      subtitle: 'Floating Core',
      gridCols: 6,
      gridRows: 6,
      maxMistakes: 3,
      arrows: [
        CanvasArrow(
          id: 1,
          points: const [Offset(3, 5), Offset(3, 0.5)],
          exitDirection: ArrowDirection.up,
        ),
      ],
    ),

    // Level 6: Frozen Peaks
    PuzzleLevel(
      id: 6,
      name: 'Frozen Peaks',
      subtitle: 'Ice Adventure',
      gridCols: 7,
      gridRows: 7,
      maxMistakes: 3,
      arrows: const [],
    ),

    // Level 7: Lava Kingdom
    PuzzleLevel(
      id: 7,
      name: 'Lava Kingdom',
      subtitle: 'Fire and Fury',
      gridCols: 7,
      gridRows: 7,
      maxMistakes: 3,
      arrows: const [],
    ),

    // Level 8: Ocean Depths
    PuzzleLevel(
      id: 8,
      name: 'Ocean Depths',
      subtitle: 'Underwater Mystery',
      gridCols: 8,
      gridRows: 8,
      maxMistakes: 3,
      arrows: const [],
    ),

    // Level 9: Sky Islands
    PuzzleLevel(
      id: 9,
      name: 'Sky Islands',
      subtitle: 'Above the Clouds',
      gridCols: 8,
      gridRows: 8,
      maxMistakes: 3,
      arrows: const [],
    ),

    // Level 10: Crystal Temple
    PuzzleLevel(
      id: 10,
      name: 'Crystal Temple',
      subtitle: 'The Ultimate Quest',
      gridCols: 9,
      gridRows: 9,
      maxMistakes: 3,
      arrows: const [],
    ),
  ];

  /// Packs every cube face onto the 13×13 dot matrix with rounded hooks,
  /// edge U-turns, and zigzag meanders. Three dots per face stay empty.
  /// Heads on the rim point off the face; interior snakes point into those
  /// rim arrows, so the existing clear-path rules still solve the level.
  static PuzzleLevel _buildCurvedDenseLevel(
    PuzzleLevel base,
    _JsonLevelConfig? config,
  ) {
    final gridSize = config?.gridSize ?? base.gridCols;
    final grid = gridSize.toDouble();
    const dots = 13;
    final lanes = List<double>.generate(
      dots,
      (i) => (i + 0.5) * grid / dots,
    );
    final arrows = <CanvasArrow>[];
    var nextId = 1;
    const faces = CubeFace.values;
    for (var faceIndex = 0; faceIndex < faces.length; faceIndex++) {
      final packed = _packCurvedFace(
        face: faces[faceIndex],
        faceIndex: faceIndex,
        levelId: config?.id ?? base.id,
        lanes: lanes,
        idStart: nextId,
      );
      arrows.addAll(packed);
      nextId += packed.length;
    }
    assert(_arrowsSolvable(arrows, grid));
    return PuzzleLevel(
      id: config?.id ?? base.id,
      name: config?.levelName ?? base.name,
      subtitle: (config != null && config.subtitle.isNotEmpty)
          ? config.subtitle
          : base.subtitle,
      gridCols: gridSize,
      gridRows: gridSize,
      maxMistakes: config?.maxMistakes ?? base.maxMistakes,
      walls: base.walls,
      exits: base.exits,
      arrows: arrows,
    );
  }

  static List<CanvasArrow> _packCurvedFace({
    required CubeFace face,
    required int faceIndex,
    required int levelId,
    required List<double> lanes,
    required int idStart,
  }) {
    const dots = 13;
    final mirror = (levelId + faceIndex) % 2 == 1;
    final turns = (levelId + faceIndex * 2) % 4;
    final wideOnRight = (faceIndex + levelId) % 3 != 0;
    final capWideSlot = (faceIndex * 2 + levelId) % 6;
    final flipSnakes = (faceIndex + levelId) % 2 == 0;

    final occupied = List.generate(dots, (_) => List<bool>.filled(dots, false));
    final pieces = <List<(int, int)>>[];

    void claim(List<(int, int)> cells, {required ArrowDirection exit}) {
      _validatePiece(cells, exit: exit);
      for (final cell in cells) {
        assert(!occupied[cell.$2][cell.$1], 'Overlap at ${cell.$1},${cell.$2}');
        occupied[cell.$2][cell.$1] = true;
      }
      pieces.add(cells);
    }

    final capWidths = List<int>.filled(6, 2);
    capWidths[capWideSlot] = 3;

    void addCap(int r0, {required bool exitDown}) {
      var c0 = 0;
      for (final width in capWidths) {
        final local = width == 2
            ? _cap2ExitUp(c0, r0)
            : _cap3ExitUp(c0, r0);
        final cells = exitDown ? _flipVertical(local, r0, 2) : local;
        claim(cells, exit: exitDown ? ArrowDirection.down : ArrowDirection.up);
        c0 += width;
      }
    }

    addCap(0, exitDown: false);
    addCap(11, exitDown: true);

    final leftWidth = wideOnRight ? 2 : 3;
    final rightC0 = wideOnRight ? 10 : 11;
    final rightWidth = wideOnRight ? 3 : 2;
    final centerC0 = leftWidth;
    for (var band = 0; band < 3; band++) {
      final r0 = 2 + band * 3;
      if (leftWidth == 2) {
        claim(
          _width2ExitLeft(0, r0, 3),
          exit: ArrowDirection.left,
        );
      } else {
        claim(_rect3ExitLeft(0, r0), exit: ArrowDirection.left);
      }
      if (rightWidth == 2) {
        claim(
          _mirrorHoriz(_width2ExitLeft(rightC0, r0, 3), rightC0, 2),
          exit: ArrowDirection.right,
        );
      } else {
        claim(
          _mirrorHoriz(_rect3ExitLeft(rightC0, r0), rightC0, 3),
          exit: ArrowDirection.right,
        );
      }
    }

    const centerWidths = [2, 2, 2, 2];
    var c0 = centerC0;
    for (var index = 0; index < centerWidths.length; index++) {
      final exitLeft = index < 2;
      var cells = exitLeft
          ? _width2ExitLeft(c0, 2, 9)
          : _mirrorHoriz(_width2ExitLeft(c0, 2, 9), c0, 2);
      if (flipSnakes && index.isOdd) {
        cells = _flipVertical(cells, 2, 9);
      }
      claim(cells, exit: exitLeft ? ArrowDirection.left : ArrowDirection.right);
      c0 += 2;
    }

    var covered = 0;
    for (final row in occupied) {
      for (final cell in row) {
        if (cell) covered++;
      }
    }
    assert(covered == dots * dots, 'Face covered $covered dots');

    // Open three scattered interior dots by shortening tails.
    final punchAt = <int>[
      2 + (levelId % 3),
      10 + (faceIndex % 4),
      18 + ((levelId + faceIndex) % 5),
    ];
    for (final index in punchAt) {
      final piece = pieces[index % pieces.length];
      assert(piece.length >= 4);
      final removed = piece.removeAt(0);
      occupied[removed.$2][removed.$1] = false;
      _validatePiece(
        piece,
        exit: _stepDirection(piece[piece.length - 2], piece.last),
      );
    }
    var empty = 0;
    for (final row in occupied) {
      for (final cell in row) {
        if (!cell) empty++;
      }
    }
    assert(empty == 3, 'Expected 3 empty dots, found $empty');

    (int, int) xform(int c, int r) {
      var cc = c;
      var rr = r;
      if (mirror) cc = dots - 1 - cc;
      for (var i = 0; i < turns; i++) {
        final nextC = dots - 1 - rr;
        final nextR = cc;
        cc = nextC;
        rr = nextR;
      }
      return (cc, rr);
    }

    final arrows = <CanvasArrow>[];
    for (final piece in pieces) {
      final mapped = [for (final cell in piece) xform(cell.$1, cell.$2)];
      final points = <Offset>[
        for (final cell in mapped) Offset(lanes[cell.$1], lanes[cell.$2]),
      ];
      final exit = _dominantDirection(points.last - points[points.length - 2]);
      arrows.add(
        CanvasArrow(
          id: idStart + arrows.length,
          face: face,
          points: points,
          exitDirection: exit,
        ),
      );
    }
    return arrows;
  }

  static List<(int, int)> _width2ExitLeft(int c0, int r0, int h) {
    final path = <(int, int)>[];
    for (var dist = h - 1; dist >= 1; dist--) {
      final r = r0 + dist;
      if (dist % 2 == 1) {
        path.add((c0, r));
        path.add((c0 + 1, r));
      } else {
        path.add((c0 + 1, r));
        path.add((c0, r));
      }
    }
    path.add((c0 + 1, r0));
    path.add((c0, r0));
    return path;
  }

  static List<(int, int)> _cap2ExitUp(int c0, int r0) {
    return [
      (c0 + 1, r0),
      (c0 + 1, r0 + 1),
      (c0, r0 + 1),
      (c0, r0),
    ];
  }

  static List<(int, int)> _cap3ExitUp(int c0, int r0) {
    return [
      (c0 + 1, r0),
      (c0 + 2, r0),
      (c0 + 2, r0 + 1),
      (c0 + 1, r0 + 1),
      (c0, r0 + 1),
      (c0, r0),
    ];
  }

  static List<(int, int)> _rect3ExitLeft(int c0, int r0) {
    return [
      (c0 + 2, r0 + 2),
      (c0 + 1, r0 + 2),
      (c0, r0 + 2),
      (c0, r0 + 1),
      (c0 + 1, r0 + 1),
      (c0 + 2, r0 + 1),
      (c0 + 2, r0),
      (c0 + 1, r0),
      (c0, r0),
    ];
  }

  static List<(int, int)> _mirrorHoriz(
    List<(int, int)> path,
    int c0,
    int width,
  ) {
    return [
      for (final cell in path)
        (c0 + (width - 1 - (cell.$1 - c0)), cell.$2),
    ];
  }

  static List<(int, int)> _flipVertical(
    List<(int, int)> path,
    int r0,
    int height,
  ) {
    return [
      for (final cell in path)
        (cell.$1, r0 + (height - 1 - (cell.$2 - r0))),
    ];
  }

  static ArrowDirection _stepDirection((int, int) from, (int, int) to) {
    final dc = to.$1 - from.$1;
    final dr = to.$2 - from.$2;
    if (dc == 1 && dr == 0) return ArrowDirection.right;
    if (dc == -1 && dr == 0) return ArrowDirection.left;
    if (dc == 0 && dr == 1) return ArrowDirection.down;
    if (dc == 0 && dr == -1) return ArrowDirection.up;
    throw StateError('Non-orthogonal step $from -> $to');
  }

  static void _validatePiece(
    List<(int, int)> cells, {
    required ArrowDirection exit,
  }) {
    assert(cells.length >= 2);
    final seen = <(int, int)>{};
    for (final cell in cells) {
      assert(cell.$1 >= 0 && cell.$1 < 13 && cell.$2 >= 0 && cell.$2 < 13);
      assert(seen.add(cell), 'Repeated cell $cell');
    }
    for (var i = 1; i < cells.length; i++) {
      final step = _stepDirection(cells[i - 1], cells[i]);
      if (i == cells.length - 1) {
        assert(step == exit, 'Exit $step != $exit for $cells');
      }
    }
  }

  static PuzzleLevel getLevel(int id) {
    final cacheKey = '${id}_$_isLoaded';
    final cached = _levelCache[cacheKey];
    if (cached != null) {
      return PuzzleLevel(
        id: cached.id,
        name: cached.name,
        subtitle: cached.subtitle,
        gridCols: cached.gridCols,
        gridRows: cached.gridRows,
        maxMistakes: cached.maxMistakes,
        walls: cached.walls,
        exits: cached.exits,
        arrows: cached.arrows.map((a) => a.clone()).toList(),
      );
    }

    final base = levels.firstWhere(
      (lvl) => lvl.id == id,
      orElse: () => levels.first,
    );
    final config = _jsonConfigs[id];
    final built = _buildCurvedDenseLevel(base, config);
    _levelCache[cacheKey] = built;
    return PuzzleLevel(
      id: built.id,
      name: built.name,
      subtitle: built.subtitle,
      gridCols: built.gridCols,
      gridRows: built.gridRows,
      maxMistakes: built.maxMistakes,
      walls: built.walls,
      exits: built.exits,
      arrows: built.arrows.map((a) => a.clone()).toList(),
    );
  }

  static ArrowDirection _dominantDirection(Offset delta) {
    if (delta.dx.abs() >= delta.dy.abs()) {
      return delta.dx >= 0 ? ArrowDirection.right : ArrowDirection.left;
    }
    return delta.dy >= 0 ? ArrowDirection.down : ArrowDirection.up;
  }

  static bool _arrowsSolvable(List<CanvasArrow> arrows, double grid) {
    final remaining = <int, CanvasArrow>{for (final arrow in arrows) arrow.id: arrow};
    final reach = grid + 2.0;
    final owned = <CubeFace, List<({int id, Offset a, Offset b})>>{
      for (final face in CubeFace.values) face: <({int id, Offset a, Offset b})>[],
    };
    for (final arrow in arrows) {
      for (final segment in arrow.surfaceSegments) {
        owned[segment.face]!.add((id: arrow.id, a: segment.a, b: segment.b));
      }
    }

    bool clear(CanvasArrow arrow) {
      final tip = arrow.tip;
      final dir = arrow.exitDirection.unitVector;
      final segments = owned[arrow.placedOn]!;
      for (var step = 0.4; step <= reach; step += 0.3) {
        final probe = Offset(tip.dx + dir.dx * step, tip.dy + dir.dy * step);
        for (final segment in segments) {
          if (segment.id == arrow.id || !remaining.containsKey(segment.id)) continue;
          final ab = segment.b - segment.a;
          final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
          final t = lenSq == 0
              ? 0.0
              : (((probe.dx - segment.a.dx) * ab.dx +
                          (probe.dy - segment.a.dy) * ab.dy) /
                      lenSq)
                  .clamp(0.0, 1.0);
          final closest = Offset(segment.a.dx + ab.dx * t, segment.a.dy + ab.dy * t);
          if ((probe - closest).distance < 0.45) return false;
        }
      }
      return true;
    }

    while (remaining.isNotEmpty) {
      int? nextId;
      for (final arrow in remaining.values) {
        if (clear(arrow)) {
          nextId = arrow.id;
          break;
        }
      }
      if (nextId == null) return false;
      remaining.remove(nextId);
    }
    return true;
  }
}
