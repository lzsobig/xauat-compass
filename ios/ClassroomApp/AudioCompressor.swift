import AVFoundation
import Foundation

/// 课堂音频高保真压缩器
/// 将原始录音转换为高压缩比、高人声清晰度的 AAC M4A 格式
/// 默认语音优化码率 48 kbps 单声道，90 分钟课堂录音压缩后约 32MB
public enum AudioCompressor {
    
    public enum CompressionError: LocalizedError {
        case fileNotFound
        case exportFailed(String)
        case unsupportedFormat
        
        public var errorDescription: String? {
            switch self {
            case .fileNotFound:
                return "未找到待压缩的原始录音文件"
            case .exportFailed(let reason):
                return "音频压缩失败：\(reason)"
            case .unsupportedFormat:
                return "不支持的音频格式"
            }
        }
    }
    
    // Keep the encoder off the main actor and close it before opening the output for verification.
    private static func encode(_ input: AVAudioFile, to url: URL, bitrate: Int) throws {
        let format = input.processingFormat
        guard format.channelCount == 1, input.length > 0, format.sampleRate > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384) else {
            throw CompressionError.unsupportedFormat
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: bitrate
        ]
        let output = try AVAudioFile(forWriting: url, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer, frameCount: buffer.frameCapacity)
            guard buffer.frameLength > 0 else { throw CompressionError.exportFailed("原始音频读取不完整") }
            try output.write(from: buffer)
        }
    }

    private static func verify(_ url: URL, duration: Double) throws {
        let audio = try AVAudioFile(forReading: url)
        let format = audio.processingFormat
        guard audio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384) else {
            throw CompressionError.unsupportedFormat
        }
        var frames: Int64 = 0
        while frames < audio.length {
            try Task.checkCancellation()
            try audio.read(into: buffer, frameCount: buffer.frameCapacity)
            if buffer.frameLength == 0 { break }
            frames += Int64(buffer.frameLength)
        }
        guard frames > 0, abs(Double(frames) / format.sampleRate - duration) < 0.15 else {
            throw CompressionError.exportFailed("压缩音频时长不符")
        }
    }

    @discardableResult
    public static func compressToM4A(sourceURL: URL, destinationURL: URL, bitrate: Int = 48000) async throws -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else { throw CompressionError.fileNotFound }
        let temporary = destinationURL.deletingLastPathComponent()
            .appendingPathComponent("compression-" + UUID().uuidString + ".m4a")
        defer { try? fm.removeItem(at: temporary) }
        let input = try AVAudioFile(forReading: sourceURL)
        let duration = Double(input.length) / input.processingFormat.sampleRate
        try autoreleasepool { try encode(input, to: temporary, bitrate: bitrate) }
        try autoreleasepool { try verify(temporary, duration: duration) }
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let original = try sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size < original else { throw CompressionError.exportFailed("压缩未节省空间") }
        try Task.checkCancellation()
        // Refuse to overwrite an existing recording, including one downloaded during encoding.
        try fm.moveItem(at: temporary, to: destinationURL)
        return Int64(size)
    }
}
