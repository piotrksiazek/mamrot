import AVFoundation
import Foundation

final class AudioRecorder {
    private var engine: AVAudioEngine?
    private var audioFile: AVAudioFile?
    private var converter: AVAudioConverter?
    private var currentURL: URL?
    private let writeQueue = DispatchQueue(label: "pl.mamrot.audio.write")
    private var isRecording = false

    var onLevelUpdate: ((Float) -> Void)?

    static func requestPermission(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    completion(granted)
                }
            }
        default:
            completion(false)
        }
    }

    static var hasPermission: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    func startRecording(to url: URL) throws {
        stopInternal(discard: true)

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(
                domain: "Mamrot.Audio",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Nie wykryto aktywnego mikrofonu."]
            )
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16_000,
            channels: 1,
            interleaved: true
        ) else {
            throw NSError(
                domain: "Mamrot.Audio",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Nie udało się przygotować formatu audio 16 kHz."]
            )
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw NSError(
                domain: "Mamrot.Audio",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Nie udało się utworzyć konwertera audio."]
            )
        }

        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }

        let fileSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        let file = try AVAudioFile(
            forWriting: url,
            settings: fileSettings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )

        self.engine = engine
        self.audioFile = file
        self.converter = converter
        self.currentURL = url
        self.isRecording = true

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.processBuffer(buffer, inputFormat: inputFormat, targetFormat: targetFormat)
        }

        engine.prepare()
        try engine.start()
    }

    func stopRecording() -> URL? {
        return stopInternal(discard: false)
    }

    func cancelRecording() {
        _ = stopInternal(discard: true)
    }

    @discardableResult
    private func stopInternal(discard: Bool) -> URL? {
        guard isRecording || engine != nil else { return nil }
        isRecording = false

        if let engine = engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        self.engine = nil

        var finishedURL: URL?
        writeQueue.sync {
            self.audioFile = nil
            self.converter = nil
            finishedURL = self.currentURL
            self.currentURL = nil
        }

        if discard, let url = finishedURL {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return finishedURL
    }

    private func processBuffer(
        _ buffer: AVAudioPCMBuffer,
        inputFormat: AVAudioFormat,
        targetFormat: AVAudioFormat
    ) {
        // Wylicz poziom RMS do wizualizacji fali dźwiękowej
        let level = Self.computeNormalizedLevel(buffer: buffer)
        if let onLevelUpdate = onLevelUpdate {
            DispatchQueue.main.async {
                onLevelUpdate(level)
            }
        }

        writeQueue.async { [weak self] in
            guard let self = self,
                  self.isRecording,
                  let converter = self.converter,
                  let file = self.audioFile else { return }

            let ratio = targetFormat.sampleRate / inputFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
                return
            }

            var provided = false
            var error: NSError?
            let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return buffer
            }

            if status == .haveData || status == .inputRanDry {
                if outBuffer.frameLength > 0 {
                    try? file.write(from: outBuffer)
                }
            }
        }
    }

    private static func computeNormalizedLevel(buffer: AVAudioPCMBuffer) -> Float {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }

        var sum: Float = 0
        if let channelData = buffer.floatChannelData {
            let samples = channelData[0]
            for i in 0..<frameCount {
                let s = samples[i]
                sum += s * s
            }
        } else if let channelData = buffer.int16ChannelData {
            let samples = channelData[0]
            let scale: Float = 1.0 / 32768.0
            for i in 0..<frameCount {
                let s = Float(samples[i]) * scale
                sum += s * s
            }
        } else {
            return 0
        }

        let rms = sqrt(sum / Float(frameCount))
        // Skala logarytmiczna dobrze oddaje dynamikę ludzkiego głosu
        let db = 20 * log10(max(rms, 0.0001))
        let minDb: Float = -52
        let maxDb: Float = -10
        let normalized = (db - minDb) / (maxDb - minDb)
        return max(0, min(1, normalized))
    }
}
