import Foundation
import AVFoundation
#if os(macOS)
import AudioToolbox
#endif

/// Records one short voice note, up to `VoiceNote.longest` seconds, to an AAC
/// file. On the iPhone and iPad this is an `AVAudioRecorder`; on the Mac it is
/// a CoreAudio input callback writing through `VoiceMacWriter`, because an
/// `AVAudioEngine` input redirected to a chosen device has given silent files.
/// Both mix to one channel.
@MainActor
final class VoiceRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsed: TimeInterval = 0
    /// 0 to 1, for the level meter.
    @Published private(set) var level: Float = 0
    /// Called when the time limit is reached, or a call or alarm takes the
    /// microphone; the owner stops and keeps what was recorded.
    var onLimit: (() -> Void)?
    /// The microphone being recorded from (Mac only).
    @Published private(set) var inputName = ""

    private(set) var fileURL: URL?
    /// Seconds recorded before the current stretch; paused time isn't counted.
    private var accumulated: TimeInterval = 0
    private var segmentStart: Date?
    private var timer: Timer?
    #if os(iOS)
    private var recorder: AVAudioRecorder?
    private var interruption: NSObjectProtocol?
    #else
    private var ioProc: AudioDeviceIOProcID?
    private var device: AudioDeviceID?
    private var writer: VoiceMacWriter?
    #endif

    static func askPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start(to url: URL) throws {
        guard !isRecording else { return }
        fileURL = url
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                                       AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else { throw VoiceError.couldNotRecord("the microphone didn't start") }
        self.recorder = recorder
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in self?.pause() }
        }
        #else
        let id = try Self.defaultInputDevice()
        inputName = Self.name(of: id) ?? "Default microphone"
        let writer = VoiceMacWriter(fileURL: url, sampleRate: Self.sampleRate(of: id) ?? 48000)
        var proc: AudioDeviceIOProcID?
        let made = AudioDeviceCreateIOProcIDWithBlock(&proc, id, nil) { _, input, _, _, _ in writer.consume(input) }
        guard made == noErr, let proc else { throw VoiceError.couldNotRecord("no audio tap (\(made))") }
        let began = AudioDeviceStart(id, proc)
        guard began == noErr else {
            AudioDeviceDestroyIOProcID(id, proc)
            throw VoiceError.couldNotRecord("the input device didn't start (\(began))")
        }
        self.ioProc = proc
        self.device = id
        self.writer = writer
        #endif
        segmentStart = Date()
        accumulated = 0
        elapsed = 0
        isRecording = true
        isPaused = false
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private var recorded: TimeInterval {
        accumulated + (segmentStart.map { Date().timeIntervalSince($0) } ?? 0)
    }

    /// Holds the recording so you can collect your thoughts; time stops counting.
    func pause() {
        guard isRecording, !isPaused else { return }
        accumulated = recorded
        segmentStart = nil
        #if os(iOS)
        recorder?.pause()
        #else
        writer?.paused = true
        #endif
        isPaused = true
        elapsed = accumulated
        level = 0
    }

    func resume() {
        guard isRecording, isPaused else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard recorder?.record() == true else { return }
        #else
        writer?.paused = false
        #endif
        segmentStart = Date()
        isPaused = false
    }

    private func tick() {
        guard isRecording, !isPaused else { return }
        elapsed = recorded
        #if os(iOS)
        recorder?.updateMeters()
        let power = recorder?.averagePower(forChannel: 0) ?? -60
        level = max(0, min(1, (power + 50) / 50))
        #else
        level = writer?.currentLevel ?? 0
        #endif
        if elapsed >= VoiceNote.longest { onLimit?() }
    }

    /// Stops and returns the file and how long it ran (never past the limit).
    @discardableResult
    func stop() -> (url: URL, duration: TimeInterval)? {
        guard isRecording, let url = fileURL else { return nil }
        let duration = min(recorded, VoiceNote.longest)
        halt()
        return (url, duration)
    }

    /// Stops and throws the recording away.
    func cancel() {
        let url = fileURL
        halt()
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private func halt() {
        timer?.invalidate()
        timer = nil
        #if os(iOS)
        recorder?.stop()
        recorder = nil
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #else
        if let ioProc, let device {
            AudioDeviceStop(device, ioProc)
            AudioDeviceDestroyIOProcID(device, ioProc)
        }
        ioProc = nil
        device = nil
        writer = nil
        #endif
        isRecording = false
        isPaused = false
        level = 0
        segmentStart = nil
        accumulated = 0
    }

    #if os(macOS)
    private static func defaultInputDevice() throws -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        guard status == noErr, id != 0 else { throw VoiceError.couldNotRecord("no microphone was found") }
        return id
    }

    private static func name(of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static func sampleRate(of id: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var rate = 0.0
        var size = UInt32(MemoryLayout<Double>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &rate) == noErr ? rate : nil
    }
    #endif
}

