import AVFoundation
import CoreAudio

final class SystemAudioTap {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private let queue = DispatchQueue(label: "TranSnap.SystemAudioTap", qos: .userInteractive)
    private let receive: (AVAudioPCMBuffer, TimeInterval) -> Void
    private let changed: () -> Void
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var reader: AudioDeviceIOProcID?
    private var listeners: [(object: AudioObjectID, selector: AudioObjectPropertySelector, block: AudioObjectPropertyListenerBlock)] = []

    init(receive: @escaping (AVAudioPCMBuffer, TimeInterval) -> Void, changed: @escaping () -> Void) {
        self.receive = receive
        self.changed = changed
    }

    func start() throws {
        do {
            try open()
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        for item in listeners {
            var address = Self.address(item.selector)
            AudioObjectRemovePropertyListenerBlock(item.object, &address, queue, item.block)
        }
        listeners.removeAll()
        if let reader {
            AudioDeviceStop(device, reader)
            AudioDeviceDestroyIOProcID(device, reader)
        }
        reader = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        device = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    private func open() throws {
        let changed = changed
        try listen(to: Self.system, kAudioHardwarePropertyDefaultOutputDevice) { _, _ in changed() }
        try listen(to: Self.system, kAudioHardwarePropertyServiceRestarted) { _, _ in changed() }

        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [try Self.currentProcess()])
        description.isPrivate = true
        try Self.check(AudioHardwareCreateProcessTap(description, &tap))
        let tap = tap
        var stream = try Self.format(of: tap)
        guard let format = AVAudioFormat(streamDescription: &stream) else {
            throw SpeechProblem("无法读取系统声音的格式。")
        }
        try listen(to: tap, kAudioTapPropertyFormat) { _, _ in
            guard let current = try? Self.format(of: tap), current.mSampleRate != format.sampleRate else { return }
            changed()
        }

        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "TranSnap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        try Self.check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &device))
        let converter = VoicePCM.Stream(to: VoicePCM.source)
        let receive = receive
        try Self.check(AudioDeviceCreateIOProcIDWithBlock(&reader, device, queue) { _, input, time, _, _ in
            guard let shared = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input), shared.frameLength > 0,
                  let owned = shared.copy() as? AVAudioPCMBuffer,
                  let audio = try? converter.convert(owned) else { return }
            receive(audio, AVAudioTime.seconds(forHostTime: time.pointee.mHostTime))
        })
        try Self.check(AudioDeviceStart(device, reader))
    }

    private func listen(to object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        _ block: @escaping AudioObjectPropertyListenerBlock) throws {
        var address = Self.address(selector)
        try Self.check(AudioObjectAddPropertyListenerBlock(object, &address, queue, block))
        listeners.append((object, selector, block))
    }

    private static func currentProcess() throws -> AudioObjectID {
        var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid()
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process))
        return process
    }

    private static func format(of tap: AudioObjectID) throws -> AudioStreamBasicDescription {
        var address = address(kAudioTapPropertyFormat)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format))
        return format
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw SpeechProblem("无法采集系统声音（错误 \(status)）。") }
    }
}
