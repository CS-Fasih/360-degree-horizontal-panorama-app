import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

class MotionSnapshot {
  const MotionSnapshot({
    this.rotationDegrees = 0,
    this.tiltDegrees = 0,
    this.horizonDegrees = 0,
    this.gravityX = 0,
    this.gravityY = -1,
    this.gravityZ = 0,
    this.baselineReady = false,
    this.sensorAvailable = true,
  });

  final double rotationDegrees;
  final double tiltDegrees;
  final double horizonDegrees;
  final double gravityX;
  final double gravityY;
  final double gravityZ;
  final bool baselineReady;
  final bool sensorAvailable;

  bool get levelEnough =>
      !sensorAvailable || (baselineReady && tiltDegrees <= 3.5);
}

/// Provides capture guidance only. Visual OpenCV registration remains the
/// source of truth; inertial sensors reduce vertical error before capture.
class MotionGuide extends ValueNotifier<MotionSnapshot> {
  MotionGuide() : super(const MotionSnapshot());

  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroscopeSubscription;
  DateTime? _lastGyroscopeTime;
  Completer<void>? _baselineCompleter;
  double _rotationRadians = 0;
  double _gravityX = 0;
  double _gravityY = -1;
  double _gravityZ = 0;
  double _baselineGravityX = 0;
  double _baselineGravityY = -1;
  double _baselineGravityZ = 0;
  double _baselineHorizonRadians = 0;
  bool _baselineReady = false;
  bool _sessionStarted = false;

  Future<void> start() async {
    await stop();
    _sessionStarted = true;
    _lastGyroscopeTime = null;
    _rotationRadians = 0;
    _baselineReady = false;
    _baselineCompleter = Completer<void>();
    value = const MotionSnapshot();
    _accelerometerSubscription = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen(_onAccelerometer, onError: _markUnavailable);
    _gyroscopeSubscription = gyroscopeEventStream(
      samplingPeriod: const Duration(milliseconds: 20),
    ).listen(_onGyroscope, onError: _markUnavailable);
    await _baselineCompleter?.future.timeout(
      const Duration(milliseconds: 700),
      onTimeout: () {},
    );
    if (!_baselineReady) {
      _markUnavailable(
        StateError('Motion sensors did not provide a baseline.'),
      );
    }
  }

  Future<void> stop() async {
    _sessionStarted = false;
    await _accelerometerSubscription?.cancel();
    await _gyroscopeSubscription?.cancel();
    _accelerometerSubscription = null;
    _gyroscopeSubscription = null;
  }

  void _onAccelerometer(AccelerometerEvent event) {
    final magnitude = math.sqrt(
      event.x * event.x + event.y * event.y + event.z * event.z,
    );
    if (magnitude < 0.1) return;
    _gravityX = event.x / magnitude;
    _gravityY = event.y / magnitude;
    _gravityZ = event.z / magnitude;
    if (!_baselineReady && _sessionStarted) {
      _baselineGravityX = _gravityX;
      _baselineGravityY = _gravityY;
      _baselineGravityZ = _gravityZ;
      _baselineHorizonRadians = math.atan2(_gravityX, -_gravityY);
      _baselineReady = true;
      if (!(_baselineCompleter?.isCompleted ?? true)) {
        _baselineCompleter?.complete();
      }
    }
    _publish();
  }

  void _onGyroscope(GyroscopeEvent event) {
    final now = DateTime.now();
    final previous = _lastGyroscopeTime;
    _lastGyroscopeTime = now;
    if (previous != null && _sessionStarted) {
      final seconds =
          now.difference(previous).inMicroseconds /
          Duration.microsecondsPerSecond;
      if (seconds > 0 && seconds < 0.25) {
        // Project angular velocity onto gravity. Unlike using one fixed phone
        // axis, this measures the horizontal turn correctly in portrait and
        // remains stable when the user makes a small pitch/roll correction.
        final horizontalTurnRate =
            event.x * _gravityX + event.y * _gravityY + event.z * _gravityZ;
        _rotationRadians += horizontalTurnRate * seconds;
      }
    }
    _publish();
  }

  void _publish() {
    final dot =
        (_gravityX * _baselineGravityX +
                _gravityY * _baselineGravityY +
                _gravityZ * _baselineGravityZ)
            .clamp(-1.0, 1.0);
    final horizonRadians = math.atan2(_gravityX, -_gravityY);
    var horizonError = horizonRadians - _baselineHorizonRadians;
    while (horizonError > math.pi) {
      horizonError -= 2 * math.pi;
    }
    while (horizonError < -math.pi) {
      horizonError += 2 * math.pi;
    }
    value = MotionSnapshot(
      rotationDegrees: _rotationRadians.abs() * 180 / math.pi,
      tiltDegrees: math.acos(dot) * 180 / math.pi,
      horizonDegrees: horizonError * 180 / math.pi,
      gravityX: _gravityX,
      gravityY: _gravityY,
      gravityZ: _gravityZ,
      baselineReady: _baselineReady,
      sensorAvailable: value.sensorAvailable,
    );
  }

  void _markUnavailable(Object error) {
    if (!(_baselineCompleter?.isCompleted ?? true)) {
      _baselineCompleter?.complete();
    }
    value = MotionSnapshot(
      rotationDegrees: value.rotationDegrees,
      tiltDegrees: value.tiltDegrees,
      horizonDegrees: value.horizonDegrees,
      gravityX: value.gravityX,
      gravityY: value.gravityY,
      gravityZ: value.gravityZ,
      baselineReady: value.baselineReady,
      sensorAvailable: false,
    );
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}
