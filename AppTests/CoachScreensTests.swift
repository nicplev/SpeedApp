import SprintCore
import SwiftUI
import XCTest
@testable import SprintApp

@MainActor
final class CoachScreensTests: XCTestCase {
    /// Attach the actual SwiftUI views with labelled synthetic data for visual review.
    func testCoachScreens() async throws {
        let scene = SyntheticScene.reference
        var track = scene.poseTrack(frameRate:120)
        let timing = try TimingAnalyser.analyse(track:track,calibration:LaneCalibration.fit(marks:scene.marks()))
        let fixture = Self.exampleFrame()
        for i in track.frames.indices {
            guard let hip = track.frames[i].hipCentre else { continue }
            let offsets = (hip.position.x-622, hip.position.y-321)
            let t = track.frames[i].time
            for (name, var point) in fixture.keypoints {
                point.position.x += offsets.0
                point.position.y += offsets.1
                if name == .leftAnkle { point.position.x += 30*sin(t*12) }
                track.frames[i].keypoints[name] = point
            }
        }
        try await capture("Movement-review", view: NavigationStack {
            MovementReviewView(track: track, timing: timing, movie: nil, demo: true)
                .navigationTitle("Movement review").navigationBarTitleDisplayMode(.inline)
        })
        let athlete = Athlete(name:"Example athlete")
        let session = TestSession(profile:.speed,deviceModel:"Simulator example")
        let values = [(1.41,2.35,3.62),(1.39,2.32,3.60),(1.36,2.31,3.64)]
        athlete.runs = values.enumerated().map { i,v in
            let r = Run(frameRate:240,width:1920,height:1080)
            r.session = session; r.poseModelID="example-camera"; r.analysisVersion="profile-fixture"
            r.date = Date(timeIntervalSince1970: 1796256000 + Double(i)*3600)
            r.conditions = RunConditions(start:.standing,surface:.track,footwear:.spikes,wind:.still)
            r.split5=v.0; r.split10=v.1; r.split20=v.2
            return r
        }
        try await capture("Athlete-profile", view: NavigationStack { CoachProfileView(athlete:athlete) })
        try await capture("Coach-observations", scrolled:true, view: NavigationStack { CoachProfileView(athlete:athlete) })
    }

    private func capture(_ name:String, scrolled:Bool = false, view:some View) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene:scene)
        window.frame = scene.effectiveGeometry.coordinateSpace.bounds
        let host = UIHostingController(rootView:view.preferredColorScheme(.light))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(for:.milliseconds(700))
        window.layoutIfNeeded()
        if scrolled {
            func scrollView(_ root:UIView) -> UIScrollView? {
                if let scroll = root as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
                return root.subviews.lazy.compactMap(scrollView).first
            }
            let scroll = try XCTUnwrap(scrollView(host.view))
            scroll.setContentOffset(CGPoint(x:0, y:min(425, scroll.contentSize.height-scroll.bounds.height+scroll.adjustedContentInset.bottom)), animated:false)
            try await Task.sleep(for:.milliseconds(200))
        }
        let image = UIGraphicsImageRenderer(bounds:window.bounds).image { _ in
            window.drawHierarchy(in:window.bounds,afterScreenUpdates:true)
        }
        XCTAssertGreaterThan(image.size.height, 300)
        let attachment = XCTAttachment(data:try XCTUnwrap(image.pngData()),uniformTypeIdentifier:"public.png")
        attachment.name=name+".png"; attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func exampleFrame() -> PoseFrame {
        let pixels:[KeypointName:(Double,Double)] = [.nose:(665,182),.neck:(648,212),
            .leftShoulder:(643,226),.rightShoulder:(655,222),.leftElbow:(586,249),.rightElbow:(696,251),
            .leftWrist:(606,291),.rightWrist:(705,205),.leftHip:(615,321),.rightHip:(629,321),
            .leftKnee:(681,338),.rightKnee:(596,377),.leftAnkle:(652,396),.rightAnkle:(522,382)]
        return PoseFrame(time:0,keypoints:pixels.mapValues { Keypoint(position:Point2D(x:$0.0,y:$0.1),confidence:0.92) })
    }
}
