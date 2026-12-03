# Build status

The field-pilot implementation and its current verification steps are in [the four-station field protocol](docs/FIELD-PILOT.md). The baseline below records the pre-pilot build.

3 December 2026, second pass. Read `docs/PLAN.md` for what changed in the plan and what comes next.

## The one thing to know first

**It compiles, the core and the clip pipeline are tested on the Mac, and the app runs in the Simulator. Nothing has run on an iPhone yet.** The camera, the recorder, Apple Vision pose on a real athlete and the motion sensors are compiled and reviewed but not exercised.

## What has been checked, and how

| Check | Result |
|---|---|
| SprintCore builds in Swift 6 and `swift test` passes | 119 tests in 19 suites, all passing |
| PSR worked example from the brief | 65 / 54 / 44 / 52 and 52 / 82 / 66 / 74, reproduced exactly with the brief's anchors (formula 1.0-draft) |
| PSR anchors against published race data | Formula 1.1-draft moves two 0 to 10 m anchors that the Rome 1987 race analyses show nobody reaches: speed scores 100 at 6.0 m/s (was 7.0), step length at 1.5 m (was 2.2). New runs use 1.1-draft |
| Intensity band per run | Each run by a named athlete is rated as a share of their best 20 m of the last twelve weeks: sprint at 95% or more, stride from 75%, tempo below. Seen in the Simulator for a first run (not rated), a second (sprint, 100%) and, with a saved run edited to be faster, a stride (93%). The tempo label and the baseline restriction are unit-tested only |
| Session rules on the result screen | A run that is a best, level with the best, or a drop from today's best shows the signal and Charlie Francis's rule for it. The drop was seen in the Simulator against an edited saved run; the two "best" cases are unit-tested only |
| Run context | Start, surface, footwear, wind, cue, how it felt and a note are saved with each run and can be edited on a saved run. Ratings, session rules and the baseline only compare runs from the same start, surface and footwear; a tailwind run cannot set the best for others. Seen in the Simulator: the setup form, the result screen, a saved run edited, and the values in the store |
| Standing height from the calibrated picture | An athlete who stands tall and still before a run has their height read from the nose's height above the ground plus 14.5 cm (rule standing-1.0-draft). Shown on the result beside the profile height, with a warning when they differ by more than 6 cm, and offered for a profile that has none. On the synthetic scene: within 0.5 cm mid-lane, 2 cm on either lane line, 2 cm with two pixels of pose noise at 1080p; a set position, bent knees or a walk past give no reading. Seen in the Simulator on the demo scene (177 cm for a drawn athlete of 178 cm, from a hand-tapped calibration). **Never run on a person, and not checked against a tape measure** |
| Data store version 2 | The context fields are a new store version with a migration from version 1. A version 1 store with two saved runs opened under the new build with both runs intact |
| Clip to time on a real video file, on the Mac | A written clip of the model sprint is read back and timed to within 0.01 s. `swift test` in `Packages/AnalysisKit`, 7 tests |
| Frame timestamps survive the video file | Yes, after a fix. See below |
| A missing frame is flagged and does not move the time | Yes |
| The athlete is found again after being lost mid-run | Yes |
| Ready and auto-stop on a clip replayed through the live path | Arms 1.0 s after the athlete is still, stops 1.0 to 1.2 s after the finish |
| `sprintbench` on a sample clip | All four commands run. Apple Vision runs on the Mac |
| The app builds for the Simulator and for an iPhone (unsigned) | Yes, no warnings |
| Full test flow in the Simulator on the demo scene | Calibrate, Ready, Running, auto-stop, result with speed curve, save, reuse calibration, saved run in the Runs tab |
| Camera, recording, Vision pose on a person, motion sensors | **Not run** |
| Field Recording and Camera Formats | Open in the Simulator in their no-camera state. Recording **not run** |

## Found and fixed by testing