#if os(macOS)
/// Builds the `AVAudioFile` on the first real audio callback, from that
/// callback's own buffer shape, and mixes every channel down to one. It runs
/// on the realtime audio thread, so it is not actor-isolated.
final class VoiceMacWriter: @unchecked Sendable {
    let fileURL: URL
    private let sampleRate: Double
    private var format: AVAudioFormat?
    private var file: AVAudioFile?

    // `consume` runs on the realtime IOProc thread; `currentLevel` is
    // polled from the main actor on a timer — a plain lock, not actor
    // isolation, since the audio thread can never be made to `await`.
    /// While true the callback drops its audio (a paused recording).
    var paused: Bool {
        get { levelLock.lock(); defer { levelLock.unlock() }; return _paused }
        set { levelLock.lock(); _paused = newValue; levelLock.unlock() }
    }
    private var _paused = false
    private let levelLock = NSLock()
    private var _currentLevel: Float = 0
    var currentLevel: Float {
        levelLock.lock()
        defer { levelLock.unlock() }
        return _currentLevel
    }

    init(fileURL: URL, sampleRate: Double) {
        self.fileURL = fileURL
        self.sampleRate = sampleRate
    }

    func consume(_ inInputData: UnsafePointer<AudioBufferList>) {
        if paused { return }
        let listPointer = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: inInputData))

        if format == nil {
            guard let derived = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
            ) else { return }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: derived.sampleRate,
                AVNumberOfChannelsKey: derived.channelCount,
                AVEncoderBitRateKey: 96_000,
                AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue
            ]
            guard let newFile = try? AVAudioFile(
                forWriting: fileURL, settings: settings,
                commonFormat: derived.commonFormat, interleaved: derived.isInterleaved
            ) else { return }
            format = derived
            file = newFile
        }

        guard let format, let file,
              let buffer = Self.monoMixBuffer(from: listPointer, format: format) else { return }
        try? file.write(from: buffer)

        levelLock.lock()
        _currentLevel = Self.peakLevel(of: buffer)
        levelLock.unlock()
    }

    private static func monoMixBuffer(
        from streams: UnsafeMutableAudioBufferListPointer, format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        guard let firstStream = streams.first, firstStream.mNumberChannels > 0,
              firstStream.mDataByteSize > 0 else { return nil }
        let frameCount = Int(firstStream.mDataByteSize)
            / (Int(firstStream.mNumberChannels) * MemoryLayout<Float>.size)
        guard frameCount > 0,
              let destination = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let destinationChannel = destination.floatChannelData else { return nil }
        destination.frameLength = AVAudioFrameCount(frameCount)
        let out = destinationChannel[0]
        for frame in 0..<frameCount { out[frame] = 0 }

        for stream in streams {
            let channels = Int(stream.mNumberChannels)
            guard channels > 0, let sourceData = stream.mData else { continue }
            let source = sourceData.assumingMemoryBound(to: Float.self)
            for frame in 0..<frameCount {
                var frameSum: Float = 0
                for channel in 0..<channels { frameSum += source[frame * channels + channel] }
                out[frame] += frameSum / Float(channels)
            }
        }
        for frame in 0..<frameCount {
            out[frame] = min(max(out[frame], -1), 1)
        }
        return destination
    }

    private static func peakLevel(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData else { return 0 }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }
        let samples = data[0]
        var peak: Float = 0
        for i in 0..<frameCount { peak = max(peak, abs(samples[i])) }
        return min(peak * 4, 1)
    }
}
#endif
