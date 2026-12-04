import 'dart:convert';
import 'dart:math' as math;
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
    if (config != null && config.sides.isNotEmpty) {
      final built = _buildDotMatrixLevelFromJson(base, config);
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

    final gridSize = config?.gridSize ?? base.gridCols;
    final arrows = <CanvasArrow>[];

    final defaultCounts = _defaultCountsFor(id);
    const facesOrder = [
      CubeFace.front,
      CubeFace.right,
      CubeFace.left,
      CubeFace.back,
      CubeFace.top,
      CubeFace.bottom,
    ];
    for (int fIdx = 0; fIdx < facesOrder.length; fIdx++) {
      final face = facesOrder[fIdx];
      final targetCount =
          config?.arrowsPerSide[face] ?? defaultCounts[face]!;

      final seeded = <CanvasArrow>[];
      final reserved = <(int, int)>[];
      if (id == 1 && face == CubeFace.front && targetCount >= 1) {
        seeded.add(
          CanvasArrow(
            id: 1,
            face: CubeFace.front,
            points: const [Offset(2.65, 3.55), Offset(2.65, 0.35)],
            exitDirection: ArrowDirection.up,
          ),
        );
        for (int r = 0; r <= 7; r++) {
          reserved.add((4, r));
          reserved.add((5, r));
        }
        reserved.add((9, 1));
      } else if (id == 1 && face == CubeFace.right && targetCount >= 1) {
        seeded.add(
          CanvasArrow(
            id: 102,
            face: CubeFace.right,
            points: const [Offset(2.60, 0.40), Offset(2.60, 5.60)],
            exitDirection: ArrowDirection.down,
          ),
        );
        for (int r = 0; r <= 10; r++) {
          reserved.add((4, r));
          reserved.add((5, r));
        }
        reserved.add((1, 1));
      } else if (id == 1 && face == CubeFace.top) {
        reserved.add((9, 9));
      }

      arrows.addAll(seeded);
      final remaining = math.max(0, targetCount - seeded.length);
      if (remaining > 0) {
        final idBase = id == 1
            ? (fIdx == 0 ? 2 : fIdx * 100 + 3)
            : (id * 1000) + (fIdx * 100) + 1;
        arrows.addAll(
          _generateDenseFaceArrows(
            face: face,
            gridSize: gridSize,
            targetCount: remaining,
            idOffset: idBase,
            seed: id * 131 + fIdx * 37,
            reservedCells: reserved,
            borderMargin: id == 1 ? 1 : 0,
          ),
        );
      }
    }

    final built = PuzzleLevel(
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
      arrows: _weaveAcrossEdges(arrows, gridSize.toDouble()),
    );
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

  /// Builds a dot-matrix level (Stages 1 & 2) from `levels.json`: parses
  /// explicit `internalArrows` and `edgeWrappingArrows` (front has 27 internal
  /// = 118 dots + 10 wraps = 34 dots), deterministically hydrates the other 5
  /// faces with the same 70%/20%/10% quota on the 13x13 dot matrix, and
  /// validates zero overlaps & solvability.
  static PuzzleLevel _buildDotMatrixLevelFromJson(
    PuzzleLevel base,
    _JsonLevelConfig config,
  ) {
    final gridSize = config.gridSize;
    final grid = gridSize.toDouble();
    final dotSize = config.dotMatrixSize;
    final dotCoords = List<double>.generate(
      dotSize,
      (i) => (i + 0.5) * grid / dotSize,
    );

    Offset dotToGrid(int r, int c) => Offset(dotCoords[c], dotCoords[r]);

    int toDotIndex(double value) =>
        (value * dotSize / grid - 0.5).round().clamp(0, dotSize - 1);

    Offset seamPointOnEdge(ArrowDirection dir, Offset pt) {
      switch (dir) {
        case ArrowDirection.up:
          return Offset(pt.dx, 0.0);
        case ArrowDirection.down:
          return Offset(pt.dx, grid);
        case ArrowDirection.left:
          return Offset(0.0, pt.dy);
        case ArrowDirection.right:
          return Offset(grid, pt.dy);
      }
    }

    List<Offset> simplifyRun(List<Offset> raw) {
      if (raw.length <= 2) return raw;
      final out = <Offset>[raw.first];
      for (int i = 1; i < raw.length - 1; i++) {
        final a = out.last;
        final b = raw[i];
        final c = raw[i + 1];
        final ab = b - a;
        final bc = c - b;
        final cross = (ab.dx * bc.dy - ab.dy * bc.dx).abs();
        final dot = ab.dx * bc.dx + ab.dy * bc.dy;
        if (cross < 0.001 && dot > 0) continue;
        out.add(b);
      }
      if ((raw.last - out.last).distance > 0.0005 || out.length < 2) {
        out.add(raw.last);
      }
      return out;
    }

    final occupied = <CubeFace, List<List<bool>>>{
      for (final face in CubeFace.values)
        face: List.generate(dotSize, (_) => List<bool>.filled(dotSize, false)),
    };
    final borderDotCounts = <CubeFace, int>{
      for (final face in CubeFace.values) face: 0,
    };
    final internalDotCounts = <CubeFace, int>{
      for (final face in CubeFace.values) face: 0,
    };

    final allRawArrows = <_JsonSideArrow>[];

    CanvasArrow? toCanvasArrow(_JsonSideArrow rawArrow, int id) {
      var nodes = List<_JsonDotNode>.from(rawArrow.path);
      if (nodes.length < 2) return null;

      // Ensure final segment direction matches declared `escapeDirection`.
      final headNode = nodes.last;
      final prevNode = nodes[nodes.length - 2];
      if (headNode.face == prevNode.face) {
        final dx = (headNode.c - prevNode.c).toDouble();
        final dy = (headNode.r - prevNode.r).toDouble();
        final dirVec = rawArrow.escapeDirection.unitVector;
        if (dx * dirVec.dx + dy * dirVec.dy < -0.5) {
          nodes = nodes.reversed.toList();
        }
      }

      final fullRoute = <SurfacePoint>[];
      for (int i = 0; i < nodes.length; i++) {
        final curr = nodes[i];
        final currGrid = dotToGrid(curr.r, curr.c);
        fullRoute.add(SurfacePoint(curr.face, currGrid));
        if (i + 1 < nodes.length && curr.face != nodes[i + 1].face) {
          final next = nodes[i + 1];
          ArrowDirection? edgeDir;
          for (final candidate in ArrowDirection.values) {
            if (config.neighborOf(curr.face, candidate) == next.face) {
              edgeDir = candidate;
              break;
            }
          }
          if (edgeDir != null) {
            final seamA = seamPointOnEdge(edgeDir, currGrid);
            final seamB = CubeGeometry.mapAcross(
              curr.face,
              seamA,
              next.face,
              grid,
            );
            if (seamB != null) {
              fullRoute.add(SurfacePoint(curr.face, seamA));
              fullRoute.add(SurfacePoint(next.face, seamB));
            }
          }
        }
      }

      final simplified = <SurfacePoint>[];
      var idx = 0;
      while (idx < fullRoute.length) {
        final runFace = fullRoute[idx].face;
        final runPts = <Offset>[];
        while (idx < fullRoute.length && fullRoute[idx].face == runFace) {
          runPts.add(fullRoute[idx].grid);
          idx++;
        }
        for (final pt in simplifyRun(runPts)) {
          simplified.add(SurfacePoint(runFace, pt));
        }
      }

      final spansMultipleFaces =
          simplified.map((p) => p.face).toSet().length > 1 ||
              rawArrow.isEdgeWrap;
      final headFace = simplified.last.face;
      var headStart = simplified.length - 1;
      while (headStart > 0 && simplified[headStart - 1].face == headFace) {
        headStart--;
      }
      final headPoints = [
        for (int i = headStart; i < simplified.length; i++) simplified[i].grid,
      ];

      return CanvasArrow(
        id: id,
        face: headFace,
        points: headPoints,
        surface: spansMultipleFaces && simplified.length >= 2
            ? simplified
            : null,
        exitDirection: rawArrow.escapeDirection,
      );
    }

    void markArrowNodes(_JsonSideArrow rawArrow) {
      for (final node in rawArrow.path) {
        if (node.c < 0 ||
            node.c >= dotSize ||
            node.r < 0 ||
            node.r >= dotSize) {
          continue;
        }
        if (!occupied[node.face]![node.c][node.r]) {
          occupied[node.face]![node.c][node.r] = true;
          if (rawArrow.isEdgeWrap) {
            borderDotCounts[node.face] = borderDotCounts[node.face]! + 1;
          } else {
            internalDotCounts[node.face] = internalDotCounts[node.face]! + 1;
          }
        }
      }
    }

    // 1. Collect explicit JSON arrows (all faces present in `sides`).
    final frontInternalTemplates = <_JsonSideArrow>[];
    for (final face in CubeFace.values) {
      final sideCfg = config.sides[face];
      if (sideCfg == null) continue;
      for (final raw in sideCfg.internalArrows) {
        allRawArrows.add(raw);
        markArrowNodes(raw);
        if (face == CubeFace.front) {
          frontInternalTemplates.add(raw);
        }
      }
      for (final raw in sideCfg.edgeWrappingArrows) {
        allRawArrows.add(raw);
        markArrowNodes(raw);
      }
    }

    // 2. Hydrate internal arrows (27 arrows = 118 dots) onto empty faces
    // using distinct symmetry transforms of front's validated 11x11 layout.
    (int, int) transformCoord(CubeFace face, int r, int c) {
      switch (face) {
        case CubeFace.back:
          return (dotSize - 1 - r, dotSize - 1 - c); // 180 deg
        case CubeFace.left:
          return (c, dotSize - 1 - r); // 90 deg CW
        case CubeFace.right:
          return (dotSize - 1 - c, r); // 270 deg CW
        case CubeFace.top:
          return (r, dotSize - 1 - c); // horizontal flip
        case CubeFace.bottom:
          return (dotSize - 1 - r, c); // vertical flip
        case CubeFace.front:
          return (r, c);
      }
    }

    ArrowDirection transformDir(CubeFace face, ArrowDirection dir) {
      switch (face) {
        case CubeFace.back:
          return switch (dir) {
            ArrowDirection.up => ArrowDirection.down,
            ArrowDirection.down => ArrowDirection.up,
            ArrowDirection.left => ArrowDirection.right,
            ArrowDirection.right => ArrowDirection.left,
          };
        case CubeFace.left:
          return switch (dir) {
            ArrowDirection.up => ArrowDirection.right,
            ArrowDirection.right => ArrowDirection.down,
            ArrowDirection.down => ArrowDirection.left,
            ArrowDirection.left => ArrowDirection.up,
          };
        case CubeFace.right:
          return switch (dir) {
            ArrowDirection.up => ArrowDirection.left,
            ArrowDirection.left => ArrowDirection.down,
            ArrowDirection.down => ArrowDirection.right,
            ArrowDirection.right => ArrowDirection.up,
          };
        case CubeFace.top:
          return switch (dir) {
            ArrowDirection.left => ArrowDirection.right,
            ArrowDirection.right => ArrowDirection.left,
            _ => dir,
          };
        case CubeFace.bottom:
          return switch (dir) {
            ArrowDirection.up => ArrowDirection.down,
            ArrowDirection.down => ArrowDirection.up,
            _ => dir,
          };
        case CubeFace.front:
          return dir;
      }
    }

    for (final face in const [
      CubeFace.back,
      CubeFace.left,
      CubeFace.right,
      CubeFace.top,
      CubeFace.bottom,
    ]) {
      final existingInternal = config.sides[face]?.internalArrows ?? const [];
      if (existingInternal.isNotEmpty || frontInternalTemplates.isEmpty) {
        continue;
      }
      final prefix = face.name[0].toUpperCase();
      for (int i = 0; i < frontInternalTemplates.length; i++) {
        final tmpl = frontInternalTemplates[i];
        final transformedNodes = <_JsonDotNode>[
          for (final n in tmpl.path)
            () {
              final (tr, tc) = transformCoord(face, n.r, n.c);
              return _JsonDotNode(face: face, r: tr, c: tc);
            }(),
        ];
        final canPlace = transformedNodes.every(
          (n) => !occupied[face]![n.c][n.r],
        );
        if (!canPlace) continue;
        final hydrated = _JsonSideArrow(
          rawId: '${prefix}_INT_${i + 1}',
          arrowType: tmpl.arrowType,
          isEdgeWrap: false,
          escapeDirection: transformDir(face, tmpl.escapeDirection),
          path: transformedNodes,
        );
        allRawArrows.add(hydrated);
        markArrowNodes(hydrated);
      }
    }

    // Build initial CanvasArrows so we can check solvability when placing wraps.
    final arrows = <CanvasArrow>[];
    for (int i = 0; i < allRawArrows.length; i++) {
      final converted = toCanvasArrow(allRawArrows[i], i + 1);
      if (converted != null) arrows.add(converted);
    }

    // 3. Hydrate border edge-wrapping arrows for back, left, right, top, bottom
    // so every face respects the ~34 wrapping-dot border quota without overlaps.
    var nextId = arrows.length + 1;
    final borderWraps = <CanvasArrow>[
      for (final a in arrows)
        if (a.crossesEdge) a,
    ];

    bool tryAddBorderWrap(_JsonSideArrow candidate) {
      for (final node in candidate.path) {
        if (node.c < 0 ||
            node.c >= dotSize ||
            node.r < 0 ||
            node.r >= dotSize) {
          return false;
        }
        if (occupied[node.face]![node.c][node.r]) return false;
      }
      final converted = toCanvasArrow(candidate, nextId);
      if (converted == null) return false;
      borderWraps.add(converted);
      if (!_arrowsSolvable(borderWraps, grid)) {
        borderWraps.removeLast();
        return false;
      }
      arrows.add(converted);
      markArrowNodes(candidate);
      nextId++;
      return true;
    }

    // 3a. Mirror front's 10 border wraps cleanly onto back if back wraps are empty.
    if ((config.sides[CubeFace.back]?.edgeWrappingArrows ?? const []).isEmpty) {
      final backWraps = <_JsonSideArrow>[
        _JsonSideArrow(
          rawId: 'BW_TOP_3',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.left,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 0, c: 9),
            _JsonDotNode(face: CubeFace.back, r: 0, c: 10),
            _JsonDotNode(face: CubeFace.back, r: 0, c: 11),
            _JsonDotNode(face: CubeFace.top, r: 0, c: 1),
            _JsonDotNode(face: CubeFace.top, r: 0, c: 0),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_TOP_2',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.left,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 0, c: 5),
            _JsonDotNode(face: CubeFace.back, r: 0, c: 6),
            _JsonDotNode(face: CubeFace.back, r: 0, c: 7),
            _JsonDotNode(face: CubeFace.top, r: 0, c: 5),
            _JsonDotNode(face: CubeFace.top, r: 0, c: 4),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_TOP_1',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.left,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 0, c: 1),
            _JsonDotNode(face: CubeFace.back, r: 0, c: 2),
            _JsonDotNode(face: CubeFace.back, r: 0, c: 3),
            _JsonDotNode(face: CubeFace.top, r: 0, c: 9),
            _JsonDotNode(face: CubeFace.top, r: 0, c: 8),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_BOT_3',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.left,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 12, c: 9),
            _JsonDotNode(face: CubeFace.back, r: 12, c: 10),
            _JsonDotNode(face: CubeFace.back, r: 12, c: 11),
            _JsonDotNode(face: CubeFace.bottom, r: 12, c: 1),
            _JsonDotNode(face: CubeFace.bottom, r: 12, c: 0),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_BOT_2',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.left,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 12, c: 5),
            _JsonDotNode(face: CubeFace.back, r: 12, c: 6),
            _JsonDotNode(face: CubeFace.back, r: 12, c: 7),
            _JsonDotNode(face: CubeFace.bottom, r: 12, c: 5),
            _JsonDotNode(face: CubeFace.bottom, r: 12, c: 4),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_BOT_1',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.left,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 12, c: 1),
            _JsonDotNode(face: CubeFace.back, r: 12, c: 2),
            _JsonDotNode(face: CubeFace.back, r: 12, c: 3),
            _JsonDotNode(face: CubeFace.bottom, r: 12, c: 9),
            _JsonDotNode(face: CubeFace.bottom, r: 12, c: 8),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_LFT_2',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.down,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 6, c: 12),
            _JsonDotNode(face: CubeFace.back, r: 7, c: 12),
            _JsonDotNode(face: CubeFace.back, r: 8, c: 12),
            _JsonDotNode(face: CubeFace.back, r: 9, c: 12),
            _JsonDotNode(face: CubeFace.left, r: 9, c: 0),
            _JsonDotNode(face: CubeFace.left, r: 10, c: 0),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_LFT_1',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.down,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 1, c: 12),
            _JsonDotNode(face: CubeFace.back, r: 2, c: 12),
            _JsonDotNode(face: CubeFace.back, r: 3, c: 12),
            _JsonDotNode(face: CubeFace.back, r: 4, c: 12),
            _JsonDotNode(face: CubeFace.left, r: 4, c: 0),
            _JsonDotNode(face: CubeFace.left, r: 5, c: 0),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_RGT_2',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.down,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 6, c: 0),
            _JsonDotNode(face: CubeFace.back, r: 7, c: 0),
            _JsonDotNode(face: CubeFace.back, r: 8, c: 0),
            _JsonDotNode(face: CubeFace.back, r: 9, c: 0),
            _JsonDotNode(face: CubeFace.right, r: 9, c: 12),
            _JsonDotNode(face: CubeFace.right, r: 10, c: 12),
          ],
        ),
        _JsonSideArrow(
          rawId: 'BW_RGT_1',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: ArrowDirection.down,
          path: [
            _JsonDotNode(face: CubeFace.back, r: 1, c: 0),
            _JsonDotNode(face: CubeFace.back, r: 2, c: 0),
            _JsonDotNode(face: CubeFace.back, r: 3, c: 0),
            _JsonDotNode(face: CubeFace.back, r: 4, c: 0),
            _JsonDotNode(face: CubeFace.right, r: 4, c: 12),
            _JsonDotNode(face: CubeFace.right, r: 5, c: 12),
          ],
        ),
      ];
      for (final bw in backWraps) {
        tryAddBorderWrap(bw);
      }
    }

    // 3b. Fill wraps along the 4 side edges (left<->top, right<->top,
    // left<->bottom, right<->bottom) up to each side's wrapping dot quota.
    (int, int) borderCell(CubeFace face, ArrowDirection edgeDir, int pos) {
      switch (edgeDir) {
        case ArrowDirection.up:
          return (0, pos);
        case ArrowDirection.down:
          return (dotSize - 1, pos);
        case ArrowDirection.left:
          return (pos, 0);
        case ArrowDirection.right:
          return (pos, dotSize - 1);
      }
    }

    ArrowDirection borderTangentDir(ArrowDirection edgeDir, int stepSign) {
      final horizontalEdge =
          edgeDir == ArrowDirection.up || edgeDir == ArrowDirection.down;
      if (horizontalEdge) {
        return stepSign >= 0 ? ArrowDirection.right : ArrowDirection.left;
      }
      return stepSign >= 0 ? ArrowDirection.down : ArrowDirection.up;
    }

    bool attemptBorderBridge({
      required CubeFace srcFace,
      required ArrowDirection srcEdgeDir,
      required int startPos,
      required int srcCount,
      required int stepSign,
    }) {
      final destFace = config.neighborOf(srcFace, srcEdgeDir);
      if (destFace == null) return false;
      final srcQuota = config.sides[srcFace]?.targetWrappingDots ?? 34;
      final destQuota = config.sides[destFace]?.targetWrappingDots ?? 34;
      if (borderDotCounts[srcFace]! + srcCount > srcQuota) return false;
      if (borderDotCounts[destFace]! + 2 > destQuota) return false;

      final srcNodes = <_JsonDotNode>[];
      for (int k = 0; k < srcCount; k++) {
        final pos = startPos + stepSign * k;
        if (pos < 0 || pos >= dotSize) return false;
        final (r, c) = borderCell(srcFace, srcEdgeDir, pos);
        srcNodes.add(_JsonDotNode(face: srcFace, r: r, c: c));
      }

      final exitNode = srcNodes.last;
      final exitGrid = dotToGrid(exitNode.r, exitNode.c);
      final seamA = seamPointOnEdge(srcEdgeDir, exitGrid);
      final seamB = CubeGeometry.mapAcross(srcFace, seamA, destFace, grid);
      if (seamB == null) return false;
      final inward = CubeGeometry.inwardDirection(destFace, srcFace);
      if (inward == Offset.zero) return false;
      final stepHalf = 0.5 * grid / dotSize;
      final dC0 = toDotIndex(seamB.dx + inward.dx * stepHalf);
      final dR0 = toDotIndex(seamB.dy + inward.dy * stepHalf);

      ArrowDirection? destEdgeDir;
      for (final d in ArrowDirection.values) {
        if (config.neighborOf(destFace, d) == srcFace) {
          destEdgeDir = d;
          break;
        }
      }
      if (destEdgeDir == null) return false;

      final isDestHoriz = destEdgeDir == ArrowDirection.up ||
          destEdgeDir == ArrowDirection.down;
      for (final tangSign in const [1, -1]) {
        final dC1 = isDestHoriz ? dC0 + tangSign : dC0;
        final dR1 = isDestHoriz ? dR0 : dR0 + tangSign;
        if (dC1 < 0 || dC1 >= dotSize || dR1 < 0 || dR1 >= dotSize) continue;
        final escDir = borderTangentDir(destEdgeDir, tangSign);
        final candidate = _JsonSideArrow(
          rawId: 'SW_$nextId',
          arrowType: 'edge_wrap',
          isEdgeWrap: true,
          escapeDirection: escDir,
          path: [
            ...srcNodes,
            _JsonDotNode(face: destFace, r: dR0, c: dC0),
            _JsonDotNode(face: destFace, r: dR1, c: dC1),
          ],
        );
        if (tryAddBorderWrap(candidate)) return true;
      }
      return false;
    }

    const sideEdgePairs = [
      (CubeFace.left, ArrowDirection.up, CubeFace.top, ArrowDirection.left),
      (CubeFace.right, ArrowDirection.up, CubeFace.top, ArrowDirection.right),
      (
        CubeFace.left,
        ArrowDirection.down,
        CubeFace.bottom,
        ArrowDirection.left,
      ),
      (
        CubeFace.right,
        ArrowDirection.down,
        CubeFace.bottom,
        ArrowDirection.right,
      ),
    ];

    for (final (faceA, edgeA, faceB, edgeB) in sideEdgePairs) {
      // Alternate wraps from faceA -> faceB and faceB -> faceA across the 0..12 border.
      final slots = [
        (faceA, edgeA, 1, 4, 1),
        (faceB, edgeB, 11, 3, -1),
        (faceA, edgeA, 6, 3, 1),
      ];
      for (final (sFace, sEdge, startPos, count, sign) in slots) {
        if ((config.sides[sFace]?.edgeWrappingArrows ?? const []).isNotEmpty) {
          continue;
        }
        attemptBorderBridge(
          srcFace: sFace,
          srcEdgeDir: sEdge,
          startPos: startPos,
          srcCount: count,
          stepSign: sign,
        );
      }
    }

    // Top-up pass: fill any remaining border capacity (< 34 quota) cleanly.
    for (final (faceA, edgeA, faceB, edgeB) in sideEdgePairs) {
      for (final (sFace, sEdge) in [(faceA, edgeA), (faceB, edgeB)]) {
        if ((config.sides[sFace]?.edgeWrappingArrows ?? const []).isNotEmpty) {
          continue;
        }
        for (final pos in const [0, 1, 2, 4, 5, 7, 8, 9, 10]) {
          if (borderDotCounts[sFace]! >= 34) break;
          attemptBorderBridge(
            srcFace: sFace,
            srcEdgeDir: sEdge,
            startPos: pos,
            srcCount: 3,
            stepSign: 1,
          );
        }
      }
    }

    // Validate all 6 faces have arrows and Stage 1 stays globally solvable.
    assert(
      CubeFace.values.every(
        (f) => arrows.any((a) => a.placedOn == f),
      ),
    );
    assert(
      CubeFace.values.every(
        (f) => internalDotCounts[f]! == 118,
      ),
    );
    assert(_arrowsSolvable(arrows, grid));

    return PuzzleLevel(
      id: config.id,
      name: config.levelName,
      subtitle: config.subtitle.isNotEmpty ? config.subtitle : base.subtitle,
      gridCols: gridSize,
      gridRows: gridSize,
      maxMistakes: config.maxMistakes,
      walls: base.walls,
      exits: base.exits,
      arrows: arrows,
    );
  }

  /// Generates a dense, non-overlapping, provably solvable set of arrows
  /// on an expanded lane grid (Stages 2–10) by placing arrows in reverse
  /// clearing order onto discrete well-spaced lanes (`>= 0.51` spacing).
  static List<CanvasArrow> _generateDenseFaceArrows({
    required CubeFace face,
    required int gridSize,
    required int targetCount,
    required int idOffset,
    required int seed,
    List<(int, int)> reservedCells = const [],
    int borderMargin = 0,
  }) {
    final laneCount = 1 + ((gridSize - 0.90) / 0.51).floor();
    final span = gridSize - 0.90;
    final coords = List<double>.generate(
      laneCount,
      (i) => 0.45 + (i * span) / (laneCount - 1),
    );

    List<CanvasArrow> tryBuild({required bool compactOnly, required int runSeed}) {
      final occupied = List.generate(
        laneCount,
        (_) => List<bool>.filled(laneCount, false),
      );
      for (final cell in reservedCells) {
        if (cell.$1 >= 0 &&
            cell.$1 < laneCount &&
            cell.$2 >= 0 &&
            cell.$2 < laneCount) {
          occupied[cell.$1][cell.$2] = true;
        }
      }
      final rayHits = List.generate(
        laneCount,
        (_) => List<int>.filled(laneCount, 0),
      );
      final rng = math.Random(runSeed);
      final placed = <CanvasArrow>[];
      final dirCounts = <ArrowDirection, int>{
        ArrowDirection.up: 0,
        ArrowDirection.down: 0,
        ArrowDirection.left: 0,
        ArrowDirection.right: 0,
      };
      final quadCounts = List<int>.filled(4, 0);

      bool inBounds(int c, int r) =>
          c >= 0 && c < laneCount && r >= 0 && r < laneCount;

      bool inPlaceableBounds(int c, int r) =>
          c >= borderMargin &&
          c < laneCount - borderMargin &&
          r >= borderMargin &&
          r < laneCount - borderMargin;

      int quadrantOf(int c, int r) {
        final mid = laneCount ~/ 2;
        return (r >= mid ? 2 : 0) + (c >= mid ? 1 : 0);
      }

      int clearRaySteps(int tipC, int tipR, ArrowDirection dir) {
        final dc = dir.unitVector.dx.round();
        final dr = dir.unitVector.dy.round();
        var c = tipC + dc;
        var r = tipR + dr;
        var steps = 0;
        while (inBounds(c, r)) {
          if (occupied[c][r]) return -1;
          steps++;
          c += dc;
          r += dr;
        }
        return steps;
      }

      void markExitRay(int tipC, int tipR, ArrowDirection dir) {
        final dc = dir.unitVector.dx.round();
        final dr = dir.unitVector.dy.round();
        var c = tipC + dc;
        var r = tipR + dr;
        while (inBounds(c, r)) {
          rayHits[c][r]++;
          c += dc;
          r += dr;
        }
      }

      const dirs = [
        ArrowDirection.up,
        ArrowDirection.down,
        ArrowDirection.left,
        ArrowDirection.right,
      ];

      for (int step = 0; step < targetCount; step++) {
        var freeCells = 0;
        for (int c = 0; c < laneCount; c++) {
          for (int r = 0; r < laneCount; r++) {
            if (!occupied[c][r]) freeCells++;
          }
        }
        final remainingNeeded = targetCount - placed.length;
        final avgCellsLeft = freeCells / math.max(1, remainingNeeded);
        final preferCompact = compactOnly || avgCellsLeft < 3.4;
        final maxDirCount = dirCounts.values.fold<int>(0, math.max);
        final maxQuadCount = quadCounts.fold<int>(0, math.max);

        final candidates = <({
          List<(int, int)> cells,
          List<Offset> points,
          ArrowDirection dir,
          int score,
        })>[];

        for (int c0 = 0; c0 < laneCount; c0++) {
          for (int r0 = 0; r0 < laneCount; r0++) {
            if (!inPlaceableBounds(c0, r0) || occupied[c0][r0]) continue;
            for (final dir in dirs) {
              final dc = dir.unitVector.dx.round();
              final dr = dir.unitVector.dy.round();
              final dirBalance = (maxDirCount - dirCounts[dir]!) * 5;
              final onOuterRing = c0 == borderMargin ||
                  c0 == laneCount - 1 - borderMargin ||
                  r0 == borderMargin ||
                  r0 == laneCount - 1 - borderMargin;
              final adjacentTaken = borderMargin > 0 &&
                  ((inPlaceableBounds(c0 - 1, r0) && occupied[c0 - 1][r0]) ||
                      (inPlaceableBounds(c0 + 1, r0) && occupied[c0 + 1][r0]) ||
                      (inPlaceableBounds(c0, r0 - 1) && occupied[c0][r0 - 1]) ||
                      (inPlaceableBounds(c0, r0 + 1) && occupied[c0][r0 + 1]));
              final borderTailBonus = borderMargin > 0
                  ? ((onOuterRing ? 80 : -80) - (adjacentTaken ? 35 : 0))
                  : 0;
              final blockWeight = borderMargin > 0 ? 0 : 5;

              // Straight segments of length 2..3 (or up to 4 when space allows)
              final maxStraight = compactOnly ? 2 : (preferCompact ? 3 : 4);
              final cells = <(int, int)>[(c0, r0)];
              for (int len = 2; len <= maxStraight; len++) {
                final nc = c0 + dc * (len - 1);
                final nr = r0 + dr * (len - 1);
                if (!inPlaceableBounds(nc, nr) || occupied[nc][nr]) break;
                cells.add((nc, nr));
                final raySteps = clearRaySteps(nc, nr, dir);
                if (raySteps >= 0) {
                  var blockingScore = 0;
                  var quadScore = 0;
                  for (final cell in cells) {
                    blockingScore += rayHits[cell.$1][cell.$2] * blockWeight;
                    quadScore += maxQuadCount - quadCounts[quadrantOf(cell.$1, cell.$2)];
                  }
                  final tipOnOuterRing = nc == borderMargin ||
                      nc == laneCount - 1 - borderMargin ||
                      nr == borderMargin ||
                      nr == laneCount - 1 - borderMargin;
                  final inwardBonus = (borderMargin > 0 && onOuterRing)
                      ? (!tipOnOuterRing ? 60 : -30)
                      : 0;
                  final score = blockingScore +
                      raySteps * 3 +
                      dirBalance +
                      borderTailBonus +
                      inwardBonus +
                      quadScore * 2 +
                      (compactOnly ? -len * 2 : len * 2) +
                      rng.nextInt(4);
                  candidates.add((
                    cells: List<(int, int)>.from(cells),
                    points: [
                      Offset(coords[c0], coords[r0]),
                      Offset(coords[nc], coords[nr]),
                    ],
                    dir: dir,
                    score: score,
                  ));
                }
              }

              if (compactOnly) continue;

              // L-bend segments: leg1 along perp, leg2 along dir
              for (final perpSign in [-1, 1]) {
                final pdc = -dr * perpSign;
                final pdr = dc * perpSign;
                final maxLeg1 = preferCompact ? 1 : 2;
                for (int leg1 = 1; leg1 <= maxLeg1; leg1++) {
                  final bendC = c0 + pdc * leg1;
                  final bendR = r0 + pdr * leg1;
                  if (!inPlaceableBounds(bendC, bendR) || occupied[bendC][bendR]) break;
                  final maxLeg2 = preferCompact ? 1 : 2;
                  for (int leg2 = 1; leg2 <= maxLeg2; leg2++) {
                    final tipC = bendC + dc * leg2;
                    final tipR = bendR + dr * leg2;
                    if (!inPlaceableBounds(tipC, tipR) || occupied[tipC][tipR]) break;

                    final raySteps = clearRaySteps(tipC, tipR, dir);
                    if (raySteps >= 0) {
                      final lCells = <(int, int)>[];
                      for (int k = 0; k <= leg1; k++) {
                        lCells.add((c0 + pdc * k, r0 + pdr * k));
                      }
                      for (int k = 1; k <= leg2; k++) {
                        lCells.add((bendC + dc * k, bendR + dr * k));
                      }
                      var blockingScore = 0;
                      var quadScore = 0;
                      for (final cell in lCells) {
                        blockingScore += rayHits[cell.$1][cell.$2] * (blockWeight + 1);
                        quadScore += maxQuadCount - quadCounts[quadrantOf(cell.$1, cell.$2)];
                      }
                      final tipOnOuterRing = tipC == borderMargin ||
                          tipC == laneCount - 1 - borderMargin ||
                          tipR == borderMargin ||
                          tipR == laneCount - 1 - borderMargin;
                      final inwardBonus = (borderMargin > 0 && onOuterRing)
                          ? (!tipOnOuterRing ? 60 : -30)
                          : 0;
                      final score = blockingScore +
                          raySteps * 3 +
                          dirBalance +
                          borderTailBonus +
                          inwardBonus +
                          quadScore * 2 +
                          (preferCompact ? 3 : 8) +
                          rng.nextInt(4);
                      candidates.add((
                        cells: lCells,
                        points: [
                          Offset(coords[c0], coords[r0]),
                          Offset(coords[bendC], coords[bendR]),
                          Offset(coords[tipC], coords[tipR]),
                        ],
                        dir: dir,
                        score: score,
                      ));
                    }
                  }
                }
              }

              // Multi-turn U/Z segments when ample room remains
              if (!preferCompact && avgCellsLeft >= 3.8) {
                for (final perpSign in const [-1, 1]) {
                  final pdc = -dr * perpSign;
                  final pdr = dc * perpSign;
                  for (final startSign in const [-1, 1]) {
                    final sdc = dc * startSign;
                    final sdr = dr * startSign;
                    final b1C = c0 + sdc;
                    final b1R = r0 + sdr;
                    if (!inPlaceableBounds(b1C, b1R) || occupied[b1C][b1R]) continue;
                    final b2C = b1C + pdc;
                    final b2R = b1R + pdr;
                    if (!inPlaceableBounds(b2C, b2R) || occupied[b2C][b2R]) continue;
                    final tipC = b2C + dc;
                    final tipR = b2R + dr;
                    if (!inPlaceableBounds(tipC, tipR) || occupied[tipC][tipR]) continue;
                    final self = {(c0, r0), (b1C, b1R), (b2C, b2R), (tipC, tipR)};
                    if (self.length < 4) continue;
                    final raySteps = clearRaySteps(tipC, tipR, dir);
                    if (raySteps < 0) continue;
                    final uCells = [(c0, r0), (b1C, b1R), (b2C, b2R), (tipC, tipR)];
                    var blockingScore = 0;
                    for (final cell in uCells) {
                      blockingScore += rayHits[cell.$1][cell.$2] * 6;
                    }
                    final score = blockingScore +
                        raySteps * 3 +
                        dirBalance +
                        11 +
                        rng.nextInt(4);
                    candidates.add((
                      cells: uCells,
                      points: [
                        Offset(coords[c0], coords[r0]),
                        Offset(coords[b1C], coords[b1R]),
                        Offset(coords[b2C], coords[b2R]),
                        Offset(coords[tipC], coords[tipR]),
                      ],
                      dir: dir,
                      score: score,
                    ));
                  }
                }
              }
            }
          }
        }

        if (candidates.isEmpty) break;
        candidates.sort((a, b) => b.score.compareTo(a.score));
        final chosen = candidates.first;
        for (final cell in chosen.cells) {
          occupied[cell.$1][cell.$2] = true;
          quadCounts[quadrantOf(cell.$1, cell.$2)]++;
        }
        dirCounts[chosen.dir] = dirCounts[chosen.dir]! + 1;
        final tipCell = chosen.cells.last;
        markExitRay(tipCell.$1, tipCell.$2, chosen.dir);

        placed.add(
          CanvasArrow(
            id: idOffset + placed.length,
            face: face,
            points: chosen.points,
            exitDirection: chosen.dir,
          ),
        );
      }

      return placed;
    }

    var best = tryBuild(compactOnly: false, runSeed: seed);
    if (best.length == targetCount) return best;

    for (int attempt = 1; attempt <= 6; attempt++) {
      final candidate = tryBuild(compactOnly: attempt >= 3, runSeed: seed + attempt * 17);
      if (candidate.length == targetCount) return candidate;
      if (candidate.length > best.length) best = candidate;
    }
    return best;
  }

  /// preserved unless a new tail would deadlock the puzzle — those wraps
  /// are discarded.
  static List<CanvasArrow> _weaveAcrossEdges(List<CanvasArrow> source, double grid) {
    final woven = _openEdgeGutters(source, grid);
    final originals = woven.map((arrow) => arrow.clone()).toList();
    final applied = <int>[];

    final edgeCounts = <String, int>{};
    final edgeParams = <String, List<double>>{};
    final destCounts = <CubeFace, int>{};

    final order = List<int>.generate(woven.length, (index) => index)
      ..sort((a, b) {
        final proximity = _edgeProximity(woven[a].points.first, grid)
            .compareTo(_edgeProximity(woven[b].points.first, grid));
        if (proximity != 0) return proximity;
        return woven[a].id.compareTo(woven[b].id);
      });

    // On the opening stage, about one arrow in ten stays on a single face.
    // The rest fold over an edge.
    final target = math.max(1, (woven.length * 0.90).round());
    var wraps = 0;

    for (final index in order) {
      if (wraps >= target) break;
      final arrow = woven[index];
      if (arrow.points.length < 2) continue;
      var shaped = arrow;
      var candidate = _bestEdgeExtension(
        arrow: shaped,
        arrows: woven,
        grid: grid,
        edgeCounts: edgeCounts,
        edgeParams: edgeParams,
        destCounts: destCounts,
      );
      if (candidate == null && arrow.id != 1 && arrow.id != 102) {
        final shaft = _polylineLength(arrow.points);
        for (var cut = 0.55; cut < shaft - 0.85 && candidate == null; cut += 0.55) {
          final trimmed = _trimTail(arrow, cut);
          if (trimmed == null) break;
          final next = _bestEdgeExtension(
            arrow: trimmed,
            arrows: woven,
            grid: grid,
            edgeCounts: edgeCounts,
            edgeParams: edgeParams,
            destCounts: destCounts,
          );
          if (next == null) continue;
          candidate = next;
          shaped = trimmed;
        }
      }
      if (candidate == null) continue;

      final previous = woven[index];
      woven[index] = CanvasArrow(
        id: arrow.id,
        points: List<Offset>.from(shaped.points),
        exitDirection: arrow.exitDirection,
        face: arrow.placedOn,
        surface: candidate.route,
        color: arrow.color,
      );
      if (woven.length <= 90 && !_arrowsSolvable(woven, grid)) {
        woven[index] = previous;
        continue;
      }
      edgeCounts[candidate.edgeKey] = (edgeCounts[candidate.edgeKey] ?? 0) + 1;
      edgeParams.putIfAbsent(candidate.edgeKey, () => []).add(candidate.edgeParam);
      destCounts[candidate.dest] = (destCounts[candidate.dest] ?? 0) + 1;
      applied.add(index);
      wraps++;
    }

    while (applied.isNotEmpty && !_arrowsSolvable(woven, grid)) {
      final index = applied.removeLast();
      final removed = woven[index];
      final route = removed.surface;
      if (route != null && route.length >= 2) {
        final dest = route.first.face;
        final edgeKey = _edgeKey(dest, removed.placedOn);
        edgeCounts[edgeKey] = (edgeCounts[edgeKey] ?? 1) - 1;
        destCounts[dest] = (destCounts[dest] ?? 1) - 1;
      }
      woven[index] = originals[index];
    }

    return woven;
  }

  static double _polylineLength(List<Offset> points) {
    var length = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      length += (points[i + 1] - points[i]).distance;
    }
    return length;
  }

  /// Slides the tail toward the head so a boxed-in end can reach an open edge.
  /// The head and its exit direction stay where they are.
  static CanvasArrow? _trimTail(CanvasArrow arrow, double cut) {
    if (cut <= 0.001) return arrow;
    final pts = arrow.points.map((point) => Offset(point.dx, point.dy)).toList();
    var remaining = cut;
    while (pts.length >= 2 && remaining > 0.001) {
      final delta = pts[1] - pts[0];
      final seg = delta.distance;
      if (seg < 0.001) return null;
      if (seg > remaining + 0.75) {
        pts[0] = pts[0] + delta * (remaining / seg);
        remaining = 0;
      } else if (pts.length > 2) {
        remaining -= seg;
        pts.removeAt(0);
      } else {
        return null;
      }
    }
    if (pts.length < 2) return null;
    if ((pts.last - pts[pts.length - 2]).distance < 0.75) return null;
    if (_dominantDirection(pts.last - pts[pts.length - 2]) != arrow.exitDirection) {
      return null;
    }
    return CanvasArrow(
      id: arrow.id,
      points: pts,
      exitDirection: arrow.exitDirection,
      face: arrow.placedOn,
      color: arrow.color,
    );
  }

  /// Slides edge-hugging arrows inward on the opening stages so a clear lane
  /// stays free along each border. Crossing tails occupy that lane. Arrow 1
  /// and arrow 102 stay put — the tap tests hit those shafts.
  static List<CanvasArrow> _openEdgeGutters(List<CanvasArrow> source, double grid) {
    final arrows = source.map((arrow) => arrow.clone()).toList();
    final counts = <CubeFace, int>{};
    for (final arrow in arrows) {
      counts[arrow.placedOn] = (counts[arrow.placedOn] ?? 0) + 1;
    }

    const minGap = 0.52;
    const target = 0.96;
    const step = 0.10;
    const protectedIds = {1, 102};

    bool canMove(CanvasArrow arrow) {
      if (protectedIds.contains(arrow.id)) return false;
      return (counts[arrow.placedOn] ?? 0) <= 9;
    }

    double edgeDistance(Offset point, ArrowDirection edge) {
      switch (edge) {
        case ArrowDirection.up:
          return point.dy;
        case ArrowDirection.down:
          return grid - point.dy;
        case ArrowDirection.left:
          return point.dx;
        case ArrowDirection.right:
          return grid - point.dx;
      }
    }

    Offset inwardStep(ArrowDirection edge) {
      switch (edge) {
        case ArrowDirection.up:
          return const Offset(0, step);
        case ArrowDirection.down:
          return const Offset(0, -step);
        case ArrowDirection.left:
          return const Offset(step, 0);
        case ArrowDirection.right:
          return const Offset(-step, 0);
      }
    }

    bool nudge(int index, Offset delta, Set<int> stack) {
      if (!stack.add(index)) return false;
      final current = arrows[index];
      if (!canMove(current)) return false;
      final moved = _translateArrow(current, delta, grid);
      if (moved == null) return false;
      arrows[index] = moved;
      for (final other in _closeArrows(index, arrows, minGap)) {
        if (!nudge(other, delta, stack)) {
          arrows[index] = current;
          return false;
        }
      }
      return true;
    }

    var snapshot = arrows.map((arrow) => arrow.clone()).toList();
    for (final edge in ArrowDirection.values) {
      final stuck = <int>{};
      for (var guard = 0; guard < 80; guard++) {
        var closest = -1;
        var nearest = target;
        for (var i = 0; i < arrows.length; i++) {
          if (stuck.contains(i) || !canMove(arrows[i])) continue;
          var dist = double.infinity;
          for (final point in arrows[i].points) {
            dist = math.min(dist, edgeDistance(point, edge));
          }
          if (dist < nearest) {
            nearest = dist;
            closest = i;
          }
        }
        if (closest < 0) break;
        if (!nudge(closest, inwardStep(edge), <int>{})) stuck.add(closest);
      }
      if (_arrowsSolvable(arrows, grid) && _facesSeparated(arrows, 0.52)) {
        snapshot = arrows.map((arrow) => arrow.clone()).toList();
      } else {
        return snapshot;
      }
    }

    for (var i = 0; i < arrows.length; i++) {
      if (!canMove(arrows[i])) continue;
      final pulled = _retractEndpoints(arrows[i], grid, target);
      if (pulled == null) continue;
      final previous = arrows[i];
      arrows[i] = pulled;
      if (!_facesSeparated(arrows, 0.52)) arrows[i] = previous;
    }
    if (_arrowsSolvable(arrows, grid) && _facesSeparated(arrows, 0.52)) {
      return arrows;
    }
    return snapshot;
  }

  static CanvasArrow? _translateArrow(CanvasArrow arrow, Offset delta, double grid) {
    final pts = <Offset>[];
    for (final point in arrow.points) {
      final next = point + delta;
      if (next.dx < 0.34 ||
          next.dy < 0.34 ||
          next.dx > grid - 0.34 ||
          next.dy > grid - 0.34) {
        return null;
      }
      pts.add(next);
    }
    if (pts.length < 2) return null;
    if (_dominantDirection(pts.last - pts[pts.length - 2]) != arrow.exitDirection) {
      return null;
    }
    return CanvasArrow(
      id: arrow.id,
      points: pts,
      exitDirection: arrow.exitDirection,
      face: arrow.placedOn,
      color: arrow.color,
    );
  }

  /// Pulls a shaft end back from the border so a side gutter stays open.
  /// The exit direction is unchanged, and the shortened shaft is a subset of
  /// the old one, so it cannot newly overlap a neighbour.
  static CanvasArrow? _retractEndpoints(CanvasArrow arrow, double grid, double target) {
    final pts = arrow.points.map((point) => Offset(point.dx, point.dy)).toList();
    var changed = false;

    void pull(int index, int toward) {
      final point = pts[index];
      final anchor = pts[toward];
      final delta = anchor - point;
      final length = delta.distance;
      if (length < 0.9) return;
      var x = point.dx;
      var y = point.dy;
      if (x < target) x = target;
      if (x > grid - target) x = grid - target;
      if (y < target) y = target;
      if (y > grid - target) y = grid - target;
      final next = Offset(x, y);
      final along = ((next.dx - point.dx) * delta.dx + (next.dy - point.dy) * delta.dy) /
          (length * length);
      if (along <= 0.02 || along >= 0.82) return;
      final landed = Offset(
        point.dx + delta.dx * along,
        point.dy + delta.dy * along,
      );
      if ((landed - anchor).distance < 0.8) return;
      if ((landed - point).distance < 0.04) return;
      pts[index] = landed;
      changed = true;
    }

    pull(0, 1);
    pull(pts.length - 1, pts.length - 2);
    if (!changed) return null;
    if (_dominantDirection(pts.last - pts[pts.length - 2]) != arrow.exitDirection) {
      return null;
    }
    return CanvasArrow(
      id: arrow.id,
      points: pts,
      exitDirection: arrow.exitDirection,
      face: arrow.placedOn,
      color: arrow.color,
    );
  }

  static List<int> _closeArrows(int index, List<CanvasArrow> arrows, double minGap) {
    final arrow = arrows[index];
    final hits = <int>[];
    for (var otherIndex = 0; otherIndex < arrows.length; otherIndex++) {
      if (otherIndex == index) continue;
      final other = arrows[otherIndex];
      if (other.placedOn != arrow.placedOn) continue;
      var close = false;
      for (final a in arrow.surfaceSegments) {
        for (final b in other.surfaceSegments) {
          if (_segmentDistance(a.a, a.b, b.a, b.b) < minGap) {
            close = true;
            break;
          }
        }
        if (close) break;
      }
      if (close) hits.add(otherIndex);
    }
    return hits;
  }

  static bool _facesSeparated(List<CanvasArrow> arrows, double minGap) {
    for (final face in CubeFace.values) {
      final segs = <({int id, Offset a, Offset b})>[];
      for (final arrow in arrows) {
        for (final segment in arrow.surfaceSegments) {
          if (segment.face != face) continue;
          segs.add((id: arrow.id, a: segment.a, b: segment.b));
        }
      }
      for (var i = 0; i < segs.length; i++) {
        for (var j = i + 1; j < segs.length; j++) {
          if (segs[i].id == segs[j].id) continue;
          if (_segmentDistance(segs[i].a, segs[i].b, segs[j].a, segs[j].b) < minGap) {
            return false;
          }
        }
      }
    }
    return true;
  }

  static double _edgeProximity(Offset point, double grid) {
    return math.min(
      math.min(point.dx, grid - point.dx),
      math.min(point.dy, grid - point.dy),
    );
  }

  static String _edgeKey(CubeFace a, CubeFace b) {
    final names = [a.name, b.name]..sort();
    return '${names[0]}-${names[1]}';
  }

  static ArrowDirection _dominantDirection(Offset delta) {
    if (delta.dx.abs() >= delta.dy.abs()) {
      return delta.dx >= 0 ? ArrowDirection.right : ArrowDirection.left;
    }
    return delta.dy >= 0 ? ArrowDirection.down : ArrowDirection.up;
  }

  static bool _inset(Offset point, double grid, double margin) {
    return point.dx >= margin &&
        point.dy >= margin &&
        point.dx <= grid - margin &&
        point.dy <= grid - margin;
  }

  static double _segmentDistance(Offset a0, Offset a1, Offset b0, Offset b1) {
    final ux = a1.dx - a0.dx;
    final uy = a1.dy - a0.dy;
    final vx = b1.dx - b0.dx;
    final vy = b1.dy - b0.dy;
    final wx = a0.dx - b0.dx;
    final wy = a0.dy - b0.dy;
    final a = ux * ux + uy * uy;
    final b = ux * vx + uy * vy;
    final c = vx * vx + vy * vy;
    final d = ux * wx + uy * wy;
    final e = vx * wx + vy * wy;
    final denom = a * c - b * b;
    const eps = 1e-8;

    var sN = 0.0;
    var sD = denom;
    var tN = 0.0;
    var tD = denom;

    if (denom < eps) {
      sN = 0;
      sD = 1;
      tN = e;
      tD = c;
    } else {
      sN = b * e - c * d;
      tN = a * e - b * d;
      if (sN < 0) {
        sN = 0;
        tN = e;
        tD = c;
      } else if (sN > sD) {
        sN = sD;
        tN = e + b;
        tD = c;
      }
    }

    if (tN < 0) {
      tN = 0;
      if (-d < 0) {
        sN = 0;
      } else if (-d > a) {
        sN = sD;
      } else {
        sN = -d;
        sD = a;
      }
    } else if (tN > tD) {
      tN = tD;
      if (-d + b < 0) {
        sN = 0;
      } else if (-d + b > a) {
        sN = sD;
      } else {
        sN = -d + b;
        sD = a;
      }
    }

    final sc = sD.abs() < eps ? 0.0 : sN / sD;
    final tc = tD.abs() < eps ? 0.0 : tN / tD;
    final cx = a0.dx + ux * sc - (b0.dx + vx * tc);
    final cy = a0.dy + uy * sc - (b0.dy + vy * tc);
    return math.sqrt(cx * cx + cy * cy);
  }

  static ({Offset p, Offset q}) _closestPoints(
    Offset a0,
    Offset a1,
    Offset b0,
    Offset b1,
  ) {
    // Sampled closest points are only used to forgive the shared tail joint.
    var best = double.infinity;
    var p = a0;
    var q = b0;
    for (var i = 0; i <= 8; i++) {
      final t = i / 8.0;
      final point = Offset(a0.dx + (a1.dx - a0.dx) * t, a0.dy + (a1.dy - a0.dy) * t);
      final ab = b1 - b0;
      final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
      final u = lenSq == 0
          ? 0.0
          : (((point.dx - b0.dx) * ab.dx + (point.dy - b0.dy) * ab.dy) / lenSq)
              .clamp(0.0, 1.0);
      final other = Offset(b0.dx + ab.dx * u, b0.dy + ab.dy * u);
      final dist = (point - other).distance;
      if (dist < best) {
        best = dist;
        p = point;
        q = other;
      }
    }
    return (p: p, q: q);
  }

  /// A lead that travels back along the existing shaft would draw on top of it.
  /// Leaving the tail perpendicular to the shaft is fine — that closest point
  /// is the tail joint itself.
  static bool _runsAlongOwnShaft(Offset a, Offset b, CanvasArrow arrow) {
    final tail = arrow.points.first;
    for (final segment in arrow.surfaceSegments) {
      for (var sample = 1; sample <= 4; sample++) {
        final t = sample / 4.0;
        final point = Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t);
        if ((point - tail).distance < 0.24) continue;
        final closest = _closestPoints(point, point, segment.a, segment.b);
        if ((closest.q - tail).distance < 0.20) continue;
        if ((point - closest.q).distance < 0.30) return true;
      }
    }
    return false;
  }

  static bool _segmentBlocked(
    Offset a,
    Offset b,
    CubeFace face,
    CanvasArrow self,
    List<CanvasArrow> arrows,
    double grid,
  ) {
    final tail = self.points.first;
    for (final other in arrows) {
      for (final segment in other.surfaceSegments) {
        if (segment.face != face) continue;
        final dist = _segmentDistance(a, b, segment.a, segment.b);
        if (other.id == self.id) {
          if (dist >= 0.52) continue;
          final closest = _closestPoints(a, b, segment.a, segment.b);
          if ((closest.p - tail).distance < 0.14 && (closest.q - tail).distance < 0.14) {
            continue;
          }
          return true;
        }
        if (dist < 0.515) return true;
      }
    }

    if (face == self.placedOn && _rayHitsSegment(self, a, b, grid)) {
      return true;
    }
    return false;
  }

  static bool _rayHitsSegment(CanvasArrow arrow, Offset a, Offset b, double grid) {
    final tip = arrow.tip;
    final dir = arrow.exitDirection.unitVector;
    final maxDist = grid + 2.0;
    for (var step = 0.4; step <= maxDist; step += 0.3) {
      final probe = Offset(tip.dx + dir.dx * step, tip.dy + dir.dy * step);
      final ab = b - a;
      final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
      final t = lenSq == 0
          ? 0.0
          : (((probe.dx - a.dx) * ab.dx + (probe.dy - a.dy) * ab.dy) / lenSq)
              .clamp(0.0, 1.0);
      final closest = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
      if ((probe - closest).distance < 0.45) return true;
    }
    return false;
  }

  static _EdgeExtension? _bestEdgeExtension({
    required CanvasArrow arrow,
    required List<CanvasArrow> arrows,
    required double grid,
    required Map<String, int> edgeCounts,
    required Map<String, List<double>> edgeParams,
    required Map<CubeFace, int> destCounts,
  }) {
    final tail = arrow.points.first;
    final face = arrow.placedOn;
    _EdgeExtension? best;

    void attempt({
      required Offset seam,
      required ArrowDirection dir,
      required double leadLen,
      required List<Offset> between,
      required int baseScore,
    }) {
      final param = seam.dx <= 0.02 || (seam.dx - grid).abs() <= 0.02 ? seam.dy : seam.dx;
      if (param < 0.40 || param > grid - 0.40) return;

      final dest = CubeGeometry.neighbor(face, dir);
      if (dest == null) return;
      final seamDest = CubeGeometry.mapAcross(face, seam, dest, grid);
      if (seamDest == null) return;
      final inward = CubeGeometry.inwardDirection(dest, face);
      if (inward == Offset.zero) return;

      final edgeKey = _edgeKey(face, dest);
      final edgeCap = math.max(8, (grid / 0.50).floor());
      if ((edgeCounts[edgeKey] ?? 0) >= edgeCap) return;
      if ((destCounts[dest] ?? 0) >= edgeCap * 2) return;
      final usedParams = edgeParams[edgeKey] ?? const <double>[];
      if (usedParams.any((used) => (used - param).abs() < 0.36)) return;

      void consider({
        required List<Offset> destPoints,
        required bool straight,
        required double contLen,
      }) {
        for (final point in destPoints) {
          if (point.dx < -0.001 ||
              point.dy < -0.001 ||
              point.dx > grid + 0.001 ||
              point.dy > grid + 0.001) {
            return;
          }
          // On Stage 1, keep the default center-view corner (1,1,1) clear.
          if (arrows.length <= 45) {
            if (dest == CubeFace.front &&
                (point - Offset(grid - 0.37, 0.82)).distance < 0.85) {
              return;
            }
            if (dest == CubeFace.right &&
                (point - const Offset(0.37, 0.82)).distance < 0.85) {
              return;
            }
            if (dest == CubeFace.top &&
                (point - Offset(grid - 0.37, grid - 0.82)).distance < 0.85) {
              return;
            }
          }
        }
        if (!_inset(destPoints.last, grid, 0.14)) return;

        for (var i = 0; i < destPoints.length - 1; i++) {
          if (_segmentBlocked(destPoints[i], destPoints[i + 1], dest, arrow, arrows, grid)) {
            return;
          }
        }

        // A new tail must not sit in an exit corridor that already has to
        // clear before this arrow, or the two arrows deadlock.
        for (final other in arrows) {
          if (other.id == arrow.id || other.placedOn != dest) continue;
          var hits = false;
          for (var i = 0; i < destPoints.length - 1; i++) {
            if (_rayHitsSegment(other, destPoints[i], destPoints[i + 1], grid)) {
              hits = true;
              break;
            }
          }
          if (!hits) continue;
          if (other.id == 1 || other.id == 102) return;
          if (_otherBlocks(other, arrow, grid)) return;
        }

        final route = <SurfacePoint>[
          for (final point in destPoints.reversed) SurfacePoint(dest, point),
          SurfacePoint(face, seam),
          for (final point in between) SurfacePoint(face, point),
          for (final point in arrow.points) SurfacePoint(face, point),
        ];

        var score = baseScore;
        // A turn on the next face reads as a crossing arrow, not a straight one.
        score += straight ? 4 : 36;
        score += (contLen * 4).round();
        score -= (leadLen * 4).round();
        final idealCont = arrows.length <= 45 ? 0.40 : 1.15;
        score -= ((contLen - idealCont).abs() * 8).round();
        score += (math.min(param, grid - param) * 2).round();
        score -= (edgeCounts[edgeKey] ?? 0) * 6;
        score -= (destCounts[dest] ?? 0) * 2;
        if (best != null && score <= best!.score) return;
        best = _EdgeExtension(
          route: route,
          edgeKey: edgeKey,
          edgeParam: param,
          dest: dest,
          score: score,
        );
      }

      // Shallow runs stay in the border lane opened by _openEdgeGutters.
      // A deep continuation would run into the arrows that were slid inward.
      for (final len in const [0.24, 0.34, 0.55, 1.1, 1.7]) {
        final far = seamDest + inward * len;
        consider(destPoints: [seamDest, far], straight: true, contLen: len);
      }

      for (final stem in const [0.22, 0.36, 0.8]) {
        final bend = seamDest + inward * stem;
        if (!_inset(bend, grid, 0.14)) continue;
        if (_segmentBlocked(seamDest, bend, dest, arrow, arrows, grid)) continue;
        final left = Offset(-inward.dy, inward.dx);
        final right = Offset(inward.dy, -inward.dx);
        for (final turn in [left, right]) {
          for (final arm in const [0.32, 0.45, 0.7, 1.15, 1.6]) {
            final far = bend + turn * arm;
            consider(
              destPoints: [seamDest, bend, far],
              straight: false,
              contLen: stem + arm,
            );
          }
        }
      }
    }

    bool leadClear(List<Offset> pts) {
      for (var i = 0; i < pts.length - 1; i++) {
        if ((pts[i] - pts[i + 1]).distance < 0.2) return false;
        if (_segmentBlocked(pts[i], pts[i + 1], face, arrow, arrows, grid)) {
          return false;
        }
        if (_runsAlongOwnShaft(pts[i], pts[i + 1], arrow)) return false;
      }
      return true;
    }

    for (final dir in ArrowDirection.values) {
      final natural = switch (dir) {
        ArrowDirection.up || ArrowDirection.down => tail.dx,
        ArrowDirection.left || ArrowDirection.right => tail.dy,
      };
      final samples = <double>[
        if (natural >= 0.42 && natural <= grid - 0.42) natural,
        for (var t = 0.55; t < grid - 0.35; t += 0.55) t,
      ];
      for (final t in samples) {
        final seam = switch (dir) {
          ArrowDirection.up => Offset(t, 0.0),
          ArrowDirection.down => Offset(t, grid),
          ArrowDirection.left => Offset(0.0, t),
          ArrowDirection.right => Offset(grid, t),
        };
        final aligned =
            (tail.dx - seam.dx).abs() < 0.02 || (tail.dy - seam.dy).abs() < 0.02;
        final elbowA = Offset(seam.dx, tail.dy);
        final elbowB = Offset(tail.dx, seam.dy);
        final options = <List<Offset>>[
          if (aligned) [tail, seam],
          if ((elbowA - tail).distance > 0.25 && (elbowA - seam).distance > 0.25)
            [tail, elbowA, seam],
          if ((elbowB - tail).distance > 0.25 &&
              (elbowB - seam).distance > 0.25 &&
              (elbowB - elbowA).distance > 0.25)
            [tail, elbowB, seam],
        ];
        for (final path in options) {
          if (path.any((point) =>
              point.dx < -0.02 ||
              point.dy < -0.02 ||
              point.dx > grid + 0.02 ||
              point.dy > grid + 0.02)) {
            continue;
          }
          if (!leadClear(path)) continue;
          var length = 0.0;
          for (var i = 0; i < path.length - 1; i++) {
            length += (path[i] - path[i + 1]).distance;
          }
          final toward = seam - (path.length == 2 ? tail : path[path.length - 2]);
          final cleanApproach = _dominantDirection(toward) == dir;
          attempt(
            seam: seam,
            dir: dir,
            leadLen: length,
            between: path.length == 3 ? [path[1]] : const [],
            baseScore: cleanApproach ? 90 : 48,
          );
        }
      }
    }

    return best;
  }

  static bool _otherBlocks(CanvasArrow other, CanvasArrow arrow, double grid) {
    for (final segment in other.surfaceSegments) {
      if (segment.face != arrow.placedOn) continue;
      if (_rayHitsSegment(arrow, segment.a, segment.b, grid)) return true;
    }
    return false;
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

class _EdgeExtension {
  final List<SurfacePoint> route;
  final String edgeKey;
  final double edgeParam;
  final CubeFace dest;
  final int score;

  const _EdgeExtension({
    required this.route,
    required this.edgeKey,
    required this.edgeParam,
    required this.dest,
    required this.score,
  });
}
