import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import '../models/puzzle_level.dart';

/// Six-faced arrow cube. Reuses the flat board's path test, blocked-arrow
/// approach, and snake-exit animation, and draws every face in perspective.
class PuzzleBoard extends StatefulWidget {
  final int levelId;
  final int gridCols;
  final int gridRows;
  final List<CanvasArrow> arrows;
  final List<MazeWall> walls;
  final Function(CanvasArrow arrow, bool isClear) onArrowTap;
  final Offset parallax;

  const PuzzleBoard({
    super.key,
    this.levelId = 1,
    required this.gridCols,
    required this.gridRows,
    required this.arrows,
    this.walls = const [],
    required this.onArrowTap,
    this.parallax = Offset.zero,
  });

  @override
  State<PuzzleBoard> createState() => _PuzzleBoardState();
}

class _ExitingArrow {
  final CanvasArrow arrow;
  final double totalDistance;
  final double duration;
  double progress = 0.0;

  _ExitingArrow({
    required this.arrow,
    required this.totalDistance,
    required this.duration,
  });
}

/// A blocked arrow sliding toward the shaft in its way, then back home.
class _BumpingArrow {
  final CanvasArrow arrow;
  final double travel;
  final double duration;
  double progress = 0.0;

  _BumpingArrow({
    required this.arrow,
    required this.travel,
    required this.duration,
  });
}

