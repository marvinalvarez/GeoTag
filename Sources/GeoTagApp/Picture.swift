import AVKit
import GeoTagCore
import ImageIO
import SwiftUI

/// Every picture GeoTag shows or sends: the preview inside a photo, or a frame of a video.
enum Picture {
    /// Nothing wider or taller than `max`. If the preview inside the photo is smaller than `atLeast`, the photo itself is read.
    static func read(_ path: String, max: Int, atLeast: Int = 0) -> CGImage? {
        if Movie.isVideo(path) { return frame(path, max) }
        return CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap { read($0, max: max, atLeast: atLeast) }
    }
    static func read(_ s: CGImageSource, max: Int, atLeast: Int = 0) -> CGImage? {
        func make(_ how: CFString) -> CGImage? { CGImageSourceCreateThumbnailAtIndex(s, 0, [how: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
        let inside = make(kCGImageSourceCreateThumbnailFromImageIfAbsent)
        if atLeast == 0 || inside.map({ Swift.max($0.width, $0.height) >= atLeast }) == true { return inside }
        return make(kCGImageSourceCreateThumbnailFromImageAlways) ?? inside
    }
    /// The picture one second in, or halfway through a shorter video: the very first frame is often black or blurred.
    private static func frame(_ path: String, _ max: Int) -> CGImage? {
        let a = AVURLAsset(url: URL(fileURLWithPath: path)), g = AVAssetImageGenerator(asset: a)
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: max, height: max)
        final class Out: @unchecked Sendable { var image: CGImage? }
        let out = Out(), done = DispatchSemaphore(value: 0)
        g.generateCGImageAsynchronously(for: CMTime(seconds: Swift.min(1, Movie.seconds(path) / 2), preferredTimescale: 600)) { i, _, _ in out.image = i; done.signal() }
        return done.wait(timeout: .now() + 15) == .success ? out.image : nil
    }
}

/// A video that plays in the large view. AVKit's own view: it has the controls, and plays nothing until asked.
struct Player: NSViewRepresentable {
    let path: String
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView(); v.controlsStyle = .inline; v.videoGravity = .resizeAspect
        v.player = AVPlayer(url: URL(fileURLWithPath: path)); return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {
        if (v.player?.currentItem?.asset as? AVURLAsset)?.url.path != path { v.player?.replaceCurrentItem(with: AVPlayerItem(url: URL(fileURLWithPath: path))) }
    }
    static func dismantleNSView(_ v: AVPlayerView, coordinator: ()) { v.player?.pause(); v.player = nil }
}
