import AVFoundation
import ScreenCaptureKit

final class SpeechCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    final class Subscription {
        let id: String
        let sources: [SoundSource]
        let recording: MeetingAudio?
        let recognize: Bool
        let caption: SystemRecognition?
        let captionAudio: VoicePCM.Stream?
        var paused = false
        var failure: Error?

        init(id: String, sources: [SoundSource], recording: MeetingAudio?, recognize: Bool, caption: SystemRecognition?) {
            self.id = id
            self.sources = sources
            self.recording = recording
            self.recognize = recognize
            self.caption = caption
            captionAudio = recording == nil && recognize ? VoicePCM.Stream(to: caption?.format ?? VoicePCM.speech) : nil
        }
    }

    private let queue = DispatchQueue(label: "TranSnap.SpeechCapture", qos: .userInitiated)
    private var subscriptions: [String: Subscription] = [:]
    private var timer: DispatchSourceTimer?
    private var microphone: AVAudioEngine?
    private var system: SCStream?
    @MainActor private var pendingSystem: Task<Void, Error>?
    @MainActor private var starting: [String: [SoundSource]] = [:]
    var samples: ((String, SoundSource, Data) -> Void)?
    var failed: ((String, String) -> Void)?

    private static var now: TimeInterval {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    @MainActor
    func start(id: String, sources: [SoundSource], url: URL?, recognize: Bool, caption: SystemRecognition?) async throws {
        starting[id] = sources
        do {
            if sources.contains(.microphone), microphone == nil {
                try startMicrophone()
            }
            if sources.contains(.system), system == nil {
                if pendingSystem == nil {
                    pendingSystem = Task { try await startSystem() }
                }
                defer { pendingSystem = nil }
                try await pendingSystem!.value
            }
            starting[id] = nil
            try Task.checkCancellation()
            try queue.sync {
                let recording = try url.map { try MeetingAudio(url: $0, sources: sources, start: Self.now) }
                let subscription = Subscription(id: id, sources: sources, recording: recording, recognize: recognize, caption: caption)
                subscriptions[id] = subscription
                if recording != nil {
                    let timer = DispatchSource.makeTimerSource(queue: queue)
                    self.timer = timer
                    timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
                    timer.setEventHandler { [weak self] in self?.writePending(subscription) }
                    timer.resume()
                }
            }
        } catch {
            starting[id] = nil
            await releaseUnused()
            throw error
        }
    }

    func setPaused(id: String, value: Bool) throws {
        try queue.sync {
            guard let item = subscriptions[id] else { return }
            try item.recording?.setPaused(value, at: Self.now) { source, audio in
                try self.deliver(item, source, audio)
            }
            if value { item.captionAudio?.reset() }
            item.paused = value
        }
    }

    @MainActor
    func stop(id: String, discard: Bool) async throws -> Int {
        let item = queue.sync { () -> Subscription? in
            guard let item = subscriptions.removeValue(forKey: id) else { return nil }
            if let recording = item.recording {
                timer?.cancel()
                timer = nil
                if !discard { writePending(item, final: true) }
                recording.close()
            }
            return item
        }
        if item?.recording != nil {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        await item?.caption?.cancel()
        await releaseUnused()
        if let item, item.recording != nil, let error = item.failure, !discard { throw error }
        return item?.recording?.milliseconds ?? 0
    }

    @MainActor
    private func releaseUnused() async {
        let used = queue.sync { Set(subscriptions.values.flatMap(\.sources)) }.union(starting.values.joined())
        if !used.contains(.microphone), let microphone {
            microphone.inputNode.removeTap(onBus: 0)
            microphone.stop()
            self.microphone = nil
        }
        if !used.contains(.system), let system {
            self.system = nil
            try? await system.stopCapture()
        }
    }

    private func deliver(_ item: Subscription, _ source: SoundSource, _ audio: [Float]) throws {
        guard item.recognize else { return }
        samples?(item.id, source, try VoicePCM.pcm16(audio))
    }

    private func writePending(_ item: Subscription, final: Bool = false) {
        guard item.failure == nil else { return }
        do {
            try item.recording?.flush(until: Self.now - (final ? 0 : 0.25)) { source, audio in
                try self.deliver(item, source, audio)
            }
        } catch {
            item.failure = error
            failed?(item.id, error.localizedDescription)
        }
    }

    private func receive(_ buffer: AVAudioPCMBuffer, source: SoundSource, time: TimeInterval) {
        guard buffer.frameLength > 0 else { return }
        for item in subscriptions.values where !item.paused && item.sources.contains(source) && item.failure == nil {
            do {
                if let recording = item.recording {
                    let mono = try VoicePCM.convert(buffer, to: VoicePCM.source)
                    let audio = Array(UnsafeBufferPointer(start: mono.floatChannelData![0], count: Int(mono.frameLength)))
                    let now = Self.now
                    let stamp = time.isFinite && abs(time - now) < 1 ? time : now - Double(audio.count) / VoicePCM.rate
                    recording.append(audio, from: source, at: stamp)
                } else if let converter = item.captionAudio {
                    let pcm = try converter.convert(buffer)
                    guard pcm.frameLength > 0 else { continue }
                    if let caption = item.caption {
                        caption.add(pcm)
                    } else {
                        samples?(item.id, source, VoicePCM.pcm16(pcm))
                    }
                }
            } catch {
                item.failure = error
                failed?(item.id, error.localizedDescription)
            }
        }
    }

    private func fail(_ source: SoundSource, _ error: Error) {
        for item in subscriptions.values where item.sources.contains(source) {
            failed?(item.id, error.localizedDescription)
        }
    }

    @MainActor
    private func startMicrophone() throws {
        let microphone = AVAudioEngine()
        let node = microphone.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechProblem("找不到可用的麦克风。") }
        let count = AVAudioFrameCount(format.sampleRate / 10)
        if #available(macOS 27, *) {
            try node.installAudioTap(onBus: 0, bufferSize: count, format: format) { [weak self] buffer, when in
                let audio = AVAudioPCMBuffer(copying: buffer)
                self?.microphoneInput(audio, at: when)
            }
        } else {
            node.installTap(onBus: 0, bufferSize: count, format: format) { [weak self] buffer, when in
                guard let audio = buffer.copy() as? AVAudioPCMBuffer else { return }
                self?.microphoneInput(audio, at: when)
            }
        }
        microphone.prepare()
        try microphone.start()
        self.microphone = microphone
    }

    private func microphoneInput(_ buffer: AVAudioPCMBuffer, at when: AVAudioTime) {
        let time = AVAudioTime.seconds(forHostTime: when.hostTime)
        queue.async { [weak self] in self?.receive(buffer, source: .microphone, time: time) }
    }

    @MainActor
    private func startSystem() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw SpeechProblem("没有可采集系统声音的显示器。") }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = AppConstants.meetingRate
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()
        system = stream
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, sampleBuffer.numSamples > 0,
              let description = sampleBuffer.formatDescription else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let count = AVAudioFrameCount(sampleBuffer.numSamples)
        guard let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        audio.frameLength = count
        do {
            try sampleBuffer.copyPCMData(fromRange: 0..<Int(count), into: audio.mutableAudioBufferList)
            receive(audio, source: .system, time: sampleBuffer.presentationTimeStamp.seconds)
        } catch {
            fail(.system, error)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.system === stream else { return }
            self.system = nil
            self.queue.sync { self.fail(.system, error) }
        }
    }
}
