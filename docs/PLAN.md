# Build plan, refined

3 December 2026. This updates the research and build plan of 2 December after the first real compile, a code review and a first run in the Simulator. The original plan's research, architecture and phase order stand. This page records what changed, why, and what happens next. `STATUS.md` says what is built and how far each part has been checked.

## What the first build showed

- All of the Swift compiles: SprintCore in Swift 6, the three kits and the app for iOS 26. The plan expected a list of compile errors; there were none.
- SprintCore's tests pass: 53 tests in 11 suites, including the brief's PSR worked example.
- The app launches in the Simulator, and the whole test flow runs there on a drawn demo scene: tap eight markers, fit the calibration (largest marker error 0.2 cm from hand taps), run a model sprint through the timing code, read 3.06 s for 20 m. The model sprint's own answer is 3.06 s.
- Nothing has run on an iPhone yet. Camera, recording, Apple Vision pose and the motion sensors are compiled and reviewed, not exercised.

## Changes to the plan

| # | Change | Why |
|---|---|---|
| 1 | Markers are tapped on a frozen full-resolution frame that can be pinched into, not on the live preview. One-pixel nudge buttons finish the job. This replaces the loupe. | On the preview one point of screen is about 2.5 cm of track. On the synthetic scene a marker tapped 1 px out costs about 1 px of track (0.6 cm at 4K, 1.3 cm at 1080p), and 5 px out costs 6 cm at 1080p. Zoomed in, a tap lands within a pixel or two. |
| 2 | The camera screens use one landscape direction: USB port on the right. | The back camera's sensor is upright that way, so the recorded frame, the preview and a tap share one set of pixel coordinates. No rotation code to get wrong. To confirm on the phone. |
| 3 | Lane discipline joins the risk list as the largest geometry error left after calibration. | One camera cannot see how far away the hip is, so the timing code assumes mid-lane. An athlete 20 cm off mid-lane reads 11 cm out at each end of the 20 m and 0.013 s out on the 20 m time (synthetic scene). The start does not shift, because it is found from movement away from the set position. |
| 4 | Phase 0 has its tool: Settings, Field Recording. It records plain clips with no calibration or analysis and saves `capture.json` beside each one. Settings, Camera Formats lists what the phone's cameras can record and shares it as text. | The plan called for a bare capture app. Building it inside the real app means Phase 0 also tests the real capture code. |
| 5 | PoseKit and AnalysisKit now build for macOS as well as iOS. | The pose bake-off and every later regression run can happen on the Mac against the field clips, where iteration takes seconds, not on the phone. |
| 6 | Measuring is split from pose: `TimingPipeline.measure` takes a saved pose track. Every run folder keeps `capture.json`, `marks.json` and `pose.json` beside the video. | The plan's rule is to store raw before derived. A run can now be re-calibrated or re-measured in milliseconds when a threshold changes. |
| 7 | The Simulator runs a demo on the synthetic scene the tests use. | The plan asked for a bundled sample clip so the flow runs without a camera. There is no real clip yet; the drawn scene fills in until Phase 0 provides one. The result screen says plainly that demo times are not measurements. |
| 8 | The test flow opens full screen over the tab bar, landscape for calibrate and run, portrait for the result. | As the plan's navigation section describes. Built now because landscape was needed for change 2. |
| 9 | Exposure and focus lock for each recording and are released after it. | The first build locked them once and left them locked, so a second run under changed light would have been recorded at the first run's exposure. |
| 10 | The Xcode project is committed and XcodeGen is dropped. The project uses a synchronised folder, so a new file under `App/` joins the target without editing the project. | One less tool to install. |

## Second pass, 3 December

Built and tested since the first build, all without a phone:

| # | Change | Why |
|---|---|---|
| 11 | The recorder sets its own time base for the video file. | A test that writes a real clip on the Mac and reads it back found the default writer rounding every frame timestamp to 1/600 s: up to 0.8 ms out per frame at 240 fps, with gaps alternating between 3.3 and 5 ms. Timing is built on those gaps. |
| 12 | The clip-to-time path is tested end to end on the Mac: a written video of the model sprint, a stand-in pose model, the real reader and pipeline. | The plan's "times come from frame timestamps, never frame counts" is now something a test proves, including with frames missing. |
| 13 | Ready and auto-stop are built: a tested rule in the core (`RunMonitor`), a live look at about 15 frames a second, and the Record button kept as a fallback. | Phase 1 item. The rule only decides when to record; the start is still found afterwards in the clip. |
| 14 | The pose model is never shown the whole frame. It looks in the start zone until the athlete is found, then in a crop that follows them. | The plan's pixel-density risk: an athlete in a 24 m view is tiny once a pose model has shrunk the frame to its own input size. |
| 15 | The fitted 0, 5, 10, 15 and 20 m lines are drawn back over the calibration picture and the run screen. A framing check warns when the start or finish is too near the edge of the frame. | The quickest check that a calibration is right is seeing its lines land on the markers. |
| 16 | A run is stored as a folder (video, capture record, markers, pose track, result) plus a database record, and its report can be reopened from the new Runs tab. Unsaved runs are deleted; failed clips are kept for inspection. | Store raw before derived. Guest runs previously had nowhere to appear, and discarded clips were left on disk. |
| 17 | The calibration is reused for the next test while the phone has not moved. The motion sensors keep watching with the camera off; a trip to the background ends the reuse. | Phase 1 item. The app cannot watch the sensors from the background, so it does not pretend to. |
| 18 | `Tools/sprintbench` runs the app's analysis from the terminal: clip facts, still export, pose track, timing. | The bake-off and every regression after it. |
| 19 | The result shows a speed curve with the split crossings marked. | First part of Phase 3, built early because the data was already there. |

