import SwiftUI
import UIKit
import ImageIO

/// Native downsampled thumbnails; bounded decoded cache + protocol-respecting HTTP cache.
private actor ParcelImageLoader {
    static let shared = ParcelImageLoader()
    private let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 180
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024,
                                   diskCapacity: 20 * 1024 * 1024,
                                   diskPath: "parcel-thumbnails-v1")
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    func image(for url: URL) async -> UIImage? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        let key = url.absoluteString as NSString
        if let cached = images.object(forKey: key) { return cached }
        do {
            let (data, response) = try await session.data(from: url)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode), data.count <= 8 * 1024 * 1024,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 220
                  ] as CFDictionary) else { return nil }
            let image = UIImage(cgImage: thumbnail)
            images.setObject(image, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
            return image
        } catch { return nil }
    }
}

struct ParcelThumbnail: View {
    let parcel: ParcelItem
    var size: CGFloat = 54
    @State private var image: UIImage?
    private var source: URL? { URL(string: parcel.imageURL.isEmpty ? parcel.logoURL : parcel.imageURL) }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "shippingbox")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .background(ParcelAppearance.muted, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
        .task(id: source) {
            image = nil
            guard let url = source else { return }
            let loaded = await ParcelImageLoader.shared.image(for: url)
            if !Task.isCancelled { image = loaded }
        }
    }
}
