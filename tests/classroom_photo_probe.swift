import SwiftUI

// Compiled into the simulator smoke build only. Uses a fresh isolated simulator.
struct ClassroomPhotoProbe: View {
    @EnvironmentObject var manager: ClassroomManager
    @State private var lessonID = UUID()

    var body: some View {
        ZStack {
            if let session = manager.sessions.first(where: { $0.id == lessonID }) {
                TranscriptTabView(session: session, isLive: false, followBottom: .constant(false),
                                  unreadCount: .constant(0))
            }
        }
        .task { await run() }
    }

    @MainActor
    private func run() async {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let progress = documents.appendingPathComponent("photos.json")
        do {
            let segments = (0..<24).map { index in
                TranscriptSegment(startTime: Double(index * 5), endTime: Double(index * 5 + 4),
                                  text: "课堂演示 · 第 \(index + 1) 张课件")
            }
            let session = LessonSession(id: lessonID, title: "Photo test", status: .completed, segments: segments)
            manager.sessions.append(session)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let size = CGSize(width: 4032, height: 3024)
            let source = documents.appendingPathComponent("sample.jpg")
            try autoreleasepool {
                let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { ctx in
                    UIColor.systemBlue.setFill()
                    ctx.fill(CGRect(origin: .zero, size: size))
                    for i in 0..<12 {
                        UIColor.white.setFill()
                        ctx.fill(CGRect(x: 300, y: 300 + i * 200, width: 3100 - i * 120, height: 65))
                    }
                }
                try jpeg.write(to: source)
            }
            for (i, segment) in segments.enumerated() {
                let image = await Task.detached { ClassroomPhotos.decode(url: source, limit: ClassroomPhotos.slideSize) }.value
                guard let image, image.size.width == 2400 else { throw CocoaError(.fileReadCorruptFile) }
                try await manager.addAttachment(sessionId: lessonID, time: segment.startTime, segmentId: segment.id, image: image)
                let updated = manager.sessions.first { $0.id == lessonID }!
                let photo = updated.attachments[i]
                let url = manager.attachmentURL(photo)
                let preview = await ClassroomPreviewCache.shared.load(url)
                guard let cg = preview?.cgImage, cg.width == 1080, photo.segmentId == segment.id,
                      UIImage(contentsOfFile: url.path)?.size.width == 2400 else { throw CocoaError(.fileReadCorruptFile) }
                let report = ["inserted": i+1, "sourceWidth": 4032, "savedWidth": 2400,
                              "previewWidth": cg.width, "previewBytes": cg.bytesPerRow * cg.height]
                try JSONEncoder().encode(report).write(to: progress, options: .atomic)
            }
        } catch {
            try? JSONEncoder().encode(["error": String(describing: error)]).write(to: progress, options: .atomic)
        }
    }
}
