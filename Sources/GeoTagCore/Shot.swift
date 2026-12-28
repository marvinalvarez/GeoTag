import Foundation
import ImageIO

/// Camera and exposure on one line, as FaceTag shows them: "NIKON Z f, 24-120 mm  ·  1/250 s, f/8, ISO 100, 35 mm".
public enum Shot {
    public static func line(_ path: String) -> String {
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] else { return "" }
        return line(p)
    }
    static func line(_ p: [CFString: Any]) -> String {
        func part(_ k: CFString) -> [CFString: Any] { p[k] as? [CFString: Any] ?? [:] }
        func text(_ v: Any?) -> String { (v as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) }
        func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        func short(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) }
        let exif = part(kCGImagePropertyExifDictionary), tiff = part(kCGImagePropertyTIFFDictionary), aux = part(kCGImagePropertyExifAuxDictionary)
        let make = text(tiff[kCGImagePropertyTIFFMake]), model = text(tiff[kCGImagePropertyTIFFModel]), lens = [text(exif[kCGImagePropertyExifLensModel]), text(aux[kCGImagePropertyExifAuxLensModel])].first { !$0.isEmpty } ?? ""
        let known = make.split(separator: " ").first.map { model.lowercased().contains($0.lowercased()) } ?? true
        var e: [String] = []
        if let t = number(exif[kCGImagePropertyExifExposureTime]), t > 0, t.isFinite { e.append(t < 0.3 && t > 1e-6 ? "1/\(Int((1 / t).rounded())) s" : "\(short(t)) s") }
        if let f = number(exif[kCGImagePropertyExifFNumber]), f > 0 { e.append("f/\(short(f))") }
        if let i = number((exif[kCGImagePropertyExifISOSpeedRatings] as? [Any])?.first), i > 0, i < 1e9 { e.append("ISO \(Int(i))") }
        if let m = number(exif[kCGImagePropertyExifFocalLength]), m > 0 { e.append("\(short(m)) mm") }
        return [[known ? model : "\(make) \(model)", lens].filter { !$0.isEmpty }.joined(separator: ", "), e.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
}
