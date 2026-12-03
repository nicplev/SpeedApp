import Foundation
import SprintCore
import SwiftData
import Testing
@testable import SprintApp

@MainActor
@Suite("Coach profiles")
struct CoachProfileTests {
    func rep(_ days: Int, five: Double = 1.3, ten: Double = 2.2, twenty: Double = 3.6) -> Run {
        let r = Run(frameRate: 240, width: 1920, height: 1080)
        r.date = Date(timeIntervalSince1970: Double(days)*86400)
        r.session = TestSession(profile: .speed, deviceModel: "fixture")
        r.poseModelID = "vision-2d"
        r.analysisVersion = "v1"
        r.conditions = RunConditions(start: .standing, surface: .track, footwear: .spikes, wind: .still)
        r.split5 = five; r.split10 = ten; r.split20 = twenty
        return r
    }

    @Test("Prior medians use individual phase times, with the latest excluded")
    func median() {
        let a = rep(1), b = rep(2, five: 1.4, ten: 2.4, twenty: 3.8), c = rep(4, five: 1.33, ten: 2.29, twenty: 3.74)
        let profile = CoachProfile(runs:[b,c,a])
        #expect(profile.prior.map(\.uuid) == [b.uuid,a.uuid])
        #expect(profile.phases.map(\.medianMS) == [1350,950,1400])
        #expect(profile.phases.map(\.difference) == [-20,10,50])
        let facts = ProfileEvidence(phases:profile.phases)
        #expect(CoachDraft(strength:.start5,priority:.ten20,experiment:.ten20,inspect:nil).valid(for:facts))
        #expect(!CoachDraft(strength:.start5,priority:.five10,experiment:.ten20,inspect:nil).valid(for:facts))
        #expect(!CoachDraft(strength:.start5,priority:.ten20,experiment:.ten20,inspect:.knee).valid(for:facts))
    }

    @Test("Old, synthetic, flagged, unknown and conflicting protocols cannot enter the profile")
    func matching() {
        let current=rep(100), old=rep(1), demo=rep(98), flagged=rep(97), unknown=rep(96), kit=rep(95), reversed=rep(94), other=rep(93)
        demo.poseModelID="synthetic-demo"; flagged.flagsRaw=["trackingGap"]
        unknown.conditions=RunConditions(); kit.session?.profileRaw="detail"; reversed.split5=3
        other.analysisVersion="v0"
        #expect(CoachProfile(runs:[current,old,demo,flagged,unknown,kit,reversed,other]).prior.isEmpty)
        #expect(CoachProfile(runs:[current,rep(99)]).phases.isEmpty)
        current.flagsRaw=["phoneMoved"]
        #expect(CoachProfile(runs:[current,rep(99),rep(98)]).phases.isEmpty)
    }

    @Test("The hosted payload contains no identifiers or free text")
    func privacy() throws {
        let facts=ProfileEvidence(phases:CoachProfile(runs:[rep(1),rep(2),rep(3)]).phases)
        let json=try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(facts)) as? [String:Any])
        #expect(Set(json.keys) == ["version","phases","anglesAt5m"])
        let rows=try #require(json["phases"] as? [[String:Any]])
        #expect(rows.count == 3 && Set(rows[0].keys) == ["phase","latestMS","medianMS","priorCount"])
    }

    @Test("Credentials are only attached to the intended HTTPS route")
    func endpoint() throws {
        #expect(try CoachConnection(address:"https://pilot.example",token:"fixture").endpoint.path == "/v1/profile")
        for address in ["http://pilot.example","https://x@y.example","https://demo.example?q=1","https://demo.example/path"] {
            #expect(throws: (any Error).self) { try CoachConnection(address:address,token:"fixture") }
        }
    }
}

private final class CoachHTTPFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let host = request.url!.host
        let status = host == "busy.example" ? 429 : 200
        let body = host == "invalid.example"
            ? #"{"strength":"ten20","priority":"start5","experiment":"start5","inspect":null}"#
            : #"{"strength":"start5","priority":"ten20","experiment":"ten20","inspect":null}"#
        let response = HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test("Mobile client checks successful, unsupported and quota-limited pilot responses")
func profileTransport() async throws {
    let facts = ProfileEvidence(phases:[
        .init(phase:.start5,latestMS:950,medianMS:1000,priorCount:2),
        .init(phase:.five10,latestMS:900,medianMS:900,priorCount:2),
        .init(phase:.ten20,latestMS:1250,medianMS:1200,priorCount:2)])
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses=[CoachHTTPFixture.self]
    let good = try await CoachService.draft(for:facts,connection:CoachConnection(address:"https://good.example",token:"fixture"),config:config)
    #expect(good.priority == .ten20)
    for host in ["invalid.example","busy.example"] {
        await #expect(throws: (any Error).self) {
            try await CoachService.draft(for:facts,connection:CoachConnection(address:"https://"+host,token:"fixture"),config:config)
        }
    }
}

@MainActor
@Test("Firebase upload keeps stable records and sends the selected fields only")
func firebaseSummaryShape() throws {
    let athlete = Athlete(name: "Fixture")
    athlete.notes = "private"
    let container = try ModelContainer(for: Athlete.self, Run.self, TestSession.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly:true))
    container.mainContext.insert(athlete)
    let identity = try PilotSummary.identity(for: athlete)
    let other = ModelContext(container)
    let reloaded = try #require(other.fetch(FetchDescriptor<Athlete>()).first)
    #expect(try PilotSummary.identity(for: reloaded).id == identity.id)
    athlete.name = "Renamed"
    #expect(try PilotSummary.identity(for: athlete).id == identity.id)
    let run = Run(frameRate:240,width:1920,height:1080)
    run.split5 = 1.4
    run.note = "private note"
    let summary = PilotSummary(athlete:identity,run:try PilotSummary.makeRun(run))
    let data = try JSONEncoder().encode(summary)
    let object = try #require(JSONSerialization.jsonObject(with:data) as? [String:Any])
    #expect(Set(object.keys) == ["version","athlete","run"])
    #expect(identity.id.count == 64)
    let detail = try #require(object["run"] as? [String:Any])
    #expect(detail["gateFromZero"] as? [String:Double] == [:])
    #expect(detail["movement"] as? [String:Double] == ["at5":1.4])
    #expect(!String(decoding:data,as:UTF8.self).contains("private"))
    #expect(try CoachConnection(address:CoachConnection.firebaseProfile,token:"fixture").isFirebasePilot)
    #expect(!(try CoachConnection(address:"https://elsewhere.example",token:"fixture").isFirebasePilot))
}