- **Frame timestamps were being rounded in the video file.** Left to itself, the video writer stores frame times in 600ths of a second. A 240 fps frame lasts 2.5 of those, so every timestamp read back was up to 0.8 ms out and the gaps alternated between 3.3 and 5 ms. The Mac clip test caught it. The recorder now sets its own time base (240,000 ticks a second).
- Quick taps on the calibration picture were dropped by a double-tap gesture. Removed.
- After a near-row-only fit the screen still asked for the far row and hid the verdict.
- The joint-angle gate passed a 1080p full-run view that the plan's own table marks low confidence, and neither it nor the contact gate checked that the pose model supplies the body points they need.

## What is built

| Part | State |
|---|---|
| **SprintCore**: ground calibration, start, splits, top speed, filters, step table, PSR 1.1-draft (1.0-draft kept), reference races, capture profiles, metric gates, baseline | Tested |
| **SprintCore**: Ready and auto-stop rule, framing check, split lines for drawing, synthetic scene, setup-error tests | Tested |
| **SprintCore**: standing height from the calibrated picture, and its check against the profile height | Tested. The live look that feeds it on a phone (the clip itself opens with the athlete already set) is compiled, never run |
| **PoseKit**: `PoseEstimator` protocol, Apple Vision estimator | Runs on the Mac on a clip with no person in it. Never run on a person |
| **CaptureKit**: camera per profile, locked frame rate, short shutter, recorder with timestamps, level and bump monitor, stills, format sheet, `capture.json`, frame tap for the live look, discard | Compiles, never run |
| **AnalysisKit**: clip reader, pose tracking with athlete-following crops, measuring from a saved pose track, live athlete monitor | Tested on the Mac with a stand-in pose model |
| **App**: athletes, new test, calibrate on a zoomable still with the fitted lines drawn back, run with Ready and auto-stop, result with speed curve, Runs tab, saved-run report, calibration reuse, formula, contact definition, accuracy page | Runs in the Simulator on the demo scene |
| **App**: Field Recording and Camera Formats, for Phase 0 | Needs a phone |
| **`Tools/sprintbench`**: clip info, still export, pose track, timing, from the terminal | Runs on the Mac |
| **Xcode project** | Committed. Open `SprintApp.xcodeproj` |

About 9,900 lines of Swift, of which 1,300 are tests.

## How a run is stored

Each run has a folder under Application Support/Runs holding `video.mov`, `capture.json` (the recording's own facts), `marks.json` (the tapped markers), `pose.json` (the pose track) and `result.json` (start, splits, speed samples, recording quality). The database record holds the headline numbers and the versions. A run that is not saved is deleted with its video. A clip whose analysis fails is moved to Field Recording, where the Files app can reach it.

## Not built yet

- The contact detector. Phase 2, and it needs real clips first.
- Analysing a saved field clip inside the app. `sprintbench` does it on the Mac.
- A pose model with heel and toe points. Phase 0 decides which.
- Hip height and oscillation, joint angles, skeleton overlay, PSR report screen, compare, exports.
- Deleting a run's video while keeping its numbers, and a storage screen.

## Known rough edges

- The capture screens' layout has only been seen on one simulated iPhone.
- Ready and auto-stop depend on Apple Vision finding a small, distant athlete a few times a second. That is the least certain thing in the build. The Record button always works, and the Automatic switch turns the watching off.
- Every threshold marked "draft" in the code is an estimate. Phase 0 clips set them.
- PoseKit, CaptureKit, AnalysisKit and the app compile in Swift 5 language mode. SprintCore is Swift 6.

## Next steps

1. Open `SprintApp.xcodeproj`, choose your team under Signing, and run it on the iPhone.
2. Settings, Camera Formats: share the list.
3. Settings, Field Recording: record one clip and check its line says "clean".
4. The Phase 0 filming session in `docs/PLAN.md`.
5. Copy the clips to the Mac and run `sprintbench info` and `sprintbench pose` on them.
