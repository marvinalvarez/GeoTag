import Foundation
import Testing
@testable import GeoTagCore

@Suite struct DoubtTests {
    private func photo(_ age: Double?, void: Bool = false, at: (Double, Double) = (46.05, 14.5), sidecar: Reading = .none) -> Photo {
        let t = Date(timeIntervalSince1970: 1_800_000_000); var p = Photo(file: "a.nef"); p.utc = t; p.sidecar = sidecar
        p.camera = .ok(Fix(latitude: at.0, longitude: at.1, altitude: nil, time: age.map { t.addingTimeInterval(-$0) }, void: void)); return p
    }
    @Test func oldVoidAndZeroPositionsAreDoubted() {
        #expect(photo(300).doubt == nil && photo(-300).doubt == nil && photo(nil).doubt == nil)
        #expect(photo(301).doubt == "GPS 5 min old"); #expect(photo(2160).doubt == "GPS 36 min old"); #expect(photo(-600).doubt == "GPS 10 min too new")
        #expect(photo(1, void: true).doubt == "GPS not reliable"); #expect(photo(1, at: (0, 0)).doubt == "position is 0, 0"); #expect(photo(1, at: (0, 14)).doubt == nil)
        #expect(Photo(file: "b").doubt == nil)
    }
    /// Once a sidecar has a position, the camera's old one no longer matters. A broken sidecar is another problem, shown in the list.
    @Test func aSidecarSettlesIt() { #expect(photo(2160, sidecar: .ok(Fix(latitude: 46, longitude: 14, altitude: nil, time: nil))).doubt == nil); #expect(photo(2160, sidecar: .bad("x")).doubt == nil) }
    /// Capture One copies the camera's position into its sidecars, slightly rounded.
    @Test func aCopyInTheSidecarDoesNot() { #expect(photo(2160, sidecar: .ok(Fix(latitude: 46.050005, longitude: 14.5, altitude: nil, time: nil))).doubt == "GPS 36 min old") }
    @Test func distance() { let d = Place(46.05, 14.5)!.distance(Place(46.06, 14.5)!); #expect(abs(d - 1112) < 1) }
}
