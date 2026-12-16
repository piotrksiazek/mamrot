import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

struct AudioInputDevice: Identifiable, Equatable, Hashable {
    let deviceID: AudioDeviceID
    let uid: String
    let name: String
    let isBuiltIn: Bool
    let isBluetooth: Bool

    var id: String { uid }

    var badge: String? {
        if isBuiltIn { return "Wbudowany" }
        if isBluetooth { return "Bluetooth" }
        return nil
    }
}

enum MicrophonePreference {
    static let autoNoBluetooth = "auto_no_bluetooth"
    static let systemDefault = "system_default"
}

/// Jednokierunkowy (input-only) rejestrator audio oparty bezpośrednio na CoreAudio AudioQueue.
/// W przeciwieństwie do AVAudioEngine:
/// - nigdy nie otwiera wyjścia audio ani nie przełącza słuchawek Bluetooth w tryb rozmowy (HFP),
/// - ustawia wybrany mikrofon (UID) przed uruchomieniem sprzętu,
/// - wykonuje start/stop całkowicie poza głównym wątkiem UI (zero przycięć systemu).
final class AudioRecorder {
    private let workQueue = DispatchQueue(label: "app.mamrot.audio.queue", qos: .userInitiated)
    private let ioLock = NSLock()

    private var audioQueue: AudioQueueRef?
    private var fileHandle: FileHandle?
    private var currentURL: URL?
    private var totalDataBytes: UInt32 = 0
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

    // MARK: - Lista i wybór urządzeń audio (CoreAudio)