## Found in review, still to confirm on a phone

1. **Apple Vision coordinates.** The pose code assumes joints come back relative to the crop region and converts them to full-frame pixels. The first field clip settles it, on the Mac.
2. **Recording at 240 fps.** The file writer may not keep up with HEVC at 1080p 240 or 4K 120. Dropped frames are counted three ways (camera, writer, gaps in timestamps) and shown after every field clip, so the first recording answers this.
3. **Upright picture with the USB port on the right.** If the preview is upside down, change 2 has the direction backwards. A one-line fix.
4. **4K at 120 fps as plain 8-bit video.** The format picker prefers 8-bit and falls back to whatever the phone offers. Camera Formats shows what is there.
5. **Clips in the Files app.** File sharing is switched on; check that FieldClips appears under On My iPhone.
6. **Ready and auto-stop.** Whether Apple Vision finds the athlete in the start-zone crop, a few times a second, at 17 m. If the yellow dot on the run screen sits on the athlete's hip, it is working. If not, switch Automatic off and use Record; Phase 0 clips will show what the live look needs.
7. **Timestamps in a real recording.** `sprintbench info` on the first clip compares the recorder's own timestamps with the file's. The worst difference should be a few microseconds.

## Lane discipline: what to do about it

The error is 0.56 cm along the lane for every centimetre off mid-lane at the 0 and 20 m marks, falling to zero at 10 m. Options, cheapest first:

- For timing runs, mark a narrow lane with cones and ask athletes to run its centre. Costs nothing and applies from Phase 1.
- From Phase 2, estimate the athlete's line from where the feet land. The limit is resolution: with the lens 1.2 m high the two lane lines are 6 px apart at 1080p and 12 px at 4K, so one pixel of foot height is 20 cm or 10 cm of lane. Averaging across a contact and across steps should do better than one pixel; Phase 0 clips will show by how much.
- Raise the camera. At 2 m the lines are 10 px and 20 px apart. Hip position along the lane does not depend on camera height when the phone is level, so this costs nothing in timing. Worth one comparison in Phase 0.

Phase 0 should include two runs made on purpose along the near line and the far line, so the size of the effect is measured, not only calculated.

## Phase 0 session: what to film

One session on the iPhone 17 Pro Max should answer every open capture question.

1. Open Settings, Camera Formats and share the list. This settles which profiles the phone offers and each lens's field of view.
2. Lay out the markers: 0, 5, 10, 15 and 20 m on the near lane line, 0, 10 and 20 m on the far line, one lane apart. Add an extra marker at a taped 7.5 m and 12.5 m as checks that the calibration never sees.
3. For each tripod distance (12, 15 and 18 m, taped from the near line, level, aimed at 10 m) and each profile the phone offers, record at least two runs in Field Recording with the distance typed into the note. Have the athlete stand still for a second before each start.
4. At the distance that frames best, add: one run along the near line and one along the far line; one run with the tripod raised to about 2 m; one run right to left; one in poorer light if the day allows.
5. Note the footwear and the surface.
6. Copy the FieldClips folder to the Mac with Finder or the Files app. AirDrop and Photos can re-encode a clip; a file copy cannot.

Then, on the Mac: run Apple Vision on the clips, check where its hip point sits, hand-label touchdown and toe-off on three clips, add MediaPipe and RTMPose behind the same protocol and compare them on heel and toe error.

## Phases, updated

| Phase | State | Exit check |
|---|---|---|
| 0. Spike and bake-off | Capture tool built. Needs the filming session, then the model comparison on the Mac | Pose model chosen. Profile and camera distance chosen. Processing time per run measured. Draft thresholds set from clips |
| 1. Capture, calibration, timing | Everything in the plan's Phase 1 list is built. Core, clip pipeline and live path tested on the Mac; whole flow runs in the Simulator. Camera path unproven | 20 m time on ten runs within 0.03 s of frame-by-frame manual timing |
| 2. Step events | Step table and metrics written and tested. Contact detector not started; it needs Phase 0 clips | Touchdown and toe-off within two frames of hand labels on 90% of steps |
| 3 to 6 | As in the original plan | As in the original plan |

## Order of work from here

1. Run the app on the phone. Fix whatever the five points above turn up.
2. Phase 0 filming, as listed.
3. On the Mac, with the clips: `sprintbench info` and `pose` on each, check where the Vision hip point sits, set the draft thresholds, hand-label touchdown and toe-off on three clips.
4. Add MediaPipe and RTMPose behind `PoseEstimator` and compare them on heel and toe error. Choose the model.
5. Analyse a saved field clip inside the app (calibrate on a frame of the clip), so Phase 0 clips can be re-run on the phone.
6. Phase 1 exit check against manual timing.
7. Phase 2: the contact detector, built against the hand labels.

## Decisions

Made here, each easy to reverse:

- The Xcode project is committed; no XcodeGen.
- Bundle identifier `com.nicplev.sprintanalysis`, as a placeholder. Change it in the target's Signing settings.
- Camera screens are landscape with the USB port on the right.

Still yours:

1. **Time zero.** The app times from the first frame the hip has moved 2 cm, as the brief says, and also shows the estimated first movement, about 0.07 s earlier on the model sprint. Recommendation: keep the brief's rule for now, because it is repeatable and does not shift with lane position, and decide after the first comparison with timing gates, which use a third convention.
2. **Signing team**, needed to run on the phone. Pick it in Xcode under the target's Signing and Capabilities.
3. **Compare with your own `PSRFormula.swift`**, which this build has not seen.
