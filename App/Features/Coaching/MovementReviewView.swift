import AnalysisKit
import SprintCore
import SwiftUI

/// Load archived pose only when the coach opens this screen.
struct MovementDestination: View {
    let folderName: String?
    let timing: TimingResult?
    let demo: Bool
    var liveTrack: PoseTrack? = nil
    @State private var loaded: PoseTrack?
    @State private var error: String?

    var body: some View {
        Group {
            if let track = liveTrack ?? loaded, !track.frames.isEmpty, track.imageWidth > 0, track.imageHeight > 0 {
                MovementReviewView(track: track, timing: timing, movie: movie, demo: demo)
            } else if let error {
                ContentUnavailableView("Movement data unavailable", systemImage: "figure.run", description: Text(error))
            } else {
                ProgressView("Opening pose track")
            }
        }
        .navigationTitle("Movement review").navigationBarTitleDisplayMode(.inline)
        .task(id: folderName) {
            if let liveTrack {
                if liveTrack.frames.isEmpty || liveTrack.imageWidth <= 0 || liveTrack.imageHeight <= 0 { error = "This run has no usable pose frames." }
                return
            }
            guard let folderName, let folder = try? RunFiles.folder(named: folderName) else {
                error = "This run has no archived pose track."; return
            }
            do {
                let track = try await Task.detached {
                    try JSONDecoder().decode(PoseTrack.self, from: Data(contentsOf: folder.appendingPathComponent("pose.json")))
                }.value
                guard !Task.isCancelled else { return }
                loaded = track
                if track.frames.isEmpty || track.imageWidth <= 0 || track.imageHeight <= 0 { error = "This run has no usable pose frames." }
            } catch { self.error = "The archived pose track could not be opened." }
        }
    }

