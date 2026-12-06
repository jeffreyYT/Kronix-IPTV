import UIKit
import ImageIO

/// Snelle afbeeldingen: geheugen- en schijfcache, en verkleinen op de achtergrond
/// zodat scrollen door duizenden covers soepel blijft.
final class ImagePipeline {
    static let shared = ImagePipeline()

    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession
    private let decodeQueue = DispatchQueue(label: "nl.kronixhosting.iptv.images", qos: .userInitiated, attributes: .concurrent)

    private init() {
        cache.countLimit = 800
        cache.totalCostLimit = 150 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 600 * 1024 * 1024)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    private func key(_ url: URL, _ maxPixel: CGFloat) -> NSString {
        "\(url.absoluteString)#\(Int(maxPixel))" as NSString
    }

    func cached(_ urlString: String?, maxPixel: CGFloat) -> UIImage? {
        guard let s = urlString, let url = URL(string: s) else { return nil }
        return cache.object(forKey: key(url, maxPixel))
    }

    func load(_ url: URL, maxPixel: CGFloat) async -> UIImage? {
        let k = key(url, maxPixel)
        if let image = cache.object(forKey: k) { return image }
        guard let result = try? await session.data(from: url), !Task.isCancelled else { return nil }
        let data = result.0
        let image: UIImage? = await withCheckedContinuation { continuation in
            decodeQueue.async {
                continuation.resume(returning: Self.downsample(data, maxPixel: maxPixel))
            }
        }
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: k, cost: cost)
        }
        return image
    }

    private static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cg)
    }
}
