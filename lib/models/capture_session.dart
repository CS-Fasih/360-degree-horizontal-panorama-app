import 'dart:math' as math;

import 'capture_frame.dart';

class CaptureSession {
  CaptureSession({this.targetFrames, this.minimumFrames = 6});

  /// Kept as an optional compatibility field for older saved/test sessions.
  /// New captures deliberately do not choose a fixed frame target.
  final int? targetFrames;
  final int minimumFrames;
  final List<CaptureFrame> frames = <CaptureFrame>[];

  bool get hasStarted => frames.isNotEmpty;
  bool get canAttemptStitch => frames.length >= minimumFrames;

  /// A practical safety limit rather than a capture plan. More frames than
  /// this usually add memory pressure without improving a phone panorama.
  bool get canAddFrame => frames.length < 60;

  bool get turnLikelyComplete => rotationDegrees >= 300;

  bool get closingOverlapLikely => rotationDegrees >= 330;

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

  double get lastRotationGap {
    if (frames.length < 2) return 0;
    return (frames.last.rotationDegrees -
            frames[frames.length - 2].rotationDegrees)
        .abs();
  }

  String get coverageMessage {
    if (frames.isEmpty) return 'Start at your reference direction.';
    if (frames.length < minimumFrames) {
      return 'Capture ${minimumFrames - frames.length} more overlapping frame(s) to enable stitching.';
    }
    if (rotationDegrees < 240) {
      return 'Keep rotating; the app is looking for your starting direction.';
    }
    if (rotationDegrees < 300) {
      return 'Almost there — continue until the view returns to the start.';
    }
    if (averageRotationGap > 65) {
      return 'Coverage is ready, but one gap is wide; an extra overlap frame may help.';
    }
    if (closingOverlapLikely) {
      return 'Starting direction detected — finish when the last view overlaps the first.';
    }
    return 'Coverage looks ready; native alignment will correct small capture errors.';
  }
}