class _PuzzleBoardState extends State<PuzzleBoard>
    with TickerProviderStateMixin {
  static const double _restYaw = -0.72;
  static const double _restPitch = 0.50;
  static const double _defaultZoomOffset = 0.014;
  static const double _minZoomOffset = -0.50;
  static const double _maxZoomOffset = 1.5;
  // 20% faster than the original 700ms exit duration (700 / 1.2 ≈ 583ms).
  static const double _exitDurationSeconds = 0.700 / 1.20;

  int? _pressedArrowId;
  final Set<int> _highlightedArrowIds = {};
  CanvasArrow? _pendingOutcomeArrow;

  /// Set only after a 0.5s hold. Draws the exit line and recolors the arrow.
  int? _heldArrowId;
  Timer? _holdPreviewTimer;

  late final AnimationController _pressController;
  late final Animation<double> _pressAnimation;

  final Map<int, _ExitingArrow> _exitingArrows = {};
  late final Ticker _exitTicker;
  Duration? _exitLast;

  final Map<int, _BumpingArrow> _bumpingArrows = {};
  late final Ticker _bumpTicker;
  Duration? _bumpLast;

  late _Quat _orientation = _Quat.axisAngle(const _Vec3(1, 0, 0), _restPitch)
      .multiplied(_Quat.axisAngle(const _Vec3(0, 1, 0), _restYaw));
  double _yawVelocity = 0;
  double _pitchVelocity = 0;
  double _zoomOffset = _defaultZoomOffset;
  bool _introActive = false;
  late _Quat _introFrom;
  late final AnimationController _introController;
  double get _zoom {
    final base = 1.0 + _zoomOffset;
    if (!_introActive) return base;
    final t = Curves.easeInOut.transform(_introController.value);
    return base * (0.88 + 0.12 * t);
  }

  late final Ticker _spinTicker;
  Duration? _spinLast;

  int? _activePointer;
  Offset _downPos = Offset.zero;
  Offset _lastPos = Offset.zero;
  DateTime _lastMoveTime = DateTime.fromMillisecondsSinceEpoch(0);
  bool _dragged = false;
  final Map<int, Offset> _pointers = {};
  double? _lastPinchDistance;
  Offset? _lastPinchCenter;
  double? _lastPinchAngle;
  bool _pinched = false;

  @override
  void initState() {
    super.initState();

    _pressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 95),
      reverseDuration: const Duration(milliseconds: 95),
    );

    _pressAnimation = Tween<double>(begin: 1.0, end: 1.02).animate(
      CurvedAnimation(
        parent: _pressController,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInOutCubic,
      ),
    );

    _pressController.addStatusListener((status) {
      if (status == AnimationStatus.dismissed) {
        final pending = _pendingOutcomeArrow;
        _pendingOutcomeArrow = null;
        if (mounted) {
          setState(() {
            _pressedArrowId = null;
          });
        } else {
          _pressedArrowId = null;
        }
        if (pending != null && mounted) {
          _triggerArrowOutcome(pending);
        }
      }
    });

    _exitTicker = createTicker(_onExitTick);
    _bumpTicker = createTicker(_onBumpTick);
    _spinTicker = createTicker(_onSpinTick);
    _introController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _introController.addStatusListener((status) {
      if (status == AnimationStatus.completed && _introActive && mounted) {
        setState(() {
          _introActive = false;
        });
      }
    });
    _playIntro();
  }

  _Quat get _restOrientation {
    return _Quat.axisAngle(const _Vec3(1, 0, 0), _restPitch)
        .multiplied(_Quat.axisAngle(const _Vec3(0, 1, 0), _restYaw));
  }

  void _playIntro() {
    _introFrom = _Quat.axisAngle(const _Vec3(0, 0, 1), 0.22)
        .multiplied(_Quat.axisAngle(const _Vec3(1, 0, 0), 0.4))
        .multiplied(_Quat.axisAngle(const _Vec3(0, 1, 0), 1.7))
        .multiplied(_restOrientation)
        .normalized();
    _orientation = _restOrientation;
    _yawVelocity = 0;
    _pitchVelocity = 0;
    _zoomOffset = _defaultZoomOffset;
    _spinTicker.stop();
    _spinLast = null;
    _introActive = true;
    _introController.forward(from: 0);
  }

  _Quat get _displayOrientation {
    if (!_introActive) return _orientation;
    final t = Curves.easeInOut.transform(_introController.value);
    return _introFrom.slerp(_orientation, t);
  }

  /// 0 hides the arrow. 1 means it has landed on its mark.
  double _arrowArrival(int index, int count) {
    if (!_introActive) return 1;
    final phase = ((_introController.value - 0.04) / 0.72).clamp(0.0, 1.0);
    if (phase <= 0) return 0;
    final stagger = count <= 1 ? 0.0 : (index / (count - 1)) * 0.1;
    final local = ((phase - stagger) / (1.0 - stagger)).clamp(0.0, 1.0);
    return Curves.easeInOut.transform(local);
  }

  void _onBumpTick(Duration elapsed) {
    final previous = _bumpLast;
    _bumpLast = elapsed;
    if (previous == null || _bumpingArrows.isEmpty) return;

    final dt = (elapsed - previous).inMicroseconds / 1e6;
    if (dt <= 0) return;

    final finished = <int>[];
    setState(() {
      for (final entry in _bumpingArrows.entries) {
        final item = entry.value;
        item.progress = (item.progress + dt / item.duration).clamp(0.0, 1.0);
        if (item.progress >= 1.0) {
          item.arrow.exitDistance = 0.0;
          finished.add(entry.key);
        } else {
          final distance = _bumpedDistance(item.progress, item.travel);
          item.arrow.exitDistance = distance <= 0.0005 ? 0.0 : distance;
        }
      }
      for (final id in finished) {
        _bumpingArrows.remove(id);
      }
      if (_bumpingArrows.isEmpty) {
        _bumpTicker.stop();
        _bumpLast = null;
      }
    });
  }

  /// Move forward to the stop, then snap back and settle on the original pose.
  /// The distance stays at or above zero, so the arrow never steps backward.
  double _bumpedDistance(double t, double travel) {
    const attack = 0.34;
    final time = t.clamp(0.0, 1.0);
    if (time <= attack) {
      return travel * Curves.easeOutCubic.transform(time / attack);
    }
    final u = (time - attack) / (1.0 - attack);
    final pull = math.exp(-2.4 * u) * math.cos(u * math.pi * 0.5);
    return travel * pull.clamp(0.0, 1.0);
  }

  void _onExitTick(Duration elapsed) {
    final previous = _exitLast;
    _exitLast = elapsed;
    if (previous == null || _exitingArrows.isEmpty) return;

    final dt = (elapsed - previous).inMicroseconds / 1e6;
    if (dt <= 0) return;

    final completedIds = <int>[];
    setState(() {
      for (final entry in _exitingArrows.entries) {
        final item = entry.value;
        item.progress = (item.progress + dt / item.duration).clamp(0.0, 1.0);
        if (item.progress >= 1.0) {
          item.arrow.isExited = true;
          item.arrow.exitDistance = 0.0;
          completedIds.add(entry.key);
        } else {
          final eased = Curves.easeInOutQuad.transform(item.progress);
          item.arrow.exitDistance = eased * item.totalDistance;
        }
      }
      for (final id in completedIds) {
        _exitingArrows.remove(id);
      }
      if (_exitingArrows.isEmpty) {
        _exitTicker.stop();
        _exitLast = null;
      }
    });
  }

  @override
  void didUpdateWidget(PuzzleBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final levelChanged = oldWidget.levelId != widget.levelId;
    final arrowsReplaced = !identical(oldWidget.arrows, widget.arrows);
    if (!levelChanged && !arrowsReplaced) return;

    _exitingArrows.clear();
    _exitTicker.stop();
    _exitLast = null;
    _clearBumps();
    _highlightedArrowIds.clear();
    _pendingOutcomeArrow = null;
    _pressedArrowId = null;
    _holdPreviewTimer?.cancel();
    _holdPreviewTimer = null;
    _heldArrowId = null;
    _pressController.reset();

    _playIntro();

    if (levelChanged) {
      _pointers.clear();
      _lastPinchDistance = null;
      _lastPinchCenter = null;
      _lastPinchAngle = null;
      _pinched = false;
      _spinTicker.stop();
      _spinLast = null;
    }
  }

  @override
  void dispose() {
    _holdPreviewTimer?.cancel();
    _spinTicker.dispose();
    _bumpTicker.dispose();
    _exitTicker.dispose();
    _pressController.dispose();
    _introController.dispose();
    super.dispose();
  }

  void _clearBumps() {
    for (final item in _bumpingArrows.values) {
      if (!_exitingArrows.containsKey(item.arrow.id)) {
        item.arrow.exitDistance = 0.0;
      }
    }
    _bumpingArrows.clear();
    if (_bumpTicker.isActive) {
      _bumpTicker.stop();
    }
    _bumpLast = null;
  }

  void _onSpinTick(Duration elapsed) {
    final previous = _spinLast;
    _spinLast = elapsed;
    if (previous == null) return;

    final rawDt = (elapsed - previous).inMicroseconds / 1e6;
    if (rawDt <= 0) return;
    final dt = math.min(rawDt, 0.05);

    _yawVelocity *= math.exp(-3.6 * dt);
    _pitchVelocity *= math.exp(-3.6 * dt);

    if (_yawVelocity.abs() < 0.02 && _pitchVelocity.abs() < 0.02) {
      _yawVelocity = 0;
      _pitchVelocity = 0;
      _spinTicker.stop();
      _spinLast = null;
      return;
    }

    setState(() {
      _spinBy(_yawVelocity * dt, _pitchVelocity * dt);
    });
  }

  ({double distance, Offset center, double angle})? _currentPinchState() {
    if (_pointers.length < 2) return null;
    final positions = _pointers.values.take(2).toList();
    final diff = positions[1] - positions[0];
    return (
      distance: diff.distance,
      center: (positions[0] + positions[1]) * 0.5,
      angle: math.atan2(diff.dy, diff.dx),
    );
  }

  double _wrapAngleDelta(double delta) {
    while (delta > math.pi) {
      delta -= 2 * math.pi;
    }
    while (delta < -math.pi) {
      delta += 2 * math.pi;
    }
    return delta;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (_introActive) return;
    if (event is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(event, (signal) {
        if (signal is PointerScrollEvent && mounted) {
          final factor = math.exp(-signal.scrollDelta.dy * 0.0015);
          setState(() {
            _zoomOffset =
                (_zoom * factor - 1.0).clamp(_minZoomOffset, _maxZoomOffset);
          });
        }
      });
    }
  }

  void _flushPendingPressOutcome() {
    final pending = _pendingOutcomeArrow;
    _pendingOutcomeArrow = null;
    _pressedArrowId = null;
    _pressController.reset();
    if (pending != null) {
      _triggerArrowOutcome(pending);
    }
  }

  void _scheduleHoldPreview(int arrowId) {
    _holdPreviewTimer?.cancel();
    _holdPreviewTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted || _dragged || _pinched || _activePointer == null) return;
      setState(() => _heldArrowId = arrowId);
    });
  }

  void _clearHeldArrow() {
    _holdPreviewTimer?.cancel();
    _holdPreviewTimer = null;
    if (_heldArrowId == null) return;
    _heldArrowId = null;
    if (mounted) setState(() {});
  }

  void _cancelPressVisual() {
    _pendingOutcomeArrow = null;
    _clearHeldArrow();
    if (_pressController.value > 0.0) {
      _pressController.reverse();
    } else if (_pressedArrowId != null) {
      setState(() {
        _pressedArrowId = null;
      });
    }
  }

  void _onPointerDown(PointerDownEvent event, Size size) {
    if (_introActive) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 1) {
      if (_pendingOutcomeArrow != null) {
        _flushPendingPressOutcome();
      }
      _activePointer = event.pointer;
      _downPos = event.localPosition;
      _lastPos = event.localPosition;
      _lastMoveTime = DateTime.now();
      _dragged = false;
      _pinched = false;
      _yawVelocity = 0;
      _pitchVelocity = 0;
      _spinTicker.stop();
      _spinLast = null;

      final hit = _pickArrow(event.localPosition, size);
      // Scaling a blocked arrow around its center shifts the tail backward,
      // then the release pulls the head backward before the bounce.
      if (hit != null && _isPathClear(hit)) {
        setState(() {
          _pressedArrowId = hit.id;
        });
        _pressController.forward(from: 0.0);
      }
      if (hit != null) {
        _scheduleHoldPreview(hit.id);
      }
    } else {
      _cancelPressVisual();
      _activePointer = null;
      _dragged = true;
      _pinched = true;
      _yawVelocity = 0;
      _pitchVelocity = 0;
      _spinTicker.stop();
      _spinLast = null;
      _lastMoveTime = DateTime.now();
      final pinch = _currentPinchState();
      _lastPinchDistance = pinch?.distance;
      _lastPinchCenter = pinch?.center;
      _lastPinchAngle = pinch?.angle;
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_pointers.containsKey(event.pointer)) {
      _pointers[event.pointer] = event.localPosition;
    }

    if (_pointers.length >= 2) {
      _cancelPressVisual();
      final pinch = _currentPinchState();
      if (pinch == null) return;

      final now = DateTime.now();
      final dt = now.difference(_lastMoveTime).inMicroseconds / 1e6;

      var newZoomOffset = _zoomOffset;
      if (_lastPinchDistance != null &&
          _lastPinchDistance! > 1.0 &&
          pinch.distance > 1.0) {
        newZoomOffset = (_zoom * (pinch.distance / _lastPinchDistance!) - 1.0)
            .clamp(_minZoomOffset, _maxZoomOffset);
      }

      final centerDelta = _lastPinchCenter != null
          ? pinch.center - _lastPinchCenter!
          : Offset.zero;
      final rollDelta = (_lastPinchAngle != null && pinch.distance > 12.0)
          ? -_wrapAngleDelta(pinch.angle - _lastPinchAngle!)
          : 0.0;

      setState(() {
        _zoomOffset = newZoomOffset;
        if (centerDelta != Offset.zero || rollDelta.abs() > 0.0005) {
          _spinBy(
            centerDelta.dx * 0.012,
            centerDelta.dy * 0.010,
            rollDelta: rollDelta,
          );
        }
      });

      if (dt > 0.001 && dt < 0.05 && centerDelta != Offset.zero) {
        final yawInst =
            (centerDelta.dx * 0.012 / dt).clamp(-4.0, 4.0).toDouble();
        final pitchInst =
            (centerDelta.dy * 0.010 / dt).clamp(-3.4, 3.4).toDouble();
        _yawVelocity = _yawVelocity * 0.45 + yawInst * 0.55;
        _pitchVelocity = _pitchVelocity * 0.45 + pitchInst * 0.55;
      }

      _lastPinchDistance = pinch.distance;
      _lastPinchCenter = pinch.center;
      _lastPinchAngle = pinch.angle;
      _lastMoveTime = now;
      return;
    }

    if (event.pointer != _activePointer) return;

    final now = DateTime.now();
    final delta = event.localPosition - _lastPos;
    if (!_dragged && (event.localPosition - _downPos).distance > 8) {
      _dragged = true;
      _cancelPressVisual();
    }

    if (_dragged) {
      final dt = now.difference(_lastMoveTime).inMicroseconds / 1e6;
      setState(() {
        _spinBy(delta.dx * 0.012, delta.dy * 0.010);
      });
      if (dt > 0.001 && dt < 0.05) {
        final yawInst = (delta.dx * 0.012 / dt).clamp(-4.0, 4.0).toDouble();
        final pitchInst = (delta.dy * 0.010 / dt).clamp(-3.4, 3.4).toDouble();
        _yawVelocity = _yawVelocity * 0.45 + yawInst * 0.55;
        _pitchVelocity = _pitchVelocity * 0.45 + pitchInst * 0.55;
      }
    }

    _lastPos = event.localPosition;
    _lastMoveTime = now;
  }

  void _onPointerUp(PointerUpEvent event, Size size) {
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) {
      _lastPinchDistance = null;
      _lastPinchCenter = null;
      _lastPinchAngle = null;
    }
    if (_pointers.length == 1 && _pinched) {
      // Hand off cleanly to the remaining finger without triggering a false tap.
      final remaining = _pointers.entries.first;
      _activePointer = remaining.key;
      _lastPos = remaining.value;
      _lastMoveTime = DateTime.now();
      return;
    }
    if (_pinched) {
      if (_pointers.isEmpty) {
        _pinched = false;
        if (_yawVelocity.abs() > 0.18 || _pitchVelocity.abs() > 0.18) {
          _spinLast = null;
          _spinTicker.start();
        }
      }
      return;
    }
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    // A hold that already showed the direction preview is not a tap.
    final suppressTap = _heldArrowId != null;
    _clearHeldArrow();
    if (suppressTap) {
      _cancelPressVisual();
      return;
    }
    if (!_dragged) {
      _handleTap(_downPos, size);
      return;
    }
    if (_yawVelocity.abs() > 0.18 || _pitchVelocity.abs() > 0.18) {
      _spinLast = null;
      _spinTicker.start();
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _cancelPressVisual();
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) {
      _lastPinchDistance = null;
      _lastPinchCenter = null;
      _lastPinchAngle = null;
    }
    if (_pointers.length == 1 && _pinched) {
      final remaining = _pointers.entries.first;
      _activePointer = remaining.key;
      _lastPos = remaining.value;
      _lastMoveTime = DateTime.now();
      return;
    }
    if (_pointers.isEmpty) {
      _pinched = false;
    }
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _yawVelocity = 0;
    _pitchVelocity = 0;
  }

  /// Corridor test along the head face. A blocking shaft can belong to an
  /// arrow whose head is on this face or to a tail that crossed onto it.
  bool _isPathClear(CanvasArrow arrow) {
    final tip = arrow.tip;
    final dir = arrow.exitDirection.unitVector;
    final maxDist = math.max(widget.gridCols, widget.gridRows) + 2.0;
    final face = arrow.placedOn;

    for (double step = 0.4; step <= maxDist; step += 0.3) {
      final probe = Offset(tip.dx + dir.dx * step, tip.dy + dir.dy * step);

      for (final other in widget.arrows) {
        if (other.id == arrow.id ||
            other.isExited ||
            _exitingArrows.containsKey(other.id)) {
          continue;
        }

        for (final segment in other.surfaceSegments) {
          if (segment.face != face) continue;
          if (_distanceToSegment(probe, segment.a, segment.b) < 0.45) {
            return false;
          }
        }
      }
    }
    return true;
  }

  /// How far the tip can travel before it would touch the arrow in front.
  ///
  /// The stop leaves a gap wider than the drawn head, so the two arrows never
  /// meet. The result is never negative.
  double _distanceUntilBlocked(CanvasArrow arrow) {
    final tip = arrow.tip;
    final dir = arrow.exitDirection.unitVector;
    final face = arrow.placedOn;
    final maxDist = math.max(widget.gridCols, widget.gridRows) + 2.0;
    const stopGap = 0.42;

    double clearanceAt(double distance) {
      final probe = Offset(tip.dx + dir.dx * distance, tip.dy + dir.dy * distance);
      var best = double.infinity;
      for (final other in widget.arrows) {
        if (other.id == arrow.id ||
            other.isExited ||
            _exitingArrows.containsKey(other.id)) {
          continue;
        }
        for (final segment in other.surfaceSegments) {
          if (segment.face != face) continue;
          final gap = _distanceToSegment(probe, segment.a, segment.b);
          if (gap < best) best = gap;
        }
      }
      return best;
    }

    if (clearanceAt(0.0) <= stopGap) return 0.0;

    var closestTravel = 0.0;
    var closestGap = clearanceAt(0.0);
    var foundStop = false;
    var hi = maxDist;
    const steps = 48;
    final stride = maxDist / steps;
    for (var i = 1; i <= steps; i++) {
      final travel = stride * i;
      final gap = clearanceAt(travel);
      if (gap < closestGap) {
        closestGap = gap;
        closestTravel = travel;
      }
      if (gap <= stopGap) {
        foundStop = true;
        hi = travel;
        break;
      }
    }

    if (!foundStop) return closestTravel.clamp(0.0, maxDist);

    var lo = math.max(0.0, hi - stride);
    for (var i = 0; i < 14; i++) {
      final mid = (lo + hi) * 0.5;
      if (clearanceAt(mid) <= stopGap) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    return lo.clamp(0.0, maxDist);
  }

  void _startBump(CanvasArrow arrow) {
    final existing = _bumpingArrows[arrow.id];
    if (existing != null && existing.progress < 1.0) return;

    arrow.exitDistance = 0.0;
    final travel = _distanceUntilBlocked(arrow);
    if (travel < 0.02) return;

    final duration = (0.34 + travel * 0.05).clamp(0.34, 0.46);
    _bumpingArrows[arrow.id] = _BumpingArrow(
      arrow: arrow,
      travel: travel,
      duration: duration,
    );
    if (!_bumpTicker.isActive) {
      _bumpLast = null;
      _bumpTicker.start();
    }
  }

  void _handleTap(Offset local, Size size) {
    final tapped = _pickArrow(local, size);
    if (tapped == null) {
      _cancelPressVisual();
      return;
    }

    _pendingOutcomeArrow = null;
    _pressedArrowId = null;
    _pressController.reset();
    _triggerArrowOutcome(tapped);
  }

  void _triggerArrowOutcome(CanvasArrow tapped) {
    final isClear = _isPathClear(tapped);

    if (isClear) {
      _highlightedArrowIds.remove(tapped.id);
      final bump = _bumpingArrows.remove(tapped.id);
      if (bump != null) {
        bump.arrow.exitDistance = 0.0;
      }
      if (_bumpingArrows.isEmpty && _bumpTicker.isActive) {
        _bumpTicker.stop();
        _bumpLast = null;
      }
      final length = tapped.totalLength;
      final duration =
          (_exitDurationSeconds + math.max(0.0, length - 1.5) * 0.068)
              .clamp(_exitDurationSeconds, 1.45);
      _exitingArrows[tapped.id] = _ExitingArrow(
        arrow: tapped,
        totalDistance: length + 25.0,
        duration: duration,
      );
      if (!_exitTicker.isActive) {
        _exitLast = null;
        _exitTicker.start();
      }
      widget.onArrowTap(tapped, true);
    } else {
      setState(() {
        _highlightedArrowIds.add(tapped.id);
        _startBump(tapped);
      });
      widget.onArrowTap(tapped, false);
    }
  }

  _Quat get _viewOrientation {
    final base = _displayOrientation;
    if (_introActive || widget.parallax == Offset.zero) return base;
    final yaw = widget.parallax.dx * 0.11;
    final pitch = widget.parallax.dy * 0.11;
    final tiltQuat = _Quat.axisAngle(const _Vec3(1, 0, 0), pitch)
        .multiplied(_Quat.axisAngle(const _Vec3(0, 1, 0), yaw));
    return tiltQuat.multiplied(base).normalized();
  }

  CanvasArrow? _pickArrow(Offset tap, Size size) {
    CanvasArrow? tapped;
    var bestRank = double.infinity;
    final activeOrientation = _viewOrientation;

    for (final face in CubeFace.values) {
      final frame = _FaceFrame.of(face);
      final normal = activeOrientation.rotate(frame.normal);
      if (normal.z <= 0.05) continue;

      final screen = _buildFaceScreen(
        frame: frame,
        size: size,
        orientation: activeOrientation,
        gridCols: widget.gridCols,
        gridRows: widget.gridRows,
        zoom: _zoom,
      );
      final slop = screen.unit * 0.72;
      final depthBias = (1.15 - normal.z) * 18;

      for (final arrow in widget.arrows) {
        if (arrow.isExited || _exitingArrows.containsKey(arrow.id)) {
          continue;
        }
        for (final segment in arrow.surfaceSegments) {
          if (segment.face != face) continue;
          final settled = arrow.exitDistance == 0;
          final a = settled
              ? _snapToDots(segment.a, widget.gridCols, widget.gridRows)
              : segment.a;
          final b = settled
              ? _snapToDots(segment.b, widget.gridCols, widget.gridRows)
              : segment.b;
          final dist = _distanceToSegment(
            tap,
            screen.map(a),
            screen.map(b),
          );
          if (dist > slop) continue;
          final rank = dist + depthBias;
          if (rank < bestRank) {
            bestRank = rank;
            tapped = arrow;
          }
        }
      }
    }
    return tapped;
  }

  double _distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lengthSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lengthSq == 0) return (p - a).distance;

    final t = ((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lengthSq;
    final clampedT = t.clamp(0.0, 1.0);
    final projection = Offset(a.dx + clampedT * ab.dx, a.dy + clampedT * ab.dy);
    return (p - projection).distance;
  }

  /// Screen-axis spin. Keeps going on both axes with no stop.
  void _spinBy(double yawDelta, double pitchDelta, {double rollDelta = 0.0}) {
    var turn = _Quat.axisAngle(const _Vec3(1, 0, 0), pitchDelta)
        .multiplied(_Quat.axisAngle(const _Vec3(0, 1, 0), yawDelta));
    if (rollDelta != 0.0) {
      turn = _Quat.axisAngle(const _Vec3(0, 0, 1), rollDelta).multiplied(turn);
    }
    _orientation = turn.multiplied(_orientation).normalized();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        var side = constraints.maxWidth;
        if (!side.isFinite || side <= 0) side = 360;
        final size = math.min(side, 460.0);
        final canvas = Size(size, size);
        final effectiveWalls =
            widget.levelId == 1 ? const <MazeWall>[] : widget.walls;

        return Center(
          child: SizedBox(
            width: size,
            height: size,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (_) {},
              onHorizontalDragUpdate: (_) {},
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) => _onPointerDown(event, canvas),
                onPointerMove: _onPointerMove,
                onPointerUp: (event) => _onPointerUp(event, canvas),
                onPointerCancel: _onPointerCancel,
                onPointerSignal: _onPointerSignal,
                child: AnimatedBuilder(
                  animation: Listenable.merge([_pressAnimation, _introController]),
                  builder: (context, child) {
                    final hiddenIds = <int>{};
                    final arrivalProgress = <int, double>{};
                    if (_introActive) {
                      final count = widget.arrows.length;
                      for (var i = 0; i < count; i++) {
                        final place = _arrowArrival(i, count);
                        final id = widget.arrows[i].id;
                        if (place <= 0) {
                          hiddenIds.add(id);
                        } else if (place < 0.999) {
                          arrivalProgress[id] = place;
                        }
                      }
                    }
                    return CustomPaint(
                      size: canvas,
                      isComplex: true,
                      willChange: true,
                      painter: _ArrowCubePainter(
                        gridCols: widget.gridCols,
                        gridRows: widget.gridRows,
                        arrows: widget.arrows,
                        walls: effectiveWalls,
                        orientation: _viewOrientation,
                        zoom: _zoom,
                        bumpingArrowIds: _bumpingArrows.keys.toSet(),
                        hiddenArrowIds: hiddenIds,
                        arrivalProgress: arrivalProgress,
                        highlightedArrowIds: _highlightedArrowIds,
                        pressedArrowId: _pressedArrowId,
                        heldArrowId: _heldArrowId,
                        pressScale: _pressAnimation.value,
                        parallax: widget.parallax,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Vec3 {
  final double x;
  final double y;
  final double z;

  const _Vec3(this.x, this.y, this.z);

  _Vec3 operator +(_Vec3 other) => _Vec3(x + other.x, y + other.y, z + other.z);
  _Vec3 operator -(_Vec3 other) => _Vec3(x - other.x, y - other.y, z - other.z);
  _Vec3 operator *(double scale) => _Vec3(x * scale, y * scale, z * scale);

  double dot(_Vec3 other) => x * other.x + y * other.y + z * other.z;
}

class _Quat {
  final double x;
  final double y;
  final double z;
  final double w;

  const _Quat(this.x, this.y, this.z, this.w);

  static _Quat axisAngle(_Vec3 axis, double radians) {
    final half = radians * 0.5;
    final s = math.sin(half);
    final len = math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (len == 0) return const _Quat(0, 0, 0, 1);
    final scale = s / len;
    return _Quat(axis.x * scale, axis.y * scale, axis.z * scale, math.cos(half));
  }

  _Quat multiplied(_Quat other) {
    return _Quat(
      w * other.x + x * other.w + y * other.z - z * other.y,
      w * other.y - x * other.z + y * other.w + z * other.x,
      w * other.z + x * other.y - y * other.x + z * other.w,
      w * other.w - x * other.x - y * other.y - z * other.z,
    );
  }

  _Quat normalized() {
    final len = math.sqrt(x * x + y * y + z * z + w * w);
    if (len == 0) return const _Quat(0, 0, 0, 1);
    return _Quat(x / len, y / len, z / len, w / len);
  }

  _Quat slerp(_Quat other, double t) {
    var bx = other.x;
    var by = other.y;
    var bz = other.z;
    var bw = other.w;
    var dot = x * bx + y * by + z * bz + w * bw;
    if (dot < 0) {
      dot = -dot;
      bx = -bx;
      by = -by;
      bz = -bz;
      bw = -bw;
    }
    if (dot > 0.9995) {
      return _Quat(
        x + (bx - x) * t,
        y + (by - y) * t,
        z + (bz - z) * t,
        w + (bw - w) * t,
      ).normalized();
    }
    final theta = math.acos(dot.clamp(-1.0, 1.0));
    final sinTheta = math.sin(theta);
    final w1 = math.sin((1 - t) * theta) / sinTheta;
    final w2 = math.sin(t * theta) / sinTheta;
    return _Quat(
      x * w1 + bx * w2,
      y * w1 + by * w2,
      z * w1 + bz * w2,
      w * w1 + bw * w2,
    );
  }

  _Vec3 rotate(_Vec3 v) {
    final tx = 2 * (y * v.z - z * v.y);
    final ty = 2 * (z * v.x - x * v.z);
    final tz = 2 * (x * v.y - y * v.x);
    return _Vec3(
      v.x + w * tx + (y * tz - z * ty),
      v.y + w * ty + (z * tx - x * tz),
      v.z + w * tz + (x * ty - y * tx),
    );
  }
}

class _FaceFrame {
  final _Vec3 origin;
  final _Vec3 axisU;
  final _Vec3 axisV;
  final _Vec3 normal;

  const _FaceFrame(this.origin, this.axisU, this.axisV, this.normal);

  static _FaceFrame of(CubeFace face) {
    final frame = CubeGeometry.frame(face);
    return _FaceFrame(
      _Vec3(frame.origin.x, frame.origin.y, frame.origin.z),
      _Vec3(frame.axisU.x, frame.axisU.y, frame.axisU.z),
      _Vec3(frame.axisV.x, frame.axisV.y, frame.axisV.z),
      _Vec3(frame.normal.x, frame.normal.y, frame.normal.z),
    );
  }

  _Vec3 gridToWorld(Offset grid, int cols, int rows) {
    final u = grid.dx / cols;
    final v = grid.dy / rows;
    return origin + axisU * u + axisV * v;
  }
}

class _CubeMath {
  static const double cameraZ = 3.45;
  static const double focal = 2.65;
  static const double fill = 0.30;

  static Offset project(_Vec3 view, Size size, {double zoom = 1.0}) {
    final depth = math.max(0.35, cameraZ - view.z);
    final scale = focal / depth;
    final cubeScale = size.shortestSide * fill * zoom;
    return Offset(
      size.width / 2 + view.x * scale * cubeScale,
      size.height / 2 - view.y * scale * cubeScale,
    );
  }
}

/// 13 evenly spaced lines across a face. The first and last sit half a step
/// in from the edge, so the left, right, top, and bottom gaps match the gap
/// between dots. Arrow waypoints snap to these lines.
List<double> _dotLanes(int cells) {
  const count = 13;
  final span = cells.toDouble();
  return List<double>.generate(count, (i) => (i + 0.5) * span / count);
}

double _snapLane(double value, List<double> lanes, double limit) {
  // Border points stay on the cube edge so a wrap still meets the next face.
  if (value <= 0.12 || value >= limit - 0.12) return value;
  var best = lanes.first;
  var bestDist = (value - best).abs();
  for (var i = 1; i < lanes.length; i++) {
    final dist = (value - lanes[i]).abs();
    if (dist < bestDist) {
      bestDist = dist;
      best = lanes[i];
    }
  }
  return best;
}

Offset _snapToDots(Offset point, int cols, int rows) {
  return Offset(
    _snapLane(point.dx, _dotLanes(cols), cols.toDouble()),
    _snapLane(point.dy, _dotLanes(rows), rows.toDouble()),
  );
}

List<Offset> _centerArrowOnDots(List<Offset> points, int cols, int rows) {
  final snapped = <Offset>[
    for (final point in points) _snapToDots(point, cols, rows),
  ];
  final cleaned = <Offset>[];
  for (final point in snapped) {
    if (cleaned.isEmpty || (point - cleaned.last).distance > 0.02) {
      cleaned.add(point);
    }
  }
  if (cleaned.length < 2) return points;
  return cleaned;
}

class _ArrowCubePainter extends CustomPainter {
  final int gridCols;
  final int gridRows;
  final List<CanvasArrow> arrows;
  final List<MazeWall> walls;
  final _Quat orientation;
  final double zoom;
  final Set<int> bumpingArrowIds;
  final Set<int> hiddenArrowIds;
  final Map<int, double> arrivalProgress;
  final Set<int> highlightedArrowIds;
  final int? pressedArrowId;
  final int? heldArrowId;
  final double pressScale;
  final Offset parallax;

  static const Color primaryOrange = Color(0xFFFF550D);
  static const _Vec3 _light = _Vec3(0.28, 0.86, 0.42);

  /// Shaft and head thickness in grid units. Sized slightly above the dot
  /// radius (~0.0554 on a 13x13 6x6 face) so dots sit completely hidden
  /// beneath the arrow body, tail, and tip.
  static const double _shaftHalf = 0.059;
  static const double _headLen = 0.229;
  static const double _headHalf = 0.132;
  static const double _tailDotExtend = 0.072;
  static const double _headDotExtend = 0.132;

  // Manual arrow border-radius controls (in grid units):
  // - _headCornerRadius: smooth border radius on arrow head tip and wing corners
  // - _cornerBendRadius: smooth corner radius on L / U / zig-zag corners
  // - _tailCornerRadius: smooth border radius on the tail end (0.0 = flat, _shaftHalf = full round)
  static const double _headCornerRadius = 0.025;
  static const double _cornerBendRadius = 0.04;
  static const double _tailCornerRadius = 0.025;

  _ArrowCubePainter({
    required this.gridCols,
    required this.gridRows,
    required this.arrows,
    required this.walls,
    required this.orientation,
    required this.zoom,
    required this.bumpingArrowIds,
    required this.hiddenArrowIds,
    required this.arrivalProgress,
    required this.highlightedArrowIds,
    required this.pressedArrowId,
    required this.heldArrowId,
    required this.pressScale,
    this.parallax = Offset.zero,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _paintFloatingShadow(canvas, size);

    final faces = <CubeFace>[];
    for (final face in CubeFace.values) {
      final normal = orientation.rotate(_FaceFrame.of(face).normal);
      if (normal.z > 0.015) faces.add(face);
    }
    faces.sort((a, b) {
      final za = _faceCenter(a).z;
      final zb = _faceCenter(b).z;
      return za.compareTo(zb);
    });

    for (final face in faces) {
      _paintFace(canvas, size, face);
    }
  }

  /// Diffused elliptical floor shadow beneath the floating 3D cube that responds
  /// dynamically to the cube's live orientation and zoom.
  void _paintFloatingShadow(Canvas canvas, Size size) {
    double minX = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;

    for (final sx in const [-1.0, 1.0]) {
      for (final sy in const [-1.0, 1.0]) {
        for (final sz in const [-1.0, 1.0]) {
          final projected = _CubeMath.project(
            orientation.rotate(_Vec3(sx, sy, sz)),
            size,
            zoom: zoom,
          );
          if (projected.dx < minX) minX = projected.dx;
          if (projected.dx > maxX) maxX = projected.dx;
          if (projected.dy > maxY) maxY = projected.dy;
        }
      }
    }

    final spanX = math.max(40.0, maxX - minX);
    final shadowCenter = Offset(
      (minX + maxX) * 0.5 - spanX * 0.025 - parallax.dx * 18.0,
      maxY + size.shortestSide * 0.042 * zoom - parallax.dy * 12.0,
    );

    final outerRect = Rect.fromCenter(
      center: shadowCenter,
      width: spanX * 1.06,
      height: spanX * 0.25,
    );
    canvas.drawOval(
      outerRect,
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: 0.42)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 18.0 * zoom),
    );

    final coreRect = Rect.fromCenter(
      center: shadowCenter,
      width: spanX * 0.72,
      height: spanX * 0.15,
    );
    canvas.drawOval(
      coreRect,
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: 0.28)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9.0 * zoom),
    );
  }

  _Vec3 _faceCenter(CubeFace face) {
    final frame = _FaceFrame.of(face);
    return orientation.rotate(
      frame.origin + frame.axisU * 0.5 + frame.axisV * 0.5,
    );
  }

  void _paintFace(Canvas canvas, Size size, CubeFace face) {
    final frame = _FaceFrame.of(face);
    final normal = orientation.rotate(frame.normal);
    final dynamicLight = _Vec3(
      _light.x + parallax.dx * 0.22,
      _light.y - parallax.dy * 0.22,
      _light.z,
    );
    final lightLen = math.sqrt(
      dynamicLight.x * dynamicLight.x +
          dynamicLight.y * dynamicLight.y +
          dynamicLight.z * dynamicLight.z,
    );
    final light = dynamicLight * (1 / lightLen);
    final shade = (0.42 + 0.58 * normal.dot(light).clamp(0.0, 1.0)).clamp(0.0, 1.0).toDouble();

    final corners = [
      frame.origin,
      frame.origin + frame.axisU,
      frame.origin + frame.axisU + frame.axisV,
      frame.origin + frame.axisV,
    ];
    final rotatedCorners = corners.map(orientation.rotate).toList();
    final projected = rotatedCorners
        .map((corner) => _CubeMath.project(corner, size, zoom: zoom))
        .toList();

    final path = Path()..moveTo(projected.first.dx, projected.first.dy);
    for (var i = 1; i < projected.length; i++) {
      path.lineTo(projected[i].dx, projected[i].dy);
    }
    path.close();

    // Pick the brightest and darkest corners relative to the 3D light vector
    // so the gradient shifts slightly as the cube spins. The face color matches
    // the dark gameplay background.
    var litIndex = 0;
    var shadowIndex = 0;
    var maxDot = rotatedCorners.first.dot(light);
    var minDot = maxDot;
    for (var i = 1; i < rotatedCorners.length; i++) {
      final d = rotatedCorners[i].dot(light);
      if (d > maxDot) {
        maxDot = d;
        litIndex = i;
      }
      if (d < minDot) {
        minDot = d;
        shadowIndex = i;
      }
    }

    const gameplayBackground = Color(0xFF10151D);
    final faceBase = Color.lerp(
      const Color(0xFF0C1016),
      Color.lerp(gameplayBackground, const Color(0xFF141A24), shade),
      0.72,
    )!;
    const faceAlpha = 0.9;
    final highlightColor = Color.lerp(faceBase, const Color(0xFF1A2230), 0.55)!
        .withValues(alpha: faceAlpha);
    final midColor = faceBase.withValues(alpha: faceAlpha);
    final shadowColor = Color.lerp(faceBase, const Color(0xFF0C1016), 0.45)!
        .withValues(alpha: faceAlpha);

    final litCorner = projected[litIndex];
    final shadowCorner = projected[shadowIndex];
    final fillPaint = Paint();
    if ((litCorner - shadowCorner).distance >= 1.0) {
      fillPaint.shader = ui.Gradient.linear(
        litCorner,
        shadowCorner,
        [highlightColor, midColor, shadowColor],
        const [0.0, 0.55, 1.0],
      );
    } else {
      fillPaint.color = midColor;
    }
    canvas.drawPath(path, fillPaint);

    canvas.save();
    canvas.clipPath(path);
    _paintDotGrid(canvas, size, frame, shade);
    canvas.restore();

    final screen = _buildFaceScreen(
      frame: frame,
      size: size,
      orientation: orientation,
      gridCols: gridCols,
      gridRows: gridRows,
      zoom: zoom,
    );
    final edge = math.max(
          (projected[1] - projected[0]).distance,
          (projected[3] - projected[0]).distance,
        ) /
        gridCols;
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF10151D).withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (edge * 0.16).clamp(0.05, 0.05).toDouble()
        ..strokeJoin = StrokeJoin.round,
    );

    if (face == CubeFace.front && walls.isNotEmpty) {
      final wallPaint = Paint()
        ..color = Colors.black
        ..strokeWidth = (screen.unit * 0.16).clamp(2.5, 6).toDouble()
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      for (final wall in walls) {
        canvas.drawLine(
          screen.map(wall.from),
          screen.map(wall.to),
          wallPaint,
        );
      }
    }

    CanvasArrow? pressedOnFace;
    final bumpingOnFace = <CanvasArrow>[];
    for (final arrow in arrows) {
      if (arrow.isExited || hiddenArrowIds.contains(arrow.id)) continue;
      if (!_arrowTouchesFace(arrow, face)) continue;
      if (arrow.id == pressedArrowId) {
        pressedOnFace = arrow;
        continue;
      }
      if (bumpingArrowIds.contains(arrow.id)) {
        bumpingOnFace.add(arrow);
        continue;
      }
      _paintArrow(canvas, size, face, screen, arrow);
    }
    for (final arrow in bumpingOnFace) {
      _paintArrow(canvas, size, face, screen, arrow);
    }
    if (pressedOnFace != null) {
      _paintArrow(canvas, size, face, screen, pressedOnFace);
    }
    _paintHoldCue(canvas, face, path, screen);
  }

 
  void _paintDotGrid(Canvas canvas, Size size, _FaceFrame frame, double shade) {
    Offset projectGrid(double gx, double gy) {
      final world = frame.gridToWorld(Offset(gx, gy), gridCols, gridRows);
      return _CubeMath.project(orientation.rotate(world), size, zoom: zoom);
    }

    final xs = _laneTicks(gridCols);
    final ys = _laneTicks(gridRows);
    final cols = xs.length;
    final rows = ys.length;
    final points = List<Offset>.generate(cols * rows, (index) {
      return projectGrid(xs[index % cols], ys[index ~/ cols]);
    });

    final midCol = cols ~/ 2;
    final midRow = rows ~/ 2;
    final center = points[midRow * cols + midCol];
    final stepU = (points[midRow * cols + midCol + 1] - center).distance;
    final stepV = (points[(midRow + 1) * cols + midCol] - center).distance;
    final spacing = math.min(stepU, stepV);
    if (spacing < 0.8) return;

    final dotColor = Color.lerp(
      const Color(0xFF5C6B7C),
      const Color(0xFF8FA0B3),
      0.25 + 0.75 * shade,
    )!.withValues(alpha: 0.88);
    final paint = Paint()..color = dotColor;
    final radius = spacing * 0.12;

    for (final point in points) {
      canvas.drawCircle(point, radius, paint);
    }
  }

  List<double> _laneTicks(int cells) => _dotLanes(cells);

  bool _arrowTouchesFace(CanvasArrow arrow, CubeFace face) {
    for (final point in arrow.route) {
      if (point.face == face) return true;
    }
    return false;
  }

  bool _faceVisible(CubeFace face) {
    return orientation.rotate(_FaceFrame.of(face).normal).z > 0.015;
  }

  double _arrowScale(CanvasArrow arrow) {
    if (arrow.exitDistance != 0.0) return 1.0;
    return arrow.id == pressedArrowId ? pressScale : 1.0;
  }

  static const Color _holdColor = Color(0xFF2EE6A6);

  Color _arrowFill(CanvasArrow arrow) {
    if (arrow.id == heldArrowId && arrow.exitDistance == 0.0) return _holdColor;
    if (highlightedArrowIds.contains(arrow.id)) return const Color(0xFFFF3B30);
    return primaryOrange;
  }

  List<Offset>? _flatPaintPoints(CanvasArrow arrow) {
    final scaleFactor = _arrowScale(arrow);
    final activeGrid = arrow.exitDistance > 0
        ? arrow.getSnakePathPoints(arrow.exitDistance)
        : _arrivingFlatPoints(arrow);
    if (activeGrid.length < 2) return null;

    var points = activeGrid;
    if (arrow.exitDistance == 0 && !arrivalProgress.containsKey(arrow.id)) {
      points = _centerArrowOnDots(points, gridCols, gridRows);
    }
    final coverage = _dotCoverageMetrics();
    points = _extendArrowEndpoints(
      points,
      extendTail: true,
      extendHead: true,
      tailExtension: coverage.tailExtend,
      headExtension: coverage.headExtend,
    );

    if (scaleFactor != 1.0) {
      var minX = points.first.dx;
      var maxX = points.first.dx;
      var minY = points.first.dy;
      var maxY = points.first.dy;
      for (final pt in points) {
        if (pt.dx < minX) minX = pt.dx;
        if (pt.dx > maxX) maxX = pt.dx;
        if (pt.dy < minY) minY = pt.dy;
        if (pt.dy > maxY) maxY = pt.dy;
      }
      final pivot = Offset((minX + maxX) * 0.5, (minY + maxY) * 0.5);
      points = points.map((pt) => pivot + (pt - pivot) * scaleFactor).toList();
    }
    return points;
  }

  void _paintArrow(
    Canvas canvas,
    Size size,
    CubeFace face,
    _FaceScreen screen,
    CanvasArrow arrow,
  ) {
    if (arrow.crossesEdge) {
      _paintWrappedArrow(canvas, size, face, arrow);
      return;
    }

    final points = _flatPaintPoints(arrow);
    if (points == null) return;

    final scaleFactor = _arrowScale(arrow);
    final coverage = _dotCoverageMetrics();
    final shaftHalf = coverage.shaftHalf * scaleFactor;
    final headLen = _headLen * scaleFactor;
    final headHalf = _headHalf * scaleFactor;
    final joined = _joinHead(points, headLen);
    final fill = Paint()..color = _arrowFill(arrow);

    _paintFaceArrowRibbon(
      canvas,
      shaft: joined.shaft,
      head: joined,
      hasTailCap: true,
      half: shaftHalf,
      headHalf: headHalf,
      scaleFactor: scaleFactor,
      fill: fill,
      mapPoint: screen.map,
    );
  }

  ({double shaftHalf, double tailExtend, double headExtend})
      _dotCoverageMetrics() {
    // Match the 13x13 dot radius (spacing * 0.12) so even on larger grids
    // dots remain completely covered beneath the tail, shaft, and arrowhead.
    final dotRadius = (math.min(gridCols, gridRows) / 13.0) * 0.12;
    return (
      shaftHalf: math.max(_shaftHalf, dotRadius * 1.06),
      tailExtend: math.max(_tailDotExtend, dotRadius * 1.30),
      headExtend: math.max(_headDotExtend, dotRadius * 2.38),
    );
  }

  /// Extends the tail backward and/or the head tip forward along their local
  /// segments so start and end dots stay fully hidden under the arrow body.
  List<Offset> _extendArrowEndpoints(
    List<Offset> points, {
    required bool extendTail,
    required bool extendHead,
    required double tailExtension,
    required double headExtension,
  }) {
    if (points.length < 2) return points;
    final out = List<Offset>.from(points);
    if (extendTail && tailExtension > 0) {
      for (var i = 1; i < out.length; i++) {
        final delta = out[i] - out[0];
        final len = delta.distance;
        if (len > 0.001) {
          out[0] = out[0] - (delta / len) * tailExtension;
          break;
        }
      }
    }
    if (extendHead && headExtension > 0) {
      final last = out.length - 1;
      for (var i = last - 1; i >= 0; i--) {
        final delta = out[last] - out[i];
        final len = delta.distance;
        if (len > 0.001) {
          out[last] = out[last] + (delta / len) * headExtension;
          break;
        }
      }
    }
    return out;
  }

  /// Shaft ends where the head begins, and the head tip is the moving end
  /// of that same line. The two stay joined while the arrow crawls.
  ({List<Offset> shaft, Offset tip, Offset base, Offset dir}) _joinHead(
    List<Offset> points,
    double headLen,
  ) {
    final pts = <Offset>[];
    for (final point in points) {
      if (pts.isEmpty || (point - pts.last).distance > 0.0008) {
        pts.add(point);
      }
    }
    if (pts.length < 2) {
      final tip = pts.isEmpty ? Offset.zero : pts.last;
      const dir = Offset(0, -1);
      final base = tip - dir * headLen;
      return (shaft: [base, tip], tip: tip, base: base, dir: dir);
    }

    final tip = pts.last;
    var remain = headLen;
    var segIndex = pts.length - 1;
    var base = tip;
    while (segIndex > 0 && remain > 0.0001) {
      final start = pts[segIndex - 1];
      final end = segIndex == pts.length - 1 ? tip : pts[segIndex];
      final span = end - start;
      final len = span.distance;
      if (len < 0.0008) {
        segIndex--;
        continue;
      }
      if (remain <= len) {
        base = end - (span / len) * remain;
        remain = 0;
        break;
      }
      remain -= len;
      base = start;
      segIndex--;
    }

    final aim = tip - base;
    final dir = aim.distance > 0.001
        ? aim / aim.distance
        : (pts.last - pts[pts.length - 2]) / (pts.last - pts[pts.length - 2]).distance;

    final shaft = pts.sublist(0, segIndex);
    if (shaft.isEmpty || (base - shaft.last).distance > 0.0008) {
      shaft.add(base);
    }
    if (shaft.length < 2) {
      shaft.insert(0, base - dir * 0.02);
    }
    return (shaft: shaft, tip: tip, base: base, dir: dir);
  }

  /// Renders a smooth, seam-free arrow shaft (with rounded zig-zag bends) and
  /// rounded arrowhead on a single cube face using [mapPoint].
  void _paintFaceArrowRibbon(
    Canvas canvas, {
    required List<Offset> shaft,
    required ({List<Offset> shaft, Offset tip, Offset base, Offset dir})? head,
    required bool hasTailCap,
    required double half,
    required double headHalf,
    required double scaleFactor,
    required Paint fill,
    required Offset Function(Offset grid) mapPoint,
  }) {
    final bendRadius = _cornerBendRadius * scaleFactor;
    final headRadius = _headCornerRadius * scaleFactor;
    final tailRadius = hasTailCap ? _tailCornerRadius * scaleFactor : 0.0;

    final shaftPoly = _buildRoundedShaftGridPolygon(
      shaft,
      half: half,
      bendRadius: bendRadius,
      tailRadius: tailRadius,
      headOverlap: head != null ? 0.012 * scaleFactor : 0.0,
    );
    if (shaftPoly.length >= 3) {
      _fillScreen(
        canvas,
        [for (final pt in shaftPoly) mapPoint(pt)],
        fill,
      );
    }

    if (head != null) {
      final headPoly = _buildRoundedHeadGridPolygon(
        tip: head.tip,
        base: head.base,
        dir: head.dir,
        headHalf: headHalf,
        cornerRadius: headRadius,
      );
      _fillScreen(
        canvas,
        [for (final pt in headPoly) mapPoint(pt)],
        fill,
      );
    }
  }

  double _shortestAngleDelta(double from, double to) {
    var d = to - from;
    while (d > math.pi) {
      d -= 2 * math.pi;
    }
    while (d < -math.pi) {
      d += 2 * math.pi;
    }
    return d;
  }

  /// Builds a unified outer contour for a polyline shaft with smooth circular
  /// border-radius arcs at every interior turn (L, U, or zig-zag bend) and tail.
  List<Offset> _buildRoundedShaftGridPolygon(
    List<Offset> points, {
    required double half,
    required double bendRadius,
    double tailRadius = 0.0,
    double headOverlap = 0.0,
  }) {
    final pts = <Offset>[];
    for (final pt in points) {
      if (pts.isEmpty || (pt - pts.last).distance > 0.0008) {
        pts.add(pt);
      }
    }
    if (pts.length < 2) return const [];

    if (headOverlap > 0.0) {
      final lastDelta = pts.last - pts[pts.length - 2];
      final lastLen = lastDelta.distance;
      if (lastLen > 0.0008) {
        pts[pts.length - 1] = pts.last + (lastDelta / lastLen) * headOverlap;
      }
    }

    final segCount = pts.length - 1;
    final segLen = List<double>.filled(segCount, 0.0);
    final segDir = List<Offset>.filled(segCount, Offset.zero);
    final segNormal = List<Offset>.filled(segCount, Offset.zero);
    for (var s = 0; s < segCount; s++) {
      final delta = pts[s + 1] - pts[s];
      final len = delta.distance;
      final dir = delta / len;
      segLen[s] = len;
      segDir[s] = dir;
      segNormal[s] = Offset(-dir.dy, dir.dx);
    }

    final trim = List<double>.filled(pts.length, 0.0);
    if (bendRadius > half) {
      for (var k = 1; k < pts.length - 1; k++) {
        final inDir = segDir[k - 1];
        final outDir = segDir[k];
        final dot = inDir.dx * outDir.dx + inDir.dy * outDir.dy;
        final cross = inDir.dx * outDir.dy - inDir.dy * outDir.dx;
        if (dot > 0.99 || cross.abs() < 0.05) continue;

        final inFrac = k == 1 ? 0.85 : 0.48;
        final outFrac = k == pts.length - 2 ? 0.85 : 0.48;
        final inAvail = segLen[k - 1] * inFrac;
        final outAvail = segLen[k] * outFrac;
        final r = math.min(bendRadius, math.min(inAvail, outAvail));
        if (r > half) {
          trim[k] = r;
        }
      }
    }

    final maxTailR = math.min(half, (segLen.first - trim[1]) * 0.5);
    final tailR =
        tailRadius > 0.0 ? math.min(tailRadius, math.max(0.0, maxTailR)) : 0.0;

    const arcSteps = 8;
    final leftSide = <Offset>[];
    final rightSide = <Offset>[];

    if (tailR > 0.0005) {
      final dir = segDir.first;
      final n = segNormal.first;
      final capBase = pts.first + dir * tailR;
      final cRight = capBase - n * (half - tailR);
      final cLeft = capBase + n * (half - tailR);
      final rightStartAngle = math.atan2(-n.dy, -n.dx);
      final tipAngle = math.atan2(-dir.dy, -dir.dx);
      final leftEndAngle = math.atan2(n.dy, n.dx);

      const tailArcSteps = 4;
      final dRight = _shortestAngleDelta(rightStartAngle, tipAngle);
      for (var step = 0; step <= tailArcSteps; step++) {
        final a = rightStartAngle + dRight * (step / tailArcSteps);
        leftSide.add(cRight + Offset(math.cos(a), math.sin(a)) * tailR);
      }
      final dLeft = _shortestAngleDelta(tipAngle, leftEndAngle);
      for (var step = 0; step <= tailArcSteps; step++) {
        final a = tipAngle + dLeft * (step / tailArcSteps);
        leftSide.add(cLeft + Offset(math.cos(a), math.sin(a)) * tailR);
      }
      rightSide.add(capBase - n * half);
    } else {
      leftSide.add(pts.first + segNormal.first * half);
      rightSide.add(pts.first - segNormal.first * half);
    }

    for (var k = 1; k < pts.length - 1; k++) {
      final vertex = pts[k];
      final inDir = segDir[k - 1];
      final outDir = segDir[k];
      final inN = segNormal[k - 1];
      final outN = segNormal[k];
      final r = trim[k];

      if (r > half) {
        final cross = inDir.dx * outDir.dy - inDir.dy * outDir.dx;
        final turnSign = cross >= 0 ? 1.0 : -1.0;
        final inToTurn = inN * turnSign;
        final outToTurn = outN * turnSign;
        final center = vertex - inDir * r + inToTurn * r;
        final v0 = -inToTurn;
        final v1 = -outToTurn;
        final angle0 = math.atan2(v0.dy, v0.dx);
        final dAngle = _shortestAngleDelta(angle0, math.atan2(v1.dy, v1.dx));
        final leftR = turnSign > 0 ? (r - half) : (r + half);
        final rightR = turnSign > 0 ? (r + half) : (r - half);

        for (var step = 0; step <= arcSteps; step++) {
          final a = angle0 + dAngle * (step / arcSteps);
          final radial = Offset(math.cos(a), math.sin(a));
          leftSide.add(center + radial * leftR);
          rightSide.add(center + radial * rightR);
        }
      } else {
        final dot = inDir.dx * outDir.dx + inDir.dy * outDir.dy;
        final cross = inDir.dx * outDir.dy - inDir.dy * outDir.dx;
        final denom = 1.0 + dot;
        if (bendRadius > 0.0005 && cross.abs() >= 0.05 && denom > 0.2) {
          // Width-preserving outer corner round (no centerline cutback/shrinkage).
          final outerR = math.min(bendRadius, half);
          final turnSign = cross >= 0 ? 1.0 : -1.0;
          final inToTurn = inN * turnSign;
          final outToTurn = outN * turnSign;
          final innerCorner = vertex + (inToTurn + outToTurn) * (half / denom);
          final outerCorner = vertex - (inToTurn + outToTurn) * (half / denom);
          final filletCenter = outerCorner + (inToTurn + outToTurn) * (outerR / denom);
          final v0 = -inToTurn;
          final v1 = -outToTurn;
          final angle0 = math.atan2(v0.dy, v0.dx);
          final dAngle = _shortestAngleDelta(angle0, math.atan2(v1.dy, v1.dx));

          if (turnSign > 0) {
            leftSide.add(innerCorner);
            for (var step = 0; step <= arcSteps; step++) {
              final a = angle0 + dAngle * (step / arcSteps);
              rightSide.add(filletCenter + Offset(math.cos(a), math.sin(a)) * outerR);
            }
          } else {
            for (var step = 0; step <= arcSteps; step++) {
              final a = angle0 + dAngle * (step / arcSteps);
              leftSide.add(filletCenter + Offset(math.cos(a), math.sin(a)) * outerR);
            }
            rightSide.add(innerCorner);
          }
        } else if (denom > 0.2) {
          final miter = (inN + outN) * (half / denom);
          leftSide.add(vertex + miter);
          rightSide.add(vertex - miter);
        } else {
          leftSide.add(vertex + inN * half);
          rightSide.add(vertex - inN * half);
        }
      }
    }

    leftSide.add(pts.last + segNormal.last * half);
    rightSide.add(pts.last - segNormal.last * half);

    return <Offset>[...leftSide, ...rightSide.reversed];
  }

  /// Builds a triangle arrowhead with rounded tip and wing corners in grid space.
  List<Offset> _buildRoundedHeadGridPolygon({
    required Offset tip,
    required Offset base,
    required Offset dir,
    required double headHalf,
    required double cornerRadius,
  }) {
    final side = Offset(-dir.dy, dir.dx) * headHalf;
    final verts = <Offset>[tip, base + side, base - side];
    if (cornerRadius <= 0.0001) return verts;

    const curveSteps = 5;
    final out = <Offset>[];
    for (var i = 0; i < 3; i++) {
      final prev = verts[(i + 2) % 3];
      final curr = verts[i];
      final next = verts[(i + 1) % 3];
      final ePrev = prev - curr;
      final eNext = next - curr;
      final lenPrev = ePrev.distance;
      final lenNext = eNext.distance;
      if (lenPrev < 0.0005 || lenNext < 0.0005) {
        out.add(curr);
        continue;
      }
      final cut = math.min(cornerRadius, math.min(lenPrev, lenNext) * 0.30);
      final pStart = curr + (ePrev / lenPrev) * cut;
      final pEnd = curr + (eNext / lenNext) * cut;
      for (var step = 0; step <= curveSteps; step++) {
        final t = step / curveSteps;
        final u = 1.0 - t;
        out.add(pStart * (u * u) + curr * (2.0 * u * t) + pEnd * (t * t));
      }
    }
    return out;
  }

  Offset _projectSurface(SurfacePoint point, Size size) {
    final world = _FaceFrame.of(point.face).gridToWorld(
      point.grid,
      gridCols,
      gridRows,
    );
    return _CubeMath.project(orientation.rotate(world), size, zoom: zoom);
  }

  void _fillScreen(Canvas canvas, List<Offset> pixels, Paint paint) {
    if (pixels.length < 3) return;
    final path = Path()..moveTo(pixels.first.dx, pixels.first.dy);
    for (var i = 1; i < pixels.length; i++) {
      path.lineTo(pixels[i].dx, pixels[i].dy);
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  /// Grows a folded arrow away from its edge seams so the joint stays shut.
  List<SurfacePoint> _scaleAroundSeams(List<SurfacePoint> path, double scale) {
    if (scale == 1.0 || path.length < 2) return path;
    final seam = List<bool>.filled(path.length, false);
    for (var i = 1; i < path.length; i++) {
      if (path[i].face != path[i - 1].face) {
        seam[i] = true;
        seam[i - 1] = true;
      }
    }
    final out = <SurfacePoint>[];
    for (var i = 0; i < path.length; i++) {
      if (seam[i]) {
        out.add(path[i]);
        continue;
      }
      Offset? pivot;
      var best = 1 << 20;
      for (var j = i - 1; j >= 0; j--) {
        if (path[j].face != path[i].face) break;
        if (seam[j]) {
          pivot = path[j].grid;
          best = i - j;
          break;
        }
      }
      for (var j = i + 1; j < path.length; j++) {
        if (path[j].face != path[i].face) break;
        if (seam[j] && (j - i) < best) {
          pivot = path[j].grid;
          best = j - i;
        }
        if (seam[j]) break;
      }
      if (pivot == null) {
        out.add(path[i]);
      } else {
        out.add(SurfacePoint(path[i].face, pivot + (path[i].grid - pivot) * scale));
      }
    }
    return out;
  }

  List<SurfacePoint> _posedSurfacePath(CanvasArrow arrow) {
    final List<SurfacePoint> raw;
    if (arrow.exitDistance > 0) {
      raw = arrow.getSurfacePath(arrow.exitDistance);
    } else {
      final place = arrivalProgress[arrow.id];
      raw = place == null
          ? List<SurfacePoint>.from(arrow.route)
          : _crawledRoute(arrow, place);
    }
    final scale = _arrowScale(arrow);
    if (scale == 1.0) return raw;
    return _scaleAroundSeams(raw, scale);
  }

  /// Full arrow, shifted back along its path, then crawled forward onto its mark.
  /// The head leads and the shaft stays the same length the whole way.
  List<Offset> _arrivingFlatPoints(CanvasArrow arrow) {
    final place = arrivalProgress[arrow.id];
    if (place == null) return List<Offset>.from(arrow.points);
    return [for (final point in _crawledRoute(arrow, place)) point.grid];
  }

  List<SurfacePoint> _crawledRoute(CanvasArrow arrow, double place) {
    final base = arrow.route;
    final length = arrow.totalLength;
    if (base.length < 2 || length < 0.2) return List<SurfacePoint>.from(base);

    final behind = _behindTail(base);
    final back = _roomOnFace(base.first.grid, behind, 2.8, gridCols.toDouble());
    if (back < 0.12) return List<SurfacePoint>.from(base);

    final travel = back * (1.0 - place.clamp(0.0, 1.0));
    final origin = SurfacePoint(
      base.first.face,
      base.first.grid + behind * back,
    );
    return _sliceSpan(
      [origin, ...base],
      back - travel,
      back - travel + length,
    );
  }

  Offset _behindTail(List<SurfacePoint> base) {
    for (var i = 0; i < base.length - 1; i++) {
      final a = base[i];
      final b = base[i + 1];
      if (a.face != b.face) continue;
      final delta = b.grid - a.grid;
      final len = delta.distance;
      if (len < 0.001) continue;
      return Offset(-delta.dx / len, -delta.dy / len);
    }
    return const Offset(0, -1);
  }

  double _roomOnFace(Offset point, Offset direction, double wanted, double grid) {
    const inset = 0.1;
    var limit = wanted;
    limit = math.min(limit, _axisRoom(point.dx, direction.dx, inset, grid));
    limit = math.min(limit, _axisRoom(point.dy, direction.dy, inset, grid));
    if (limit.isNaN) return 0;
    return limit.clamp(0.0, wanted);
  }

  double _axisRoom(double coord, double component, double inset, double grid) {
    if (component.abs() < 0.001) return double.infinity;
    if (component > 0) return (grid - inset - coord) / component;
    return (inset - coord) / component;
  }

  List<SurfacePoint> _sliceSpan(List<SurfacePoint> base, double sTail, double sHead) {
    final cumulative = <double>[0.0];
    for (var i = 0; i < base.length - 1; i++) {
      final a = base[i];
      final b = base[i + 1];
      final seg = a.face == b.face ? (b.grid - a.grid).distance : 0.0;
      cumulative.add(cumulative.last + seg);
    }
    final total = cumulative.last;
    final tail = sTail.clamp(0.0, total);
    final head = sHead.clamp(0.0, total);

    SurfacePoint at(double dist) {
      for (var i = 0; i < cumulative.length - 1; i++) {
        final c0 = cumulative[i];
        final c1 = cumulative[i + 1];
        if (dist + 1e-9 < c0 || dist > c1 + 1e-9) continue;
        final segLen = c1 - c0;
        if (segLen < 1e-9) return base[i + 1];
        final f = ((dist - c0) / segLen).clamp(0.0, 1.0);
        final a = base[i];
        final b = base[i + 1];
        if (a.face != b.face) return f < 0.5 ? a : b;
        return SurfacePoint(
          a.face,
          Offset(
            a.grid.dx + (b.grid.dx - a.grid.dx) * f,
            a.grid.dy + (b.grid.dy - a.grid.dy) * f,
          ),
        );
      }
      return base.last;
    }

    final result = <SurfacePoint>[at(tail)];
    for (var i = 1; i < base.length - 1; i++) {
      final c = cumulative[i];
      if (c <= tail + 0.001 || c >= head - 0.001) continue;
      final point = base[i];
      final last = result.last;
      if (last.face == point.face && (last.grid - point.grid).distance < 0.001) {
        continue;
      }
      result.add(point);
    }
    final tip = at(head);
    final last = result.last;
    if (last.face != tip.face || (last.grid - tip.grid).distance > 0.001) {
      result.add(tip);
    }
    return result;
  }

  List<({List<Offset> grids, bool isTail, bool isHead})> _faceRuns(
    CanvasArrow arrow,
    CubeFace face,
    List<SurfacePoint> path,
  ) {
    final scaleFactor = _arrowScale(arrow);
    final coverage = _dotCoverageMetrics();
    final runs = <({List<Offset> grids, bool isTail, bool isHead})>[];
    var index = 0;
    while (index < path.length) {
      if (path[index].face != face) {
        index++;
        continue;
      }
      final start = index;
      while (index < path.length && path[index].face == face) {
        index++;
      }
      final run = path.sublist(start, index);
      if (run.length < 2) continue;

      final isTail = start == 0;
      final isHead = run.last.face == path.last.face &&
          (run.last.grid - path.last.grid).distance < 0.001;
      var grids = <Offset>[for (final point in run) point.grid];
      if (arrow.exitDistance == 0 && !arrivalProgress.containsKey(arrow.id)) {
        grids = _centerArrowOnDots(grids, gridCols, gridRows);
      }
      grids = _extendArrowEndpoints(
        grids,
        extendTail: isTail,
        extendHead: isHead,
        tailExtension: coverage.tailExtend * scaleFactor,
        headExtension: coverage.headExtend * scaleFactor,
      );
      runs.add((grids: grids, isTail: isTail, isHead: isHead));
    }
    return runs;
  }

  void _paintWrappedArrow(
    Canvas canvas,
    Size size,
    CubeFace face,
    CanvasArrow arrow,
  ) {
    final path = _posedSurfacePath(arrow);
    if (path.length < 2) return;

    final scaleFactor = _arrowScale(arrow);
    final fill = Paint()..color = _arrowFill(arrow);
    final coverage = _dotCoverageMetrics();
    final half = coverage.shaftHalf * scaleFactor;
    final headLen = _headLen * scaleFactor;
    final headHalf = _headHalf * scaleFactor;

    Offset projectGrid(CubeFace owner, Offset grid) {
      return _projectSurface(SurfacePoint(owner, grid), size);
    }

    for (final run in _faceRuns(arrow, face, path)) {
      final joined = run.isHead ? _joinHead(run.grids, headLen) : null;
      final shaft = joined?.shaft ?? run.grids;
      _paintFaceArrowRibbon(
        canvas,
        shaft: shaft,
        head: joined,
        hasTailCap: run.isTail,
        half: half,
        headHalf: headHalf,
        scaleFactor: scaleFactor,
        fill: fill,
        mapPoint: (grid) => projectGrid(face, grid),
      );
    }

    _paintEdgeBridges(canvas, size, face, path, half, fill);
  }

  void _paintEdgeBridges(
    Canvas canvas,
    Size size,
    CubeFace face,
    List<SurfacePoint> path,
    double half,
    Paint paint,
  ) {
    for (var i = 0; i < path.length - 1; i++) {
      final seamA = path[i];
      final seamB = path[i + 1];
      if (seamA.face == seamB.face) continue;
      if (seamA.face != face && seamB.face != face) continue;

      final other = seamA.face == face ? seamB.face : seamA.face;
      final otherVisible = _faceVisible(other);
      if (otherVisible && _faceCenter(face).z + 0.0001 < _faceCenter(other).z) {
        continue;
      }

      if (i == 0 || i + 1 >= path.length - 1) continue;
      final before = path[i - 1];
      final after = path[i + 2];
      if (before.face != seamA.face || after.face != seamB.face) continue;

      final into = seamA.grid - before.grid;
      final out = after.grid - seamB.grid;
      if (into.distance < 0.001 || out.distance < 0.001) continue;
      final dirA = into / into.distance;
      final dirB = out / out.distance;

      Offset end(SurfacePoint seam, Offset dir, double sign) {
        final side = Offset(-dir.dy, dir.dx) * half * sign;
        return _projectSurface(
          SurfacePoint(seam.face, seam.grid + side),
          size,
        );
      }

      final aL = end(seamA, dirA, 1);
      final aR = end(seamA, dirA, -1);
      final bL = end(seamB, dirB, 1);
      final bR = end(seamB, dirB, -1);
      final straight = (aL - bL).distance + (aR - bR).distance;
      final flipped = (aL - bR).distance + (aR - bL).distance;
      if (flipped < straight) {
        _fillScreen(canvas, [aL, aR, bL, bR], paint);
      } else {
        _fillScreen(canvas, [aL, aR, bR, bL], paint);
      }
    }
  }

  /// Straight exit line for the arrow held 0.5s. Clipped to that face.
  void _paintHoldCue(
    Canvas canvas,
    CubeFace face,
    Path faceClip,
    _FaceScreen screen,
  ) {
    final heldId = heldArrowId;
    if (heldId == null) return;

    CanvasArrow? arrow;
    for (final candidate in arrows) {
      if (candidate.id == heldId) {
        arrow = candidate;
        break;
      }
    }
    if (arrow == null || arrow.isExited || hiddenArrowIds.contains(arrow.id)) {
      return;
    }

    final aim = _holdAim(arrow);
    if (aim == null || aim.face != face) return;

    final width = gridCols.toDouble();
    final height = gridRows.toDouble();
    final dir = aim.dir;
    var origin = aim.tip + dir * 0.08;
    var room = _rayHitRect(origin, dir, width, height);
    if (room < 0.42) {
      origin = aim.tip - dir * (0.46 - room);
      origin = Offset(
        origin.dx.clamp(0.05, width - 0.05).toDouble(),
        origin.dy.clamp(0.05, height - 0.05).toDouble(),
      );
      room = _rayHitRect(origin, dir, width, height);
    }
    if (room < 0.16) return;

    final travel = math.max(0.0, room - 0.06);
    if (travel < 0.12) return;
    final exitTip = origin + dir * travel;

    canvas.save();
    canvas.clipPath(faceClip);
    canvas.drawLine(
      screen.map(origin),
      screen.map(exitTip),
      Paint()
        ..color = _holdColor.withValues(alpha: 0.95)
        ..strokeWidth = (screen.unit * 0.075).clamp(1.4, 2.6)
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  ({CubeFace face, Offset tip, Offset dir})? _holdAim(CanvasArrow arrow) {
    final List<Offset> points;
    final CubeFace face;
    if (arrow.crossesEdge) {
      final path = _posedSurfacePath(arrow);
      if (path.length < 2) return null;
      face = path.last.face;
      ({List<Offset> grids, bool isTail, bool isHead})? head;
      for (final run in _faceRuns(arrow, face, path)) {
        if (run.isHead) head = run;
      }
      if (head == null || head.grids.length < 2) return null;
      points = head.grids;
    } else {
      final flat = _flatPaintPoints(arrow);
      if (flat == null || flat.length < 2) return null;
      face = arrow.placedOn;
      points = flat;
    }

    final tip = points.last;
    var aim = Offset.zero;
    for (var i = points.length - 2; i >= 0; i--) {
      aim = tip - points[i];
      if (aim.distance > 0.001) break;
    }
    final exit = arrow.exitDirection.unitVector;
    final visual = aim.distance > 0.001 ? aim / aim.distance : exit;
    final dir = (visual.dx * exit.dx + visual.dy * exit.dy) >= 0.35 ? visual : exit;
    return (face: face, tip: tip, dir: dir);
  }

  double _rayHitRect(Offset origin, Offset dir, double width, double height) {
    const eps = 1e-6;
    var limit = double.infinity;
    if (dir.dx > eps) {
      limit = math.min(limit, (width - origin.dx) / dir.dx);
    } else if (dir.dx < -eps) {
      limit = math.min(limit, (0.0 - origin.dx) / dir.dx);
    }
    if (dir.dy > eps) {
      limit = math.min(limit, (height - origin.dy) / dir.dy);
    } else if (dir.dy < -eps) {
      limit = math.min(limit, (0.0 - origin.dy) / dir.dy);
    }
    if (limit.isInfinite || limit.isNaN || limit <= 0) return 0;
    return limit;
  }

  @override
  bool shouldRepaint(covariant _ArrowCubePainter oldDelegate) => true;
}

class _FaceScreen {
  final double unit;
  final Offset Function(Offset grid) map;

  const _FaceScreen({required this.unit, required this.map});
}

/// Projects each 2D arrow point onto its cube face so the arrow stays
/// fixed to that surface while the cube turns.
_FaceScreen _buildFaceScreen({
  required _FaceFrame frame,
  required Size size,
  required _Quat orientation,
  required int gridCols,
  required int gridRows,
  double zoom = 1.0,
}) {
  Offset projectGrid(Offset grid) {
    final world = frame.gridToWorld(grid, gridCols, gridRows);
    return _CubeMath.project(orientation.rotate(world), size, zoom: zoom);
  }

  final mid = Offset(gridCols / 2, gridRows / 2);
  final center = projectGrid(mid);
  final stepU = (projectGrid(mid + const Offset(1, 0)) - center).distance;
  final stepV = (projectGrid(mid + const Offset(0, 1)) - center).distance;

  return _FaceScreen(unit: math.min(stepU, stepV), map: projectGrid);
}

/// Projects a grid point the way the resting gameplay cube does.
/// Used by widget tests to tap a specific arrow after the intro settles.
@visibleForTesting
Offset projectedRestingGridPoint({
  required CubeFace face,
  required Offset grid,
  required int gridCols,
  required int gridRows,
  required Size size,
}) {
  const restYaw = -0.72;
  const restPitch = 0.50;
  final orientation = _Quat.axisAngle(const _Vec3(1, 0, 0), restPitch)
      .multiplied(_Quat.axisAngle(const _Vec3(0, 1, 0), restYaw));
  final world = _FaceFrame.of(face).gridToWorld(grid, gridCols, gridRows);
  return _CubeMath.project(
    orientation.rotate(world),
    size,
    zoom: 1.014,
  );
}
