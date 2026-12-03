# Coach movement review and hosted profiling pilot

## What a coach sees

Open **Runs → saved run → Review limb angles**, or review the pose immediately after capture. Choose knee or elbow and anatomical side. The selected segments are highlighted over the recorded video when it is available. The controls show the frame index on the stored track and its movie timestamp. Zoom to the athlete, step a frame, scrub the clip, or jump to a supported 0, 5, 10 or 20 m crossing. A station jump selects the first observed frame at or beyond the interpolated hip crossing. A runner can be at any point in the stride cycle at that instant.

The on-device and desktop calculations use the same projected flexion and visibility rules. The denominator in the coverage count is every frame in that clip, including the set position. A blank reading means the required triplet did not pass. Inspect the near and far sides for occlusion and perspective. Sagittal flexion, touchdown timing, injury risk and normative technique assessments require separate reference evidence. The physical agreement work remains tracked in [issue 8](https://github.com/nicplev/SpeedApp/issues/8).

Open **Athletes → athlete → Athlete profile** for the latest recorded sprint. Each phase shows the latest time, the athlete’s historical median, and the signed direction of the change. The history list opens the source runs. Strength to check and development focus refer to observed relative timing. The experiment suggests a single change to try and a phase to remeasure. At present the error of a real change is unknown.

The comparison uses up to eight earlier eligible runs within 84 days, with at least two prior runs. Start, surface, footwear and wind must be recorded and match exactly. Capture profile, analysis version and pose model must also match. A flagged, synthetic or incomplete latest run produces an explanation. Where evidence exists, up to four 2D angles at the latest 5 m crossing are available for frame inspection.

## Firebase pilot

The dedicated project is [SpeedApp Pilot AU](https://console.firebase.google.com/project/speedapp-pilot-au/overview). Firestore Standard (native mode) and the two second-generation HTTPS functions target Melbourne, `australia-southeast2`. The iOS development bundle is `com.nicplev.sprintanalysis.dev`. The app uses HTTPS with a coach invitation stored in the iOS Keychain. Both cloud actions are optional.

| Coach action | Firebase record | OpenAI input |
| --- | --- | --- |
| Save athlete and run summaries | Athlete name and a stable device-generated reference. Each saved run includes run and session references, capture time, movement-start splits, camera intervals from the 0 m plane, available 5–10 and 10–20 m camera intervals, gate splits, peak speed, flags, model, analysis version and demo status. Missing stations stay empty. | None |
| Send and generate | Latest and median phase times, sample counts, available projected angles, model, checked selections and athlete/run references. | Numeric and enumerated evidence only. The Responses request uses structured outputs and `store: false`. |

The two clock origins are explicit so gate comparisons use the matched camera crossing. Videos, raw landmarks, notes and date of birth stay on the phone. OpenAI processing location and provider retention depend on the OpenAI project settings. A Melbourne Firebase location establishes the Google hosting location only.

### Deploy

1. Link billing and select Blaze in the [project billing console](https://console.firebase.google.com/project/speedapp-pilot-au/usage/details). Set billing alerts for the pilot.
2. From the repository root, run `npm ci --prefix Services/coach-profile`. Deploy the database rules and summary endpoint with `firebase deploy --project speedapp-pilot-au --only firestore,functions:speedapp:speedAppData`.
3. Create `OPENAI_API_KEY` in the [project's Secret Manager](https://console.cloud.google.com/security/secret-manager?project=speedapp-pilot-au), or enter the value at the hidden prompt from `firebase functions:secrets:set OPENAI_API_KEY --project speedapp-pilot-au`. Use a SpeedApp OpenAI project key. Deploy the AI endpoint with `firebase deploy --project speedapp-pilot-au --only functions:speedapp:speedAppProfile`. The default model is `gpt-4.1-mini-2025-04-14`. To change it, set `OPENAI_MODEL` in the Functions environment and verify the evidence tests.
4. Use the dedicated service accounts `speedapp-data` and `speedapp-profile` in this project. Each needs `roles/datastore.user`. Grant `roles/secretmanager.secretAccessor` on `OPENAI_API_KEY` to `speedapp-profile` only among the function runtimes. The functions accept public HTTPS connections and check the coach invitation on each call. Firestore rules deny direct device access. Review deployed IAM and logs before onboarding coaches.

### Invite a coach

Generate a unique 43-character URL-safe random token in a password manager and share it privately with the coach. Use an administrator workstation with Google Application Default Credentials authorized for the SpeedApp database. In zsh, register the token without including it in command history:

```zsh
read -rs 'pilot_invite?Paste the coach token: '
printf '%s' "$pilot_invite" | node Services/coach-profile/invite.mjs coach-01
unset pilot_invite
```

The invite document ID is the SHA-256 digest. The coach ID owns the records and must be unique per coach. Register a new invitation with the same coach ID to rotate access, then disable the previous invite using `enabled: false` in Firestore. The administrator script creates a new record and rejects an existing token. On the phone, open **Settings → Pilot connection**, use the prefilled SpeedApp endpoint, enter the invitation and save.

### Verify with fictional data

Open **Athletes → athlete → Athlete profile → Save athlete and run summaries**. In Firestore open `coaches/{coachId}/athletes/{athleteId}/runs/{runId}`. Check a matched 0/5/10/20 m trial, a missing gate and a corrected gate, then repeat the save and verify the same document was updated. Saving is explicit per athlete. The cloud copy persists until an administrator deletes it. Delete run subcollections, the athlete document and linked coach profile documents when removing pilot data.

Generate a draft from three eligible comparable sprints. The service stores successful drafts at `coaches/{coachId}/profiles/{evidenceHash}`; a matching repeat request reuses the saved draft. Firestore transactions limit new provider attempts to ten per coach per UTC day across instances and restarts. Failed provider attempts count. Each function scales to zero with at most two instances and two concurrent requests per instance. Billing alerts and instance bounds do not guarantee a spending cap.

Run the iOS suite with the `FieldPilotTests` scheme. The Firebase pilot GitHub workflow runs the Node 24 tests against the Functions and Firestore emulators under the isolated `demo-speedapp` project. For live sign-off, verify invite revocation, coach isolation, one synthetic phone-to-OpenAI round trip, matched gate values and provider usage. Track sign-off in [issue 11](https://github.com/nicplev/SpeedApp/issues/11).

[Firebase Functions regions](https://firebase.google.com/docs/functions/locations) · [Firestore locations](https://firebase.google.com/docs/firestore/locations) · [OpenAI structured outputs](https://developers.openai.com/api/docs/guides/structured-outputs) · [OpenAI data controls](https://developers.openai.com/api/docs/guides/your-data)
