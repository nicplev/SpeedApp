# Four-station timing pilot

## What can be tested

SpeedApp stores the video hip crossing at 0, 5, 10 and 20 m. The main result starts when the hip leaves its set position by the detector threshold. The field export also measures the interval between two observed hip crossings. Compare the latter with beam-to-beam gate times. A beam can be broken by a limb before the projected hip reaches its plane. Keep that difference in the agreement analysis.

## Before recording

1. Measure a straight 20 m lane with a tape. Align the physical beams and video marker planes at 0, 5, 10 and 20 m. Keep the 15 m near-side calibration marker. Record the gate make, model, single or dual beam configuration, beam heights, resolution and start settings once identified. Confirm all four stations share the same clock and display cumulative elapsed seconds.
2. Mount the iPhone on a rigid tripod facing the midpoint, level in the app's landscape orientation. Include both the set position and run-off. Record lens-to-lane distance, lane width, phone, lighting and capture profile. Use both rows of markers and check the projected lines visually after the fit passes. A small reprojection error alone cannot verify the athlete's depth in the lane.
3. Give each athlete a unique study code in the app. Avoid Guest during the study. Set the athlete back far enough for their hip to start clearly behind the 0 m plane and for every beam to be clear. Keep that offset, start type and beam height constant. Keep others clear of the lane. Have the athlete hold their set position for at least one second on the recorded clip. Use manual recording before the athlete sets if necessary.
4. Run a technical rehearsal. Verify that all four stations triggered, the start plane has video evidence, the original clip exports and another person can match the attempt ID to the gate sheet. Mark rehearsals in the gate notes and keep them separate from the study.

## After each attempt

In **Runs → Field trials**, open the athlete and check the attempt ID against the gate sheet. Enter cumulative 5, 10 and 20 m readings. Leave missed readings blank and record why. Record false starts, stray beam breaks, apparent tracking switches and camera movement. The field log includes rejected and unfinished attempts. A recording left in the recording state after an interruption needs manual review. Review the frames bracketing each plane, including cases marked as tracking gaps. Use **Save and select next athlete** for a rotation or **Save and repeat with same athlete** for another rep.

Export the attempts and crossing-frames CSVs after each session. Share the original-data ZIP for any trial requiring review. The video, timestamps, pose and fitted calibration support reproduction. A cancelled or failed attempt may only have the files successfully written before interruption. A demo has no physical capture or movie. Deleting a saved run also removes its original evidence. Keep a verified external copy before deleting.

## Analysis and decision

- Pre-register acceptable absolute bias, individual limits of agreement, usable-pair coverage, and the smallest change that would alter a coaching decision for each interval. Document which phone/profile, start and gate configuration each decision covers. An app release cannot set those tolerances on behalf of the coach.
- Include consecutive attempts across multiple athletes, at least two separate sessions with complete re-setup, different operators and realistic lighting. Plan sample size around the desired precision of both limits. Reserve athletes or sessions for confirmation after tuning. Count every attempted trial and document every exclusion. Pair each interval independently.
- Run the command below on the app's session export for counts, signed bias (app minus gate), mean absolute error and descriptive 95% limits. Review the flagged-inclusive and unflagged subsets, the unpaired attempts and plots of difference against mean. Analyse time-dependent bias. For repeated runs, estimate uncertainty with an athlete-clustered bootstrap or a repeated-measures agreement model before making a release decision. Pooled descriptive limits alone cannot establish field accuracy. Measure within-athlete, between-session typical error and smallest detectable change separately.
- Timing gates validate interval time. For peak speed obtain a synchronised speed reference, such as radar. For limbs collect a close side-on reference aligned with the movement plane, control camera height and distortion, and have independent raters digitise the same frames in Kinovea or equivalent. Record visible side, confidence, segment lengths and rater agreement. Validate touchdown and toe-off with synchronised high-speed annotation or a force/contact reference. Foot angles need suitable heel and toe landmarks.
- The offline angles command reports unsigned image-plane knee and elbow flexion (straight = 0°), separately for each side and frame. Missing, low-confidence and short segments are blank. The starting cutoffs are 0.5 keypoint confidence and 20 pixels per segment. Occlusion and out-of-plane rotation can still produce plausible angles. Determine coverage and error against annotated video before using a metric with athletes.

    python3 Tools/validation/gate_study.py sprint-attempts.csv > agreement.csv
    swift run --package-path Tools/sprintbench sprintbench time /path/to/unpacked-trial
    swift run --package-path Tools/sprintbench sprintbench angles /path/to/pose.json > angles.csv

## Build and verification

    swift test --package-path Packages/SprintCore
    python3 -m unittest discover -s Tools/validation
    swift build --package-path Tools/sprintbench
    xcodebuild test -project SprintApp.xcodeproj -scheme FieldPilotTests -destination 'platform=iOS Simulator,id=YOUR_SIMULATOR_UDID' -parallel-testing-enabled NO

Use an installed iOS 26 simulator for the app, codec and image-processing tests. Use actual hardware to verify camera orientation and region mapping, stabilisation, timestamps, frame loss under sustained load, motion invalidation, storage pressure and the gate protocol.

## Implementation and remaining evidence

| Work | Tracking | Acceptance |
| --- | --- | --- |
| Timing, quality, calibration, identity and replay | [#5](https://github.com/nicplev/SpeedApp/issues/5) | Observed crossing brackets, bounded gaps, matched chart and peak, capture setup and flags retained |
| Coach workflow and export | [#6](https://github.com/nicplev/SpeedApp/issues/6) | Recoverable attempts, versioned evidence, gate entry, CSV and original-data ZIP |
| Instrumented field study | [#7](https://github.com/nicplev/SpeedApp/issues/7) | Real phone, paired observations and a decision against prespecified tolerances |
| Mechanics and anthropometry | [#8](https://github.com/nicplev/SpeedApp/issues/8) | Labelled video and appropriate references before enabling production metrics |
