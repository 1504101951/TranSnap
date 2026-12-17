import AVFoundation
import CoreML
import FluidAudio

struct SpeechProblem: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

enum VoicePCM {
    static let rate = Double(AppConstants.meetingRate)
    static let speechRate = Double(AppConstants.speechRate)
    static let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    static let speech = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: speechRate,
                                      channels: 1, interleaved: false)!

    static func mono(_ samples: [Float], rate: Double = rate) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].update(from: samples, count: samples.count)
        return buffer
    }

    static func input(_ data: Data) throws -> AVAudioPCMBuffer {
        guard !data.isEmpty, data.count.isMultiple(of: MemoryLayout<Int16>.stride),
              let buffer = AVAudioPCMBuffer(pcmFormat: speech, frameCapacity: AVAudioFrameCount(data.count / 2))
        else { throw SpeechProblem("没有可识别的语音。") }
        buffer.frameLength = buffer.frameCapacity
        _ = data.copyBytes(to: UnsafeMutableBufferPointer(start: buffer.int16ChannelData![0], count: data.count / 2))
        return buffer
    }

    final class Stream {
        private let output: AVAudioFormat
        private var converter: AVAudioConverter?

        init(to output: AVAudioFormat) { self.output = output }

        func convert(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
            if input.format == output {
                converter = nil
                return input
            }
            if let converter, converter.inputFormat == input.format {
                return try VoicePCM.convert(input, through: converter, streaming: true)
            }
            let next = try VoicePCM.converter(from: input.format, to: output)
            converter = next
            return try VoicePCM.convert(input, through: next, streaming: true)
        }

        func reset() { converter?.reset() }
    }

    private static func converter(from input: AVAudioFormat, to output: AVAudioFormat) throws -> AVAudioConverter {
        guard let converter = AVAudioConverter(from: input, to: output) else {
            throw SpeechProblem("无法转换音频格式。")
        }
        converter.primeMethod = .none
        if input.channelCount > output.channelCount { converter.downmix = true }
        return converter
    }

    static func convert(_ input: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        if input.format == format { return input }
        return try convert(input, through: converter(from: input.format, to: format), streaming: false)
    }

    private static func convert(_ input: AVAudioPCMBuffer, through converter: AVAudioConverter, streaming: Bool) throws -> AVAudioPCMBuffer {
        let format = converter.outputFormat
        let count = ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate)
        guard count > 0, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            throw SpeechProblem("无法转换音频格式。")
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, next in
            if supplied {
                next.pointee = streaming ? .noDataNow : .endOfStream
                return nil
            }
            next.pointee = .haveData
            supplied = true
            return input
        }
        if let error { throw error }
        guard status != .error else { throw SpeechProblem("无法读取音频采样。") }
        return output
    }

    static func pcm16(_ samples: [Float]) throws -> Data {
        guard !samples.isEmpty else { return Data() }
        return try pcm16(convert(mono(samples), to: speech))
    }

    static func pcm16(_ buffer: AVAudioPCMBuffer) -> Data {
        Data(bytes: buffer.int16ChannelData![0], count: Int(buffer.frameLength) * 2)
    }

    static func channel(_ url: URL, channel: Int, offset: Int, count: Int) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard channel >= 0, channel < file.processingFormat.channelCount, offset >= 0,
              count > 0, file.processingFormat.sampleRate == rate else {
            throw SpeechProblem("录音声道或采样范围无效。")
        }
        let frames = min(AVAudioFramePosition(count), file.length - AVAudioFramePosition(offset))
        guard frames > 0 else { return [] }
        file.framePosition = AVAudioFramePosition(offset)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames))!
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: Int(buffer.frameLength)))
    }

    static func read(_ url: URL, channel: Int, start: Int, end: Int) throws -> Data {
        guard start >= 0, end > start else { throw SpeechProblem("录音片段无效。") }
        let offset = start * AppConstants.meetingRate / 1000
        let count = (end - start) * AppConstants.meetingRate / 1000
        return try pcm16(VoicePCM.channel(url, channel: channel, offset: offset, count: count))
    }
}

final class MeetingAudio {
    let sources: [SoundSource]
    private let file: AVAudioFile
    private var buffers: [SoundSource: [Float]] = [:]
    private var start: TimeInterval
    private var firstFrame = 0
    private var written = 0
    private(set) var paused = false
    var milliseconds: Int { written * 1000 / AppConstants.meetingRate }

