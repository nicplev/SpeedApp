# Build status

3 December 2026. First real build. Read `docs/PLAN.md` for what changed in the plan and what comes next.

## The one thing to know first

**It compiles, the core is tested, and the app runs in the Simulator. Nothing has run on an iPhone yet.** The camera, the recorder, Apple Vision pose and the motion sensors are compiled and reviewed but not exercised: the Simulator has no camera.

## What has been checked, and how

| Check | Result |
|---|---|
| SprintCore builds in Swift 6 and `swift test` passes | 53 tests in 11 suites, all passing |
| PSR worked example from the brief | 65 / 54 / 44 / 52 and 52 / 82 / 66 / 74, reproduced exactly |
| PoseKit, CaptureKit, AnalysisKit build for iOS 26 | No errors, no warnings |
| PoseKit and AnalysisKit build for macOS | Yes |
| The app builds for the Simulator and for an iPhone (unsigned) | Yes |
| The app launches in the Simulator, and the data store opens | Yes |
| Full test flow in the Simulator on the demo scene | Eight markers tapped, calibration accepted at 0.2 cm, model sprint timed at 3.06 s for 20 m against 3.06 s expected |
| Zoomed tap lands on the pixel tapped | Yes, checked by eye at full zoom |
| Screens rotate to landscape for the camera stages and back | Yes |
| Camera, recording, Vision pose, motion sensors | **Not run** |
| Field Recording and Camera Formats screens | Open in the Simulator and show their no-camera state. Recording itself **not run** |

## What is built

| Part | State |
|---|---|
| **SprintCore**: ground calibration, start, splits, top speed, filters, step table, PSR 1.0-draft, capture profiles, metric gates, baseline | Tested |
| **SprintCore**: synthetic scene, framing maths (distance needed for a lens), setup-error tests | New, tested |
| **PoseKit**: `PoseEstimator` protocol, Apple Vision estimator | Compiles for iOS and macOS, never run |
| **CaptureKit**: camera setup per profile, locked frame rate, short shutter, recorder with timestamps, level and bump monitor | Compiles, never run |
| **CaptureKit**: full-resolution still for calibration, camera format sheet, `capture.json` sidecar | New, compiles, never run |
| **AnalysisKit**: clip reader, pose tracking, and a separate measuring step that works from a saved pose track | Measuring step runs in the Simulator demo. Clip reading and pose never run |
| **App**: athletes, new test, calibrate on a zoomable still, run, result, formula, contact definition, accuracy page | Runs in the Simulator on the demo scene |
| **App**: Field Recording and Camera Formats, for Phase 0 | New. Needs a phone |
| **Xcode project** | Committed. Open `SprintApp.xcodeproj` |

About 7,700 lines of Swift, of which 750 are tests.

## Fixed since the first draft

- Calibration taps on the live preview were too coarse to be useful. Markers are now tapped on a frozen frame with pinch zoom and one-pixel nudges.
- The camera was set up again every time one capture screen followed another. It is now set up once.
- Exposure and focus stayed locked after the first run. They are released after each recording.
- The recorded frame's orientation was left to chance. The camera screens now hold one landscape direction.
- A double-tap gesture on the calibration picture swallowed quick taps. Removed.
- A run recorded without a clip (the demo) could not be saved. It can now.

## Not built yet

- The contact detector. Phase 2, and it needs real clips first.
- Ready detection and auto-stop. Recording is started and stopped by hand. The timing start still comes from the hip.
- A Reuse Calibration button. The model already knows when it is allowed.
- The framing check screen. The field recorder shows the distance the lens needs; the test flow does not yet.
- Analysing a saved field clip inside the app.
- Saving the test session record with a run.
- A pose model with heel and toe points. Phase 0 decides which.
- Hip height and oscillation, joint angles, skeleton overlay, PSR report screen, compare, exports.

## Known rough edges

- The capture screens' layout has only been seen on one simulated iPhone.
- Every threshold marked "draft" in the code is an estimate. Phase 0 clips set them.
- PoseKit, CaptureKit, AnalysisKit and the app still compile in Swift 5 language mode. SprintCore is Swift 6.

## Next steps

1. Open `SprintApp.xcodeproj`, choose your team under Signing, and run it on the iPhone.
2. Settings, Camera Formats: share the list.
3. Settings, Field Recording: record one clip and check its line says "clean".
4. The Phase 0 filming session in `docs/PLAN.md`.
