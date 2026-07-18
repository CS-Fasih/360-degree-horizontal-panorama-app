# Panorama 360 Capture

Panorama 360 Capture is a Flutter mobile app for recording one complete horizontal camera rotation and stitching it on-device. The capture guide uses accelerometer and gyroscope data to keep the phone level, records the vertical error at every frame, and passes the original images to OpenCV's native calibrated panorama stitcher.

## Accuracy design

- A fixed capture target (6, 12, or 18 frames) gives the user predictable overlap.
- The live guide shows a horizon line and tilt error in degrees. Subsequent frames are guarded until the phone is level; recorded orientation error is also surfaced before stitching.
- Gyroscope integration tracks approximate rotation and detects large angular gaps; it is guidance, not a substitute for visual registration.
- Native OpenCV `Stitcher` uses perspective registration, exposure compensation, seam estimation, bundle camera adjustment, and horizontal wave correction.
- The app estimates the transform before composition, so camera-parameter failures are reported before an output is displayed.
- Soft errors receive a recovery attempt with a lower confidence profile; truly failed alignment never becomes a fake panorama.

## Run

Install Flutter 3.38+ and Android Studio (including an Android SDK, platform
tools, NDK, and CMake), then verify the toolchain:

```bash
flutter doctor
flutter pub get
flutter run
```

For iOS, open `ios/Runner.xcworkspace` on macOS after installing Xcode and
CocoaPods. The first Android/iOS build takes longer because `dartcv4` compiles
the selected OpenCV 4.13 modules as native assets.

The selected modules include `features2d`, `calib3d`, `stitching`, `photo`, and
their dependencies. Later incremental builds reuse that output.

The device must have a camera and motion sensors. Grant camera and motion access when prompted. Keep the lens at one rotation point, start level, use 25–50% overlap, and return to the starting direction before finishing.

This repository intentionally keeps native OpenCV through `opencv_dart`; it does not use a browser or a JavaScript runtime.

## Capture flow

1. Grant camera access when prompted; motion access is used when the platform
   exposes it.
2. Choose a six-, twelve-, or eighteen-frame rotation. The first reference
   frame is captured automatically after the phone establishes a gravity
   baseline.
3. Keep the live horizon line level and rotate around the lens. The next-frame
   control waits for the planned angle and refuses a visibly tilted frame.
4. Finish after returning to the starting direction. OpenCV must register every
   frame, including the closing overlap; otherwise the app reports a clear
   alignment error and produces no partial panorama.
5. Review the interactive result and the recorded quality report. The JPEG is
   written to the app documents directory.

The stitcher uses perspective registration, camera-parameter adjustment,
exposure compensation, seam estimation, multiband blending, horizontal wave
correction, and a final empty-border trim. It never invents sky or ground
pixels. A successful result is a horizontal cylindrical-style camera panorama,
not a synthetic 360×180 sphere.
