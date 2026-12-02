import SprintCore
import SwiftUI

/// The four conditions that decide which runs can be compared. Each can be
/// left as "Not recorded".
struct ConditionsPickers: View {
    @Binding var conditions: RunConditions

    var body: some View {
        Picker("Start", selection: $conditions.start) {
            Text("Not recorded").tag(StartType?.none)
            ForEach(StartType.allCases, id: \.self) { value in
                Text(value.title).tag(StartType?.some(value))
            }
        }
        Picker("Surface", selection: $conditions.surface) {
            Text("Not recorded").tag(RunSurface?.none)
            ForEach(RunSurface.allCases, id: \.self) { value in
                Text(value.title).tag(RunSurface?.some(value))
            }
        }
        Picker("Footwear", selection: $conditions.footwear) {
            Text("Not recorded").tag(Footwear?.none)
            ForEach(Footwear.allCases, id: \.self) { value in
                Text(value.title).tag(Footwear?.some(value))
            }
        }
        Picker("Wind", selection: $conditions.wind) {
            Text("Not recorded").tag(Wind?.none)
            ForEach(Wind.allCases, id: \.self) { value in
                Text(value.title).tag(Wind?.some(value))
            }
        }
    }
}

/// What the athlete was told, how it felt, and what the coach saw.
struct RunFeedbackFields: View {
    @Binding var cue: String
    @Binding var feel: RunFeel?
    @Binding var note: String

    var body: some View {
        LabeledContent("Cue") {
            TextField("One word or phrase", text: $cue)
                .multilineTextAlignment(.trailing)
        }
        Picker("Felt", selection: $feel) {
            Text("Not asked").tag(RunFeel?.none)
            ForEach(RunFeel.allCases, id: \.self) { value in
                Text(value.title).tag(RunFeel?.some(value))
            }
        }
        TextField("Note: how the run looked", text: $note, axis: .vertical)
            .lineLimit(1...4)
    }
}

enum RunContextText {
    static let comparisonRule = "Runs are only compared with runs from the same start, surface and footwear. A tailwind run cannot set the best for other runs."

    /// Trimmed text, or nil when nothing was typed.
    static func stored(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// The context of a saved run, editable in place.
struct RunContextEditor: View {
    @Bindable var run: Run

    var body: some View {
        Section {
            ConditionsPickers(conditions: $run.conditions)
            RunFeedbackFields(
                cue: text(\.cue),
                feel: $run.feel,
                note: text(\.note)
            )
        } header: {
            Text("About this run")
        } footer: {
            Text(RunContextText.comparisonRule)
        }
    }

    /// An optional stored string shown as plain text: empty means none.
    private func text(_ keyPath: ReferenceWritableKeyPath<Run, String?>) -> Binding<String> {
        Binding(
            get: { run[keyPath: keyPath] ?? "" },
            set: { run[keyPath: keyPath] = RunContextText.stored($0) == nil ? nil : $0 }
        )
    }
}