    init(url: URL, sources: [SoundSource], start: TimeInterval) throws {
        self.sources = sources
        self.start = start
        file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: VoicePCM.rate,
            AVNumberOfChannelsKey: sources.count,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func append(_ samples: [Float], from source: SoundSource, at time: TimeInterval) {
        guard !paused, sources.contains(source), !samples.isEmpty else { return }
        let offset = Int(((time - start) * VoicePCM.rate).rounded()) - firstFrame
        guard offset + samples.count > 0 else { return }
        let existing = buffers[source]?.count ?? 0
        let skip = max(0, existing - offset)
        if skip >= samples.count { return }
        if offset > existing {
            buffers[source, default: []].append(contentsOf: repeatElement(0, count: offset - existing))
        }
        buffers[source, default: []].append(contentsOf: samples.dropFirst(skip))
    }

    func flush(until time: TimeInterval, deliver: (SoundSource, [Float]) throws -> Void) throws {
        if paused { return }
        let end = Int(((time - start) * VoicePCM.rate).rounded())
        while firstFrame < end {
            let count = min(end - firstFrame, AppConstants.meetingRate / 10)
            let output = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count))!
            output.frameLength = output.frameCapacity
            for (channel, source) in sources.enumerated() {
                let available = min(count, buffers[source]?.count ?? 0)
                var samples = Array((buffers[source] ?? []).prefix(available))
                if available > 0 { buffers[source]!.removeFirst(available) }
                if available < count {
                    samples.append(contentsOf: repeatElement(0, count: count - available))
                }
                output.floatChannelData![channel].update(from: samples, count: count)
                try deliver(source, samples)
            }
            try file.write(from: output)
            written += count
            firstFrame += count
        }
    }

    func setPaused(_ value: Bool, at time: TimeInterval, deliver: (SoundSource, [Float]) throws -> Void) throws {
        guard value != paused else { return }
        if value {
            try flush(until: time, deliver: deliver)
            buffers.removeAll()
        } else {
            start = time
            firstFrame = 0
        }
        paused = value
    }

    func close() { file.close() }
}

struct MeetingSamples: AudioSampleSource {
    let url: URL
    let channel: Int
    let sampleCount: Int

    init(url: URL, channel: Int) throws {
        let file = try AVAudioFile(forReading: url)
        guard channel >= 0, channel < file.processingFormat.channelCount else {
            throw SpeechProblem("录音声道无效。")
        }
        self.url = url
        self.channel = channel
        sampleCount = Int(file.length) * AppConstants.speechRate / AppConstants.meetingRate
    }

    func copySamples(into destination: UnsafeMutablePointer<Float>, offset: Int, count: Int) throws {
        guard count > 0 else { return }
        let factor = AppConstants.meetingRate / AppConstants.speechRate
        let samples = try VoicePCM.channel(url, channel: channel, offset: offset * factor, count: count * factor)
        guard !samples.isEmpty else { return }
        let mono = AVAudioFormat(standardFormatWithSampleRate: VoicePCM.speechRate, channels: 1)!
        let buffer = try VoicePCM.convert(VoicePCM.mono(samples), to: mono)
        let copied = min(count, Int(buffer.frameLength))
        destination.update(from: buffer.floatChannelData![0], count: copied)
        if copied < count { destination.advanced(by: copied).update(repeating: 0, count: count - copied) }
    }
}

enum MeetingSpeakers {
    static func psi(_ data: Data) throws -> [Double] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tensors = root["tensors"] as? [String: Any],
              let values = tensors["psi"] as? [String: Any],
              let encoded = values["data_base64"] as? String,
              let bytes = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              !bytes.isEmpty, bytes.count.isMultiple(of: MemoryLayout<Float>.size) else {
            throw SpeechProblem("声纹模型参数无效，请重新下载。")
        }
        return bytes.withUnsafeBytes { buffer in
            stride(from: 0, to: bytes.count, by: MemoryLayout<Float>.size).map {
                Double(buffer.loadUnaligned(fromByteOffset: $0, as: Float.self))
            }
        }
    }

    static func identify(url: URL, channel: Int, directory: URL) async throws -> [[String: Any]] {
        let samples = try MeetingSamples(url: url, channel: channel)
        let values = try psi(Data(contentsOf: directory.appendingPathComponent("plda-parameters.json")))
        func load(_ name: String, cpu: Bool = false) throws -> MLModel {
            let configuration = MLModelConfiguration()
            if cpu { configuration.computeUnits = .cpuOnly }
            return try MLModel(contentsOf: directory.appendingPathComponent(name + ".mlmodelc"), configuration: configuration)
        }
        let models = try OfflineDiarizerModels(
            segmentationModel: load("Segmentation"), fbankModel: load("FBank", cpu: true),
            embeddingModel: load("Embedding"), pldaRhoModel: load("PldaRho"),
            pldaPsi: values, compilationDuration: 0
        )
        let manager = OfflineDiarizerManager()
        manager.initialize(models: models)
        let result = try await manager.process(audioSource: samples, audioLoadingSeconds: 0)
        return result.segments.sorted { $0.startTimeSeconds < $1.startTimeSeconds }.map {
            ["speaker": $0.speakerId, "start": Int($0.startTimeSeconds * 1000), "end": Int($0.endTimeSeconds * 1000)]
        }
    }
}
