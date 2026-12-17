import AVFoundation
import XCTest
@testable import TranSnap

final class MeetingAudioTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
    }

    private func tone(_ frequency: Double, length: Int) -> [Float] {
        (0..<length).map { Float(0.5 * sin(2 * Double.pi * frequency * Double($0) / VoicePCM.rate)) }
    }

    private func frequency(_ data: Data) throws -> Double {
        let buffer = try VoicePCM.input(data)
        let values = UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength))
        let changes = zip(values, values.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        return Double(changes) * VoicePCM.speechRate / Double(values.count)
    }

    @MainActor
    func testCaptionStaysInsideVisibleDisplayAndKeepsTextAboveBottomInset() {
        let area = NSRect(x: -1200, y: 20, width: 1000, height: 660)
        let content = NSSize(width: 800, height: 60)
        let frame = SpeechWindows.captionFrame(size: content, area: area, position: nil, bottomInset: 9.5)
        XCTAssertEqual(frame.midX, area.midX)
        XCTAssertEqual(frame.width, 600)
        XCTAssertEqual(frame.minY + 9.5, area.minY + 80)
        let saved = SpeechWindows.captionFrame(size: content, area: area, position: NSPoint(x: -220, y: 672))
        XCTAssertEqual(saved.maxX, area.maxX)
        XCTAssertEqual(saved.maxY, area.maxY)
    }

    func testStereoAACChannelOrderAndPause() throws {
        let audio = try MeetingAudio(url: url, sources: [.microphone, .system], start: 100)
        let mic = tone(400, length: 24000)
        let system = tone(800, length: 24000)
        audio.append(system, from: .system, at: 100)
        audio.append(mic, from: .microphone, at: 100)
        try audio.setPaused(true, at: 100.5) { _, _ in }
        audio.append(system, from: .microphone, at: 101)
        try audio.setPaused(false, at: 105) { _, _ in }
        audio.append(mic, from: .microphone, at: 105)
        audio.append(system, from: .system, at: 105)
        try audio.flush(until: 105.5) { _, _ in }
        audio.close()
        XCTAssertEqual(audio.milliseconds, 1000)
        let recorded = try AVAudioFile(forReading: url)
        XCTAssertEqual(recorded.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(recorded.fileFormat.sampleRate, 48000)
        XCTAssertEqual(recorded.fileFormat.channelCount, 2)
        let left = try VoicePCM.read(url, channel: 0, start: 100, end: 900)
        let right = try VoicePCM.read(url, channel: 1, start: 100, end: 900)
        XCTAssertEqual(left.count, 25600)
        XCTAssertEqual(try frequency(left), 400, accuracy: 10)
        XCTAssertEqual(try frequency(right), 800, accuracy: 10)
        XCTAssertThrowsError(try VoicePCM.read(url, channel: 2, start: 100, end: 900))
    }

    func testMonoTimelinePadsMissingInputAndAllowsRandomAccess() throws {
        let audio = try MeetingAudio(url: url, sources: [.system], start: 0)
        audio.append(tone(500, length: 24000), from: .system, at: 0.5)
        try audio.flush(until: 1) { _, _ in }
        audio.close()
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        let samples = try MeetingSamples(url: url, channel: 0)
        var buffer = [Float](repeating: 0, count: 1600)
        try samples.copySamples(into: &buffer, offset: 11200, count: buffer.count)
        XCTAssertGreaterThan(buffer.map(abs).max()!, 0.3)
        try samples.copySamples(into: &buffer, offset: 1600, count: buffer.count)
        XCTAssertLessThan(buffer.map(abs).max()!, 0.01)
    }

    func testLocalSpeakerParameterDecodingRejectsTruncation() throws {
        let values: [Float] = [0.5, 1, 4]
        let data = values.withUnsafeBytes { Data($0) }
        func json(_ bytes: Data) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["tensors": ["psi": ["data_base64": bytes.base64EncodedString()]]])
        }
        XCTAssertEqual(try MeetingSpeakers.psi(json(data)), [0.5, 1, 4])
        XCTAssertThrowsError(try MeetingSpeakers.psi(json(data.dropLast())))
    }
}
