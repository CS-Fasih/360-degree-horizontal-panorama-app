import 'package:flutter_test/flutter_test.dart';
import 'package:panorama360_capture/models/capture_frame.dart';
import 'package:panorama360_capture/models/capture_session.dart';

void main() {
  test('capture session reports rotation and vertical step error', () {
    final session = CaptureSession(targetFrames: 12)
      ..frames.addAll([
        CaptureFrame(
          path: 'a.jpg',
          sequence: 0,
          rotationDegrees: 0,
          tiltDegrees: 1,
          capturedAt: DateTime(2026),
        ),
        CaptureFrame(
          path: 'b.jpg',
          sequence: 1,
          rotationDegrees: 30,
          tiltDegrees: 3,
          capturedAt: DateTime(2026),
        ),
        CaptureFrame(
          path: 'c.jpg',
          sequence: 2,
          rotationDegrees: 60,
          tiltDegrees: 2,
          capturedAt: DateTime(2026),
        ),
      ]);

    expect(session.rotationDegrees, 60);
    expect(session.averageRotationGap, 30);
    expect(session.maximumVerticalStepError, 2);
    expect(session.canAttemptStitch, isFalse);
    expect(
      session.coverageMessage,
      'Capture 3 more overlapping frame(s) to enable stitching.',
    );
  });

  test('six frames can be attempted while sensor coverage remains visible', () {
    final session = CaptureSession(targetFrames: 6)
      ..frames.addAll(
        List.generate(
          6,
          (index) => CaptureFrame(
            path: '$index.jpg',
            sequence: index,
            rotationDegrees: index * 60,
            tiltDegrees: 1,
            capturedAt: DateTime(2026),
          ),
        ),
      );

    expect(session.canAttemptStitch, isTrue);
    expect(session.rotationDegrees, 300);
    expect(session.maximumVerticalStepError, 0);
  });

  test('orientation vectors catch opposite tilt directions', () {
    final session = CaptureSession(targetFrames: 6)
      ..frames.addAll([
        CaptureFrame(
          path: 'a.jpg',
          sequence: 0,
          rotationDegrees: 0,
          tiltDegrees: 2,
          gravityX: 0.1,
          gravityY: -0.995,
          gravityZ: 0,
          orientationAvailable: true,
          capturedAt: DateTime(2026),
        ),
        CaptureFrame(
          path: 'b.jpg',
          sequence: 1,
          rotationDegrees: 60,
          tiltDegrees: 2,
          gravityX: -0.1,
          gravityY: -0.995,
          gravityZ: 0,
          orientationAvailable: true,
          capturedAt: DateTime(2026),
        ),
      ]);

    expect(session.maximumVerticalStepError, greaterThan(10));
  });

  test('adaptive capture detects completion without a fixed frame target', () {
    final session = CaptureSession()
      ..frames.addAll(
        List.generate(
          20,
          (index) => CaptureFrame(
            path: '$index.jpg',
            sequence: index,
            rotationDegrees: index == 19 ? 334 : index * 17,
            tiltDegrees: 1,
            capturedAt: DateTime(2026),
          ),
        ),
      );

    expect(session.canAttemptStitch, isTrue);
    expect(session.turnLikelyComplete, isTrue);
    expect(session.canAddFrame, isTrue);
    expect(session.targetFrames, isNull);
  });

  test('adaptive capture allows a safe number of overlapping frames', () {
    final session = CaptureSession()
      ..frames.addAll(
        List.generate(
          60,
          (index) => CaptureFrame(
            path: '$index.jpg',
            sequence: index,
            rotationDegrees: index * 6,
            tiltDegrees: 1,
            capturedAt: DateTime(2026),
          ),
        ),
      );

    expect(session.canAttemptStitch, isTrue);
    expect(session.canAddFrame, isFalse);
  });
}
