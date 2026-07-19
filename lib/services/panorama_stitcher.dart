import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:opencv_dart/opencv.dart' as cv;
import 'package:path_provider/path_provider.dart';

import '../models/capture_session.dart';

class StitchingException implements Exception {
  const StitchingException(this.title, this.message);

  final String title;
  final String message;

  @override
  String toString() => '$title: $message';
}

class StitchQualityReport {
  const StitchQualityReport({
    required this.frameCount,
    required this.rotationDegrees,
    required this.maximumVerticalStepError,
    required this.averageRotationGap,
  });

  final int frameCount;
  final double rotationDegrees;
  final double maximumVerticalStepError;
  final double averageRotationGap;

  bool get completeTurnLikely => rotationDegrees >= 300;

  List<String> get warnings {
    final result = <String>[];
    if (!completeTurnLikely) {
      result.add('The motion sensors did not confirm a complete 360° turn.');
    }
    if (maximumVerticalStepError > 6) {
      result.add(
        'Vertical drift reached ${maximumVerticalStepError.toStringAsFixed(1)}°.',
      );
    }
    if (averageRotationGap > 55) {
      result.add('Some consecutive frames are far apart; overlap may be weak.');
    }
    return result;
  }
}

class PanoramaResult {
  const PanoramaResult({
    required this.bytes,
    required this.filePath,
    required this.report,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final String filePath;
  final StitchQualityReport report;
  final int width;
  final int height;
}

class PanoramaStitcher {
  Future<PanoramaResult> stitch(CaptureSession session) async {
    if (!session.canAttemptStitch) {
      throw const StitchingException(
        'More frames are needed',
        'Capture at least six overlapping frames before stitching.',
      );
    }
    final paths = session.frames
        .map((frame) => frame.path)
        .toList(growable: false);
    final report = StitchQualityReport(
      frameCount: session.frames.length,
      rotationDegrees: session.rotationDegrees,
      maximumVerticalStepError: session.maximumVerticalStepError,
      averageRotationGap: session.averageRotationGap,
    );

    // FFI calls are isolated from the Flutter UI isolate so a large panorama
    // cannot freeze the capture screen.
    final stitched = await Isolate.run(() => _stitchNative(paths));
    final directory = await getApplicationDocumentsDirectory();
    final filename = 'panorama_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final file = File('${directory.path}/$filename');
    await file.writeAsBytes(stitched.bytes, flush: true);
    return PanoramaResult(
      bytes: stitched.bytes,
      filePath: file.path,
      report: report,
      width: stitched.width,
      height: stitched.height,
    );
  }

  static _NativeStitchedImage _stitchNative(List<String> paths) {
    final images = <cv.Mat>[];
    try {
      for (final path in paths) {
        final decoded = cv.imread(path, flags: cv.IMREAD_COLOR);
        if (decoded.isEmpty) {
          throw StitchingException(
            'Unreadable capture',
            'OpenCV could not read ${path.split('/').last}.',
          );
        }
        // Mobile cameras can produce 8–12 MP images. Cap the working edge so
        // all frames plus the multiband blender fit safely in device memory;
        // the final panorama still retains enough detail for a wide export.
        final longestEdge = decoded.cols > decoded.rows
            ? decoded.cols
            : decoded.rows;
        if (longestEdge > 2560) {
          final scale = 2560 / longestEdge;
          final resized = cv.resize(decoded, (
            (decoded.cols * scale).round(),
            (decoded.rows * scale).round(),
          ), interpolation: cv.INTER_AREA);
          decoded.dispose();
          images.add(resized);
        } else {
          images.add(decoded);
        }
      }

      // Start with the accurate, high-confidence profiles. The final profile
      // is intentionally more forgiving of mild blur and exposure changes.
      const profiles = <(double, double)>[
        (0.75, 1.0),
        (0.45, 0.65),
        (0.30, 0.30),
      ];
      for (final profile in profiles) {
        final result = _tryProfile(
          images,
          profile,
          minimumRegistered: images.length,
        );
        if (result != null) return result;
      }

      // One accidental frame should not throw away an otherwise useful
      // rotation. Retry by excluding each candidate once. This is bounded so
      // a large capture remains responsive and still requires a strong
      // connected panorama component, never a partial or invented result.
      if (images.length > 6) {
        const recoveryProfiles = <(double, double)>[(0.45, 0.40), (0.25, 0.20)];
        for (var excluded = 0; excluded < images.length; excluded++) {
          final candidate = <cv.Mat>[];
          for (var index = 0; index < images.length; index++) {
            if (index != excluded) candidate.add(images[index]);
          }
          for (final profile in recoveryProfiles) {
            final result = _tryProfile(
              candidate,
              profile,
              minimumRegistered: candidate.length,
            );
            if (result != null) return result;
          }
        }
      }
      throw const StitchingException(
        'Alignment could not be solved',
        'OpenCV could not find a connected camera solution. Try another overlapping frame, undo the last blurry frame, keep the lens in one position, and rotate farther around the starting direction.',
      );
    } on StitchingException {
      rethrow;
    } catch (error) {
      throw StitchingException('Native stitching failed', error.toString());
    } finally {
      for (final image in images) {
        image.dispose();
      }
    }
  }

  static _NativeStitchedImage? _tryProfile(
    List<cv.Mat> images,
    (double, double) profile, {
    required int minimumRegistered,
  }) {
    if (images.length < 3) return null;
    final stitcher = cv.Stitcher.create(mode: cv.StitcherMode.PANORAMA)
      ..registrationResol = profile.$1
      ..seamEstimationResol = 0.1
      ..compositingResol = -1
      ..panoConfidenceThresh = profile.$2
      ..waveCorrection = true
      ..waveCorrectKind = cv.WaveCorrectKind.HORIZONTAL.index
      ..interpolationFlags = cv.INTER_LINEAR;
    try {
      final imageVector = images.cvd;
      late final cv.StitcherStatus estimated;
      try {
        estimated = stitcher.estimateTransform(imageVector);
      } finally {
        imageVector.dispose();
      }
      if (estimated != cv.StitcherStatus.OK) return null;
      final component = stitcher.component;
      final registered = component.length;
      component.dispose();
      if (registered < minimumRegistered) return null;
      final (status, panorama) = stitcher.composePanorama();
      if (status != cv.StitcherStatus.OK || panorama.isEmpty) {
        panorama.dispose();
        return null;
      }
      final output = _cropEmptyBorders(panorama);
      final jpegParams = cv.VecI32.fromList([cv.IMWRITE_JPEG_QUALITY, 96]);
      final (encoded, bytes) = cv.imencode('.jpg', output, params: jpegParams);
      jpegParams.dispose();
      final width = output.cols;
      final height = output.rows;
      output.dispose();
      if (!identical(output, panorama)) panorama.dispose();
      if (!encoded || bytes.isEmpty) return null;
      return _NativeStitchedImage(bytes, width, height);
    } catch (_) {
      return null;
    } finally {
      stitcher.dispose();
    }
  }

  /// Stitcher can leave a narrow black polygon around the valid projection,
  /// especially when the phone was not perfectly level. Trim only the outer
  /// connected black border; real dark scene content inside the pano remains.
  static cv.Mat _cropEmptyBorders(cv.Mat panorama) {
    final gray = cv.cvtColor(panorama, cv.COLOR_BGR2GRAY);
    final (_, mask) = cv.threshold(gray, 2, 255, cv.THRESH_BINARY);
    final (contours, hierarchy) = cv.findContours(
      mask,
      cv.RETR_EXTERNAL,
      cv.CHAIN_APPROX_SIMPLE,
    );
    cv.Rect? best;
    var bestArea = 0;
    try {
      for (var i = 0; i < contours.length; i++) {
        final rect = cv.boundingRect(contours[i]);
        final area = rect.width * rect.height;
        if (area > bestArea) {
          best?.dispose();
          best = rect;
          bestArea = area;
        } else {
          rect.dispose();
        }
      }
      final selected = best;
      if (selected == null ||
          selected.width < panorama.cols * 0.5 ||
          selected.height < panorama.rows * 0.5) {
        selected?.dispose();
        return panorama;
      }
      final cropped = panorama.region(selected);
      selected.dispose();
      return cropped;
    } finally {
      gray.dispose();
      mask.dispose();
      contours.dispose();
      hierarchy.dispose();
    }
  }
}

class _NativeStitchedImage {
  const _NativeStitchedImage(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width;
  final int height;
}
