import SwiftUI
import UIKit
import ImageIO

/// 线程安全的内存缩略图缓存（NSCache 本身线程安全），支持列表滚动首帧同步命中，消除反复跳线程闪烁。
private final class ParcelImageMemoryCache: @unchecked Sendable {
    static let shared = ParcelImageMemoryCache()
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 220
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url.absoluteString as NSString)
    }

    func store(_ image: UIImage, for url: URL, cost: Int) {
        cache.setObject(image, forKey: url.absoluteString as NSString, cost: cost)
    }
}

/// Native downsampled thumbnails; deduplicated in-flight downloads + off-main-thread display prep + HTTP cache.
private actor ParcelImageLoader {
    static let shared = ParcelImageLoader()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024,
                                   diskCapacity: 24 * 1024 * 1024,
                                   diskPath: "parcel-thumbnails-v1")
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    func image(for url: URL) async -> UIImage? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        if let cached = ParcelImageMemoryCache.shared.image(for: url) { return cached }
        if let existing = inFlight[url] {
            return await existing.value
        }
        let session = self.session
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            do {
                let (data, response) = try await session.data(from: url)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode), data.count <= 8 * 1024 * 1024,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 180
                      ] as CFDictionary) else { return nil }
                let raw = UIImage(cgImage: thumbnail)
                let prepared = raw.preparingForDisplay() ?? raw
                ParcelImageMemoryCache.shared.store(prepared, for: url, cost: thumbnail.bytesPerRow * thumbnail.height)
                return prepared
            } catch {
                return nil
            }
        }
        inFlight[url] = task
        let result = await task.value
        inFlight[url] = nil
        return result
    }
}

struct ParcelThumbnail: View {
    let parcel: ParcelItem
    var size: CGFloat = 56
    @State private var loadedImage: UIImage?
    @State private var loadedURL: URL?

    private var hasProductPhoto: Bool { !parcel.imageURL.isEmpty }
    private var source: URL? { URL(string: hasProductPhoto ? parcel.imageURL : parcel.logoURL) }
    private var cornerRadius: CGFloat { size >= 50 ? 13 : 10 }

    private var displayImage: UIImage? {
        guard let url = source else { return nil }
        if loadedURL == url, let loadedImage { return loadedImage }
        return ParcelImageMemoryCache.shared.image(for: url)
    }

    var body: some View {
        let accent = ParcelAppearance.statusColor(parcel)
        let currentImage = displayImage
        ZStack {
            if let currentImage {
                if hasProductPhoto {
                    Image(uiImage: currentImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.white
                    Image(uiImage: currentImage)
                        .resizable()
                        .scaledToFit()
                        .padding(size >= 50 ? 7 : 5)
                }
            } else {
                accent.opacity(parcel.isSigned ? 0.08 : 0.11)
                Image(systemName: ParcelAppearance.statusIcon(parcel))
                    .font(size >= 50 ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(ParcelAppearance.cardBorder, lineWidth: 0.75)
        )
        .accessibilityHidden(true)
        .task(id: source) {
            guard let url = source else {
                if loadedImage != nil || loadedURL != nil {
                    loadedImage = nil
                    loadedURL = nil
                }
                return
            }
            if ParcelImageMemoryCache.shared.image(for: url) != nil {
                return
            }
            let loaded = await ParcelImageLoader.shared.image(for: url)
            if !Task.isCancelled {
                loadedImage = loaded
                loadedURL = url
            }
        }
    }
}
