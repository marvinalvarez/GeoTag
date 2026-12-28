import Foundation
import GeoTagCore
import ImageIO
@preconcurrency import Vision

/// What each photo looks like, worked out on this Mac after a scan, to find photos of the same scene.
/// Free, and nothing leaves the Mac.
struct Looks: Sendable {
    private var prints: [String: VNFeaturePrintObservation] = [:]
    var count: Int { prints.count }

    func distance(_ a: String, _ b: String) -> Float? {
        guard let x = prints[a], let y = prints[b] else { return nil }
        var d: Float = 0; do { try x.computeDistance(&d, to: y) } catch { return nil }; return d
    }
    mutating func add(_ more: [(String, VNFeaturePrintObservation)]) { for (f, p) in more { prints[f] = p } }

    /// Two at a time, on a queue of their own, so that the pictures on screen do not have to wait.
    private static let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .utility; return q }()
    static func read(_ folder: String, _ files: [String]) async -> [(String, VNFeaturePrintObservation)] {
        await withTaskGroup(of: (String, VNFeaturePrintObservation)?.self) { group in
            for f in files {
                group.addTask { await withCheckedContinuation { c in queue.addOperation { c.resume(returning: print(folder + "/" + f).map { (f, $0) }) } } }
            }
            var out: [(String, VNFeaturePrintObservation)] = []; for await r in group { if let r { out.append(r) } }; return out
        }
    }
    private static func print(_ path: String) -> VNFeaturePrintObservation? {
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 360] as CFDictionary) else { return nil }
        let r = VNGenerateImageFeaturePrintRequest(); r.revision = VNGenerateImageFeaturePrintRequestRevision2
        try? VNImageRequestHandler(cgImage: i).perform([r]); return r.results?.first as? VNFeaturePrintObservation
    }
}
