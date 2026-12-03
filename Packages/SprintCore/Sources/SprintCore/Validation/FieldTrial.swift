import Foundation

/// Small, versioned field log. Original clips, pose and result files live beside it.
public struct FieldTrial: Codable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable { case recording, review, saved, rejected, cancelled }
    public let id: UUID
    public let sessionID: UUID
    public let date: Date
    public let athlete: String
    public let conditions: RunConditions
    public let profile: CaptureProfile
    public let laneWidth: Double
    public let model: String
    public let analysis: String
    public let demo: Bool
    public var athleteCreatedAt: Date?
    public var deviceModel: String?
    public var cue: String?
    public var feel: RunFeel?
    public var coachNote: String?
    public var state: State = .recording
    public var reason: String?
    public var flags: [String] = []
    public var startPTS: Double?
    public var crossings: [CrossingEvidence] = []
    public var peakMPS: Double?
    public var schema = 1

    public init(id: UUID, sessionID: UUID, date: Date, athlete: String, conditions: RunConditions,
                profile: CaptureProfile, laneWidth: Double, model: String, analysis: String, demo: Bool) {
        self.id = id
        self.sessionID = sessionID
        self.date = date
        self.athlete = athlete
        self.conditions = conditions
        self.profile = profile
        self.laneWidth = laneWidth
        self.model = model
        self.analysis = analysis
        self.demo = demo
    }

    public func crossing(at metres: Double) -> Double? {
        crossings.first { $0.distance == metres && $0.status == .measured }?.time
    }

    public func interval(from: Double, to: Double) -> Double? {
        guard let a = crossing(at: from), let b = crossing(at: to), b > a else { return nil }
        return b - a
    }
}

/// Elapsed readings on a single gate clock with the 0 m beam as zero.
/// Missing stations are allowed and never treated as zero.
public struct GateReadings: Codable, Equatable, Sendable {
    public var at5: Double?
    public var at10: Double?
    public var at20: Double?
    public var equipment: String
    public var note: String
    public init(at5: Double? = nil, at10: Double? = nil, at20: Double? = nil, equipment: String = "", note: String = "") {
        self.at5 = at5
        self.at10 = at10
        self.at20 = at20
        self.equipment = equipment
        self.note = note
    }
    public var valid: Bool {
        let times = [at5, at10, at20].compactMap { $0 }
        return times.allSatisfy { $0.isFinite && $0 > 0 } && zip(times, times.dropFirst()).allSatisfy { $0 < $1 }
    }
    public func time(at metres: Int) -> Double? {
        switch metres {
        case 0: return at5 != nil || at10 != nil || at20 != nil ? 0 : nil
        case 5: return at5
        case 10: return at10
        case 20: return at20
        default: return nil
        }
    }
}

public enum TrialCSV {
    public typealias Entry = (trial: FieldTrial, gates: GateReadings)
    public static func textField(_ text: String) -> String {
        // Keep text literal when opened in a spreadsheet, including leading whitespace.
        let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first
        let value = first.map { "=+-@".contains($0) } == true || text.hasPrefix("\t") || text.hasPrefix("\r") ? "'" + text : text
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    public static func number(_ value: Double?) -> String { value.map { String($0) } ?? "" }

    public static func sessions(_ entries: [Entry]) -> String {
        let intervals = [(0, 5), (5, 10), (10, 20), (0, 10), (0, 20)]
        var header = ["run_id","session_id","captured_utc","athlete","state","reason","demo","start_type","surface","footwear","wind","profile","lane_width_m","pose_model","analysis_version","flags","movement_start_pts_s","movement_5_s","movement_10_s","movement_20_s","peak_0_20_mps","gate_equipment","gate_note","gate_0_to_5_s","gate_0_to_10_s","gate_0_to_20_s"]
        header += ["device_model", "cue", "feel", "coach_note"]
        for (a,b) in intervals { header += ["app_\(a)_\(b)_s","gate_\(a)_\(b)_s","app_minus_gate_\(a)_\(b)_s"] }
        var rows = [header.joined(separator: ",")]
        for (r,g) in entries {
            let values = [r.conditions.start?.rawValue, r.conditions.surface?.rawValue, r.conditions.footwear?.rawValue, r.conditions.wind?.rawValue]
            var row = [r.id.uuidString, r.sessionID.uuidString, r.date.ISO8601Format(), textField(r.athlete), r.state.rawValue, textField(r.reason ?? ""), String(r.demo)]
            row += values.map { $0 ?? "" }
            row += [r.profile.rawValue, number(r.laneWidth), textField(r.model), textField(r.analysis), textField(r.flags.sorted().joined(separator: "|")), number(r.startPTS)]
            for d in [5.0,10,20] { row.append(number(r.crossing(at: d).flatMap { t in r.startPTS.map { t - $0 } })) }
            row += [number(r.peakMPS), textField(g.equipment), textField(g.note), number(g.at5), number(g.at10), number(g.at20)]
            row += [textField(r.deviceModel ?? ""), textField(r.cue ?? ""), textField(r.feel?.rawValue ?? ""), textField(r.coachNote ?? "")]
            for (a,b) in intervals {
                let app = r.interval(from: Double(a), to: Double(b))
                let gate = g.time(at: a).flatMap { t in g.time(at: b).map { $0 - t } }
                row += [number(app), number(gate), number(app.flatMap { t in gate.map { t - $0 } })]
            }
            rows.append(row.joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    public static func events(_ entries: [Entry]) -> String {
        var rows = ["run_id,session_id,plane_m,status,app_pts_s,before_frame,after_frame,before_pts_s,after_pts_s,gate_elapsed_s"]
        for (trial,gates) in entries {
            for d in [0,5,10,20] {
                let e = trial.crossings.first { $0.distance == Double(d) }
                let row = [trial.id.uuidString, trial.sessionID.uuidString, String(d), e?.status.rawValue ?? "unavailable", number(e?.time), e?.beforeFrame.map { String($0) } ?? "", e?.afterFrame.map { String($0) } ?? "", number(e?.beforeTime), number(e?.afterTime), number(gates.time(at: d))]
                rows.append(row.joined(separator: ","))
            }
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }
}