    static func listInputDevices() -> [AudioInputDevice] {
        var propAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propAddr,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propAddr,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else {
            return []
        }

        var result: [AudioInputDevice] = []
        for devID in deviceIDs {
            guard hasInputChannels(devID) else { continue }
            guard let name = stringProperty(devID, selector: kAudioObjectPropertyName),
                  let uid = stringProperty(devID, selector: kAudioDevicePropertyDeviceUID) else {
                continue
            }
            let transport = transportType(devID)
            let isBuiltIn = (transport == kAudioDeviceTransportTypeBuiltIn)
            let isBluetooth = (
                transport == kAudioDeviceTransportTypeBluetooth ||
                transport == kAudioDeviceTransportTypeBluetoothLE
            )
            result.append(
                AudioInputDevice(
                    deviceID: devID,
                    uid: uid,
                    name: name,
                    isBuiltIn: isBuiltIn,
                    isBluetooth: isBluetooth
                )
            )
        }

        return result.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn }
            if lhs.isBluetooth != rhs.isBluetooth { return !lhs.isBluetooth }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func defaultSystemInputDeviceID() -> AudioDeviceID? {
        var propAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propAddr,
            0,
            nil,
            &size,
            &devID
        ) == noErr, devID != 0 else {
            return nil
        }
        return devID
    }

    static func resolveInputDevice(preferenceUID: String) -> AudioInputDevice? {
        let devices = listInputDevices()
        guard !devices.isEmpty else { return nil }

        if preferenceUID == MicrophonePreference.systemDefault {
            if let defID = defaultSystemInputDeviceID(),
               let match = devices.first(where: { $0.deviceID == defID }) {
                return match
            }
            return devices.first
        }

        if preferenceUID == MicrophonePreference.autoNoBluetooth {
            if let defID = defaultSystemInputDeviceID(),
               let defDev = devices.first(where: { $0.deviceID == defID }),
               !defDev.isBluetooth {
                return defDev
            }
            if let builtIn = devices.first(where: { $0.isBuiltIn }) {
                return builtIn
            }
            return devices.first(where: { !$0.isBluetooth }) ?? devices.first
        }

        if let exact = devices.first(where: { $0.uid == preferenceUID }) {
            return exact
        }

        if let builtIn = devices.first(where: { $0.isBuiltIn }) {
            return builtIn
        }
        return devices.first
    }

    private static func hasInputChannels(_ deviceID: AudioDeviceID) -> Bool {
        var streamAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var bufSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &streamAddr, 0, nil, &bufSize) == noErr,
              bufSize > 0 else {
            return false
        }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(bufSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &streamAddr, 0, nil, &bufSize, raw) == noErr else {
            return false
        }
        let listPtr = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return listPtr.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private static func stringProperty(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanaged: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &unmanaged) { ptr in
            AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr, let cfStr = unmanaged?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    private static func transportType(_ deviceID: AudioDeviceID) -> UInt32 {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport)
        return transport
    }

    // MARK: - Nagrywanie (AudioQueue, całkowicie w tle)

    func startRecording(
        to url: URL,
        preferredDeviceUID: String = MicrophonePreference.autoNoBluetooth,
        onError: ((Error) -> Void)? = nil
    ) {
        workQueue.async { [weak self] in
            guard let self = self else { return }
            self.stopInternalLocked(discard: true)

            do {
                try self.startInternalLocked(to: url, preferredDeviceUID: preferredDeviceUID)
            } catch {
                DispatchQueue.main.async {
                    onError?(error)
                }
            }
        }
    }

    func stopRecording(completion: @escaping (URL?) -> Void) {
        workQueue.async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let url = self.stopInternalLocked(discard: false)
            DispatchQueue.main.async {
                completion(url)
            }
        }
    }

    func cancelRecording() {
        workQueue.async { [weak self] in
            _ = self?.stopInternalLocked(discard: true)
        }
    }

    deinit {
        _ = stopInternalLocked(discard: true)
    }

    private func startInternalLocked(to url: URL, preferredDeviceUID: String) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Self.makeWavHeader(dataSize: 0, sampleRate: 16_000, channels: 1, bitsPerSample: 16))

        var format = AudioStreamBasicDescription(
            mSampleRate: 16_000.0,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var queueRef: AudioQueueRef?
        let createStatus = AudioQueueNewInput(
            &format,
            { userData, inAQ, inBuffer, _, _, _ in
                guard let userData = userData else { return }
                let recorder = Unmanaged<AudioRecorder>.fromOpaque(userData).takeUnretainedValue()
                recorder.handleInputBuffer(queue: inAQ, buffer: inBuffer)
            },
            selfPtr,
            nil,
            nil,
            0,
            &queueRef
        )

        guard createStatus == noErr, let queue = queueRef else {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            throw NSError(
                domain: "Mamrot.Audio",
                code: Int(createStatus),
                userInfo: [NSLocalizedDescriptionKey: "Nie udało się utworzyć kolejki nagrywania (kod \(createStatus))."]
            )
        }

        // Wybieramy konkretny mikrofon PRZED AudioQueueStart - dzięki temu słuchawki Bluetooth
        // w ogóle nie są dotykane przez system audio!
        if let targetDevice = Self.resolveInputDevice(preferenceUID: preferredDeviceUID) {
            var cfUID: CFString = targetDevice.uid as CFString
            let devStatus = withUnsafePointer(to: &cfUID) { ptr in
                AudioQueueSetProperty(
                    queue,
                    kAudioQueueProperty_CurrentDevice,
                    ptr,
                    UInt32(MemoryLayout<CFString>.size)
                )
            }
            if devStatus != noErr {
                AudioQueueDispose(queue, true)
                try? handle.close()
                try? FileManager.default.removeItem(at: url)
                throw NSError(
                    domain: "Mamrot.Audio",
                    code: Int(devStatus),
                    userInfo: [NSLocalizedDescriptionKey: "Nie udało się wybrać mikrofonu: \(targetDevice.name)."]
                )
            }
        }

        // 4 bufory po 40 ms (640 próbek * 2 bajty = 1280 B) -> płynne 25 fps fali dźwiękowej
        let bufferBytes: UInt32 = 1280
        for _ in 0..<4 {
            var bufRef: AudioQueueBufferRef?
            let allocStatus = AudioQueueAllocateBuffer(queue, bufferBytes, &bufRef)
            if allocStatus == noErr, let buf = bufRef {
                AudioQueueEnqueueBuffer(queue, buf, 0, nil)
            }
        }

        ioLock.lock()
        self.audioQueue = queue
        self.fileHandle = handle
        self.currentURL = url
        self.totalDataBytes = 0
        self.isRecording = true
        ioLock.unlock()

        let startStatus = AudioQueueStart(queue, nil)
        if startStatus != noErr {
            _ = stopInternalLocked(discard: true)
            throw NSError(
                domain: "Mamrot.Audio",
                code: Int(startStatus),
                userInfo: [NSLocalizedDescriptionKey: "Nie udało się uruchomić mikrofonu (kod \(startStatus))."]
            )
        }
    }

    @discardableResult
    private func stopInternalLocked(discard: Bool) -> URL? {
        ioLock.lock()
        let queue = self.audioQueue
        self.isRecording = false
        self.audioQueue = nil
        ioLock.unlock()

        if let queue = queue {
            AudioQueueStop(queue, true)
            AudioQueueDispose(queue, true)
        }

        ioLock.lock()
        let handle = self.fileHandle
        let url = self.currentURL
        let dataBytes = self.totalDataBytes
        self.fileHandle = nil
        self.currentURL = nil
        self.totalDataBytes = 0
        ioLock.unlock()

        if let handle = handle {
            if !discard {
                let header = Self.makeWavHeader(
                    dataSize: dataBytes,
                    sampleRate: 16_000,
                    channels: 1,
                    bitsPerSample: 16
                )
                try? handle.seek(toOffset: 0)
                try? handle.write(contentsOf: header)
            }
            try? handle.close()
        }

        if discard, let url = url {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }

    private func handleInputBuffer(queue: AudioQueueRef, buffer: AudioQueueBufferRef) {
        let byteCount = Int(buffer.pointee.mAudioDataByteSize)
        guard byteCount > 0 else {
            ioLock.lock()
            let active = isRecording
            ioLock.unlock()
            if active {
                AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
            }
            return
        }

        let rawPtr = buffer.pointee.mAudioData
        let level = Self.computeNormalizedLevel(rawPtr: rawPtr, byteCount: byteCount)

        ioLock.lock()
        let active = isRecording
        if active, let handle = fileHandle {
            let data = Data(bytes: rawPtr, count: byteCount)
            try? handle.write(contentsOf: data)
            totalDataBytes &+= UInt32(byteCount)
        }
        ioLock.unlock()

        if active {
            if let onLevelUpdate = onLevelUpdate {
                DispatchQueue.main.async {
                    onLevelUpdate(level)
                }
            }
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }
    }

    private static func computeNormalizedLevel(rawPtr: UnsafeMutableRawPointer, byteCount: Int) -> Float {
        let sampleCount = byteCount / MemoryLayout<Int16>.size
        guard sampleCount > 0 else { return 0 }

        let samples = rawPtr.assumingMemoryBound(to: Int16.self)
        var sum: Float = 0
        let scale: Float = 1.0 / 32768.0
        for i in 0..<sampleCount {
            let s = Float(samples[i]) * scale
            sum += s * s
        }

        let rms = sqrt(sum / Float(sampleCount))
        let db = 20 * log10(max(rms, 0.0001))
        let minDb: Float = -52
        let maxDb: Float = -10
        let normalized = (db - minDb) / (maxDb - minDb)
        return max(0, min(1, normalized))
    }

    private static func makeWavHeader(
        dataSize: UInt32,
        sampleRate: UInt32,
        channels: UInt16,
        bitsPerSample: UInt16
    ) -> Data {
        var data = Data(capacity: 44)
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let chunkSize = 36 &+ dataSize

        func appendASCII(_ str: String) {
            data.append(contentsOf: str.utf8)
        }
        func appendLE<T: FixedWidthInteger>(_ val: T) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(chunkSize)
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(channels)
        appendLE(sampleRate)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        appendASCII("data")
        appendLE(dataSize)
        return data
    }
}
