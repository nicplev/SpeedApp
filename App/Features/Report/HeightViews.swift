import SprintCore
import SwiftData
import SwiftUI

/// The athlete's height as read from the video, beside the height on their
/// profile.
///
/// With no height on the profile, the reading can be put there with one tap.
/// With one, the two are compared: a large gap means the calibration, the
/// profile or the reading is wrong, and the coach is told which to look at.
struct StandingHeightSection: View {
    let estimate: StandingHeightEstimate
    /// Nil for a guest run.
    let athlete: Athlete?
    /// False for a demo run: a drawn athlete's height must not reach a
    /// real profile.
    var canUpdateProfile = true

    var body: some View {
        Section {
            LabeledContent("Height from video", value: Format.height(estimate.height))
            if let athlete {
                if let profile = athlete.heightM {
                    switch HeightCheck(measured: estimate.height, profile: profile) {
                    case .agrees:
                        LabeledContent("On \(athlete.name)'s profile", value: Format.height(profile))
                    case .differs(let gap):
                        Label(mismatch(gap: gap, profile: profile, name: athlete.name), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                } else if canUpdateProfile {
                    Button("Use as \(athlete.name)'s Height") {
                        // To the whole centimetre, as it is shown.
                        athlete.heightM = (estimate.height * 100).rounded() / 100
                    }
                }
            }
        } header: {
            Text("Height")
        } footer: {
            Text("Read from \(estimate.frameCount) frames while the athlete stood tall before the run. It includes their shoes and has not yet been checked against a tape measure, so take it as within a few centimetres.")
        }
    }

    private func mismatch(gap: Double, profile: Double, name: String) -> String {
        let direction = gap > 0 ? "taller" : "shorter"
        return "The video reads \(Format.height(abs(gap))) \(direction) than the \(Format.height(profile)) on \(name)'s profile. Check the markers and the lane width first, then the profile."
    }
}

/// Shown when the video gave no height and the profile has none: how to get
/// one next time.
struct StandingHeightHint: View {
    let name: String

    var body: some View {
        Section {
            Text("To read \(name)'s height from the video, have them stand tall and still at the start for a second before getting set.")
                .foregroundStyle(.secondary)
        } header: {
            Text("Height")
        }
    }
}
