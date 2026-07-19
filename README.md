# Panorama 360 Capture

Panorama 360 Capture is a Flutter mobile app for recording one complete horizontal camera rotation and stitching it on-device. The capture guide uses accelerometer and gyroscope data to keep the phone level, records the vertical error at every frame, and passes the original images to OpenCV's native calibrated panorama stitcher.

## Accuracy design

- Capture is adaptive: there is no 6/12/18 frame target. The user captures as
  many overlapping views as needed, while the guide detects the return toward
  the starting direction and enables stitching after a safe minimum.
- The live guide keeps the camera preview and controls on screen. Tilt and
  overlap gaps become warnings rather than hard capture blocks, so a small
  human mistake can be corrected with an extra frame or Undo last.
- Gyroscope integration tracks approximate rotation and detects large angular gaps; it is guidance, not a substitute for visual registration.
- Native OpenCV `Stitcher` uses perspective registration, exposure compensation, seam estimation, bundle camera adjustment, and horizontal wave correction.
- The app estimates the transform before composition, so camera-parameter failures are reported before an output is displayed.
- Soft errors receive lower-confidence recovery profiles. If one captured view
  is blurry or disconnected, the stitcher retries while excluding that one
  frame; truly failed alignment never becomes a fake panorama.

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

The device must have a camera and motion sensors. Grant camera and motion access when prompted. Keep the lens at one rotation point, start level, use 25–50% overlap, and return to the starting direction before finishing. The app accepts extra frames and small tilt/spacing mistakes, but it still requires at least six overlapping views and a connected visual solution.

This repository intentionally keeps native OpenCV through `opencv_dart`; it does not use a browser or a JavaScript runtime.

## Capture flow

1. Grant camera access when prompted; motion access is used when the platform
   exposes it.
2. Start adaptive capture. The first reference frame is captured automatically
   after the phone establishes a gravity baseline.
3. Keep the live camera preview visible while rotating around the lens. Capture
   whenever the current view overlaps the previous one; tilt and wide-gap
   mistakes are recorded as warnings instead of blocking the shutter.
4. Finish after returning to the starting direction. The app detects likely
   completion from the accumulated turn rather than a fixed frame count. If a
   frame is bad, native recovery can retry without that isolated frame; if the
   visual graph is still disconnected, the app reports a clear alignment error
   and produces no partial panorama.
5. Review the interactive result and the recorded quality report. The JPEG is
   written to the app documents directory.

The stitcher uses perspective registration, camera-parameter adjustment,
exposure compensation, seam estimation, multiband blending, horizontal wave
correction, and a final empty-border trim. It never invents sky or ground
pixels. A successful result is a horizontal cylindrical-style camera panorama,
not a synthetic 360×180 sphere.