    private var movie: URL? {
        guard let folderName, let folder = try? RunFiles.folder(named: folderName) else { return nil }
        let url = RunFiles.video(in: folder)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

struct MovementReviewView: View {
    let track: PoseTrack
    let timing: TimingResult?
    let movie: URL?
    let demo: Bool
    @State private var index: Int
    @State private var side: LimbSide = .left
    @State private var joint: LimbJoint = .knee
    @State private var decoded: CGImage?
    @State private var decodedIndex: Int?
    @State private var failedFrame: Int?
    @State private var angles: [Double?] = []
    @State private var zoomed = true

    init(track: PoseTrack, timing: TimingResult?, movie: URL?, demo: Bool) {
        self.track = track
        self.timing = timing
        self.movie = movie
        self.demo = demo
        _index = State(initialValue: MovementReview.stationFrame(5, track: track, timing: timing) ?? 0)
    }

    var body: some View {
        List {
            Section {
                if demo { Label("Synthetic demonstration", systemImage: "info.circle").foregroundStyle(.secondary) }
                Picker("Joint", selection: $joint) {
                    ForEach(LimbJoint.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Anatomical side", selection: $side) {
                    ForEach(LimbSide.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.pickerStyle(.segmented)
                let frame = track.frames[index]
                let reading = ProjectedAngles.reading(frame, joint: joint, side: side)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(side.rawValue.capitalized) \(joint.rawValue) flexion").font(.headline)
                        Spacer()
                        Text(reading.map { "\(Int($0.degrees.rounded()))°" } ?? "—")
                            .font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    ZStack {
                        Color(white: 0.10)
                        Canvas { ctx, size in
                            let view = viewport(frame, aspect: Double(size.width / size.height))
                            func pixel(_ p: Point2D) -> CGPoint {
                                CGPoint(x: (p.x-view.minX)/view.width * size.width, y: (p.y-view.minY)/view.height * size.height)
                            }
                            if let decoded, decodedIndex == index {
                                let origin = pixel(Point2D(x: 0, y: 0))
                                let extent = CGSize(width: Double(track.imageWidth)/view.width * size.width,
                                                    height: Double(track.imageHeight)/view.height * size.height)
                                ctx.draw(Image(decorative: decoded, scale: 1), in: CGRect(origin: origin, size: extent))
                            }
                            let chains: [[KeypointName]] = [
                                [.leftWrist,.leftElbow,.leftShoulder,.leftHip,.leftKnee,.leftAnkle],
                                [.rightWrist,.rightElbow,.rightShoulder,.rightHip,.rightKnee,.rightAnkle],
                                [.leftShoulder,.rightShoulder], [.leftHip,.rightHip]]
                            for chain in chains {
                                for (a,b) in zip(chain,chain.dropFirst()) {
                                    guard let first = frame.keypoints[a], let second = frame.keypoints[b],
                                          first.confidence >= 0.5, second.confidence >= 0.5 else { continue }
                                    var line = Path()
                                    line.move(to: pixel(first.position)); line.addLine(to: pixel(second.position))
                                    ctx.stroke(line, with: .color(.white.opacity(0.46)), lineWidth: 1.6)
                                }
                            }
                            for point in frame.keypoints.values where point.confidence >= 0.5 {
                                let p = pixel(point.position)
                                ctx.fill(Path(ellipseIn: CGRect(x: p.x-2, y: p.y-2, width: 4, height: 4)), with: .color(.white.opacity(0.68)))
                            }
                            guard let reading else { return }
                            let pts = reading.landmarks.map(pixel)
                            var path = Path()
                            path.addLines(pts)
                            ctx.stroke(path, with: .color(.mint), lineWidth: 3)
                            for p in pts { ctx.fill(Path(ellipseIn: CGRect(x: p.x-3.5, y: p.y-3.5, width: 7, height: 7)), with: .color(.mint)) }
                        }
                    }
                    .aspectRatio(CGFloat(track.imageWidth) / CGFloat(track.imageHeight), contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Frame showing \(side.rawValue) \(joint.rawValue) landmarks")
                    Toggle("Zoom to athlete", isOn: $zoomed).font(.subheadline)
                    Text(movie == nil ? "Pose overlay only · video unavailable" : failedFrame == index ? "Video frame unavailable · pose overlay only" : decodedIndex != index ? "Loading video frame" : "Original video with pose overlay")
                        .font(.caption).foregroundStyle(.secondary)
                    if reading == nil { Text("No usable angle in this frame. Try the other side or a nearby frame.").font(.footnote) }
                }
                VStack(spacing: 5) {
                    HStack {
                        Button("Previous frame", systemImage: "chevron.left") { index -= 1 }.disabled(index == 0)
                        Spacer()
                        Text("Frame \(index) · \(frame.time, format: .number.precision(.fractionLength(3))) s").monospacedDigit()
                        Spacer()
                        Button("Next frame", systemImage: "chevron.right") { index += 1 }.disabled(index + 1 >= track.frames.count)
                    }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    if track.frames.count > 1 {
                        Slider(value: Binding(get: { Double(index) }, set: { index = Int($0.rounded()) }),
                               in: 0...Double(track.frames.count-1), step: 1).accessibilityLabel("Video frame")
                    }
                }
                let stations = [0,5,10,20].compactMap { m in MovementReview.stationFrame(Double(m), track: track, timing: timing).map { (m,$0) } }
                if !stations.isEmpty {
                    HStack { ForEach(stations, id: \.0) { m,i in Button("\(m) m") { index = i }.buttonStyle(.bordered) } }
                        .accessibilityElement(children: .contain)
                }
            } footer: {
                if [0.0,5,10,20].contains(where: { MovementReview.stationFrame($0, track: track, timing: timing) != nil }) {
                    Text("Station buttons show the first observed frame at or beyond each measured hip crossing.")
                }
            }
            Section("Flexion across the clip") {
                if angles.contains(where: { $0 != nil }) {
                    AngleTrace(frames: track.frames, angles: angles, selected: index)
                } else { Text("No usable readings for this side and joint.").foregroundStyle(.secondary) }
            }
            Section("Tracking quality") {
                LabeledContent("Usable \(side.rawValue) \(joint.rawValue) frames", value: "\(angles.compactMap { $0 }.count) of \(track.frames.count)")
                Text("Projected 2D flexion. A straight limb is 0°. Camera angle, overlap and foreshortening affect this reading.").font(.footnote)
            }
        }
        .task(id: "\(joint.rawValue)-\(side.rawValue)") {
            angles = track.frames.map { ProjectedAngles.reading($0, joint: joint, side: side)?.degrees }
        }
        .task(id: index) {
            guard let movie else { return }
            let requested = index
            do {
                try await Task.sleep(for: .milliseconds(70))
                let image = try await ClipReader(url: movie).image(at: track.frames[requested].time)
                guard !Task.isCancelled else { return }
                decoded = image; decodedIndex = requested; failedFrame = nil
            } catch { if !Task.isCancelled { failedFrame = requested } }
        }
    }
    private func viewport(_ frame: PoseFrame, aspect: Double) -> CGRect {
        let full = CGRect(x: 0, y: 0, width: track.imageWidth, height: track.imageHeight)
        guard zoomed else { return full }
        let visible = frame.keypoints.values.filter { $0.confidence >= 0.5 && $0.position.x.isFinite && $0.position.y.isFinite }
        guard let xmin = visible.map({ $0.position.x }).min(), let xmax = visible.map({ $0.position.x }).max(),
              let ymin = visible.map({ $0.position.y }).min(), let ymax = visible.map({ $0.position.y }).max() else { return full }
        let height = min(full.height, max(80, (ymax-ymin)*1.35, (xmax-xmin)*1.35/aspect))
        let width = height*aspect
        return CGRect(x: max(0, min(full.width-width, (xmax+xmin-width)/2)),
                      y: max(0, min(full.height-height, (ymax+ymin-height)/2)), width: width, height: height)
    }

}


private struct AngleTrace: View {
    let frames: [PoseFrame]
    let angles: [Double?]
    let selected: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack { Text("180°"); Spacer(); Text("0°") }.font(.caption2)
                Canvas { context, size in
                    guard let start = frames.first?.time, let end = frames.last?.time, end > start else { return }
                    func x(_ t: Double) -> CGFloat { (t-start)/(end-start)*size.width }
                    var path = Path()
                    var previousTime: Double?
                    for (frame,value) in zip(frames,angles) {
                        guard let value else { previousTime = nil; continue }
                        let p = CGPoint(x:x(frame.time),y:(1-value/180)*size.height)
                        if let t = previousTime, frame.time > t,
                           frame.time-t <= TimingConfiguration().maximumObservationGap { path.addLine(to:p) }
                        else {
                            path.move(to:p)
                            context.fill(Path(ellipseIn:CGRect(x:p.x-1,y:p.y-1,width:2,height:2)),with:.color(.teal))
                        }
                        previousTime = frame.time
                    }
                    context.stroke(path,with:.color(.teal),lineWidth:2)
                    let current = x(frames[selected].time)
                    var cursor = Path()
                    cursor.move(to:CGPoint(x:current,y:0)); cursor.addLine(to:CGPoint(x:current,y:size.height))
                    context.stroke(cursor,with:.color(.secondary),style:StrokeStyle(lineWidth:1,dash:[3,3]))
                }
            }.frame(height:70)
            HStack {
                Text(String(format:"%.2f s",frames.first?.time ?? 0))
                Spacer()
                Text(String(format:"%.2f s",frames.last?.time ?? 0))
            }.font(.caption2).foregroundStyle(.secondary)
            Text("Gaps indicate missing or unusable observations.").font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children:.ignore)
        .accessibilityLabel("Projected flexion across the clip")
        .accessibilityValue("Selected frame \(selected), \(angles.indices.contains(selected) ? angles[selected].map { String(format: "%.0f degrees", $0) } ?? "unavailable" : "unavailable")")
    }
}
