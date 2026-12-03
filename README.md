# Baseline

For frame-level limb review, athlete profiles and the Firebase pilot, see the [coach pilot guide](docs/COACH-PILOT.md).

For instrumented testing at 0, 5, 10 and 20 m, see the [four-station field protocol, exports and test commands](docs/FIELD-PILOT.md).


Native iPhone app. A phone on a tripod records a 20 m acceleration, and the app times it and explains it. Timing and pose analysis run on the phone. Coaches can save athlete and run summaries to the Firebase pilot or request an AI-assisted draft.

Read `STATUS.md` first: it says what is built and how far each part has been checked. `docs/PLAN.md` is the build plan as it stands.

## Layout

```
SprintApp.xcodeproj         The Xcode project
App/                        SwiftUI app target: models, screens
  Features/Capture/         New test: calibrate, run, result
  Features/FieldKit/        Phase 0: plain recording, camera format sheet
Packages/
  SprintCore/               The measurement maths. Pure Swift, fully tested
  PoseKit/                  Pose models behind one protocol (Apple Vision so far)
  CaptureKit/               Camera, recording, level and bump detection
  AnalysisKit/              Runs a clip through pose and the core
Tools/reference/            Python mirror of the core maths
Tools/sprintbench/          Command-line bench: the app's analysis, on the Mac
docs/PLAN.md                Build plan
```

The rule that keeps this testable: all measurement lives in SprintCore, which knows nothing about cameras, Vision or SwiftUI. The other packages only move frames and numbers in and out of it.

## Open it in Xcode

Needs Xcode 26 and, for the camera, an iPhone on iOS 26.

```
open SprintApp.xcodeproj
```

Pick your team under the SprintApp target's Signing and Capabilities, then run. Files added under `App/` join the target on their own; the project does not list them one by one.

In the Simulator there is no camera, so New Test runs on a drawn demo scene. Every screen works, and the times it shows are not measurements.

## Run the tests

No device needed. The core maths:

```
cd Packages/SprintCore
swift test
```

The clip pipeline and the live path, on a video file the test writes itself:

```
cd Packages/AnalysisKit
swift test
```

## Analyse a clip on the Mac

```
cd Tools/sprintbench
swift run sprintbench info  <clip>
swift run sprintbench still <clip> --at 1.0 --out frame.png
swift run sprintbench pose  <clip>
swift run sprintbench time  <clip> --marks marks.json
```

`<clip>` is a video file, or a clip folder as the app saves it. `info` reports the measured frame rate, any missing frames, and how the recorder's own timestamps compare with the file's. `pose` runs Apple Vision and saves the track. `time` needs the tapped markers: a run saved by the app has them in `marks.json`.

## Build from the command line

```
xcodebuild -project SprintApp.xcodeproj -scheme SprintApp -destination 'generic/platform=iOS Simulator' build
```

PoseKit and AnalysisKit also build for macOS (`swift build` in either folder), so clips recorded on the phone can be analysed on the Mac.

## Getting clips off the phone

Settings, Field Recording saves each clip as a folder holding `video.mov` and `capture.json` (every frame's timestamp, dropped and repeated frame counts, field of view, exposure, how level the phone was). Copy the folders with Finder, or in the Files app under On My iPhone, Baseline, FieldClips.

## Check the maths without Swift

```
python3 Tools/reference/reference.py
```

This runs the same algorithms in Python against the same synthetic scene the Swift tests use.
