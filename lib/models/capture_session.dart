import 'dart:math' as math;

import 'capture_frame.dart';

class CaptureSession {
  CaptureSession({required this.targetFrames});

  final int targetFrames;
  final List<CaptureFrame> frames = <CaptureFrame>[];

  bool get hasStarted => frames.isNotEmpty;
  bool get canAttemptStitch => frames.length >= 6;

  double get rotationDegrees {
    if (frames.length < 2) return 0;
    return (frames.last.rotationDegrees - frames.first.rotationDegrees).abs();
  }

  double get maximumVerticalStepError {
    if (frames.length < 2) return 0;
    var maximum = 0.0;
    for (var i = 1; i < frames.length; i++) {
      final current = frames[i];
      final previous = frames[i - 1];
      final difference =
          current.orientationAvailable && previous.orientationAvailable
          ? math.acos(
                  (current.gravityX * previous.gravityX +
                          current.gravityY * previous.gravityY +
                          current.gravityZ * previous.gravityZ)
                      .clamp(-1.0, 1.0),
                ) *
                180 /
                math.pi
          : (current.tiltDegrees - previous.tiltDegrees).abs();
      if (difference > maximum) maximum = difference;
    }
    return maximum;
  }

  double get averageRotationGap {
    if (frames.length < 2) return 0;
    var total = 0.0;
    for (var i = 1; i < frames.length; i++) {
      total += (frames[i].rotationDegrees - frames[i - 1].rotationDegrees)
          .abs();
    }
    return total / (frames.length - 1);
  }

  String get coverageMessage {
    if (frames.isEmpty) return 'Start at your reference direction.';
    if (frames.length < 6) return 'Capture at least 6 overlapping frames.';
    if (rotationDegrees < 300) {
      return 'Rotate farther before finishing the full circle.';
    }
    if (maximumVerticalStepError > 6) {
      return 'Large vertical drift detected between frames.';
    }
    return 'Coverage looks ready for native alignment.';
  }
}
