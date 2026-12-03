import SprintCore
import SwiftData
import SwiftUI

/// Video height is exploratory until checked against manual measurements.
struct StandingHeightSection: View {
    let estimate: StandingHeightEstimate
    let athlete: Athlete?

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

                }
            }
        } header: {
            Text("Experimental video height")
        } footer: {
            Text("Read from \(estimate.frameCount) frames while the athlete stood tall before the run. It includes their shoes and has not yet been checked against a tape measure, so its error is unknown. Use a measured height for the athlete profile.")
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
