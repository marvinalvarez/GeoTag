import Foundation
import ImageIO
import Testing
@testable import GeoTagCore

@Suite struct ShotTests {
    @Test func readsLikeACameraDisplay() {
        let e: [CFString: Any] = [kCGImagePropertyExifExposureTime: 0.004, kCGImagePropertyExifFNumber: 8.0, kCGImagePropertyExifISOSpeedRatings: [100], kCGImagePropertyExifFocalLength: 35.0, kCGImagePropertyExifLensModel: "Z 24-120"]
        #expect(Shot.line([kCGImagePropertyExifDictionary: e, kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "NIKON CORPORATION", kCGImagePropertyTIFFModel: "NIKON Z f"] as [CFString: Any]]) == "NIKON Z f, Z 24-120  ·  1/250 s, f/8, ISO 100, 35 mm")
        #expect(Shot.line([kCGImagePropertyExifDictionary: [kCGImagePropertyExifExposureTime: 0.0, kCGImagePropertyExifFNumber: 0.0] as [CFString: Any]]) == ""); #expect(Shot.line([:]) == ""); #expect(Shot.line("/nowhere.jpg") == "")
    }
}
