import AVFoundation
import Foundation

@main
struct ClassroomVADTests {
    static func main() async throws {
        #if CLASSROOM_SHERPA
        let model = URL(fileURLWithPath: CommandLine.arguments[1])
        guard let detector = SileroVoiceDetector(modelURL: model) else {
            preconditionFailure("The real bundled Silero model must initialize")
        }
        precondition(SileroVoiceDetector(modelURL: URL(fileURLWithPath: "/missing-silero.onnx")) == nil)
        var silenceDetections = 0
        for _ in 0..<100 {
            if detector.isSpeech(Array(repeating: 0, count: 512)) { silenceDetections += 1 }
        }
        precondition(silenceDetections == 0)
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[2]))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let channel = buffer.floatChannelData![0]
        let step = file.processingFormat.sampleRate / 16000
        var speech: [Float] = []
        var position: Double = 0
        while position < Double(buffer.frameLength) {
            speech.append(channel[Int(position)])
            position += step
        }
        var detected = 0
        for offset in stride(from: 0, to: max(0, speech.count - 511), by: 512) {
            if detector.isSpeech(Array(speech[offset..<(offset + 512)])) { detected += 1 }
        }
        precondition(detected > 5, "real synthetic speech must be recognized as speech")
        print("Real Silero model initialized, silence frames=\(silenceDetections), speech frames=\(detected)")
        let quietDetector = SileroVoiceDetector(modelURL: model)!
        var quietDetections = 0
        for offset in stride(from: 0, to: max(0, speech.count - 511), by: 512) {
            let quiet = speech[offset..<(offset + 512)].map { $0 * 0.12 }
            if quietDetector.isSpeech(quiet) { quietDetections += 1 }
        }
        precondition(quietDetections > 5, "quiet speech must still activate the neural detector")
        let firstDetector = SileroVoiceDetector(modelURL: model)!
        var firstBuffer = ClassroomSliceBuffer()
        firstBuffer.configuration.firstChunkMaximumSamples = 96000
        var firstSlice: ClassroomAudioSlice?
        for offset in stride(from: 0, to: 96512, by: 512) {
            let samples = (offset..<(offset + 512)).map { index in
                Int16(max(-1, min(1, speech[index % speech.count] * 0.12)) * 32767)
            }
            firstBuffer.append(samples) { firstDetector.isSpeech($0) }
            firstSlice = firstBuffer.take()
            if firstSlice != nil { break }
        }
        precondition(firstSlice != nil && firstSlice!.endSample <= 96000,
                     "quiet speech at startup must produce a first upload within the six-second audio budget")
        let noiseDetector = SileroVoiceDetector(modelURL: model)!
        var seed: UInt32 = 42
        var noiseDetections = 0
        for _ in 0..<300 {
            let noise = (0..<512).map { _ -> Float in
                seed = seed &* 1664525 &+ 1013904223
                return (Float(seed & 65535) / 32768 - 1) * 0.015
            }
            if noiseDetector.isSpeech(noise) { noiseDetections += 1 }
        }
        precondition(noiseDetections < 30, "stationary background noise must not be continuously classified as speech")
        let stressDetector = SileroVoiceDetector(modelURL: model)!
        var slicer = ClassroomSliceBuffer()
        let totalSamples = 45 * 60 * 16000
        var sliceCount = 0
        var lastEnd = 0
        let started = Date()
        for position in stride(from: 0, to: totalSamples, by: 512) {
            let count = min(512, totalSamples - position)
            let pcm = (0..<count).map { index -> Int16 in
                let value = max(-1, min(1, speech[(position + index) % speech.count]))
                return Int16(value * 32767)
            }
            slicer.append(pcm) { stressDetector.isSpeech($0) }
            if let slice = slicer.take() {
                precondition(slice.endSample > lastEnd && slice.samples.count <= 320000)
                sliceCount += 1
                lastEnd = slice.endSample
            }
            precondition(slicer.samples.count <= 320512, "the live sample buffer must remain bounded")
        }
        if let tail = slicer.take(final: true) {
            precondition(tail.endSample == totalSamples)
            sliceCount += 1
            lastEnd = tail.endSample
        }
        precondition(lastEnd == totalSamples && sliceCount > 100)
        print("45-minute synthetic-audio stress passed: slices=\(sliceCount), quiet=\(quietDetections), noise=\(noiseDetections), execution_seconds=\(Date().timeIntervalSince(started))")
        try verifyCaptureAcrossInputFormats()
        let offlineDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("classroom-offline-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: offlineDirectory) }
        let offlineTasks = try OfflineAudioSegmenter.prepare(audioURL: URL(fileURLWithPath: CommandLine.arguments[2]),
            sessionChunkDirectory: offlineDirectory, modelURL: model)
        precondition(!offlineTasks.isEmpty)
        for (index, task) in offlineTasks.enumerated() {
            let chunk = try AVAudioFile(forReading: offlineDirectory.appendingPathComponent(task.chunkFileName))
            precondition(task.sequenceIndex == index + 1 && chunk.processingFormat.sampleRate == 16000)
            precondition(chunk.processingFormat.channelCount == 1)
            precondition(abs(Double(chunk.length) / 16000 - (task.endTime - task.startTime)) < 0.001)
            precondition(task.endTime - task.startTime <= 20.001)
        }
        let originalDuration = Double(file.length) / file.processingFormat.sampleRate
        precondition(abs(offlineTasks.last!.endTime - originalDuration) < 0.03, "offline timestamps must reach the real audio tail")
        let attempts = try FileManager.default.contentsOfDirectory(atPath: offlineDirectory.path).count
        do {
            _ = try OfflineAudioSegmenter.prepare(audioURL: URL(fileURLWithPath: "/missing-classroom-audio"), sessionChunkDirectory: offlineDirectory, modelURL: model)
            preconditionFailure("missing source audio must report a failure")
        } catch { }
        let remainingAttempts = try FileManager.default.contentsOfDirectory(atPath: offlineDirectory.path).count
        precondition(remainingAttempts == attempts)
        print("Offline audio decode, real-time slicing, WAV output and failure cleanup passed")
        let compressedURL = offlineDirectory.appendingPathComponent("verified-recording.m4a")
        let sourceURL = URL(fileURLWithPath: CommandLine.arguments[2])
        let compressedSize = try await AudioCompressor.compressToM4A(sourceURL: sourceURL, destinationURL: compressedURL)
        precondition(compressedSize > 0 && FileManager.default.fileExists(atPath: sourceURL.path))
        let compressedAudio = try AVAudioFile(forReading: compressedURL)
        precondition(abs(Double(compressedAudio.length) / compressedAudio.processingFormat.sampleRate - originalDuration) < 0.15)
        let originalCompressedData = try Data(contentsOf: compressedURL)
        let transitioned = try OfflineAudioSegmenter.prepare(audioURL: offlineDirectory.appendingPathComponent("retired-raw.caf"),
            sessionChunkDirectory: offlineDirectory, modelURL: model, fallbackAudioURL: compressedURL)
        precondition(!transitioned.isEmpty && abs(transitioned.last!.endTime - originalDuration) < 0.15,
            "offline preparation must recover when compression retires the selected raw audio before opening")
        for rate: Double in [16000, 48000] {
            let raw = offlineDirectory.appendingPathComponent("test-\(Int(rate)).caf")
            let destination = raw.deletingPathExtension().appendingPathExtension("m4a")
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
            try autoreleasepool {
                let writer = try AVAudioFile(forWriting: raw, settings: format.settings)
                let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
                pcm.frameLength = 4096
                for index in 0..<4096 { pcm.floatChannelData![0][index] = 0.12 * sin(Float(index) * 0.07) }
                for _ in 0..<180 { try writer.write(from: pcm) }
            }
            let bytes = try await AudioCompressor.compressToM4A(sourceURL: raw, destinationURL: destination)
            let decoded = try AVAudioFile(forReading: destination)
            precondition(decoded.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
            precondition(abs(Double(decoded.length) / rate - 180 * 4096 / rate) < 0.15)
            precondition(bytes < 180 * 4096 && FileManager.default.fileExists(atPath: raw.path))
            print("Verified CAF to AAC, rate=\(rate), bytes=\(bytes)")
        }
        let corruptAudio = offlineDirectory.appendingPathComponent("corrupt.caf")
        try Data("not an audio file".utf8).write(to: corruptAudio)
        do {
            _ = try await AudioCompressor.compressToM4A(sourceURL: corruptAudio, destinationURL: compressedURL)
            preconditionFailure("an unavailable exporter must not report success and cause the source to be deleted")
        } catch { }
        let preservedData = try Data(contentsOf: compressedURL)
        precondition(preservedData == originalCompressedData)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: offlineDirectory.path)
        precondition(!leftovers.contains(where: { $0.hasPrefix("compression-") }))
        print("Native AAC compression, complete-container publication and failed-export preservation passed")
        #else
        preconditionFailure("This test must link the real sherpa-onnx library")
        #endif
    }

    private static func verifyCaptureAcrossInputFormats() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let recordingFormat = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let capture = AudioCapture(file: try AVAudioFile(forWriting: url, settings: recordingFormat.settings),
                                   sampleRate: recordingFormat.sampleRate, collectSlices: false, speechThreshold: 0.35)
        let inputRates: [Double] = [48000, 44100, 48000, 44100]
        for (index, rate) in inputRates.enumerated() {
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
            let frames = AVAudioFrameCount(rate / 10)
            let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            input.frameLength = frames
            let level: Float = index.isMultiple(of: 2) ? 0.1 : 0.4
            for frame in 0..<Int(frames) { input.floatChannelData![0][frame] = level }
            for _ in 0..<10 {
                if let error = capture.append(input) { throw error }
            }
            precondition(capture.canContinue)
            precondition(abs(capture.recordedDuration - Double(index + 1)) < 0.03,
                         "input format switches must preserve the recorded duration")
            precondition(abs(capture.diagnostics.level - 20 * log10(level)) < 2,
                         "the meter must reflect the new input")
        }
        capture.close()
        let saved = try AVAudioFile(forReading: url)
        precondition(abs(Double(saved.length) / saved.processingFormat.sampleRate - 4) < 0.03,
                     "one CAF must retain the audio from all four input phases")
        print("Audio capture accepted 48 → 44.1 → 48 → 44.1 kHz and retained the recording duration")
    }
}
