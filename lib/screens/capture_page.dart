import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/capture_frame.dart';
import '../models/capture_session.dart';
import '../services/motion_guide.dart';
import '../services/panorama_stitcher.dart';
import '../widgets/horizon_overlay.dart';
import '../widgets/result_page.dart';

class CapturePage extends StatefulWidget {
  const CapturePage({super.key});

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> with WidgetsBindingObserver {
  final MotionGuide _motionGuide = MotionGuide();
  final PanoramaStitcher _stitcher = PanoramaStitcher();
  CameraController? _camera;
  CaptureSession? _session;
  int _targetFrames = 12;
  bool _loading = true;
  bool _permissionDenied = false;
  bool _permanentlyDenied = false;
  bool _capturing = false;
  bool _processing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeCamera());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final camera = _camera;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (camera != null) unawaited(camera.dispose());
      unawaited(_motionGuide.stop());
      _camera = null;
      return;
    }
    if (state == AppLifecycleState.resumed && _camera == null) {
      setState(() {
        _loading = true;
        _session = null;
        _capturing = false;
      });
      unawaited(_initializeCamera());
    }
  }

  Future<void> _initializeCamera() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _permissionDenied = true;
        _permanentlyDenied = status.isPermanentlyDenied;
      });
      return;
    }
    try {
      final cameras = await availableCameras();
      final back = cameras.where(
        (camera) => camera.lensDirection == CameraLensDirection.back,
      );
      final description = back.isNotEmpty ? back.first : cameras.first;
      final controller = CameraController(
        description,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _camera = controller;
        _loading = false;
        _permissionDenied = false;
        _permanentlyDenied = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Camera could not be initialized. $error';
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_motionGuide.stop());
    _motionGuide.dispose();
    unawaited(_camera?.dispose() ?? Future<void>.value());
    super.dispose();
  }

  Future<void> _startSession() async {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized || _capturing) return;
    await camera.lockCaptureOrientation(DeviceOrientation.portraitUp);
    await _motionGuide.start();
    setState(() {
      _session = CaptureSession(targetFrames: _targetFrames);
      _capturing = true;
      _error = null;
    });
    await _captureFrame();
  }

  Future<void> _captureFrame() async {
    final camera = _camera;
    final session = _session;
    if (camera == null ||
        session == null ||
        !_capturing ||
        _processing ||
        _isTakingPhoto) {
      return;
    }
    final snapshot = _motionGuide.value;
    if (session.frames.isNotEmpty && snapshot.sensorAvailable) {
      if (!snapshot.levelEnough) {
        _showMessage('Re-level the phone before capturing this frame.');
        return;
      }
      final step = 360 / session.targetFrames;
      final target = (session.frames.length * step).clamp(0, 360);
      final tolerance = (step * 0.35).clamp(6, 14);
      if (snapshot.rotationDegrees < target - tolerance) {
        _showMessage(
          'Rotate farther toward ${target.toStringAsFixed(0)}° before capturing.',
        );
        return;
      }
    }
    _isTakingPhoto = true;
    try {
      final picture = await camera.takePicture();
      final temporary = await getTemporaryDirectory();
      final destination = File(
        '${temporary.path}/pano_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await File(picture.path).copy(destination.path);
      final snapshot = _motionGuide.value;
      session.frames.add(
        CaptureFrame(
          path: destination.path,
          sequence: session.frames.length,
          rotationDegrees: snapshot.rotationDegrees,
          tiltDegrees: snapshot.tiltDegrees,
          gravityX: snapshot.gravityX,
          gravityY: snapshot.gravityY,
          gravityZ: snapshot.gravityZ,
          orientationAvailable:
              snapshot.baselineReady && snapshot.sensorAvailable,
          capturedAt: DateTime.now(),
        ),
      );
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) _showMessage('Could not capture this frame: $error');
    } finally {
      _isTakingPhoto = false;
    }
  }

  bool _isTakingPhoto = false;

  Future<void> _finishSession() async {
    final session = _session;
    if (session == null || !session.canAttemptStitch || _processing) return;
    setState(() => _processing = true);
    try {
      await _motionGuide.stop();
      final result = await _stitcher.stitch(session);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ResultPage(result: result)),
      );
    } on StitchingException catch (error) {
      if (mounted) _showMessage('${error.title}\n\n${error.message}');
    } catch (error) {
      if (mounted) _showMessage('Stitching failed: $error');
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _resetSession() async {
    final oldFrames =
        _session?.frames.map((frame) => frame.path).toList(growable: false) ??
        const <String>[];
    await _motionGuide.stop();
    try {
      await _camera?.unlockCaptureOrientation();
    } catch (_) {
      // Some camera implementations do not support unlocking after a pause.
    }
    for (final path in oldFrames) {
      try {
        await File(path).delete();
      } catch (_) {
        // Temporary capture cleanup is best effort.
      }
    }
    if (!mounted) return;
    setState(() {
      _session = null;
      _capturing = false;
      _error = null;
    });
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Panorama 360', style: TextStyle(fontWeight: FontWeight.w800)),
            Text(
              'Guided camera capture',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Capture guidance',
            onPressed: () => _showHelp(context),
            icon: const Icon(Icons.help_outline_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_permissionDenied) {
      return _PermissionPanel(
        permanentlyDenied: _permanentlyDenied,
        onRetry: _initializeCamera,
      );
    }
    if (_error != null && _camera == null) {
      return _ErrorPanel(message: _error!, onRetry: _initializeCamera);
    }
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized) {
      return const Center(child: Text('Preparing the camera…'));
    }
    return ValueListenableBuilder<MotionSnapshot>(
      valueListenable: _motionGuide,
      builder: (context, motion, _) => _buildCaptureBody(camera, motion),
    );
  }

  Widget _buildCaptureBody(CameraController camera, MotionSnapshot motion) {
    final session = _session;
    final frameCount = session?.frames.length ?? 0;
    final rotation = motion.rotationDegrees;
    final step = 360 / _targetFrames;
    final requiredEndRotation = 360 - step - 18;
    final readyToFinish =
        session != null &&
        session.frames.length >= session.targetFrames &&
        (!motion.sensorAvailable || rotation >= requiredEndRotation);
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 26),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildIntroCard(),
                const SizedBox(height: 14),
                _buildCameraCard(camera, motion, frameCount, rotation),
                const SizedBox(height: 14),
                _buildFrameStrip(session),
                const SizedBox(height: 14),
                if (session != null) _buildQualityCard(session, motion),
                const SizedBox(height: 18),
                if (!_capturing)
                  _buildStartControls()
                else
                  _buildCaptureControls(readyToFinish, motion, frameCount),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIntroCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF0FF),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.threesixty_rounded,
                color: Color(0xFF246BFD),
              ),
            ),
            const SizedBox(width: 13),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'One steady rotation',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'Keep the horizon level and overlap the previous view by about one third.',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraCard(
    CameraController camera,
    MotionSnapshot motion,
    int count,
    double rotation,
  ) {
    final nextTarget = (count * 360 / _targetFrames).clamp(0, 360).toDouble();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: AspectRatio(
        aspectRatio: 0.75,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CameraPreview(camera),
            HorizonOverlay(
              tiltDegrees: motion.tiltDegrees,
              horizonDegrees: motion.horizonDegrees,
              active: _capturing,
            ),
            Positioned(
              top: 14,
              left: 14,
              right: 14,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _GlassPill(
                    icon: motion.levelEnough
                        ? Icons.check_circle_rounded
                        : Icons.warning_amber_rounded,
                    text: motion.sensorAvailable
                        ? 'Tilt ${motion.tiltDegrees.toStringAsFixed(1)}°'
                        : 'Motion sensor unavailable',
                    color: motion.sensorAvailable && motion.levelEnough
                        ? const Color(0xFF16855B)
                        : const Color(0xFFE5A21A),
                  ),
                  _GlassPill(
                    icon: Icons.photo_camera_rounded,
                    text: '$count / $_targetFrames',
                    color: Colors.white,
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: 16,
              left: 16,
              right: 16,
              child: _GlassPill(
                icon: Icons.rotate_right_rounded,
                text:
                    '${rotation.toStringAsFixed(0)}° · next near ${nextTarget.toStringAsFixed(0)}° · ${motion.levelEnough ? 'level' : 're-level'}',
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFrameStrip(CaptureSession? session) {
    final frames = session?.frames ?? const <CaptureFrame>[];
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Captured frames',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 74,
              child: frames.isEmpty
                  ? const Center(
                      child: Text('Your captured views will appear here.'),
                    )
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: frames.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) => ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          children: [
                            Image.file(
                              File(frames[index].path),
                              width: 96,
                              height: 74,
                              fit: BoxFit.cover,
                            ),
                            Positioned(
                              left: 5,
                              bottom: 4,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    '${index + 1}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQualityCard(CaptureSession session, MotionSnapshot motion) {
    final safe =
        motion.sensorAvailable &&
        session.maximumVerticalStepError <= 6 &&
        motion.levelEnough;
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
      decoration: BoxDecoration(
        color: safe ? const Color(0xFFEAF8F2) : const Color(0xFFFFF6E4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: safe ? const Color(0xFFBFE9D6) : const Color(0xFFF2D89D),
        ),
      ),
      child: Row(
        children: [
          Icon(
            safe ? Icons.verified_rounded : Icons.info_outline_rounded,
            color: safe ? const Color(0xFF16855B) : const Color(0xFFAD7413),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${session.coverageMessage} Max step tilt: ${session.maximumVerticalStepError.toStringAsFixed(1)}°.',
              style: TextStyle(
                color: safe ? const Color(0xFF146A4A) : const Color(0xFF805713),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStartControls() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Capture plan',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        const SizedBox(height: 8),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(
              value: 6,
              label: Text('6 frames'),
              icon: Icon(Icons.looks_6_rounded),
            ),
            ButtonSegment(
              value: 12,
              label: Text('12 frames'),
              icon: Icon(Icons.looks_one_rounded),
            ),
            ButtonSegment(
              value: 18,
              label: Text('18 frames'),
              icon: Icon(Icons.grid_3x3_rounded),
            ),
          ],
          selected: {_targetFrames},
          onSelectionChanged: (selection) =>
              setState(() => _targetFrames = selection.first),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _startSession,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Start guided capture'),
        ),
      ],
    );
  }

  Widget _buildCaptureControls(
    bool readyToFinish,
    MotionSnapshot motion,
    int frameCount,
  ) {
    final step = 360 / _targetFrames;
    final nextTarget = (frameCount * step).clamp(0, 360);
    final tolerance = (step * 0.35).clamp(6, 14);
    final guideReady =
        !motion.sensorAvailable ||
        (motion.levelEnough &&
            motion.rotationDegrees >= nextTarget - tolerance);
    final needsWrapFrame = frameCount >= _targetFrames && !readyToFinish;
    final canAddFrame = frameCount < _targetFrames || needsWrapFrame;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed:
              _capturing &&
                  !_processing &&
                  !_isTakingPhoto &&
                  guideReady &&
                  canAddFrame
              ? _captureFrame
              : null,
          icon: _isTakingPhoto
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.camera_rounded),
          label: Text(
            _isTakingPhoto
                ? 'Saving frame…'
                : !motion.levelEnough
                ? 'Level phone to capture'
                : !guideReady
                ? 'Rotate toward ${nextTarget.toStringAsFixed(0)}°'
                : needsWrapFrame
                ? 'Capture closing overlap'
                : canAddFrame
                ? 'Capture next frame'
                : 'Capture plan complete',
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _processing ? null : _resetSession,
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Restart'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: readyToFinish && !_processing
                    ? _finishSession
                    : null,
                icon: _processing
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome_rounded),
                label: Text(_processing ? 'Aligning…' : 'Finish & stitch'),
              ),
            ),
          ],
        ),
        if (_processing) ...[
          const SizedBox(height: 10),
          const Text(
            'OpenCV is estimating camera motion, correcting the horizon, and blending the wrap seam. Keep the app open.',
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  void _showHelp(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => const Padding(
        padding: EdgeInsets.fromLTRB(22, 4, 22, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Capture for accuracy',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            SizedBox(height: 12),
            Text(
              'Stand in one place and rotate around the lens. Keep the blue horizon line level, overlap each previous view by about one third, and avoid moving people or nearby objects.',
            ),
            SizedBox(height: 8),
            Text(
              'The motion guide reduces vertical drift; OpenCV still verifies visual overlap before it creates the final image.',
            ),
          ],
        ),
      ),
    );
  }
}

class _GlassPill extends StatelessWidget {
  const _GlassPill({
    required this.icon,
    required this.text,
    required this.color,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 16),
            const SizedBox(width: 6),
            Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionPanel extends StatelessWidget {
  const _PermissionPanel({
    required this.permanentlyDenied,
    required this.onRetry,
  });

  final bool permanentlyDenied;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.no_photography_rounded,
              size: 58,
              color: Color(0xFF246BFD),
            ),
            const SizedBox(height: 18),
            const Text(
              'Camera access is required',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              permanentlyDenied
                  ? 'Enable Camera in system settings to capture a panorama.'
                  : 'Allow camera access to begin the guided rotation.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: permanentlyDenied ? openAppSettings : onRetry,
              icon: const Icon(Icons.settings_rounded),
              label: Text(permanentlyDenied ? 'Open settings' : 'Allow camera'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 54,
              color: Color(0xFFD44A4A),
            ),
            const SizedBox(height: 14),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 18),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}
