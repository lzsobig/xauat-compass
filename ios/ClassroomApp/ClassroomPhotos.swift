import ImageIO
import SwiftUI
import UIKit

enum ClassroomPhotos {
    static let slideSize = 2400
    static let previewSize = 1080

    static func decode(url: URL, limit: Int) -> UIImage? {
        let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        return thumbnail(source, limit: limit)
    }

    static func thumbnail(_ source: CGImageSource?, limit: Int) -> UIImage? {
        guard let source else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

// Serialize imports so several large camera images never expand in parallel.
actor SlideWriter {
    static let shared = SlideWriter()

    func save(_ image: UIImage, to url: URL) throws {
        try autoreleasepool {
            let scale = min(1, CGFloat(ClassroomPhotos.slideSize) / max(image.size.width, image.size.height))
            let output: UIImage
            if scale == 1 && image.scale == 1 && image.imageOrientation == .up {
                output = image
            } else {
                let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.preferredRange = .standard
                output = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
            }
            guard let data = output.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }
}

actor ClassroomPreviewCache {
    static let shared = ClassroomPreviewCache()
    private let cache = NSCache<NSURL, UIImage>()

    init() {
        cache.totalCostLimit = 16 * 1024 * 1024
        cache.countLimit = 8
    }

    func load(_ url: URL) -> UIImage? {
        if Task.isCancelled { return nil }
        if let image = cache.object(forKey: url as NSURL) { return image }
        return autoreleasepool {
            guard let image = ClassroomPhotos.decode(url: url, limit: ClassroomPhotos.previewSize),
                  let cg = image.cgImage, !Task.isCancelled else { return nil }
            cache.setObject(image, forKey: url as NSURL, cost: cg.bytesPerRow * cg.height)
            return image
        }
    }

    func question(_ data: Data) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            ClassroomPhotos.thumbnail(CGImageSourceCreateWithData(data as CFData, nil), limit: 540)
        }
    }
}

struct SlidePreview: View {
    let url: URL
    let label: String
    @State private var ratio: CGFloat = 4.0 / 3.0
    @State private var preview: UIImage?
    @State private var missing = false

    var body: some View {
        ZStack {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().cornerRadius(10)
                    .accessibilityLabel(label)
            } else if missing {
                Label("课件图文件缺失或无法读取", systemImage: "photo").foregroundColor(.secondary)
            } else {
                RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08))
                    .aspectRatio(ratio, contentMode: .fit).overlay(ProgressView())
            }
        }
        .task(id: url) {
            let image = await ClassroomPreviewCache.shared.load(url)
            guard !Task.isCancelled else { return }
            if let image { ratio = image.size.width / max(1, image.size.height) }
            missing = image == nil
            preview = image
        }
        .onDisappear { preview = nil }
    }
}

struct QuestionPreview: View {
    let data: Data
    @State private var preview: UIImage?

    var body: some View {
        ZStack {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
            } else {
                Color.clear.frame(height: 100)
            }
        }
        .frame(maxWidth: 180, maxHeight: 160)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .accessibilityLabel("提问附件图片")
        .task(id: data) {
            let image = await ClassroomPreviewCache.shared.question(data)
            if !Task.isCancelled { preview = image }
        }
        .onDisappear { preview = nil }
    }
}
