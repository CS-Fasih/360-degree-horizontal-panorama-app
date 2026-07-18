class CaptureFrame {
  const CaptureFrame({
    required this.path,
    required this.sequence,
    required this.rotationDegrees,
    required this.tiltDegrees,
    required this.capturedAt,
    this.gravityX = 0,
    this.gravityY = -1,
    this.gravityZ = 0,
    this.orientationAvailable = false,
  });

  final String path;
  final int sequence;
  final double rotationDegrees;
  final double tiltDegrees;
  final double gravityX;
  final double gravityY;
  final double gravityZ;
  final bool orientationAvailable;
  final DateTime capturedAt;
}
