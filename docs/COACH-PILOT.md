# Coach movement review and hosted profiling pilot

## What a coach sees

Open **Runs → saved run → Review limb angles**, or review the pose immediately after capture. Choose knee or elbow and anatomical side. The selected segments are highlighted over the recorded video when it is available. The controls show the frame index on the stored track and its movie timestamp. Zoom to the athlete, step a frame, scrub the clip, or jump to a supported 0, 5, 10 or 20 m crossing. A station jump selects the first observed frame at or beyond the interpolated hip crossing. A runner can be at any point in the stride cycle at that instant.

The on-device and desktop calculations use the same projected flexion and visibility rules. The denominator in the coverage count is every frame in that clip, including the set position. A blank reading means the required triplet did not pass. Inspect the near and far sides for occlusion and perspective. Sagittal flexion, touchdown timing, injury risk and normative technique assessments require separate reference evidence. The physical agreement work remains tracked in [issue 8](https://github.com/nicplev/SpeedApp/issues/8).

Open **Athletes → athlete → Athlete profile** for the latest recorded sprint. Each phase shows the latest time, the athlete’s historical median, and the signed direction of the change. The history list opens the source runs. Strength to check and development focus refer to observed relative timing. The experiment suggests a single change to try and a phase to remeasure. At present the error of a real change is unknown.

The comparison uses up to eight earlier eligible runs within 84 days, with at least two prior runs. Start, surface, footwear and wind must be recorded and match exactly. Capture profile, analysis version and pose model must also match. A flagged, synthetic or incomplete latest run produces an explanation. Where evidence exists, up to four 2D angles at the latest 5 m crossing are available for frame inspection.

## New hosted pilot

Use a dedicated SpeedApp Google Cloud project with Cloud Run in Melbourne (australia-southeast2), Secret Manager and a dedicated OpenAI API project. The device connects only when a coach reviews the measurements and taps **Send and generate**. The host receives a coach token and measurement summary. It forwards only the measurement summary to the OpenAI Responses API. Melbourne is the relay location. Confirm OpenAI processing and retention settings for the pilot accounts separately. Requests set store to false. Standard provider abuse-monitoring policies can still apply.

| Stage | Work | Completion check |
| --- | --- | --- |
| Provision | Select the billing owner, OpenAI project and an available model supporting strict structured output. Use separate secrets for the project API key and a comma-separated set of individually generated coach tokens of at least 32 characters. Grant the runtime service account read access to those two secrets. | Administrator can rotate one invitation and roll out a new secret version. No provider key on phones or in source control. |
| Deploy pilot | Build the Dockerfile in Services/coach-profile. Deploy as a Cloud Run HTTPS service, zero minimum instances, one maximum instance and concurrency two. Map the two secrets to OPENAI_API_KEY and COACH_TOKENS, and set OPENAI_MODEL. Allow HTTPS clients to reach the service. The application authenticates each profile request. | Anonymous requests return 401. An invited phone can reach /v1/profile. Keep the URL and individual token together in iOS Settings → AI pilot connection. |
| Dry run | Use a fictional athlete and three comparable runs. Exercise a faster phase, slower phase, equal phases, missing angles, quota exhaustion and an upstream outage. | All AI choices link to measured evidence. Failure leaves the local profile and footage available. Check cloud logs for absence of payloads and secrets. |
| Coach trial | Begin with two invited coaches. Review the athlete consent process and cloud processing notice before using real data. Each coach compares the local observation and AI selection with their own interpretation and records corrections against deidentified trial codes. | Record unsupported conclusions, altered decisions, coach usefulness, cost per successful draft and response time. Any unsupported direction, invented metric or identity disclosure blocks expansion. |
| Scale decision | Review findings with the billing owner and coaches. Move to managed identity, a shared durable quota and versioned model evaluations before wider enrolment. | Explicit decision to expand, revise or stop. Retain access to the local workflow for all three outcomes. |

### Deployment inputs and cost

The pilot needs a billing-enabled Google Cloud project, an OpenAI project key with an approved model, an owner-set budget, and the initial coach list. Keep these values in the hosting and secret consoles. Use provider usage alerts and check billing daily during the first trial. The service admits ten provider attempts per coach per UTC day per running process and at most two concurrent requests, with an 8 KiB input limit and a 900-token output limit. A process restart resets the in-memory counter. Budget alerts and maximum instances do not create a hard dollar cap. If a hard cap is required, put a persistent atomic quota in front of generation before admitting real users.

Deploy from the Services/coach-profile directory so the build context contains only the service. No athlete database is needed on the host. The service has no athlete-record persistence and logs no request bodies. Issue each coach a distinct random token using an approved credential manager. Retiring a token requires a new revision using the updated secret and removing traffic from the previous revision. Run the first paid request with synthetic values and check usage in the selected OpenAI project.

### Data and model contract

The client sends three phase IDs, latest and median times in milliseconds, prior sample counts, and optionally joint, side and whole degrees at the 5 m crossing. No athlete or run identifier, name, date, coach notes, images, video, raw keypoints or credentials from the OpenAI project are present in the measurement payload. IP addresses and request timing can be present in hosting access logs.

The model selects references to a faster and a slower phase where available, a repeatable experiment and optionally a joint to inspect. The service and the device cross-check the selections against the numbers. Text and values shown to the coach come from the app. Angles can prompt frame review; they cannot set the strength or development label. The local profile is available without a host or a model response.

### Verification

    swift test --package-path Packages/SprintCore
    node --test Services/coach-profile/server.test.mjs
    xcodebuild test -project SprintApp.xcodeproj -scheme FieldPilotTests -destination 'platform=iOS Simulator,id=YOUR_SIMULATOR_UDID' -parallel-testing-enabled NO

The test suite covers the local profile, cohort exclusions, landmark withholding, model payload shape, provider request format, unsupported output, refusal, token access and quota behaviour. The simulator tests attach screenshots of the two real views with synthetic examples. A successful live provider and phone round trip belongs to the hosted dry run.

[Cloud Run regions](https://cloud.google.com/run/docs/locations) · [Cloud Run secrets](https://cloud.google.com/run/docs/configuring/services/secrets) · [OpenAI structured outputs](https://developers.openai.com/api/docs/guides/structured-outputs) · [OpenAI data controls](https://developers.openai.com/api/docs/guides/your-data)
